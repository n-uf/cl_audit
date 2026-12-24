// What only a drawn view shows: the focus ring, asked for and with a focus really had, and what lies behind a window or a panel.

import CLUI
import CLUIAudit
import SwiftUI
import XCTest

@MainActor final class RenderTests: XCTestCase {
    /// The picture of a stage, read by points from its top left.
    private struct Picture {
        let rep: NSBitmapImageRep
        let scale: CGFloat
        @MainActor init(_ s: Stage) throws {
            rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(s.png())))
            scale = CGFloat(rep.pixelsWide) / s.host.bounds.width
        }
        func at(_ x: CGFloat, _ y: CGFloat) throws -> NSColor { try XCTUnwrap(rep.colorAt(x: Int(x * scale), y: Int(y * scale))) }
    }

    private func apart(_ p: NSColor, _ q: NSColor) -> CGFloat {
        abs(p.redComponent - q.redComponent) + abs(p.greenComponent - q.greenComponent) + abs(p.blueComponent - q.blueComponent)
    }

    // MARK: The focus ring

    /// How much the place of the ring, 2 pt outside the frame (and `room` further) halfway down each side, changed from one stage to the
    /// other: the least of the two sides. Nothing else is drawn there.
    private func ring(_ a: Stage, _ b: Stage, room: CGFloat = 0) throws -> CGFloat {
        let f = try XCTUnwrap(a.frames.first { $0.label == "[control]" }).frame.insetBy(dx: -room, dy: 0), p = try Picture(a), q = try Picture(b)
        return try [f.minX - 2, f.maxX + 1.5].map { x in apart(try p.at(x, f.midY), try q.at(x, f.midY)) }.min() ?? 0
    }

    private var field: some View { SField(placeholder: "Name", text: .constant("Sample"), width: 120).labelEdgeWatch("[control]").padding(12) }

    func testALineFieldShowsItsFocusAndStaysWhereItIs() throws {
        for f in Face.allCases { for hc in [false, true] {
            let idle = Stage(field, Variant(face: f, highContrast: hc, state: .idle, width: 200)), lit = Stage(field, Variant(face: f, highContrast: hc, state: .focused, width: 200))
            XCTAssertGreaterThan(try ring(idle, lit, room: 3), 0.5, "\(f), contrast \(hc)")
            XCTAssertEqual(idle.frames, lit.frames); XCTAssertEqual(lit.cut, [])
        } }
    }

    /// The field really has the focus: no state is asked for.
    func testALineFieldShowsTheKeyboardsFocus() throws {
        let without = Stage(field.controlState(nil), Variant(width: 200)), with = Stage(field.controlState(nil), Variant(width: 200))
        func find(_ v: NSView) -> NSTextField? { (v as? NSTextField) ?? v.subviews.lazy.compactMap(find).first }
        XCTAssertTrue(with.window.makeFirstResponder(try XCTUnwrap(find(with.host))))
        with.settle(0.4)
        XCTAssertGreaterThan(try ring(without, with, room: 3), 0.5)
        XCTAssertEqual(without.frames, with.frames)
    }

    private struct Holder: View {
        let has: Bool
        @FocusState private var focused: Bool
        var body: some View {
            TileKey(selected: false) { TileText(title: "Personal", sub: "signed in") }.labelEdgeWatch("[control]").padding(12)
                .focusable().focused($focused).onAppear { focused = has }
        }
    }

    /// A tile is a button's label and never has the focus itself: it shows the focus of what it is inside. (A plain focusable view stands
    /// in for the button, which takes the focus only while the person has keyboard navigation on.)
    func testATileShowsTheFocusOfWhatItIsInside() throws {
        let without = Stage(Holder(has: false).controlState(nil), Variant(width: 200)), with = Stage(Holder(has: true).controlState(nil), Variant(width: 200))
        without.settle(0.4); with.settle(0.4)
        XCTAssertGreaterThan(try ring(without, with), 0.5)
    }

    // MARK: Behind a window and a panel

    /// Both run on this macOS, in every face and contrast, and leave what they are behind where it was. The system draws a window's
    /// background and a panel's glass itself, never into a picture taken offscreen; what cl_ui draws, Increased Contrast's plate, is looked at.
    func testAWindowsAndAPanelsChromeAreDrawn() throws {
        let words = Text("Words").labelEdgeWatch("[words]").padding(20)
        for f in Face.allCases { for hc in [false, true] {
            let v = Variant(face: f, highContrast: hc, width: 200), plain = Stage(words, v)
            let window = Stage(words.clWindowChrome(.window), v), panel = Stage(words.clWindowChrome(.panel(radius: 8)), v)
            for s in [window, panel] {
                XCTAssertEqual(s.frames.count, 1); XCTAssertEqual(s.frames, plain.frames, "\(v)"); XCTAssertEqual(s.cut, [])
                _ = try Picture(s)
            }
            guard hc else { continue }
            // the plate's outline down its left side, against the plate inside it
            let p = try Picture(panel), middle = panel.host.bounds.midY
            XCTAssertGreaterThan(apart(try p.at(0.5, middle), try p.at(8, middle)), 0.3, "\(v)")
        } }
    }
}
