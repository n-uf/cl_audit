// Old numbers' stripes, for SwiftUI: a paint for a bar's lit part, and a shape filled with it. The geometry is HatchSpec's, so a
// panel's bar, a menu's and the Dock tile's are the same stripes.

import AppKit
import SwiftUI

/// The stripes of old numbers in this face: fills whatever shape clips it.
public struct StaleHatch: View {
    @Environment(\.face) private var face
    @Environment(\.colorScheme) private var scheme
    public init() {}
    public var body: some View { Rectangle().fill(Self.paint(face, scheme)).accessibilityHidden(true) }

    private static var tiles: [HatchSpec: Image] = [:]

    /// A light plate: a light face in a window that has one, else (a Dock panel, a menu) the light appearance.
    public static func onLight(_ face: FaceTheme, _ scheme: ColorScheme) -> Bool { face.active ? face.light : scheme == .light }

    /// The stripes as a paint, for a shape of your own.
    public static func paint(_ face: FaceTheme, _ scheme: ColorScheme) -> ImagePaint {
        let spec = HatchSpec.stale(light: onLight(face, scheme), highContrast: face.highContrast)
        if let i = tiles[spec] { return ImagePaint(image: i, scale: 1) }
        let i = Image(nsImage: spec.tile())
        tiles[spec] = i
        return ImagePaint(image: i, scale: 1)
    }
}
