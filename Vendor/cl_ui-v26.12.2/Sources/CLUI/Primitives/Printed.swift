// A printed label on the plate.

import AppKit
import SwiftUI

/// A printed label on the plate: small, spaced capitals. On one line, as wide as it needs; `wraps`: as wide as it is given, on more
/// lines when it must (a card's title in a narrow card).
public struct Printed: View {
    public let text: String
    public var size: CGFloat = 9.5
    public var wraps = false
    @Environment(\.face) private var face
    public init(text: String, size: CGFloat = 9.5, wraps: Bool = false) {
        self.text = text; self.size = size; self.wraps = wraps
    }
    public var body: some View {
        Text(text).font(.system(size: size, weight: .semibold)).tracking(size * 0.16).textCase(.uppercase)
            .foregroundStyle(face.print).lineLimit(wraps ? nil : 1).fixedSize(horizontal: !wraps, vertical: true)
            .labelEdgeWatch(text)
    }
}
