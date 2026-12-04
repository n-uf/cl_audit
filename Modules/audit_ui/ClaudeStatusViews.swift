// What cl_audit says when Claude's own status page reports a problem (docs/design/claude-status-sketch.html, option A): a small dot
// after a profile's name on its card and on its menu bar icon, and one line in plain words under the limits, "Claude reports a
// problem: Elevated errors on Claude Code · since 14:10", that opens status.claude.com. These views take the values and the
// closure; the app owns what the status is (ClaudeStatus.notice) and what a click does.
//
// Colours: amber (the face's caution) for a problem, red (its danger) for an outage, muted for a resolved one, the same on every
// face. Where there is no face (the menu bar's menu, the Dock panel) the plain amber and red of the light or dark appearance.
import AppKit
import cl_ui
import SwiftUI

/// How the status reads: amber a problem, red an outage, muted a resolved one.
public enum ClaudeStatusTone: Equatable {
    case problem, outage, resolved

    /// The tone's colour on this face (the system's two appearances where the face isn't active).
    func color(_ face: FaceTheme, _ scheme: ColorScheme) -> Color {
        switch self {
        case .problem: return face.active ? face.caution : (scheme == .light ? .hex(0xa85f00) : .hex(0xffb24a))
        case .outage: return face.active ? face.danger : (scheme == .light ? .hex(0xb42318) : .hex(0xf87171))
        case .resolved: return face.active ? face.muted : .secondary
        }
    }
}

/// The small dot after a profile's name (the card's header): amber, red for an outage. A resolved one has none, so callers
/// don't draw one for it.
public struct ClaudeStatusDot: View {
    let tone: ClaudeStatusTone
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme

    public init(tone: ClaudeStatusTone) { self.tone = tone }

    public var body: some View {
        let c = tone.color(face, scheme)
        Circle().fill(c).frame(width: 7, height: 7)
            .shadow(color: c.opacity(0.8), radius: 2.5)
            .accessibilityLabel(tone == .outage ? "Claude reports an outage" : "Claude reports a problem")
    }
}

/// The one line: a dot (none for a resolved one), the words, and an arrow at the end saying a click opens the status page. In a
/// box on the card (`boxed`), plain in a menu. Also the failed read's line while Claude reports a problem (the same line, said
/// once).
public struct ClaudeStatusLine: View {
    let text: String
    let tone: ClaudeStatusTone
    var boxed = false
    var size: CGFloat = 11
    let open: () -> Void
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme
    @State private var hover = false

    public init(text: String, tone: ClaudeStatusTone, boxed: Bool = false, size: CGFloat = 11, open: @escaping () -> Void) {
        self.text = text; self.tone = tone; self.boxed = boxed; self.size = size; self.open = open
    }

    public var body: some View {
        let c = tone.color(face, scheme)
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle().fill(c).frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 0.5 }
                    .opacity(tone == .resolved ? 0.7 : 1)
                Text(text).font(.system(size: size)).foregroundStyle(c).underline(hover, color: c)
                    .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right").font(.system(size: size - 3, weight: .semibold)).foregroundStyle(c.opacity(0.8))
            }
            .padding(.horizontal, boxed ? 8 : 0).padding(.vertical, boxed ? 6 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { if boxed { RoundedRectangle(cornerRadius: 6).fill(c.opacity(0.10)) } }
            .overlay { if boxed { RoundedRectangle(cornerRadius: 6).stroke(c.opacity(0.28), lineWidth: 1) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { on in
            hover = on
            if on { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .onDisappear { if hover { NSCursor.pop(); hover = false } }
        .help("Open status.claude.com")
    }
}

/// The dot on a menu bar icon: a small amber dot at the icon's top right, red for an outage.
public enum ClaudeStatusIconMark {
    /// `image` with the dot drawn over its top-right corner (`image` itself is left alone). The result is not a template image:
    /// the dot keeps its colour on a light or a dark menu bar.
    public static func marked(_ image: NSImage, outage: Bool) -> NSImage {
        let size = image.size
        let out = NSImage(size: size, flipped: false) { rect in
            image.draw(in: rect)
            let d = max(5, min(rect.height * 0.36, 7))
            let dot = NSRect(x: rect.maxX - d - 0.5, y: rect.maxY - d - 0.5, width: d, height: d)
            // a thin ring in the bar's own dark cuts the dot from the bars under it on either appearance
            NSColor.black.withAlphaComponent(0.55).setFill()
            NSBezierPath(ovalIn: dot.insetBy(dx: -1, dy: -1)).fill()
            (outage ? NSColor(srgbRed: 1, green: 86 / 255, blue: 86 / 255, alpha: 1)
                    : NSColor(srgbRed: 1, green: 178 / 255, blue: 74 / 255, alpha: 1)).setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        out.isTemplate = false
        return out
    }
}
