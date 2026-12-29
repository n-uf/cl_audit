// audit_ui · a profile's card on the dashboard: its icon, name and account, its Claude window and Dock icon as switches, its limits (or why
// there are none), what Claude reports, the sessions waiting, and its keys. Everything it says is worked out by the app from the profile's
// one value (Sources/Launcher.swift); the card decides only how it is laid out.
import AddressPrivacy
import AppKit
import CLUI
import ProfileCore
import SwiftUI

public struct AccountCardValue {
    /// Old numbers' amber line, or the muted "Last refresh failed: …"; `claude`: Claude reports a problem, so the line leads to its page.
    public struct Numbers: Equatable {
        public let text: String, old: Bool, claude: ClaudeStatusTone?
        public init(text: String, old: Bool, claude: ClaudeStatusTone?) { self.text = text; self.old = old; self.claude = claude }
    }
    public struct Claude: Equatable {
        public let text: String, tone: ClaudeStatusTone
        public init(text: String, tone: ClaudeStatusTone) { self.text = text; self.tone = tone }
    }
    public let id: String
    public var name = "", icon: NSImage, light: NSColor?
    /// The profile's badge at the head's left; nil, or the Dock tile style: the Dock icon's picture (`icon`).
    public var identityBadge: IdentityBadgeSpec? = nil
    /// Claude reports a problem: a small dot after the name.
    public var claudeDot: ClaudeStatusTone?
    /// The mark of a profile on its own Claude window; nil: none.
    public var ownWindow: String?
    /// The account in use (nil: none known, `subtitle` says what there is), its lamp, that it is Terminal's (the split), and the one line of state.
    public var account: String?, lit = false, terminalMark = false, line: String?
    public var subtitle = "", needsSignIn = false
    public var badge: PlanBadge
    public var controls: ProfileControlsValue
    /// What the card says in place of its numbers (or under them: `keepsNumbers`); nil while it has them.
    public var notice: UsageNotice?, keepsNumbers = false
    public var limits: [Limit] = [], credits: Credits?, creditsOld = false
    public var design: PanelDesign = .segments, timeGone: TimeGoneLook = .mark
    public var numbers: Numbers?
    public var claude: Claude?
    /// The week's newest jump; `jumpOpens`: there is a history to open it in.
    public var jump: LimitJumpInfo?, jumpOpens = false
    // the keys
    public var signInHelp = ""
    /// The profile's Claude window: it has one, it runs, its key is in the row (else in ⋯).
    public var hasWindow = false, windowOpen = false, windowInRow = false
    public var hasTerminal = true, terminalInRow = true, terminalWords = ""
    /// The week full: Use reset, right before Switch account; a limit full: Switch account.
    public var reset: LookOption?
    public var showsSwitch = false, hasStandby = false
    public init(id: String, icon: NSImage, badge: PlanBadge, controls: ProfileControlsValue) { self.id = id; self.icon = icon; self.badge = badge; self.controls = controls }
}

public struct AccountCardActions {
    public var open: () -> Void = {}, terminal: () -> Void = {}, signIn: () -> Void = {}, refresh: () -> Void = {}, settings: () -> Void = {}
    public var control: (ProfileControlsValue.Act) -> Void = { _ in }
    public var link: (SettingsLink) -> Void = { _ in }
    public var openStatus: () -> Void = {}, openJump: () -> Void = {}, weekReset: () -> Void = {}
    /// Opens the Switch account menu under its key.
    public var popAccounts: (NSView) -> Void = { _ in }
    public init() {}
}

public struct AccountCard: View {
    @ObservedObject var live: LiveValue<AccountCardValue>
    let actions: AccountCardActions
    let waiting: () -> WaitingCardList
    let privacy: AddressPrivacy

    public init(live: LiveValue<AccountCardValue>, actions: AccountCardActions, waiting: @escaping () -> WaitingCardList, privacy: AddressPrivacy) {
        self.live = live; self.actions = actions; self.waiting = waiting; self.privacy = privacy
    }

    public var body: some View { AccountCardBody(v: live.value, actions: actions, waiting: waiting, privacy: privacy) }
}

private struct AccountCardBody: View {
    let v: AccountCardValue
    let actions: AccountCardActions
    let waiting: () -> WaitingCardList
    let privacy: AddressPrivacy
    /// The slots of its row on the dashboard (CardSlots), else nil.
    @Environment(\.cardSlots) private var rowSlots
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var fullBox: CGFloat? = nil          // the full box's width (FullBoxWidth), for Switch account under it

    private var notice: UsageNotice? { v.notice }

    /// The badge that stands where the Dock icon's picture would.
    private var badge: IdentityBadgeSpec? { v.identityBadge.flatMap { $0.style == .usageTile ? nil : $0 } }

    private var identity: some View {
        ZStack {
            if let badge {
                IdentityBadgeView(badge).frame(minWidth: 32, minHeight: 32).contentShape(Rectangle()).transition(.opacity)
            } else {
                Image(nsImage: v.icon).resizable().frame(width: 48, height: 48)
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 2).transition(.opacity)
            }
        }
        .animation(face.animation(.standard, reduceMotion: still), value: badge == nil)
    }

    private func limits(credits: Bool) -> CardLimits {
        CardLimits(limits: v.limits, design: v.design, credits: credits ? v.credits : nil, creditsOld: credits && v.creditsOld, look: v.timeGone)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
          VStack(alignment: .leading, spacing: 12) {
           VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button(action: actions.open) { identity }
                .buttonStyle(.plain)
                .help("Open Claude \(v.name)")
                .accessibilityLabel("Open Claude \(v.name)")
                VStack(alignment: .leading, spacing: 2) {
                    // the name on one line; OWN WINDOW beside it, or under it when the card is too narrow (the plan badge
                    // has a fixed width)
                    let name = HStack(spacing: 6) {
                        ProfileLED(light: v.light)
                        Text("Claude \(v.name)").font(.system(size: 14.5, weight: .semibold)).foregroundStyle(face.text)
                            .lineLimit(1).truncationMode(.tail)
                        // Claude reports a problem: a small dot after the name (amber, red for an outage)
                        if let tone = v.claudeDot { ClaudeStatusDot(tone: tone) }
                    }
                    if let own = v.ownWindow {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) { name.fixedSize(); OwnWindowMark(words: own) }
                            VStack(alignment: .leading, spacing: 3) { name; OwnWindowMark(words: own).padding(.leading, 14) }
                        }
                    } else {
                        name
                    }
                    // the split by hand: the line names Terminal's account (the one read), "· Terminal"; its lamp stays
                    // the usual one (that account's numbers read fine)
                    if let label = v.account {
                        // the account in use, one line on every card (no "· in use": the lamp says it); signed out or
                        // expired: lamp and address red, and the why in the limits' place (UsageNotice)
                        let out = notice?.signedOut == true
                        HStack(spacing: 5) {
                            Circle().fill(out ? face.danger : v.lit ? FaceTheme.ledOn : face.muted.opacity(0.4))
                                .frame(width: 6, height: 6)
                            AccountValue(text: label, size: 12, privacy: privacy).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(out ? face.danger : face.muted)
                            if v.terminalMark {
                                Text("· Terminal").font(.system(size: 12)).foregroundStyle(face.muted).lineLimit(1).fixedSize()
                            }
                        }
                        if let n = v.line {          // (a notice says it once, in the limits' place)
                            Text(n).font(.system(size: 10.5)).foregroundStyle(face.muted.opacity(0.8)).lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        AccountValue(text: v.subtitle, size: 12, privacy: privacy).font(.system(size: 12)).lineLimit(1)
                            .foregroundStyle(v.needsSignIn ? face.danger : face.muted)
                    }
                }
                Spacer(minLength: 0)
                // the plan over the last refresh, one fixed size on every card
                v.badge
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            .fixedSize(horizontal: false, vertical: true)     // a shorter card in the row grows below, not here
            // Its Claude window and its Dock icon, as switches (or the button that fixes a problem).
            ProfileControls(value: v.controls, act: actions.control)
           }
            .fixedSize(horizontal: false, vertical: true)
            // on the dashboard: the head and the strip as tall as the row's tallest, so slot 1 starts level (CardSlots.header)
            .background(GeometryReader { g in
                Color.clear.preference(key: CardHeaderHeights.self, value: rowSlots == nil ? [:] : [v.id: g.size.height])
            })
            .frame(minHeight: rowSlots?.header ?? 0, alignment: .top)
            // one style for every card on the dashboard (Settings ▸ General); each profile's panel design is for its panels
            // while a limit is full: the limits on the left and one box with when it's back (AtLimit.swift)
            // only the account in use is read, so only it has numbers; standby accounts never show on the card. In every
            // state without numbers the notice takes the limits' place, exactly as tall as the limits (the hidden limits
            // hold the space), so the keys row stays level with every card's
            if let notice, v.keepsNumbers {
                // the split by hand: the numbers stay (they are the named Terminal account's), the amber link under them. Another
                // program's numbers stay too while Terminal's sign-in is gone, with what is wrong with it under them
                VStack(alignment: .leading, spacing: 8) {
                    limits(credits: true)
                    UsageNoticeView(notice: notice, open: actions.link)
                }
            } else if let notice {
                ZStack(alignment: .topLeading) {
                    limits(credits: false).hidden()
                    UsageNoticeView(notice: notice, open: actions.link)
                }
            } else {
                limits(credits: true)
                    .onPreferenceChange(FullBoxWidth.self) { fullBox = $0 }
            }
            // right under the bars: old numbers' amber line, or the muted "Last refresh failed: …" (a notice in their place
            // says its own)
            if let l = v.numbers {
                // a failed read while Claude reports a problem: the same line, in its box, with the status page behind it
                if let tone = l.claude {
                    ClaudeStatusLine(text: l.text, tone: tone, boxed: true, open: actions.openStatus)
                } else {
                    NumbersLine(text: l.text, old: l.old)
                }
            }
            // Claude's own problem under the bars, in plain words (a resolved one stays, muted, for 30 minutes); the failed read's
            // line above says it once when it already does
            if let n = v.claude {
                ClaudeStatusLine(text: n.text, tone: n.tone, boxed: true, open: actions.openStatus)
            }
            // the week's newest jump and what likely drove it, only while it is recent (audit_ui; its drivers open beside it)
            if let j = v.jump {
                // (with Usage history off there is no history to open: the drivers open beside the line, saying so)
                LimitJumpLine(info: j, color: face.muted, open: v.jumpOpens ? actions.openJump : nil)
            }
            // Waiting on you: the sessions waiting under the bars, collapsed to one line by default (none: nothing at all)
            waiting()
          }
            Spacer(minLength: 12)         // cards in a row share one height; the buttons stay at the bottom
            // one line: as usual, or in a card too narrow for it, Terminal in ⋯
            ViewThatFits(in: .horizontal) {
                keys(terminal: v.terminalInRow)
                keys(terminal: false)
            }
            .controlSize(.small)
            .cardSlotMark(rowSlots.map { _ in "keys:" + v.id })
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 15).padding(.top, 14).padding(.bottom, 12)
        .background(RaisedShape(finish: face.module, radius: face.moduleRadius))
    }

    /// The keys at the card's foot; `terminal`: Terminal in the row (else in ⋯).
    private func keys(terminal: Bool) -> some View {
            HStack(alignment: .bottom, spacing: 7) {
                // the first key fixes what the notice says: Sign in… (red face key; the same sign-in as every surface)
                // or Refresh now. A profile without a Claude window has no window key; usage only has just the menu
                if notice?.key == .signIn {
                    Button("Sign in", action: actions.signIn).buttonStyle(FaceKeyStyle(tint: .red))
                        .help(v.signInHelp)
                } else if notice?.key == .refresh {
                    Button("Refresh now", action: actions.refresh).buttonStyle(.pill)
                }
                if v.windowInRow {
                    // on this card a lit LED means running: the key's LED lights only while the window is open
                    if notice?.windowAmber == true {
                        // the split: the window is the part out of line, so its key is the amber face key, its lamp lit
                        // while the window is open
                        Button(v.windowOpen ? "Show window" : "Open window", action: actions.open)
                            .buttonStyle(FaceKeyStyle(tint: .amber, lamp: v.windowOpen))
                    } else {
                        Button(v.windowOpen ? "Show window" : "Open window", action: actions.open)
                            .buttonStyle(.pill(ProfileLED.tint(v.light) ?? ProfileLED.neutral, lit: v.windowOpen))
                    }
                }
                if terminal { Button("Terminal", action: actions.terminal).buttonStyle(.pill) }
                moreMenu(terminal: terminal)
                Spacer(minLength: 0)
                // a limit full: Switch account, right under the full box and as wide as it; the week full, Use reset right
                // before it, the same width (the two stack: side by side they'd pass the 340 pt row)
                if v.reset != nil || v.showsSwitch {
                    VStack(alignment: .trailing, spacing: 8) {
                        if let reset = v.reset {
                            Button(reset.title, action: actions.weekReset)
                                .buttonStyle(FaceKeyStyle(tint: .green, width: fullBox)).help(reset.help)
                        }
                        if v.showsSwitch { switchMenu }
                    }
                }
            }
    }

    /// Switch account: the account in use ticked with its plan, the standby accounts by address only (they're never read,
    /// so nothing about their usage), then Sign in to another account…. An account opens the Switch page with it picked.
    private var switchMenu: some View {
        MenuPopButton(pop: actions.popAccounts) {
            FaceKeyLabel(tint: .orange, width: fullBox) {
                HStack(spacing: 6) {
                    Text("Switch account")
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold))
                }
            }
        }
        .buttonStyle(.plain).fixedSize()
        .help(!v.hasStandby ? "Sign in to another account for \(v.name)" : "Switch \(v.name) to another account")
    }

    /// The rest for this profile: what steps out of the row (the window, Terminal) first. `terminal`: Terminal is in the row.
    private func moreMenu(terminal: Bool) -> some View {
        Menu {
            if v.hasWindow && !v.windowInRow {
                Button(v.windowOpen ? "Show window" : "Open window", action: actions.open)
            }
            if v.hasTerminal && !terminal {
                Button(v.terminalWords, action: actions.terminal)
            }
            if (v.hasWindow && !v.windowInRow) || (v.hasTerminal && !terminal) { Divider() }
            Button("Refresh now", action: actions.refresh)
            Divider()
            Button("Profile settings…", action: actions.settings)
        } label: {
            KeyLook(height: 26, radius: 4, hPad: 0) { Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold)).frame(width: 26) }
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("More for \(v.name)")
    }
}
