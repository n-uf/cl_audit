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
    /// A key that goes down in place: its face when down (`pressed` says it is).
    private var down: Finish? = nil
    /// How far that key's face has travelled into its outline.
    private var travel: CGFloat = 0
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    public init(finish: Finish, radius: CGFloat, pressed: Bool = false) {
        self.finish = finish; self.radius = radius; self.pressed = pressed
    }

    /// A key that paints the same pixels up and down: the outline, the hard edge and the shadow stay where the key `up` has
    /// them, and only the face inside changes (`held`), or moves in by `travel` (less than the outline's point).
    init(up: Finish, down: Finish, radius: CGFloat, held: Bool, travel: CGFloat) {
        self.init(finish: up, radius: radius, pressed: held)
        self.down = down; self.travel = travel
    }

    public var body: some View {
        let outer = RoundedRectangle(cornerRadius: radius + 1, style: .continuous)
        // (colours may be the down face's; places are always `finish`'s)
        let now = pressed ? down ?? finish : finish
        ZStack {
            if let edge = finish.edge { outer.fill((now.edge ?? edge).color).padding(-1).offset(y: down == nil && pressed ? 1 : 2) }
            if let ring = finish.ring { outer.fill((now.ring ?? ring).color).padding(-1) }
            ZStack {
                plate(finish)
                // over the up face, never instead of it: a face half way there lets nothing of the outline through
                if let down { plate(down).opacity(pressed ? 1 : 0) }
            }
            .offset(y: travel)
        }
        .compositingGroup()
        .shadow(color: finish.shadow.color, radius: finish.shadowRadius, y: finish.shadowY)
        .animation(face.animation(.quick, reduceMotion: still), value: down != nil && pressed)
        .animation(face.animation(.quick, reduceMotion: still), value: travel)
    }

    /// The face itself: gradient, brushing and bevel.
    private func plate(_ f: Finish) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return ZStack {
            shape.fill(LinearGradient(stops: f.stops.gradient, startPoint: .top, endPoint: .bottom))
            if let g = f.grain { GrainView(spec: g).clipShape(shape) }
            // the bevel: a light top edge and a dark bottom edge, following the corners
            shape.strokeBorder(f.hi.color, lineWidth: 1)
                .mask(VStack(spacing: 0) { Rectangle().frame(height: radius + 1); Spacer(minLength: 0) })
            shape.strokeBorder(f.lo.color, lineWidth: 1)
                .mask(VStack(spacing: 0) { Spacer(minLength: 0); Rectangle().frame(height: radius + 1) })
        }
    }
}
