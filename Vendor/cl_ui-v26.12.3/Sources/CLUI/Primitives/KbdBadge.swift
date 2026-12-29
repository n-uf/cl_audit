// A key named in words ("⌘K"), as a small cap.

import SwiftUI

public struct KbdBadge: View {
    public let text: String
    @Environment(\.face) private var face
    public init(text: String) { self.text = text }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: RadiusScale.field, style: .continuous)
        Text(text).font(.system(size: TypeScale.caption.size, design: .monospaced))
            .foregroundStyle(face.active ? face.muted : .secondary)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(shape.fill(face.light && face.active ? Color.black(0.07) : Color.primary.opacity(0.08)))
            .overlay { if face.highContrast { shape.strokeBorder(face.hairline, lineWidth: 1) } }
            .labelEdgeWatch(text)
    }
}
