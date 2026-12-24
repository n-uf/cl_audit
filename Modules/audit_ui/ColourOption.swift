// audit_ui · a colour to pick for a profile, and the row of them.
import AppKit
import CLUI
import SwiftUI

/// One colour by its id, or several round the circle (a colour that follows something: by usage).
public struct ColourOption: Equatable, Identifiable {
    public let id: String, title: String, colors: [NSColor]
    public init(id: String, title: String, colors: [NSColor]) { self.id = id; self.title = title; self.colors = colors }
}

extension SwatchRow where ID == String {
    /// `none`: the crossed circle first, with its words.
    init(options: [ColourOption], selected: String?, none: String? = nil, pick: @escaping (String?) -> Void) {
        self.init(swatches: options.map { Swatch(id: $0.id, title: $0.title, colors: $0.colors.map { TokenColor($0).color }) }, selected: selected, none: none, pick: pick)
    }
}
