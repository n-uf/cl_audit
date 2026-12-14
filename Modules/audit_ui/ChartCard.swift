// A chart module of the usage history: a printed title and note over a recessed screen. Moved here from Sources/StatsView.swift
// as it was (names and pixels kept); the history's own charts and the Overview card are drawn in it.
import cl_ui
import SwiftUI

public struct ChartCard<Content: View>: View {
    let title: String
    let note: String
    var screen = true
    /// The card takes the whole height it is offered (its content is laid out from the top), so its edge is where its neighbours' in a
    /// row of the Dashboard's cards is (CardGrid); with no height offered it is as tall as its content, never taller.
    var fills = false
    @ViewBuilder let content: Content
    @Environment(\.face) private var face

    public init(title: String, note: String, screen: Bool = true, fills: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title; self.note = note; self.screen = screen; self.fills = fills; self.content = content()
    }

    public var body: some View {
        inside
            .padding(14)
            .background(RaisedShape(finish: face.module, radius: face.moduleRadius))
    }

    @ViewBuilder private var inside: some View {
        if fills { column.frame(maxHeight: .infinity, alignment: .top) } else { column }
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Printed(text: title)
                Spacer()
                Text(note).font(.system(size: 11)).foregroundStyle(face.muted)
            }
            if screen { content.padding(10).faceWindow(radius: 6, chart: true) } else { content }
        }
    }
}
