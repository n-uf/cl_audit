// audit_ui · the panels next to the Dock icon: the compact one a click shows for a few seconds, and the large one (double-click, ⌥-click,
// long press) with both limits, reset times, the login and buttons. Designs: PanelDesigns.swift. The app places and closes them
// (Sources/Details.swift), says what they show (DetailsValue) and does what their keys ask (DetailsActions).
import AddressPrivacy
import AppKit
import CLUI
import ProfileCore
import SwiftUI

/// What a panel shows, all worked out by the app from the profile's one value.
public struct DetailsValue: Equatable {
    public var name: String
    public var icon: NSImage
    /// The profile's own colour for its light before the name; nil: none of its own, the light unlit.
    public var light: NSColor?
    /// "Max"; nil: not known.
    public var plan: String?
    public var limits: [Limit]
    public var design: PanelDesign
    public var credits: Credits?
    /// The credits read past the bars' grey threshold: their bar in grey.
    public var creditsOld: Bool
    /// The plan ended: the one muted line in place of the limits.
    public var planEndedLine: String?
    /// The line under the bars: old numbers' amber "Numbers from 14:02 · why", or the muted "Last refresh failed: …".
    public var numbersLine: NumbersWords?
    /// The account line's address, or its words when there is none ("No Claude Code sign-in").
    public var account: String
    /// The account in use, with its lamp (else the sign-in's own line).
    public var accountLamp: Bool
    public var accountLit: Bool
    /// After the address, muted: "· Terminal" in the split (the address is Terminal's account).
    public var accountWho: String?
    /// "Usage: Claude Code on b…" when the numbers are another account's, or why Claude Code's account is shown.
    public var accountNote: String?
    /// The split by hand: the amber line and where it leads, the window key amber, and the TERMINAL | APP badge beside the name.
    public var split: SplitLine?
    /// The split's compact key ("Sign in": Terminal's sign-in to the window's account), in the keys row; nil: none.
    public var splitKey: String?
    /// The profile's Claude window is open (the window key's lamp, its words: Show window or Open window).
    public var windowOpen: Bool
    /// The sign-in is another account's than the folder's; `expected`: the folder's own (nil: not known).
    public var mismatch: Bool
    public var expected: String?
    public var problem: String?
    public var renewNote: String?
    public var needsLogin: Bool
    /// The green Use reset key (the week full, resets offered), its words and help; nil: none.
    public var weekReset: KeyWords?
    /// When the numbers were read; nil: not yet.
    public var updated: Date?
    /// Where they came from ("Anthropic").
    public var source: String?
    public var refreshing: Bool
    /// Why there are no numbers when the sign-in is the reason ("Sign-in expired", "Signed out"): the age line says it.
    public var noNumbers: String?

    public struct NumbersWords: Equatable {
        public let text: String, old: Bool
        public init(text: String, old: Bool) { self.text = text; self.old = old }
    }
    public struct SplitLine: Equatable {
        public let words: String, link: SettingsLink
        public init(words: String, link: SettingsLink) { self.words = words; self.link = link }
    }
    public struct KeyWords: Equatable {
        public let words: String, help: String
        public init(words: String, help: String) { self.words = words; self.help = help }
    }

    public init(name: String, icon: NSImage, light: NSColor? = nil, plan: String? = nil, limits: [Limit], design: PanelDesign = .glow,
                credits: Credits? = nil, creditsOld: Bool = false, planEndedLine: String? = nil, numbersLine: NumbersWords? = nil,
                account: String, accountLamp: Bool = false, accountLit: Bool = true, accountWho: String? = nil, accountNote: String? = nil,
                split: SplitLine? = nil, splitKey: String? = nil, windowOpen: Bool = false, mismatch: Bool = false, expected: String? = nil,
                problem: String? = nil, renewNote: String? = nil, needsLogin: Bool = false, weekReset: KeyWords? = nil, updated: Date? = nil,
                source: String? = nil, refreshing: Bool = false, noNumbers: String? = nil) {
        self.name = name; self.icon = icon; self.light = light; self.plan = plan; self.limits = limits; self.design = design
        self.credits = credits; self.creditsOld = creditsOld; self.planEndedLine = planEndedLine; self.numbersLine = numbersLine
        self.account = account; self.accountLamp = accountLamp; self.accountLit = accountLit; self.accountWho = accountWho
        self.accountNote = accountNote; self.split = split; self.splitKey = splitKey; self.windowOpen = windowOpen; self.mismatch = mismatch
        self.expected = expected; self.problem = problem; self.renewNote = renewNote; self.needsLogin = needsLogin; self.weekReset = weekReset
        self.updated = updated; self.source = source; self.refreshing = refreshing; self.noNumbers = noNumbers
    }

    /// A full limit holds the profile back now: the panel is wider, for the limits and the box side by side.
    var full: Bool { AtLimit.blocker(limits, now: ViewClock.now()) != nil }
}

/// What a panel's keys do.
public struct DetailsActions {
    public var openClaude: () -> Void
    public var refresh: () -> Void
    public var settings: () -> Void
    public var logIn: () -> Void
    public var close: () -> Void
    public var dashboard: () -> Void
    /// The amber line's link (the split): the profile's Settings ▸ Accounts at the band.
    public var openLink: (SettingsLink) -> Void
    /// Use reset: Claude Code's /limit-reset weekly in Terminal on the profile's folder.
    public var weekReset: () -> Void

    public init(openClaude: @escaping () -> Void, refresh: @escaping () -> Void, settings: @escaping () -> Void, logIn: @escaping () -> Void,
                close: @escaping () -> Void, dashboard: @escaping () -> Void, openLink: @escaping (SettingsLink) -> Void,
                weekReset: @escaping () -> Void) {
        self.openClaude = openClaude; self.refresh = refresh; self.settings = settings; self.logIn = logIn
        self.close = close; self.dashboard = dashboard; self.openLink = openLink; self.weekReset = weekReset
    }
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
    let age: AgeWords.Said
    let action: () -> Void
    @State private var hover = false
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // "Updated 14:02 · 12 min ago" (the menu's words), or the age alone where it's short of room
        ViewThatFits(in: .horizontal) {
            // never a bare "Not yet": before the first read, what is happening
            label(refreshing ? Text("Updating…") : date.map { d in Text(age(d, ViewClock.now()).updated + " · ") + said(d) }
                  ?? Text(noNumbers ?? "Reading usage…"))
            label(refreshing ? Text("Updating…") : date.map(said) ?? Text(noNumbers ?? "Reading…"))
            Color.clear.frame(width: 0, height: 0)
        }
    }

    /// "12 min ago", or old numbers' amber "43 min old".
    private func said(_ d: Date) -> Text {
        let words = age(d, ViewClock.now())
        return old ? Text(words.old).foregroundColor(OldLook.amber(face, scheme)) : Text(words.ago)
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
public struct DetailsView: View {
    let value: DetailsValue
    let age: AgeWords.Said
    let actions: DetailsActions
    /// The mismatch line names the folder's address or not, by the setting: redrawn when it changes.
    @ObservedObject private var privacy: AddressPrivacy

    public init(value: DetailsValue, privacy: AddressPrivacy, age: @escaping AgeWords.Said, actions: DetailsActions) {
        self.value = value; self.age = age; self.actions = actions; self._privacy = ObservedObject(wrappedValue: privacy)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: value.icon).resizable().frame(width: 52, height: 52)
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        ProfileLED(light: value.light)
                        Text("Claude \(value.name)").font(.system(size: 15, weight: .semibold))
                        // the split: TERMINAL | APP beside the name (Terminal lit green, the app's half bright red)
                        if value.split != nil {
                            Spacer(minLength: 4)
                            DisplayWindow(text: SplitBadge.terminalWord, dim: SplitBadge.appWord, tone: SplitBadge.terminal.terminal,
                                          height: 16, size: 8.5, dimTone: SplitBadge.terminal.app, divider: true)
                        }
                    }
                    // (the account in use with its lamp, amber in the split; else the sign-in's line)
                    if value.accountLamp {
                        let lampColor: Color = value.split != nil ? FaceTheme.ledAmber
                            : Color(nsColor: value.accountLit ? .systemGreen : .tertiaryLabelColor)
                        HStack(spacing: 5) {
                            Circle().fill(lampColor).frame(width: 6, height: 6)
                                .shadow(color: lampColor.opacity(value.accountLit || value.split != nil ? 0.7 : 0), radius: 2)
                            // no label: the address with its lamp says it's in use
                            AccountValue(text: value.account, size: 10, privacy: privacy).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            if let who = value.accountWho { Text(who).font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize() }
                        }
                    } else {
                        // the sign-in's address (blurred while hidden), or "No Claude Code sign-in"
                        AccountValue(text: value.account, size: 10, privacy: privacy).font(.caption).foregroundStyle(.secondary)
                    }
                    if let n = value.accountNote {
                        Text(n).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    // (the split by hand: no plan capsule, the badge beside the name says the state)
                    if let plan = value.plan, value.split == nil {
                        Text(plan + " plan").font(.caption2.weight(.medium))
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
            if let ended = value.planEndedLine {
                NumbersLine(text: ended, old: false)         // no plan: no bars, the card's one muted line
            } else {
                CardLimits(limits: value.limits, design: value.design, large: true, credits: value.credits, creditsOld: value.creditsOld, look: nil)
            }
            // right under the bars: old numbers' amber line, or the muted "Last refresh failed: …" (it says the problem then)
            if let l = value.numbersLine { NumbersLine(text: l.text, old: l.old) }
            // the split by hand: the card's amber line under the numbers (they are the named Terminal account's), a link
            // to the profile's Settings ▸ Accounts at the band
            if let split = value.split {
                LineLink(text: split.words, color: .hex(0xf5b54a)) { actions.openLink(split.link) }
            }

            let problem = value.numbersLine == nil ? value.problem : nil
            if value.mismatch || problem != nil || value.renewNote != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if value.mismatch, let want = value.expected {
                        Label(privacy.blur ? "This folder is set up for a different account" : "This folder is set up for \(want)", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                    if let p = problem { Label(p, systemImage: "info.circle").foregroundStyle(.orange) }
                    if let n = value.renewNote { Text(n).foregroundStyle(.secondary) }
                }
                .font(.caption)
            }

            HStack(spacing: 6) {
                if value.split != nil {
                    // the window is the part out of line: the amber face key, its lamp lit while the window is open
                    Button(value.windowOpen ? "Show window" : "Open window", action: actions.openClaude)
                        .buttonStyle(FaceKeyStyle(tint: .amber, lamp: value.windowOpen, compact: true))
                        .keyboardShortcut(.defaultAction).help("Open Claude for this profile")
                } else {
                    Button("Claude", action: actions.openClaude).buttonStyle(.pill(ProfileLED.tint(value.light), compact: true))
                        .keyboardShortcut(.defaultAction).help("Open Claude for this profile")
                }
                // the split: Terminal's sign-in to the window's account, compact, in the row
                if !value.needsLogin, let k = value.splitKey {
                    Button(k, action: actions.logIn).buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
                }
                Button("Dashboard", action: actions.dashboard).buttonStyle(PillButtonStyle(tint: nil, compact: true))
                if value.needsLogin { Button("Sign in", action: actions.logIn).buttonStyle(.pill(.red, compact: true)) }
                // the week full: Use reset, Claude Code's /limit-reset weekly in Terminal
                if let reset = value.weekReset {
                    Button(reset.words, action: actions.weekReset)
                        .buttonStyle(FaceKeyStyle(tint: .green, compact: true)).fixedSize().help(reset.help)
                }
                Spacer(minLength: 4)
                Button(action: actions.settings) { Image(systemName: "gearshape") }
                    .buttonStyle(PillButtonStyle(tint: nil, compact: true)).help("Settings…")
            }
            .controlSize(.small)
            // the age on a line of its own under the keys, so its long form ("Reading usage…", "Updated 1 min ago") fits
            AgoButton(date: value.updated, source: value.source, refreshing: value.refreshing, noNumbers: value.noNumbers,
                      old: value.numbersLine?.old == true, age: age, action: actions.refresh)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        // the content's own width, the same 16 pt inset on every side: a row that's short of room gives way inside
        // it (above, "Updated…"), never pushing the whole panel's content sideways; wider while a limit is full, for
        // the limits and the box side by side
        .frame(width: value.full ? 420 : 328, alignment: .leading)
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.primary.opacity(0.12)))
    }
}

/// The compact panel a plain click shows for a few seconds while Claude opens.
public struct CompactView: View {
    let value: DetailsValue
    var onClose: (() -> Void)? = nil

    public init(value: DetailsValue, onClose: (() -> Void)? = nil) { self.value = value; self.onClose = onClose }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                ProfileLED(light: value.light)
                Text("Claude \(value.name)").font(.system(size: 13, weight: .semibold))
                Spacer()
                if let plan = value.plan { Text(plan).font(.caption).foregroundStyle(.secondary) }
                if let onClose { CloseButton(action: onClose) }
            }
            if let ended = value.planEndedLine {
                NumbersLine(text: ended, old: false)
            } else {
                CardLimits(limits: value.limits, design: value.design, credits: value.credits, creditsOld: value.creditsOld, look: nil)
            }
            if value.mismatch || value.problem != nil {
                Text(value.mismatch ? "Sign-in is a different account" : value.problem ?? "")
                    .font(.caption2).foregroundStyle(.orange).lineLimit(1)
            }
        }
        .frame(width: value.full ? 330 : 234, alignment: .leading)
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.12)))
    }
}

/// Old numbers' look in the app, in one place (the icons draw the same stripes themselves): the hatch every bar's lit part takes, the
/// muted grey the numbers dim to, and the amber that says how old.
public enum OldLook {
    /// The hatch, cl_ui's (the light plates' stripes on a light one: a light face in the cl_audit window, else, in the Dock panel and the
    /// menus, the light appearance).
    static func hatch(_ face: FaceTheme, _ scheme: ColorScheme) -> ImagePaint { StaleHatch.paint(face, scheme) }
    /// The numbers dimmed: the face's muted grey, or the system's secondary where there's no face (the Dock panel).
    public static func dim(_ face: FaceTheme) -> Color { face.active ? face.muted : .secondary }
    /// The display's amber (DisplayWindow's, the plan badge's), the darker one on a light plate.
    static func displayAmber(light: Bool) -> Color { light ? .hex(0xa85f00) : .hex(0xffb24a) }
    /// The amber old numbers are said in: BoxNote's caution in the cl_audit window, else the display's amber.
    public static func amber(_ face: FaceTheme, _ scheme: ColorScheme) -> Color {
        face.active ? BoxNote.color(.caution, face) : displayAmber(light: scheme == .light)
    }
}

/// A bar that keeps its level colour even while the app isn't in front (system progress bars turn grey).
/// (Time gone's tick or thin bar is drawn by the look that shows it: PanelDesigns.swift's `timed`.)
public struct LevelBar: View {
    let p: Double?
    var height: CGFloat = 6
    var glow = true
    /// Old numbers (ProfileDisplay's grey tier): the fill hatched (OldLook).
    var stale = false
    /// A colour of its own in place of the level's (the Credits bar: amber from 80% of the cap, crimson once it's reached).
    var tint: NSColor? = nil
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    public init(p: Double?, height: CGFloat = 6, glow: Bool = true, stale: Bool = false, tint: NSColor? = nil) {
        self.p = p; self.height = height; self.glow = glow; self.stale = stale; self.tint = tint
    }

    public var body: some View {
        let level = tint ?? LimitWords.ink(p, stale: stale)
        let c = Color(nsColor: level)
        // the fill fades in from 70 % at its left end; crimson (95 and up) is drawn whole, so it shows as its own colour
        let fadeIn = level == LevelInk.crimson ? 1.0 : 0.7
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

// MARK: - The windows they show in

/// Hosts a panel's SwiftUI content and lets the first click through: a panel that isn't the active
/// window (e.g. opened by a long press while the Dock menu has focus) would otherwise spend that click
/// on becoming active, and buttons wouldn't react.
public final class PanelHostingView<Content: View>: NSHostingView<Content> {
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A panel that never takes focus, so Claude can come to the front while it shows.
public final class PeekPanel: NSPanel {
    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }
}

public final class DetailsPanel: NSPanel {
    public override var canBecomeKey: Bool { true }
    public override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

/// A panel as a picture, for checking the designs.
public enum DetailsPicture {
    @MainActor public static func png(_ view: some View) -> Data? {
        let r = ImageRenderer(content: view.padding(20).background(Color(white: 0.12)).environment(\.colorScheme, .dark))
        r.scale = 2
        guard let tiff = r.nsImage?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
