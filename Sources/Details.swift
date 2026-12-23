// Panels next to the Dock icon: the compact one a click shows for a few seconds, and the large one
// (double-click, ⌥-click, long press) with both limits, reset times, the login and buttons. The large
// one closes on Escape, on a click elsewhere, or on a second click. Designs: PanelDesigns.swift.

import AddressPrivacy
import AppKit
import ClaudeAuth
import ProfileCore
import cl_ui
import SwiftUI

struct DetailsInfo {
    var name: String
    var icon: NSImage
    var login: String?
    var expected: String?
    var mismatch: Bool
    var plan: String?
    var fiveHour: Double?
    var fiveHourResets: Date?
    var weekly: Double?
    var weeklyResets: Date?
    var updated: Date?
    var source: String?
    var problem: String?
    var renewNote: String?
    var needsLogin: Bool
    var design: PanelDesign = .glow
    /// The profile's own colour for its light before the name (ProfileLED); nil: none of its own, the light unlit.
    var ownColor: TileColor? = nil
    var refreshing = false
    var scoped: [ScopedLimit] = []
    var credits: Credits? = nil
    /// The credits read past the bars' grey threshold (ProfileShow.creditsOld): their bar in grey.
    var creditsOld = false
    var noFiveHour = false              // the plan has no 5-hour limit (Ultra): no 5-hour row
    /// Why there are no numbers when the sign-in is the reason ("Sign-in expired", "Signed out"): the age line says it.
    var noNumbers: String? = nil
    /// Old numbers (ProfileDisplay's grey tier): the bars hatched and the numbers dimmed, as on the card and the menu.
    var stale = false
    /// Single limits past that threshold while others were seen since (ProfileShow.oldLimits), by the limits' ids.
    var oldLimits: Set<String> = []
    /// The line under the bars (ProfileShow.numbersLine): old numbers' amber "Numbers from 14:02 · why", or the muted "Last
    /// refresh failed: …"; it says the problem then.
    var numbersLine: (text: String, old: Bool)? = nil
    /// The plan ended (ProfileShow.planEnded): the one muted line (NoPlanWords.limitsLine) in place of the limits.
    var planEndedLine: String? = nil

    /// The active account (AccountResolver, from the profile's record): green lamp and "in use"; nil: the sign-in line.
    var active: String? = nil
    var activeLit = true
    /// "Usage: Claude Code on b…" when the numbers are another account's, or why Claude Code's account is shown.
    var activeNote: String? = nil
    /// The split by hand (SplitUsage): its compact key, "Sign in" (Terminal's sign-in to the window's account), in the keys
    /// row beside the others; nil otherwise.
    var splitKey: String? = nil
    /// The split by hand: the amber line "Claude window on another account ›", a link to the profile's Settings ▸ Accounts
    /// at the band (the card's), the window key amber, and the TERMINAL | APP badge beside the name.
    var splitLink: SettingsLink? = nil
    /// The profile's Claude window is open (the window key's lamp, its words: Show window or Open window).
    var windowOpen = false
    /// After the account line's address, muted: "· Terminal" in the split (the address is Terminal's account).
    var activeWho: String? = nil
    /// The week full, a sign-in that reads, and the folder's Claude Code offering week resets as the status record says
    /// (offersWeekResets, written by the agent's reader; the icon never reads .claude.json): the green Use reset key.
    var weekReset = false
}

extension DetailsInfo {
    /// The account line's address as the panel draws it: the account in use (with its lamp); else the sign-in's, or "No
    /// Claude Code sign-in" (`lamp` false).
    var accountLine: (text: String, lamp: Bool) {
        if let a = active { return (a, true) }
        return (login ?? "No Claude Code sign-in", false)
    }

    /// The Dock icon's panel for a profile, all from its one value (ProfileShow): the numbers and their grey, the lamp, the
    /// line and the key in the panel's fixed width (the split's short line and short key), the age line: when the numbers
    /// were read (the split's too, though none show), else the words for none.
    static func of(_ s: ProfileShow, name: String, icon: NSImage, problem: String?, refreshing: Bool = false) -> DetailsInfo {
        let u = s.usage, d = s.display, e = s.entry
        var info = DetailsInfo(
            name: name, icon: icon, login: s.record?.loginEmail, expected: s.record?.expectedEmail, mismatch: d.otherAccount,
            plan: s.plan, fiveHour: u?.fiveHour, fiveHourResets: u?.fiveHourResets, weekly: u?.weekly,
            weeklyResets: u?.weeklyResets, updated: d.readAt, source: u?.source, problem: problem, renewNote: s.record?.renewNote,
            needsLogin: d.needsLogin, design: e.panelDesign, ownColor: e.ownColor, refreshing: refreshing,
            scoped: e.showFable ? u?.scoped ?? [] : [], credits: u?.credits, noFiveHour: s.record?.noFiveHour == true,
            noNumbers: s.noNumbersWords, stale: d.tier == .stale)
        info.active = s.view.label
        info.activeLit = d.lamp; info.activeNote = s.lineWords(short: true)
        // the split by hand: the card's amber line and its link in place of the old two lines, and the compact Sign in
        if let link = UsageNotice.of(AccountRow(entry: e, show: s))?.link {
            info.splitLink = link; info.activeNote = nil
            // the account line names Terminal's account (the one read), with "· Terminal" and the amber lamp
            if let code = s.splitWords?.code { info.active = code; info.activeWho = "· Terminal" }
            if case .logInCode = d.key { info.splitKey = SplitUsage.panelSignInKey }
        }
        info.windowOpen = e.claudeWindow && DockTile.windowOpen(e.id)
        // the week full: Use reset, by the card's rule with the gate's answer from the record (the icon never reads .claude.json)
        info.weekReset = WeekReset.asKey(s, offered: s.record?.offersWeekResets == true, now: Date())
        info.creditsOld = s.creditsOld(); info.oldLimits = s.oldLimits()
        info.numbersLine = s.numbersLine()
        if s.planEnded, d.sign == .ok { info.planEndedLine = NoPlanWords.limitsLine(s.planEndedSince) }
        return info
    }
}

struct DetailsActions {
    var openClaude: () -> Void
    var refresh: () -> Void
    var settings: () -> Void
    var logIn: () -> Void
    var close: () -> Void = {}
    var dashboard: () -> Void = {}
    /// The amber line's link (the split): the profile's Settings ▸ Accounts at the band, through cl_audit's open-settings.
    var openLink: (SettingsLink) -> Void = { Installer.openSettings($0) }
    /// Use reset: Claude Code's /limit-reset weekly in Terminal on the profile's folder (WeekReset).
    var weekReset: () -> Void = {}
}

/// "Updated 4 min ago": the age of the numbers; a click fetches them again. In a row that's short of room it gives way
/// first: "4 min ago", or nothing at all (Refresh is in the Dock menu too), so the row never gets wider than its panel.
struct AgoButton: View {
    let date: Date?
    var source: String? = nil
    var refreshing = false
    /// No numbers because of the sign-in ("Sign-in expired"): said instead of "Reading usage…", which would never end.
    var noNumbers: String? = nil
    /// Old numbers: the age in the amber, "Updated 23:36 · 43 min old", as the card's badge and the menu's tag say it.
    var old = false
    let action: () -> Void
    @State private var hover = false
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // "Updated 14:02 · 12 min ago" (OldNumbers, the menu's words), or the age alone where it's short of room
        ViewThatFits(in: .horizontal) {
            // never a bare "Not yet": before the first read, what is happening
            label(refreshing ? Text("Updating…") : date.map { d in Text(OldNumbers.updated(d, now: ViewClock.now()) + " · ") + age(d) }
                  ?? Text(noNumbers ?? "Reading usage…"))
            label(refreshing ? Text("Updating…") : date.map(age) ?? Text(noNumbers ?? "Reading…"))
            Color.clear.frame(width: 0, height: 0)
        }
    }

    /// "12 min ago", or old numbers' amber "43 min old".
    private func age(_ d: Date) -> Text {
        old ? Text(OldNumbers.age(d, now: ViewClock.now())).foregroundColor(OldLook.amber(face, scheme))
            : Text(OldNumbers.ago(d, now: ViewClock.now()))
    }

    private func label(_ text: Text) -> some View {
        Button(action: action) {
            text
                .font(.system(size: 11.5)).lineLimit(1).fixedSize()
                .foregroundStyle(hover ? Color.primary : Color.secondary)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Capsule().fill(Color.primary.opacity(hover ? 0.07 : 0)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Refresh now" + (source.map { " · numbers from \($0)" } ?? ""))
    }
}

/// The ✕ in a panel's top-right corner.
struct CloseButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help("Close")
    }
}

/// The large panel: double-click, ⌥-click or long press.
struct DetailsView: View {
    let info: DetailsInfo
    let actions: DetailsActions
    /// The mismatch line names the folder's address or not, by the setting: redrawn when it changes.
    @ObservedObject private var privacy = AddressPrivacy.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: info.icon).resizable().frame(width: 52, height: 52)
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        ProfileLED(color: info.ownColor)
                        Text("Claude \(info.name)").font(.system(size: 15, weight: .semibold))
                        // the split: TERMINAL | APP beside the name (Terminal lit green, the app's half bright red)
                        if info.splitLink != nil {
                            Spacer(minLength: 4)
                            DisplayWindow(text: SplitBadge.terminalWord, dim: SplitBadge.appWord, tone: SplitBadge.terminal.terminal,
                                          height: 16, size: 8.5, dimTone: SplitBadge.terminal.app, divider: true)
                        }
                    }
                    // (accountLine: the account in use with its lamp, amber in the split; else the sign-in's line)
                    let line = info.accountLine
                    if line.lamp {
                        let lampColor: Color = info.splitLink != nil ? FaceTheme.ledAmber
                            : Color(nsColor: info.activeLit ? .systemGreen : .tertiaryLabelColor)
                        HStack(spacing: 5) {
                            Circle().fill(lampColor).frame(width: 6, height: 6)
                                .shadow(color: lampColor.opacity(info.activeLit || info.splitLink != nil ? 0.7 : 0), radius: 2)
                            // no label: the address with its lamp says it's in use
                            AccountValue(text: line.text, size: 10).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            if let who = info.activeWho { Text(who).font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
                        }
                    } else {
                        // the sign-in's address (blurred while hidden), or "No Claude Code sign-in"
                        AccountValue(text: line.text, size: 10).font(.caption).foregroundStyle(.secondary)
                    }
                    if let n = info.activeNote {
                        Text(n).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    // (the split by hand: no plan capsule, the badge beside the name says the state)
                    if let plan = info.plan, info.splitLink == nil {
                        Text(Account.planWords(plan) + " plan").font(.caption2.weight(.medium))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                }
                Spacer(minLength: 0)
                CloseButton(action: actions.close)
                    .keyboardShortcut(.cancelAction)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            .fixedSize(horizontal: false, vertical: true)

            // the card's layout while a limit is full (AtLimit.swift)
            if let ended = info.planEndedLine {
                NumbersLine(text: ended, old: false)         // no plan: no bars, the card's one muted line
            } else {
                CardLimits(limits: info.limits, design: info.design, large: true, credits: info.credits, creditsOld: info.creditsOld)
            }
            // right under the bars: old numbers' amber line, or the muted "Last refresh failed: …" (it says the problem then)
            if let l = info.numbersLine { NumbersLine(text: l.text, old: l.old) }
            // the split by hand: the card's amber line under the numbers (they are the named Terminal account's), a link
            // to the profile's Settings ▸ Accounts at the band
            if let link = info.splitLink {
                LineLink(text: SplitUsage.windowLine, color: .hex(0xf5b54a)) { actions.openLink(link) }
            }

            let problem = info.numbersLine == nil ? info.problem : nil
            if info.mismatch || problem != nil || info.renewNote != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if info.mismatch, let want = info.expected {
                        Label(privacy.blur ? "This folder is set up for a different account" : "This folder is set up for \(want)", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                    if let p = problem { Label(p, systemImage: "info.circle").foregroundStyle(.orange) }
                    if let n = info.renewNote { Text(n).foregroundStyle(.secondary) }
                }
                .font(.caption)
            }

            HStack(spacing: 6) {
                if info.splitLink != nil {
                    // the window is the part out of line: the amber face key, its lamp lit while the window is open
                    Button(info.windowOpen ? "Show window" : "Open window", action: actions.openClaude)
                        .buttonStyle(FaceKeyStyle(tint: .amber, lamp: info.windowOpen, compact: true))
                        .keyboardShortcut(.defaultAction).help("Open Claude for this profile")
                } else {
                    Button("Claude", action: actions.openClaude).buttonStyle(.pill(ProfileLED.keyTint(info.ownColor), compact: true))
                        .keyboardShortcut(.defaultAction).help("Open Claude for this profile")
                }
                // the split: Terminal's sign-in to the window's account, compact, in the row
                if !info.needsLogin, let k = info.splitKey {
                    Button(k, action: actions.logIn).buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                }
                Button("Dashboard", action: actions.dashboard).buttonStyle(PillButtonStyle(tint: nil, compact: true))
                if info.needsLogin { Button("Sign in", action: actions.logIn).buttonStyle(.pill(.red, compact: true)) }
                // the week full: Use reset, Claude Code's /limit-reset weekly in Terminal
                if info.weekReset {
                    Button(WeekReset.keyWords, action: actions.weekReset)
                        .buttonStyle(FaceKeyStyle(tint: .green, compact: true)).fixedSize().help(WeekReset.help)
                }
                Spacer(minLength: 4)
                Button(action: actions.settings) { Image(systemName: "gearshape") }
                    .buttonStyle(PillButtonStyle(tint: nil, compact: true)).help("Settings…")
            }
            .controlSize(.small)
            // the age on a line of its own under the keys, so its long form ("Reading usage…", "Updated 1 min ago") fits
            AgoButton(date: info.updated, source: info.source, refreshing: info.refreshing, noNumbers: info.noNumbers,
                      old: info.numbersLine?.old == true, action: actions.refresh)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        // the content's own width, the same 16 pt inset on every side: a row that's short of room gives way inside
        // it (above, "Updated…"), never pushing the whole panel's content sideways; wider while a limit is full, for
        // the limits and the box side by side
        .frame(width: info.full == nil ? 328 : 420, alignment: .leading)
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.12)))
    }
}

/// The compact panel a plain click shows for a few seconds while Claude opens.
struct CompactView: View {
    let info: DetailsInfo
    var onClose: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                ProfileLED(color: info.ownColor)
                Text("Claude \(info.name)").font(.system(size: 13, weight: .semibold))
                Spacer()
                if let plan = info.plan { Text(Account.planWords(plan)).font(.caption).foregroundStyle(.secondary) }
                if let onClose { CloseButton(action: onClose) }
            }
            if let ended = info.planEndedLine {
                NumbersLine(text: ended, old: false)
            } else {
                CardLimits(limits: info.limits, design: info.design, credits: info.credits, creditsOld: info.creditsOld)
            }
            if info.mismatch || info.problem != nil {
                Text(info.mismatch ? "Sign-in is a different account" : info.problem ?? "")
                    .font(.caption2).foregroundStyle(.orange).lineLimit(1)
            }
        }
        .frame(width: info.full == nil ? 234 : 330, alignment: .leading)
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.12)))
    }
}

/// Old numbers' look in the app, in one place (the icons draw Painter.hatch): the hatch every bar's lit part takes, the
/// muted grey the numbers dim to, and the amber that says how old.
enum OldLook {
    private static let darkTile = Image(nsImage: Painter.hatchTile(light: false))
    private static let lightTile = Image(nsImage: Painter.hatchTile(light: true))
    /// A light plate: a light face in the cl_audit window, else (the Dock panel, the menus) the light appearance.
    static func light(_ face: FaceTheme, _ scheme: ColorScheme) -> Bool { face.active ? face.light : scheme == .light }
    /// The hatch, Painter's tile painted (the light plates' stripes on a light one).
    static func hatch(_ face: FaceTheme, _ scheme: ColorScheme) -> ImagePaint {
        ImagePaint(image: light(face, scheme) ? lightTile : darkTile, scale: 1)
    }
    /// The numbers dimmed: the face's muted grey, or the system's secondary where there's no face (the Dock panel).
    static func dim(_ face: FaceTheme) -> Color { face.active ? face.muted : .secondary }
    /// The display's amber (DisplayWindow's, the plan badge's), the darker one on a light plate.
    static func displayAmber(light: Bool) -> Color { light ? .hex(0xa85f00) : .hex(0xffb24a) }
    /// The amber old numbers are said in: BoxNote's caution in the cl_audit window, else the display's amber.
    static func amber(_ face: FaceTheme, _ scheme: ColorScheme) -> Color {
        face.active ? BoxNote.color(.caution, face) : displayAmber(light: scheme == .light)
    }
}

/// A bar that keeps its level colour even while the app isn't in front (system progress bars turn grey).
/// (Time gone's tick or thin bar is drawn by the look that shows it: PanelDesigns.swift's `timed`.)
struct LevelBar: View {
    let p: Double?
    var height: CGFloat = 6
    var glow = true
    /// Old numbers (ProfileDisplay's grey tier): the fill hatched (OldLook).
    var stale = false
    /// A colour of its own in place of the level's (the Credits bar: amber from 80% of the cap, crimson once it's reached).
    var tint: NSColor? = nil
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let level = tint ?? Painter.color(p, stale: stale)
        let c = Color(nsColor: level)
        // the fill fades in from 70 % at its left end; crimson (95 and up) is drawn whole, so it shows as its own colour
        let fadeIn = level == Painter.crimson ? 1.0 : 0.7
        let frac = CGFloat(min(max(p ?? 0, 0), 100)) / 100
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(face.active ? face.meterOff : AnyShapeStyle(Color.primary.opacity(0.12)))
                if frac > 0 && stale {
                    Capsule().fill(OldLook.hatch(face, scheme)).frame(width: max(height, g.size.width * frac))
                } else if frac > 0 {
                    Capsule()
                        .fill(LinearGradient(colors: [c.opacity(fadeIn), c], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(height, g.size.width * frac))
                        .shadow(color: glow ? c.opacity(0.5) : .clear, radius: 4)
                }
            }
        }
        .frame(height: height)
    }
}

enum DetailsFormat {
    /// "4 h 12 min" until the reset.
    static func short(_ d: Date, now: Date = ViewClock.now()) -> String {
        let m = max(0, Int(d.timeIntervalSince(now) / 60))
        return m < 60 ? "\(m) min" : m < 48 * 60 ? "\(m / 60) h \(m % 60) min" : "\(m / 1440) days"
    }

    static func ago(_ d: Date) -> String {
        let m = Int(Date().timeIntervalSince(d) / 60)
        return m < 1 ? "just now" : m < 60 ? "\(m) min ago" : "\(m / 60) h \(m % 60) min ago"
    }

    /// "in 2 h 10 min · 21:40" (or "· Mon 09:00" when it isn't today).
    static func until(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDate(d, inSameDayAs: Date()) ? "HH:mm" : "EEE HH:mm"
        let m = max(0, Int(d.timeIntervalSinceNow / 60))
        let left = m < 60 ? "\(m) min" : m < 48 * 60 ? "\(m / 60) h \(m % 60) min" : "\(m / 1440) days"
        return "in \(left) · \(f.string(from: d))"
    }
}

/// Hosts a panel's SwiftUI content and lets the first click through: a panel that isn't the active
/// window (e.g. opened by a long press while the Dock menu has focus) would otherwise spend that click
/// on becoming active, and buttons wouldn't react.
final class PanelHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A panel that never takes focus, so Claude can come to the front while it shows.
final class PeekPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class DetailsPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

extension DetailsController {
    /// A sample panel as a PNG, for checking the designs (`--render-panel`).
    @MainActor static func renderSample(to path: String, design: PanelDesign, large: Bool) {
        let m = TileModel(label: "MAIN", fiveHour: 24, weekly: 58, stale: false, style: .bars)
        let info = DetailsInfo(name: "main", icon: Painter.image(m, pixels: 128), login: "you@example.com", expected: nil,
                               mismatch: false, plan: "max", fiveHour: 24,
                               fiveHourResets: Date().addingTimeInterval(3 * 3600 + 57 * 60),
                               weekly: 58, weeklyResets: Date().addingTimeInterval(2 * 3600 + 7 * 60), updated: Date(),
                               source: "Anthropic", problem: nil, renewNote: nil, needsLogin: false,
                               design: design, ownColor: .orange)
        let actions = DetailsActions(openClaude: {}, refresh: {}, settings: {}, logIn: {})
        let view = Group {
            if large { DetailsView(info: info, actions: actions) } else { CompactView(info: info) }
        }
        .padding(20).background(Color(white: 0.12)).environment(\.colorScheme, .dark)
        let r = ImageRenderer(content: view)
        r.scale = 2
        if let tiff = r.nsImage?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
}

final class DetailsController {
    /// Posted (to every icon app) when one of them opens a panel, so the others close theirs.
    static let panelOpened = Notification.Name("local.usage-n-uf.panel-opened")
    private let me = Bundle.main.bundleIdentifier ?? "usage"
    private var othersObserver: NSObjectProtocol?

    init() {
        othersObserver = DistributedNotificationCenter.default().addObserver(
            forName: Self.panelOpened, object: nil, queue: .main) { [weak self] note in
            guard let self, (note.object as? String) != self.me else { return }
            self.endPeek()
            if self.isShown { self.close() }
        }
    }

    private func announce() {
        DistributedNotificationCenter.default().postNotificationName(Self.panelOpened, object: me, userInfo: nil,
                                                                     deliverImmediately: true)
    }

    private var panel: DetailsPanel?
    private var closedAt = Date.distantPast
    private var observer: NSObjectProtocol?

    var isShown: Bool { panel?.isVisible == true }

    /// Opens the panel if it isn't showing (a double-click must not close it again).
    func open(_ info: DetailsInfo, _ actions: DetailsActions) {
        if !isShown { show(info, actions) }
    }

    func toggle(_ info: DetailsInfo, _ actions: DetailsActions) {
        if isShown { close(); return }
        // The click on the icon that closed the panel (by taking focus) shouldn't reopen it.
        if Date().timeIntervalSince(closedAt) < 0.4 { return }
        show(info, actions)
    }

    func close() {
        panel?.orderOut(nil)
        closedAt = Date()
        stopClickWatch()
    }

    /// For a long press: the Dock is showing its menu, so the panel comes up without taking focus
    /// (the menu has it) and closes on the next click outside it.
    func openBesideDockMenu(_ info: DetailsInfo, _ actions: DetailsActions) {
        endPeek()
        if !isShown { show(info, actions, takeFocus: false) }
    }

    // Clicks outside the panel close it, also while another app (the Dock) has focus.
    private var globalClicks: Any?
    private var localClicks: Any?

    private func startClickWatch() {
        stopClickWatch()
        let shownAt = Date()
        let outside: (NSPoint) -> Bool = { [weak self] point in
            guard let f = self?.panel?.frame else { return false }
            return !f.contains(point) && Date().timeIntervalSince(shownAt) > 0.3
        }
        globalClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            if outside(NSEvent.mouseLocation) { self?.close() }
        }
        localClicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            if e.window !== self?.panel, outside(NSEvent.mouseLocation) { self?.close() }
            return e
        }
    }

    private func stopClickWatch() {
        if let g = globalClicks { NSEvent.removeMonitor(g); globalClicks = nil }
        if let l = localClicks { NSEvent.removeMonitor(l); localClicks = nil }
    }

    // MARK: compact peek

    private var peekPanel: PeekPanel?
    private var peekTimer: Timer?

    func peek(_ info: DetailsInfo, seconds: Double) {
        let host = PanelHostingView(rootView: CompactView(info: info, onClose: { [weak self] in self?.endPeek(animated: true) }))
        let size = host.fittingSize
        let p = peekPanel ?? PeekPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.hidesOnDeactivate = false          // stays up while Claude comes to the front
        p.ignoresMouseEvents = false        // its ✕ can be clicked
        p.isReleasedWhenClosed = false
        p.contentView = host
        p.setFrame(Self.frame(for: size), display: true)
        p.alphaValue = 1
        announce()
        p.orderFrontRegardless()
        peekPanel = p
        peekTimer?.invalidate()
        peekTimer = Timer.scheduledTimer(withTimeInterval: max(seconds, PeekDuration.range.lowerBound), repeats: false) { [weak self] _ in
            self?.endPeek(animated: true)
        }
    }

    func endPeek(animated: Bool = false) {
        peekTimer?.invalidate(); peekTimer = nil
        guard let p = peekPanel, p.isVisible else { return }
        if animated {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; p.animator().alphaValue = 0 },
                                                 completionHandler: { p.orderOut(nil); p.alphaValue = 1 })
        } else {
            p.orderOut(nil)
        }
    }

    /// Refresh keeps the panel open; the other actions close it first.
    private func wrap(_ actions: DetailsActions) -> DetailsActions {
        DetailsActions(
            openClaude: { [weak self] in self?.close(); actions.openClaude() },
            refresh: actions.refresh,
            settings: { [weak self] in self?.close(); actions.settings() },
            logIn: { [weak self] in self?.close(); actions.logIn() },
            close: { [weak self] in self?.close() },
            dashboard: { [weak self] in self?.close(); actions.dashboard() },
            weekReset: { [weak self] in self?.close(); actions.weekReset() })
    }

    /// New numbers for a panel that's open (after a refresh), without closing it. A panel that changes width (a limit
    /// filled up or reset) keeps its middle and its edge nearest the Dock.
    func update(_ info: DetailsInfo, _ actions: DetailsActions) {
        guard isShown, let p = panel, let host = p.contentView as? PanelHostingView<DetailsView> else { return }
        host.rootView = DetailsView(info: info, actions: wrap(actions))
        let size = host.fittingSize, old = p.frame
        guard abs(size.width - old.width) > 0.5 || abs(size.height - old.height) > 0.5 else { return }
        p.setFrame(NSRect(x: old.midX - size.width / 2, y: old.minY, width: size.width, height: size.height), display: true)
    }

    private func show(_ info: DetailsInfo, _ actions: DetailsActions, takeFocus: Bool = true) {
        let wrapped = wrap(actions)
        let host = PanelHostingView(rootView: DetailsView(info: info, actions: wrapped))
        let size = host.fittingSize

        let p = panel ?? DetailsPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.isReleasedWhenClosed = false
        p.contentView = host
        p.setFrame(Self.frame(for: size), display: true)
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p,
                                                              queue: .main) { [weak self] _ in self?.close() }
        }
        panel = p
        p.hidesOnDeactivate = false
        announce()
        startClickWatch()
        if takeFocus {
            NSApp.activate(ignoringOtherApps: true)
            p.makeKeyAndOrderFront(nil)
        } else {
            p.orderFrontRegardless()
        }
    }

    /// Next to the Dock icon that was clicked, on whichever side the Dock is.
    static func frame(for size: NSSize) -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let full = screen.frame, visible = screen.visibleFrame, gap: CGFloat = 8
        func clampX(_ x: CGFloat) -> CGFloat { min(max(x, visible.minX + gap), visible.maxX - size.width - gap) }
        func clampY(_ y: CGFloat) -> CGFloat { min(max(y, visible.minY + gap), visible.maxY - size.height - gap) }
        var origin: NSPoint
        if visible.minX > full.minX + 4 {            // Dock on the left
            origin = NSPoint(x: visible.minX + gap, y: clampY(mouse.y - size.height / 2))
        } else if visible.maxX < full.maxX - 4 {     // Dock on the right
            origin = NSPoint(x: visible.maxX - size.width - gap, y: clampY(mouse.y - size.height / 2))
        } else if visible.minY > full.minY + 4 {     // Dock at the bottom
            origin = NSPoint(x: clampX(mouse.x - size.width / 2), y: visible.minY + gap)
        } else {                                     // Dock hidden: just above the pointer
            origin = NSPoint(x: clampX(mouse.x - size.width / 2), y: min(mouse.y + 70, visible.maxY - size.height - gap))
        }
        return NSRect(origin: origin, size: size)
    }
}
