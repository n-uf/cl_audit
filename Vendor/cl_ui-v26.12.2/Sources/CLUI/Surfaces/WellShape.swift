// Recesses in the plate, and the shape that is either raised or recessed.

import AppKit
import SwiftUI

/// A recess in the plate.
public struct WellShape: View {
    public let well: Well
    public var radius: CGFloat

    public init(well: Well, radius: CGFloat) {
        self.well = well; self.radius = radius
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            WellLip(radius: radius, color: well.lip.color)
            if let o = well.outerRing { RoundedRectangle(cornerRadius: radius + 1, style: .continuous).fill(o.color).padding(-1) }
            shape.fill(LinearGradient(stops: well.stops.gradient, startPoint: .top, endPoint: .bottom))
            if let g = well.grain { GrainView(spec: g).clipShape(shape) }
            shape.fill(Color.clear.shadow(.inner(color: well.inner.color, radius: well.innerRadius, y: well.innerY)))
            if let r = well.ring { shape.strokeBorder(r.color, lineWidth: 1) }
        }
    }
}

/// The light lip under a recess: the sliver its shape shows when lowered by 1 pt, and only that. Filled whole under a
/// translucent well (the windows and tracks of Std and Black), the lip showed through the well's fill and lifted its whole
/// inside to about the plate's own colour; Black's even a touch lighter than the plate. Drawn as the shape and its lowered
/// copy filled even-odd (what only one of them covers: a sliver below, and one along the top edge inside the well), cut to
/// the lower half and 2 pt below the frame (where the sliver lies) so only the sliver below is left. (Path.subtracting needs macOS 14; the app builds for 13.)
struct WellLip: View {
    var radius: CGFloat
    var color: Color
    var body: some View {
        WellLipPath(radius: radius).fill(color, style: FillStyle(eoFill: true))
            .mask(VStack(spacing: 0) { Color.clear; Color.black }.padding(.bottom, -2))     // (the sliver lies below the frame)
    }
}

private struct WellLipPath: Shape {
    var radius: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addPath(RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect))
        p.addPath(RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect.offsetBy(dx: 0, dy: 1)))
        return p
    }
}

public struct SurfaceShape: View {
    public let surface: Surface
    public var radius: CGFloat
    public init(surface: Surface, radius: CGFloat) {
        self.surface = surface; self.radius = radius
    }
    public var body: some View {
        switch surface {
        case .raised(let f): RaisedShape(finish: f, radius: radius)
        case .recessed(let w): WellShape(well: w, radius: radius)
        }
    }
}
