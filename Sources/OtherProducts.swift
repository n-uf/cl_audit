// OtherProducts: the limits of other AI tools signed in on this Mac, for the Dashboard's one read-only card
// (Modules/audit_ui/OtherProductsCard.swift). No view here.
//
// - Found from files alone (UsageExchange.discover: nothing is started). A tool that isn't there, or isn't signed in, is nowhere in the app.
// - Codex: read from the session files Codex already wrote. Nothing is started; a reading is as old as Codex's last use, and says so.
//   Signed in: Codex's sign-in file is there (looked for by name, never opened).
// - Antigravity: its limits come only from its own command (`agy usage --json`), so it is offered on the card and read after the person
//   says Show limits. Signed in: the command answered.
// - Neither names an account, so a reading is this Mac's own ("local-" keys): kept in cl_audit's own folder, compared with nothing,
//   in no total, no alert and no schedule of a Claude profile.
//
// The agent collects through the tool profiles (ToolService.swift), which the card's choice is passed on to; the window reads what is
// kept. All of it off the main thread, one piece of work at a time (InTurn).

import AgentUsageExchange
import AppKit
import AppLifecycle
import audit_ui
import Foundation
import os
import ProfileCore

@MainActor final class OtherProducts {
    /// What the person said about a tool that has to be asked for.
    enum Choice: String { case shown, hidden }

    nonisolated static let codex = "codex", antigravity = "antigravity"

    let card = Feed<[OtherProduct]>([])

    /// This app's own folder and no peers: a reading here is this Mac's alone. It says "look again" itself after it wrote one.
    private let exchange: UsageExchange
    private let home: String
    private let defaults: UserDefaults
    private let turn = InTurn()
    private let closed = OSAllocatedUnfairLock(initialState: false)
    private var visible = 0
    private var observer: NSObjectProtocol?

    init(owner: URL, home: String, defaults: UserDefaults, prefix: String = SharedReadings.notificationPrefix, gate: LifecycleGate? = nil,
         clock: @escaping @Sendable () -> Date = { Date() }) {
        self.home = home; self.defaults = defaults
        exchange = UsageExchange(.init(owner: owner, home: home, notificationPrefix: prefix, gate: gate, clock: clock))
    }

#if CL_AUDIT_CHECKS
    /// A check build finds nothing unless a check makes one with a home of its own.
    static let shared = OtherProducts(owner: Store.folder, home: Store.folder.appendingPathComponent("no-home").path,
                                      defaults: UserDefaults(suiteName: "cl-audit-other-products-\(getpid())") ?? .standard, prefix: "test.\(getpid())")
#else
    static let shared = OtherProducts(owner: Store.folder, home: NSHomeDirectory(), defaults: CapacityPrefsStore.defaults, gate: AppGate.writers)
#endif

    // MARK: the choice (the app's own preferences; the agent reads them there)

    private static func key(_ product: String) -> String { "otherProduct.\(product)" }
    func choice(_ product: String) -> Choice? { defaults.string(forKey: Self.key(product)).flatMap(Choice.init(rawValue:)) }

    /// Show limits: read now, and by the agent from now on.
    func show(_ product: String) {
        defaults.set(Choice.shown.rawValue, forKey: Self.key(product))
        Task { await collectNow(); await publishCard(); await tellTools(product) }
    }
    func hide(_ product: String) {
        defaults.set(Choice.hidden.rawValue, forKey: Self.key(product))
        reload()
        Task { await tellTools(product) }
    }

#if CL_AUDIT_CHECKS
    /// Takes the place of the tool profiles, so a check sees what they would be told.
    var tellToolsForChecks: (@MainActor @Sendable (Bool) async -> Void)?
#endif

    /// The agent reads by the tool profiles (ToolService): the card's choice is kept on Antigravity's. In turn with the rest, and the
    /// choice is read when the turn comes: an earlier Show limits still being read can't undo a later Stop, and `close` waits for it.
    private func tellTools(_ product: String) async {
        guard product == Self.antigravity else { return }
        await turn.run { @MainActor [self] in
            guard !closed.withLock({ $0 }) else { return }
            let shown = choice(product) == .shown
#if CL_AUDIT_CHECKS
            if let tellToolsForChecks { return await tellToolsForChecks(shown) }
#endif
            guard self === Self.shared else { return }
            await ToolService.shared.applyLegacyAntigravity(shown: shown)
        }
    }

    // MARK: collecting

    nonisolated static let every: TimeInterval = 300
    private nonisolated static let askEvery: TimeInterval = 900

    nonisolated func collect() { Task { await collectNow() } }

    /// Nothing is collected from now on, and a round under way is waited for (as SharedReadings.close): Uninstall moves the data folder away
    /// next, and what the round still wrote would make it again. It ends after the one tool it is at, whose command has a time limit.
    func close() async {
        closed.withLock { $0 = true }
        await turn.run {}
        await exchange.close()
    }

    /// One round, off the main thread: each tool found signed in, asked once. True when something was written.
    @discardableResult
    func collectNow() async -> Bool {
        await turn.run { @MainActor [self] in
            var wrote = false
            for f in await found() where !closed.withLock({ $0 }) {
                let request: RefreshRequest
                switch f.provider.product {
                case .codex: request = RefreshRequest(.codexSessions(folder: path(f.folder)), maxAge: .seconds(Self.every), wait: .seconds(5))
                case .antigravity:
                    guard choice(Self.antigravity) == .shown, let agy = agy() else { continue }
                    request = RefreshRequest(.antigravity(agy: agy), maxAge: .seconds(Self.askEvery), wait: .seconds(5))
                default: continue
                }
                if let r = try? await exchange.refresh(request), r.published == true { wrote = true }
            }
            return wrote
        }
    }

    // MARK: the window's side

    /// The Dashboard came on screen, or went off it: the kept readings are looked at while it is there.
    func shown() {
        visible += 1
        if observer == nil {
            observer = DistributedNotificationCenter.default().addObserver(forName: SharedReadings.changed, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.visible > 0 else { return }
                    self.reload()
                }
            }
        }
        reload()
    }
    func hidden() { visible = max(0, visible - 1) }

    func reload() { Task { await publishCard() } }

    private func publishCard() async {
        await turn.run { @MainActor [self] in
            let rows = await rowsNow()
            card.move(to: rows, still: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
    }

    /// The card's rows from what is kept (off the main thread; nothing is asked).
    func rowsNow() async -> [OtherProduct] {
        let now = exchange.configuration.clock()
        var rows: [OtherProduct] = []
        for f in await found() {
            let id = f.provider.product.rawValue
            if id == Self.antigravity {
                guard agy() != nil, choice(id) != .hidden else { continue }
                if choice(id) == nil { rows.append(OtherProduct(id: id, name: "Antigravity", offer: true)); continue }
            }
            var kept: [UsageWindow] = []
            if let seat = f.seatKey { kept = (try? await exchange.peek(seat, product: f.provider.product, maxAge: .seconds(Self.askEvery)))?.snapshot?.windows.map(\.window) ?? [] }
            var row = Self.row(id, kept, now: now)
            if id == Self.antigravity {
                // (asked for: it stays in sight, also while its command has given nothing yet)
                if row == nil { row = OtherProduct(id: id, name: "Antigravity", measured: "no reading yet") }
                row?.canStop = true
            }
            if let row { rows.append(row) }
        }
        return rows
    }

    /// The signed-in tools other than Claude (whose profiles are the app itself).
    private func found() async -> [UsageSourceFound] {
        ((try? await exchange.discover()) ?? []).filter { f in
            // (this Mac's own, by no vendor's ids: neither tool names an account)
            guard let seat = f.seatKey, !seat.isVendors else { return false }
            switch f.provider.product {
            case .codex: return FileManager.default.fileExists(atPath: path(f.folder) + "/auth.json")
            case .antigravity: return true
            default: return false
            }
        }
    }

    /// "~/.codex" in this home.
    private func path(_ folder: String) -> String { folder.hasPrefix("~/") ? home + folder.dropFirst() : folder }

    /// Antigravity's command, where it installs itself.
    private func agy() -> String? {
        [home + "/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    // MARK: pure: the words

    /// A tool's row; nil with nothing to show (no reading yet, or every one past its reset).
    nonisolated static func row(_ product: String, _ windows: [UsageWindow], now: Date) -> OtherProduct? {
        let shown = windows.filter { $0.state != .inapplicable && $0.unit == "percent" }
        guard let oldest = shown.map(\.observedAt.date).min() else { return nil }
        let limits = shown.sorted { ($0.scope == "all" ? "" : $0.scope, order($0.id), $0.id) < ($1.scope == "all" ? "" : $1.scope, order($1.id), $1.id) }.map { m in
            OtherProduct.Limit(id: m.scope + "/" + m.id, name: [group(m.scope), window(m.id)].compactMap { $0 }.joined(separator: " · "),
                               percent: m.usedPercent, words: m.resetsAt.map { "resets \(TimeWords.when($0.date, now: now))" } ?? "")
        }
        return OtherProduct(id: product, name: product == codex ? "Codex" : "Antigravity", measured: "measured \(TimeWords.when(oldest, now: now))", limits: limits)
    }

    private nonisolated static func order(_ id: String) -> Int { id == "five_hour" ? 0 : id == "weekly" ? 1 : 2 }

    private nonisolated static func window(_ id: String) -> String {
        switch id {
        case "five_hour": return "5-hour"
        case "weekly": return "Week"
        default:
            // "window_43200m": the length the tool gave, in its own round unit
            guard id.hasPrefix("window_"), id.hasSuffix("m"), let m = Int(id.dropFirst(7).dropLast()) else { return id }
            return m % 1440 == 0 ? "\(m / 1440)-day" : m % 60 == 0 ? "\(m / 60)-hour" : "\(m)-minute"
        }
    }

    private nonisolated static func group(_ scope: String) -> String? {
        guard scope != "all" else { return nil }
        switch scope {
        case "group:gemini": return "Gemini"
        case "group:claude-gpt": return "Claude and GPT"
        default: return scope.split(separator: ":").last.map { String($0).capitalized }
        }
    }
}
