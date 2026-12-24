// Lit bands: a selected account's mint row, and the amber band at the top of a split card.

import AppKit
import SwiftUI

/// The 3 pt lit bar beside a selected account's box, and the faint mint band its row lights across the panel.
struct MintRow: ViewModifier {
    var on: Bool
    var reach: CGFloat = 12                 // how far the band reaches past the box on each side (inside a card's 14 pt)
    var barOffset: CGFloat = 6              // the bar's distance left of the box
    /// The same treatment in red: the account in use whose sign-in is wrong or gone (Settings ▸ Accounts).
    var red = false

    func body(content: Content) -> some View {
        let c: Color = red ? .hex(0xff6b5e) : FaceTheme.mint
        let bar: [Color] = red ? [.hex(0xffd9d4), .hex(0xff6b5e)] : [.hex(0xe2fffa), .hex(0x7ff3e2)]
        return content
            .background(alignment: .leading) {
                if on {
                    LinearGradient(colors: [c.opacity(red ? 0.11 : 0.13), c.opacity(red ? 0.05 : 0.06)], startPoint: .top, endPoint: .bottom)
                        .overlay(alignment: .top) { c.opacity(red ? 0.28 : 0.32).frame(height: 1) }
                        .overlay(alignment: .bottom) { c.opacity(red ? 0.17 : 0.20).frame(height: 1) }
                        .padding(.horizontal, -reach).padding(.vertical, -6)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .leading) {
                if on {
                    Capsule().fill(LinearGradient(colors: bar, startPoint: .leading, endPoint: .trailing))
                        .frame(width: 3)
                        .padding(.vertical, 8)
                        .shadow(color: c.opacity(0.8), radius: 2)
                        .shadow(color: c.opacity(0.35), radius: 5)
                        .offset(x: -(barOffset + 3))
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    public func mintRow(_ on: Bool, red: Bool = false, reach: CGFloat = 12, barOffset: CGFloat = 6) -> some View {
        modifier(MintRow(on: on, reach: reach, barOffset: barOffset, red: red))
    }
}

/// The split's amber band fill at the top of a panel (SCard's `top`): SplitAmber, from the panel's very top edge, inside its
/// own rounded top corners (`radius`: the panel's), edge to edge; no bar and no top line (the fill meets the panel's edge),
/// its faint lower edge where the panel's own content starts.
struct TopBandFill: View {
    let radius: CGFloat
    var body: some View {
        let c = SplitAmber.base
        LinearGradient(colors: [c.opacity(0.12), c.opacity(0.05)], startPoint: .top, endPoint: .bottom)
            .overlay(alignment: .bottom) { c.opacity(0.18).frame(height: 1) }
            .clipShape(TopRounded(radius: radius))
            .allowsHitTesting(false)
    }
}

/// The split's amber (the Claude app and Terminal on different accounts): a warning, not a failure, since Terminal's
/// numbers still work. The app's warning amber (FaceTheme.caution's #f59e0b) and its lighter print.
public enum SplitAmber {
    /// The band's fill and lines, the header's hairline.
    public static let base = Color.hex(0xf59e0b)
    /// The band's headline.
    public static func headline(_ f: FaceTheme) -> Color { f.highContrast ? f.caution : f.light ? .hex(0xa85f00) : .hex(0xfbbf24) }
    /// The band's two lines under it.
    public static func sub(_ f: FaceTheme) -> Color { f.light || f.highContrast ? f.muted : .hex(0xb4b1ab) }
    /// The linked line on the card, the menu bar row and the Dock panel.
    public static func link(_ f: FaceTheme) -> Color { f.highContrast ? f.caution : f.light ? .hex(0xa85f00) : .hex(0xf5b54a) }
}

/// A rectangle with only its top corners rounded (continuous enough at a panel's 4–10 pt radius): macOS 13 has no
/// UnevenRoundedRectangle.
struct TopRounded: Shape {
    let radius: CGFloat
    func path(in r: CGRect) -> Path {
        let k = min(radius, r.width / 2, r.height)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + k))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + k, y: r.minY), radius: k)
        p.addLine(to: CGPoint(x: r.maxX - k, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + k), radius: k)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}
