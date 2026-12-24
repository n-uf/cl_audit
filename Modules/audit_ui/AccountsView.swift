// audit_ui · one of a profile's accounts, drawn in Settings ▸ a profile ▸ Claude Code ▸ Accounts (Accounts.swift):
// a lamp, the address (a pop-up for what can be done with it), its plan and organisation, IN USE or STANDBY, and under
// them its limits as bars, the dashboard's, or one line saying why there are none.

import AddressPrivacy
import CLUI
import SwiftUI

public struct AccountBox<Header: View, Content: View>: View {
    var lamp: Color?                    // lit for the account in use; nil: off
    var badge: String
    var badgeTone: DisplayWindow.Tone = .normal
    var detail: String?                 // "Ultra · Personal"
    /// Only the account in use is lit: every other one is unlit (recessed, lamp off, its levels in their own colours
    /// but dimmed).
    var unlit = false
    /// Unlit, its levels dim; off for a box whose content is a warning or a key, which keep full strength.
    var dimsContent = true
    /// Picked (to switch to): its row lights in mint across the panel, with a lit bar, a mint lamp and a lit display
    /// in the badge's place (`litBadge`: "Switch account" as a key, or "Switching to").
    var selected = false
    var litBadge: String? = nil
    var litAction: (() -> Void)? = nil
    /// A tray on the dashboard card: tighter, its head on one line (lamp, address, display) centred.
    var compact = false
    /// The account in use (Settings ▸ Accounts): the dark display well, the box in focus (no hairline). Standby boxes keep
    /// the plain window well. Two shades only: the box in focus is dark, every other box unlit.
    var inUse = false
    /// The account in use while a standby is selected: the unlit shade, so the selected one is the only dark box.
    var rest = false
    /// The account in use whose sign-in is wrong or gone: the selected row's treatment in red (bar outside, band across
    /// the panel, red lamp), its badge red.
    var alert = false
    /// The split's two rows (the Claude app and Terminal on different accounts): the badge reads TERMINAL APP in place of
    /// `badge`, this row's own half bright green and the half it is missing bright red (SplitBadge).
    var split: SplitBadge? = nil
    /// A click anywhere on the box (a standby row selects or deselects); the address pop-up and the lit key keep their own.
    var tap: (() -> Void)? = nil
    var tapHelp: String? = nil
    /// The click's name for VoiceOver ("Clear selection" on the in-use box), nil: none of its own.
    var tapName: String? = nil
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: () -> Content
    @Environment(\.face) private var outer
    @Environment(\.colorScheme) private var scheme

    public init(lamp: Color? = nil, badge: String, badgeTone: DisplayWindow.Tone = .normal, detail: String? = nil, unlit: Bool = false,
                dimsContent: Bool = true, selected: Bool = false, litBadge: String? = nil, litAction: (() -> Void)? = nil,
                compact: Bool = false, inUse: Bool = false, rest: Bool = false, alert: Bool = false, split: SplitBadge? = nil,
                tap: (() -> Void)? = nil, tapHelp: String? = nil, tapName: String? = nil,
                @ViewBuilder header: @escaping () -> Header, @ViewBuilder content: @escaping () -> Content) {
        self.lamp = lamp; self.badge = badge; self.badgeTone = badgeTone; self.detail = detail; self.unlit = unlit
        self.dimsContent = dimsContent; self.selected = selected; self.litBadge = litBadge; self.litAction = litAction
        self.compact = compact; self.inUse = inUse; self.rest = rest; self.alert = alert; self.split = split
        self.tap = tap; self.tapHelp = tapHelp; self.tapName = tapName; self.header = header; self.content = content
    }

    /// The face what the box holds is printed with: a picked box is dark glass on every face, printed with the dark face
    /// as on Std; in the dark in-use well, empty bar segments are a touch lighter than the well, so they still read.
    private var boxFace: FaceTheme {
        var f = (selected || alert) && outer.light ? Face.std.theme : outer
        if inUse, !selected, !rest, !f.light { f.segOff = .hex(0x1d1d20) }
        return f
    }

    public var body: some View {
        let face = boxFace
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            HStack(alignment: compact ? .center : .top, spacing: 8) {
                LED(color: selected ? FaceTheme.mint : alert ? .hex(0xff6b5e) : (lamp ?? .clear),
                    lit: selected || alert || lamp != nil).padding(.top, compact ? 0 : 5)
                VStack(alignment: .leading, spacing: 2) {
                    header()
                    if let detail, !detail.isEmpty {
                        Text(detail).font(.system(size: 11)).foregroundStyle(face.muted)
                            .fixedSize(horizontal: false, vertical: true)       // details in full, never "…"
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if selected, let litBadge {
                    LitDisplay(text: litBadge, action: litAction).padding(.top, compact ? 0 : 1)
                } else if let split {
                    // the display's two parts, both lit: TERMINAL, then APP (DisplayWindow's text and its second part)
                    DisplayWindow(text: SplitBadge.terminalWord, dim: SplitBadge.appWord, tone: split.terminal, height: 18, size: 9,
                                  dimTone: split.app, divider: true)
                        .padding(.top, compact ? 0 : 1)
                } else {
                    DisplayWindow(text: badge, tone: badgeTone, height: 18, size: 9).padding(.top, compact ? 0 : 1)
                }
            }
            content().opacity((unlit || rest) && dimsContent ? 0.6 : 1)
        }
        .environment(\.face, face)
        .environment(\.colorScheme, (selected || alert) && outer.light ? .dark : scheme)    // the bars' own labels follow it
        .padding(.horizontal, compact ? 10 : 11).padding(.top, compact ? 7 : 9).padding(.bottom, compact ? 8 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if selected || alert {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.hex(0x141518))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder((alert ? Color.hex(0xff5f52) : FaceTheme.mint).opacity(0.22), lineWidth: 1))
            } else if inUse, !rest {
                // the box in focus: the dark display well, no hairline and no green bar
                WellShape(well: face.light ? face.display : InUseLook.well, radius: 8)
            } else {
                WellShape(well: face.win, radius: 8)
                    .overlay { if unlit || rest { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(face.light ? 0.06 : 0.24)) } }
            }
        }
        .mintRow(selected || alert, red: alert && !selected)
        .modifier(BoxTap(tap: tap, help: tapHelp, name: tapName))
    }
}

/// A click anywhere on a box, only for a box that has one (a standby row; the in-use box while a standby is selected);
/// the others keep their children's own help. `name`: the click as a VoiceOver action of its own.
private struct BoxTap: ViewModifier {
    let tap: (() -> Void)?
    let help: String?
    var name: String? = nil

    func body(content: Content) -> some View {
        if let tap {
            let tapped = content.contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onTapGesture { tap() }
                .help(help ?? "")
            if let name { tapped.accessibilityAction(named: Text(name)) { tap() } } else { tapped }
        } else {
            content
        }
    }
}

/// The badge on the split's two rows in Settings ▸ Accounts: TERMINAL then APP, always in that order. The row's own half
/// lit bright green (the in-use green, DisplayWindow's ok), the half it is missing lit as bright in red (warn): a real
/// problem, not an unlit segment. Terminal's account: TERMINAL green, APP red; the Claude app's: TERMINAL red, APP green.
public enum SplitBadge: Equatable {
    case terminal, app
    public static let terminalWord = "Terminal"
    public static let appWord = "App"
    /// TERMINAL's tone on this row.
    public var terminal: DisplayWindow.Tone { self == .terminal ? .ok : .warn }
    /// APP's tone on this row.
    public var app: DisplayWindow.Tone { self == .app ? .ok : .warn }
}

/// The account in use's well on the dark faces (AccountBox `inUse`): near-black, a step off the display glass's teal.
enum InUseLook {
    static let well = Well(stops: Finish.stops((0x111214, 0), (0x0e0f11, 1)), inner: .black(0.7), innerRadius: 1.5, innerY: 1,
                           lip: .white(0.05))
}

/// A line of text inside an account box. It reads the face from the environment inside the box, not from the caller: a
/// selected row is dark glass whatever the face, and AccountBox gives what is inside it the dark faces' print then.
public struct BoxNote: View {
    /// Muted: a fact. Info: a fact worth noticing that needs nothing (another profile has this account too), in a calm
    /// cyan, never the links' colour or STANDBY's teal. Caution: needs a look. Danger: doesn't work.
    public enum Tone { case muted, info, caution, danger }
    public let text: String
    public var size: CGFloat
    public var tone: Tone
    @Environment(\.face) private var face

    public init(text: String, size: CGFloat = 11.5, tone: Tone = .muted) { self.text = text; self.size = size; self.tone = tone }

    public var body: some View {
        Text(text).font(.system(size: size)).foregroundStyle(Self.color(tone, face))
    }

    public static func color(_ tone: Tone, _ face: FaceTheme) -> Color {
        switch tone {
        case .muted: return face.muted
        case .info: return infoColor(face)
        case .caution: return face.caution
        case .danger: return face.danger
        }
    }
    /// The info cyan: #79c6e6 on the dark faces, a deeper cyan that reads on the light ones.
    static func infoColor(_ face: FaceTheme) -> Color { face.light ? .hex(0x1b6784) : .hex(0x79c6e6) }
}

#if CL_AUDIT_CHECKS
/// The checks read a box's lines from its content as built (its builder run), never from its source text.
public protocol BuiltBoxContent { var builtContent: Any { get } }
extension AccountBox: BuiltBoxContent { public var builtContent: Any { content() } }
#endif

/// The in-use box's line once its Sign in again ended: the result asked for muted, small and gone after a while; another account, no
/// sign-in or a failure in its tone until the app moves on. nil: nothing to say.
public struct AgainEndedLine: View {
    public struct Words: Equatable {
        public let text: String, tone: BoxNote.Tone
        public init(text: String, tone: BoxNote.Tone) { self.text = text; self.tone = tone }
    }
    @ObservedObject var live: LiveValue<Words?>

    public init(live: LiveValue<Words?>) { self.live = live }

    public var body: some View {
        if let l = live.value {
            BoxNote(text: l.text, size: l.tone == .muted ? 10.5 : 11.5, tone: l.tone).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A display's two parts and their colour (DisplayWindow): "Moving ●" "· step 2 of 4".
public struct DisplayWords: Equatable {
    public var text: String
    public var dim: String?
    public var tone: DisplayWindow.Tone
    public init(text: String, dim: String? = nil, tone: DisplayWindow.Tone = .normal) { self.text = text; self.dim = dim; self.tone = tone }
}

/// Settings ▸ Accounts' one line about a switch of the profile: while it runs, or when it was refused before anything, in the Switch
/// page's strip words. Nothing otherwise; the account rows stay as they are.
public struct SwitchStripLine: View {
    @ObservedObject var live: LiveValue<DisplayWords?>

    public init(live: LiveValue<DisplayWords?>) { self.live = live }

    public var body: some View {
        if let s = live.value { DisplayWindow(text: s.text, dim: s.dim, tone: s.tone, height: 22, size: 10) }
    }
}

/// The address at the top of an account box, as a pop-up: the address, then ⌃⌄. Shortened at the end ("…") rather
/// than widening the card. `text` is the real address (never a mask): while addresses are hidden it draws as a stand-in.
///
/// As a pop-up Menu's label (`clickable: false`: a click there opens the menu, so a hidden address could never be shown)
/// it is the whole title; for a hidden address the pop-up is built by AddressPopUp instead, which puts the
/// address (`arrows: false`, clickable: a click shows it) outside the Menu and gives the Menu only the arrows. Without a
/// Menu around it the address is clickable.
public struct AccountBoxTitle: View {
    let text: String
    var tint: Color? = nil
    var icon: String? = nil
    /// false: the title without its ⌃⌄ (AddressPopUp draws them as the Menu's own label).
    var arrows = true
    /// false: in a pop-up Menu's label, where a click opens the menu: a hidden address takes no click.
    var clickable = true
    let privacy: AddressPrivacy
    @Environment(\.face) private var face

    public init(text: String, tint: Color? = nil, icon: String? = nil, arrows: Bool = true, clickable: Bool = true, privacy: AddressPrivacy) {
        self.text = text; self.tint = tint; self.icon = icon; self.arrows = arrows; self.clickable = clickable; self.privacy = privacy
    }

    public var body: some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: 10)).foregroundStyle(tint ?? face.text) }
            // the REAL address goes in: AddressPrivacy decides what is drawn (one fixed blurred stand-in, as wide as itself
            // whatever the address, so the chevron never moves with the address's length; the address after a click on it
            // or while Show emails is on) and what is spoken ("hidden address"). A title that is no address or id is plain.
            AccountValue(text: text, size: 13, clickable: clickable, privacy: privacy)
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(tint ?? face.text)
            .lineLimit(1).truncationMode(.tail)
            if arrows {
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(face.muted)
            }
        }
        .contentShape(Rectangle())
    }
}
