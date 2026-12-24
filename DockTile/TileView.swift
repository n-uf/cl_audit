// The view a Dock tile is drawn in: AppKit's own, for the Dock tile plug-in (Plugin.swift) and the program of every Dock icon app
// (IconHost/), which take no SwiftUI. What it draws is Painter's (Sources/Painter.swift).
import AppKit

final class TileView: NSView {
    var model: TileModel { didSet { needsDisplay = true } }
    init(model: TileModel) { self.model = model; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) { Painter.draw(model, in: bounds) }
}
