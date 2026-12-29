// The window's chassis, and the module and window backgrounds of a card.

import AppKit
import SwiftUI

extension View {
    /// A module: the raised plate of a card.
    public func module(padding: CGFloat = 14) -> some View { modifier(ModuleBackground(pad: padding)) }

    /// A content window: a recess in a module.
    public func faceWindow(radius: CGFloat = 6, chart: Bool = false) -> some View { modifier(WindowBackground(radius: radius, chart: chart)) }
}

private struct ModuleBackground: ViewModifier {
    let pad: CGFloat
    @Environment(\.face) private var face
    func body(content: Content) -> some View {
        content.padding(pad).background(RaisedShape(finish: face.module, radius: face.moduleRadius))
    }
}

private struct WindowBackground: ViewModifier {
    let radius: CGFloat
    let chart: Bool
    @Environment(\.face) private var face
    func body(content: Content) -> some View {
        content.background(WellShape(well: chart ? face.chart : face.win, radius: radius))
    }
}

/// The window's chassis, filling it under the title bar.
public struct ChassisBackground: View {
    @Environment(\.face) private var face
    public init() {}
    public var body: some View {
        ZStack {
            LinearGradient(stops: face.chassis.stops.gradient, startPoint: .top, endPoint: .bottom)
            if let g = face.chassis.grain { GrainView(spec: g) }
        }
        .ignoresSafeArea()
    }
}
