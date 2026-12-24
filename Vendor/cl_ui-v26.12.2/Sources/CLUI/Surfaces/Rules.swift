// Engraved lines: across a plate, and upright between groups of keys.

import AppKit
import SwiftUI

/// An engraved line: a dark line with a light lip under it.
public struct EngravedRule: View {
    public var dark: Color? = nil
    @Environment(\.face) private var face
    public init(dark: Color? = nil) {
        self.dark = dark
    }
    public var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(face.highContrast ? face.rule : dark ?? face.rule).frame(height: 1)
            Rectangle().fill(face.ruleHi).frame(height: 1)
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }
}

/// A thin engraved upright line between groups of keys in a strip.
public struct StripDivider: View {
    @Environment(\.face) private var face
    public init() {}
    public var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(face.highContrast ? face.hairline : face.light ? Color.black(0.28) : Color.black(0.5)).frame(width: 1)
            Rectangle().fill(face.highContrast ? Color.clear : face.light ? Color.white(0.5) : Color.white(0.07)).frame(width: 1)
        }
        .padding(.vertical, 2).padding(.horizontal, 3)
        .accessibilityHidden(true)
    }
}
