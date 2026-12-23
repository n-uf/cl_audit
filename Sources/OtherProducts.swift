// OtherProducts: the limits of other AI tools signed in on this Mac, for the Dashboard's one read-only card
// (Modules/audit_ui/OtherProductsCard.swift). No view here.
//
// - Found from files alone (AIUsage.discover: nothing is started). A tool that isn't there, or isn't signed in, is nowhere in the app.
// - Codex: read from the session files Codex already wrote. Nothing is started; a reading is as old as Codex's last use, and says so.
//   Signed in: Codex's sign-in file is there (looked for by name, never opened).
// - Antigravity: its limits come only from its own command (`agy usage --json`), so it is offered on the card and read after the person
//   says Show limits. Signed in: the command answered.
// - Neither names an account, so a reading is this Mac's own ("local-" keys): kept in cl_audit's own folder, compared with nothing,
//   in no total, no alert and no schedule of a Claude profile.
//
// The agent collects (every 5 minutes; Antigravity every 15), the window reads what is kept. All of it off the main thread.

import AppKit
import audit_ui
import Foundation
import ProfileCore

final class OtherProducts {
    /// What the person said about a tool that has to be asked for.
    enum Choice: String { case shown, hidden }

    static let codex = "codex", antigravity = "antigravity"

    let card = Feed<[OtherProduct]>([])

    private let owner: URL
    private let home: String
    private let defaults: UserDefaults
    private let clock: () -> Date
    private let announce: () -> Void
    private let queue = DispatchQueue(label: "local.usage-n-uf.other-products", qos: .utility)
    private let lock = NSLock()
    private var closed = false
    private var visible = 0
    private var observer: NSObjectProtocol?

    init(owner: URL, home: String, defaults: UserDefaults, clock: @escaping () -> Date = { Date() }, announce: @escaping () -> Void) {
        self.owner = owner; self.home = home; self.defaults = defaults; self.clock = clock; self.announce = announce
    }

#if CL_AUDIT_CHECKS
    /// A check build finds nothing unless a check makes one with a home of its own.
    static let shared = OtherProducts(owner: Store.folder, home: Store.folder.appendingPathComponent("no-home").path,
                                      defaults: UserDefaults(suiteName: "cl-audit-other-products-\(getpid())") ?? .standard, announce: {})
#else
    static let shared = OtherProducts(owner: Store.folder, home: NSHomeDirectory(), defaults: CapacityPrefsStore.defaults, announce: UsageExchange.post)
#endif

    // MARK: the choice (the app's own preferences; the agent reads them there)

    private static func key(_ product: String) -> String { "otherProduct.\(product)" }
    func choice(_ product: String) -> Choice? { defaults.string(forKey: Self.key(product)).flatMap(Choice.init(rawValue:)) }

    /// Show limits: read now, and by the agent from now on.
    func show(_ product: String) {
        defaults.set(Choice.shown.rawValue, forKey: Self.key(product))
        queue.async { [self] in collectNow(); publishCard() }
    }
    func hide(_ product: String) {
        defaults.set(Choice.hidden.rawValue, forKey: Self.key(product))
        reload()
    }

    // MARK: the agent's side

    static let every: TimeInterval = 300
    private static let askEvery: TimeInterval = 900

    func collect() { queue.async { [self] in collectNow() } }

    /// Nothing is collected from now on, and a round under way is waited for (as UsageExchange.close): Uninstall moves the data folder away
    /// next, and what the round still wrote would make it again. It ends after the one tool it is at, whose command has a time limit.
    func close() {
        lock.lock(); closed = true; lock.unlock()
        queue.sync {}
    }
    private var open: Bool { lock.lock(); defer { lock.unlock() }; return !closed }

    /// One round, off the main thread: each tool found signed in, asked once. True when something was written.
    @discardableResult
    func collectNow() -> Bool {
        var wrote = false
        for f in found() where open {
            let answer: AIUsage.Answer<AIUsage.Reading>
            switch f.provider.product {
            case Self.codex:
                answer = AIUsage.refresh(.codexSessions(folder: path(f.folder)), now: clock(), maxAge: Self.every, owner: owner, home: home)
            case Self.antigravity:
                guard choice(Self.antigravity) == .shown, let agy = agy() else { continue }
                answer = AIUsage.refresh(.antigravity(agy: agy), now: clock(), maxAge: Self.askEvery, owner: owner, home: home)
            default: continue
            }
            if case .success(let r) = answer, r.published { wrote = true }
        }
        if wrote { announce() }
        return wrote
    }

    // MARK: the window's side

    /// The Dashboard came on screen, or went off it: the kept readings are looked at while it is there.
    func shown() {
        visible += 1
        if observer == nil {
            observer = DistributedNotificationCenter.default().addObserver(forName: UsageExchange.changed, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.visible > 0 else { return }
                self.reload()
            }
        }
        reload()
    }
    func hidden() { visible = max(0, visible - 1) }

    func reload() { queue.async { [self] in publishCard() } }

    private func publishCard() {
        let rows = rowsNow()
        DispatchQueue.main.async { self.card.move(to: rows, still: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }
    }

    /// The card's rows from what is kept (off the main thread; nothing is asked).
    func rowsNow() -> [OtherProduct] {
        let now = clock()
        return found().compactMap { f in
            let id = f.provider.product
            let kept = f.seat.flatMap { try? AIUsage.peek($0, product: id, now: now, maxAge: Self.askEvery, owner: owner, peers: []).get() }?.meters ?? []
            if id == Self.antigravity {
                guard agy() != nil, choice(id) != .hidden else { return nil }
                if choice(id) == nil { return OtherProduct(id: id, name: "Antigravity", offer: true) }
            }
            guard id == Self.antigravity else { return Self.row(id, kept, now: now) }
            // (asked for: it stays in sight, also while its command has given nothing yet)
            var row = Self.row(id, kept, now: now) ?? OtherProduct(id: id, name: "Antigravity", measured: "no reading yet")
            row.canStop = true
            return row
        }
    }

    /// The signed-in tools other than Claude (whose profiles are the app itself).
    private func found() -> [AIUsage.Found] {
        guard case .success(let all) = AIUsage.discover(home: home) else { return [] }
        return all.filter { f in
            guard f.seat?.isLocal == true else { return false }
            switch f.provider.product {
            case Self.codex: return FileManager.default.fileExists(atPath: path(f.folder) + "/auth.json")
            case Self.antigravity: return true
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
    static func row(_ product: String, _ meters: [AIUsage.Meter], now: Date) -> OtherProduct? {
        let shown = meters.filter { $0.state != "inapplicable" && $0.unit == "percent" }
        guard let oldest = shown.map(\.observedAt).min() else { return nil }
        let limits = shown.sorted { ($0.scope == "all" ? "" : $0.scope, order($0.id), $0.id) < ($1.scope == "all" ? "" : $1.scope, order($1.id), $1.id) }.map { m in
            OtherProduct.Limit(id: m.scope + "/" + m.id, name: [group(m.scope), window(m.id)].compactMap { $0 }.joined(separator: " · "),
                               percent: m.usedPercent, words: m.resetsAt.map { "resets \(TimeWords.when($0, now: now))" } ?? "")
        }
        return OtherProduct(id: product, name: product == codex ? "Codex" : "Antigravity", measured: "measured \(TimeWords.when(oldest, now: now))", limits: limits)
    }

    private static func order(_ id: String) -> Int { id == "five_hour" ? 0 : id == "weekly" ? 1 : 2 }

    private static func window(_ id: String) -> String {
        switch id {
        case "five_hour": return "5-hour"
        case "weekly": return "Week"
        default:
            // "window_43200m": the length the tool gave, in its own round unit
            guard id.hasPrefix("window_"), id.hasSuffix("m"), let m = Int(id.dropFirst(7).dropLast()) else { return id }
            return m % 1440 == 0 ? "\(m / 1440)-day" : m % 60 == 0 ? "\(m / 60)-hour" : "\(m)-minute"
        }
    }

    private static func group(_ scope: String) -> String? {
        guard scope != "all" else { return nil }
        switch scope {
        case "group:gemini": return "Gemini"
        case "group:claude-gpt": return "Claude and GPT"
        default: return scope.split(separator: ":").last.map { String($0).capitalized }
        }
    }
}
