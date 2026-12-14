// audit_ui · the name under a choice tile (the icon choices, the App icon designs): drawn whole, on two lines when it must, and the
// same height whichever tile is chosen. The chosen tile's name is semibold and wider than the others', so a hidden semibold copy
// decides the wrapping and the height for all of them; the name itself is drawn over it in its own weight. Never shrunk or cut.
import cl_ui
import SwiftUI

public struct TileName: View {
    public let title: String
    public let chosen: Bool
    public var size: CGFloat = 10
    @Environment(\.face) private var face

    public init(title: String, chosen: Bool, size: CGFloat = 10) {
        self.title = title; self.chosen = chosen; self.size = size
    }

    public var body: some View {
        let semibold = Font.system(size: size, weight: .semibold)
        Text(title).font(semibold).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .hidden()
            .overlay(alignment: .top) {
                Text(title).font(.system(size: size, weight: chosen ? .semibold : .regular)).multilineTextAlignment(.center)
                    .foregroundStyle(chosen ? face.text : face.muted)
            }
            .frame(maxWidth: .infinity)
            .cutLabelWatch(title, font: semibold)
    }
}
