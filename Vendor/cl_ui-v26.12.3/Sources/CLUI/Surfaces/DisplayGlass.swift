// The glass of a display window.

import AppKit
import SwiftUI

/// The glass of a display window, for other content too.
public struct DisplayGlass: View {
    public var radius: CGFloat = 4
    @Environment(\.face) private var face
    public init(radius: CGFloat = 4) {
        self.radius = radius
    }
    public var body: some View {
        WellShape(well: face.display, radius: radius)
            .overlay {
                if face.displaySheen {
                    LinearGradient(colors: [.white(0.07), .clear], startPoint: .top, endPoint: .bottom)
                        .mask(VStack(spacing: 0) { Rectangle().frame(maxHeight: .infinity); Color.clear.frame(maxHeight: .infinity) })
                        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                        .allowsHitTesting(false)
                }
            }
    }
}
