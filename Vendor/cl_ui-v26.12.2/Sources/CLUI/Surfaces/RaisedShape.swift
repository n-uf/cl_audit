// Raised plates, and the brushing every metal surface carries.

import AppKit
import SwiftUI

/// Brushing lines, tiled.
struct GrainView: View {
    let spec: GrainSpec
    private static var cache: [GrainSpec: NSImage] = [:]

    var body: some View {
        Image(nsImage: Self.image(spec)).resizable(resizingMode: .tile).accessibilityHidden(true)
    }

    static func image(_ s: GrainSpec) -> NSImage {
        if let i = cache[s] { return i }
        let size = s.vertical ? NSSize(width: 2, height: 1) : NSSize(width: 1, height: 2)
        let img = NSImage(size: size, flipped: false) { _ in
            NSColor.white.withAlphaComponent(s.hi).setFill()
            NSRect(x: 0, y: 0, width: 1, height: 1).fill()
            NSColor.black.withAlphaComponent(s.lo).setFill()
            (s.vertical ? NSRect(x: 1, y: 0, width: 1, height: 1) : NSRect(x: 0, y: 1, width: 1, height: 1)).fill()
            return true
        }
        cache[s] = img
        return img
    }
}

/// A raised plate, key or module.
public struct RaisedShape: View {
    public let finish: Finish
    public var radius: CGFloat
    public var pressed = false

    public init(finish: Finish, radius: CGFloat, pressed: Bool = false) {
        self.finish = finish; self.radius = radius; self.pressed = pressed
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let outer = RoundedRectangle(cornerRadius: radius + 1, style: .continuous)
        ZStack {
            if let edge = finish.edge { outer.fill(edge.color).padding(-1).offset(y: pressed ? 1 : 2) }
            if let ring = finish.ring { outer.fill(ring.color).padding(-1) }
            shape.fill(LinearGradient(stops: finish.stops.gradient, startPoint: .top, endPoint: .bottom))
            if let g = finish.grain { GrainView(spec: g).clipShape(shape) }
            // the bevel: a light top edge and a dark bottom edge, following the corners
            shape.strokeBorder(finish.hi.color, lineWidth: 1)
                .mask(VStack(spacing: 0) { Rectangle().frame(height: radius + 1); Spacer(minLength: 0) })
            shape.strokeBorder(finish.lo.color, lineWidth: 1)
                .mask(VStack(spacing: 0) { Spacer(minLength: 0); Rectangle().frame(height: radius + 1) })
        }
        .compositingGroup()
        .shadow(color: finish.shadow.color, radius: finish.shadowRadius, y: finish.shadowY)
    }
}
