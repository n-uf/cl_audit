// A chart module of the usage history: a printed title and note over a recessed screen. Moved here from Sources/StatsView.swift
// as it was (names and pixels kept); the history's own charts and the Overview card are drawn in it.
import cl_ui
import SwiftUI

public struct ChartCard<Content: View>: View {
    let title: String
    let note: String
    var screen = true
    @ViewBuilder let content: Content
    @Environment(\.face) private var face

    public init(title: String, note: String, screen: Bool = true, @ViewBuilder content: () -> Content) {
        self.title = title; self.note = note; self.screen = screen; self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Printed(text: title)
                Spacer()
                Text(note).font(.system(size: 11)).foregroundStyle(face.muted)
            }
            if screen { content.padding(10).faceWindow(radius: 6, chart: true) } else { content }
        }
        .padding(14)
        .background(RaisedShape(finish: face.module, radius: face.moduleRadius))
    }
}
