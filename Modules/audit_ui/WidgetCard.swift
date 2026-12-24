// audit_ui · Settings ▸ General ▸ Widget: the widget's look, built like the Dashboard cards card beside it. First how the limits
// are drawn, with the widget right under it (the real one, the app hands it in with your profiles), then the
// plate and the layout in the same strips, then switches for what it shows.
import CLUI
import SwiftUI

/// The widget's look as the card shows it: each choice an id of the options beside it.
public struct WidgetLookValue: Equatable {
    public var designs: [ChoiceOption]
    public var design: String
    /// How the look draws time gone; nil: it doesn't.
    public var timeGone: String?
    public var timeGones: [ChoiceOption]
    public var plates: [ChoiceOption]
    public var plate: String
    /// The plate is the Mac's own widget background; else `light`: it is a light one.
    public var system: Bool
    public var light: Bool

    public init(designs: [ChoiceOption], design: String, timeGone: String?, timeGones: [ChoiceOption], plates: [ChoiceOption], plate: String,
                system: Bool, light: Bool) {
        self.designs = designs; self.design = design; self.timeGone = timeGone; self.timeGones = timeGones
        self.plates = plates; self.plate = plate; self.system = system; self.light = light
    }
}

public struct WidgetCard<Content: View, Plate: View>: View {
    /// What was picked.
    public enum Pick: Equatable { case design(String), timeGone(String), plate(String) }

    /// The app's profiles as the widget reads them, kept as long as the card.
    @StateObject private var owner: LiveOwner
    @ObservedObject var live: LiveValue<WidgetLookValue>
    let pick: (Pick) -> Void
    /// The medium widget with your profiles, and its plate, as they are now.
    let content: (LiveOwner) -> Content
    let plate: () -> Plate
    @Environment(\.face) private var face

    public init(owner: @autoclosure @escaping () -> LiveOwner, live: LiveValue<WidgetLookValue>, pick: @escaping (Pick) -> Void,
                @ViewBuilder content: @escaping (LiveOwner) -> Content, @ViewBuilder plate: @escaping () -> Plate) {
        self._owner = StateObject(wrappedValue: owner()); self.live = live; self.pick = pick; self.content = content; self.plate = plate
    }

    private func binding(_ id: String, _ picked: @escaping (String) -> Pick) -> Binding<String> {
        Binding(get: { id }, set: { v in withAnimation(.easeOut(duration: 0.15)) { pick(picked(v)) } })
    }
    private func title(_ options: [ChoiceOption]) -> (String) -> String { { id in options.first { $0.id == id }?.title ?? "" } }

    public var body: some View {
        let look = live.value
        SCard(title: "Widget", info: "The \"Claude usage\" widget for the desktop or Notification Center: click the date in the menu bar, then Edit Widgets. It comes in three sizes and fits itself to them: one or two profiles get large limits with their reset times (the large size adds the next resets), more profiles a row each. Fable's limit shows for the profiles whose settings say so.") {
            SRow(label: "Limits as", first: true, stacked: true) {
                // the keys and, under them, the medium widget as it will look (the look follows the keys)
                SLooks(options: look.designs.map(\.id), selection: binding(look.design) { .design($0) }, title: title(look.designs)) { _ in
                    ViewThatFits(in: .horizontal) {
                        preview(look)
                        preview(look).scaleEffect(0.78).frame(width: 364 * 0.78, height: 170 * 0.78)
                    }
                }
            }
            // right under the look picker, only while the look draws time gone
            if let timeGone = look.timeGone {
                TimeGoneRow(options: look.timeGones.map(\.id), selection: binding(timeGone) { .timeGone($0) }, title: title(look.timeGones))
            }
            // under its label, like Limits as: four keys don't fit beside a label in a narrow column
            SRow(label: "Look", info: "System: the Mac's own widget background, light or dark, tinted like the other widgets. Std, Black and Silver: cl_audit's faces, as in this window.", stacked: true) {
                PillPicker(options: look.plates.map(\.id), selection: binding(look.plate) { .plate($0) }, compact: true, fill: true, title: title(look.plates))
            }
        }
    }

    /// The medium widget with your profiles, on its plate, as macOS shows it.
    private func preview(_ look: WidgetLookValue) -> some View {
        content(owner)
            .padding(14)
            .frame(width: 364, height: 170)
            .background {
                if look.system { (face.light ? Color(white: 0.96) : Color(white: 0.16)) } else { plate() }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(face.light ? 0 : 0.08)))
            .environment(\.colorScheme, look.system ? (face.light ? .light : .dark) : look.light ? .light : .dark)
            .frame(maxWidth: .infinity)
    }
}
