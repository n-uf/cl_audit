// The faces: a window's front-panel faceplates.
//   Std     a dark brushed chassis, graphite modules, gunmetal keys, cyan display windows
//   Black   the same parts on a black anodised plate with a horizontal hairline; chamfered modules, sunken key strips
//   Silver  a light brushed silver plate with dark printing, silver keys, white-lit display windows; the window
//           takes the Mac's light appearance

import AppKit

public enum Face: String, CaseIterable, Identifiable, Hashable, Sendable {
    case std, black, silver
    public var id: String { rawValue }
    public var title: String { self == .std ? "Std" : self == .black ? "Black" : "Silver" }
    public var isLight: Bool { self == .silver }
    public var appearance: NSAppearance? { NSAppearance(named: isLight ? .aqua : .darkAqua) }
    public var theme: FaceTheme { FaceTheme.of(self) }
}
