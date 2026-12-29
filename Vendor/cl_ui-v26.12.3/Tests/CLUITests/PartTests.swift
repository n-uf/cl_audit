// The parts with a rule of their own: the flow layout, the meter's numbers, and movement in SwiftUI's terms.

@testable import CLUI
import CLUIAudit
import SwiftUI
import XCTest

@MainActor final class PartTests: XCTestCase {
    private func box(_ w: CGFloat, _ h: CGFloat = 10) -> CGSize { CGSize(width: w, height: h) }

    func testTheFlowBreaksWhereTheWidthRunsOut() {
        let f = WrapFlowLayout(spacing: 5)
        XCTAssertEqual(f.lines([box(40), box(40), box(40)], width: 85).map(\.items), [[0, 1], [2]])
        XCTAssertEqual(f.lines([box(40), box(40), box(40)], width: 84).map(\.items), [[0], [1], [2]])
        XCTAssertEqual(f.lines([box(200), box(10)], width: 50).map(\.items), [[0], [1]])
        XCTAssertEqual(f.lines([], width: 50), [])
        // what an item spills counts for where the line breaks, not for its width
        let spilled = f.lines([box(40), box(40)], spills: [0, 30], width: 85)
        XCTAssertEqual(spilled.map(\.items), [[0], [1]])
        XCTAssertEqual(spilled[1].width, 40); XCTAssertEqual(spilled[1].reach, 70)
        XCTAssertEqual(WrapFlowLayout(spacing: 5, firstOwnLine: true).lines([box(10), box(10), box(10)], width: 500).map(\.items), [[0], [1, 2]])
    }

    func testTheFlowKeepsEveryItemAndItsOrderAtAnyWidth() {
        let sizes: [CGSize] = (0..<30).map { (i: Int) -> CGSize in CGSize(width: 7 + (i * 37) % 60, height: 8 + i % 5) }
        let f = WrapFlowLayout(spacing: 4)
        // (from the widest item up: one wider than the width makes the layout wider, below)
        for w in stride(from: CGFloat(66), through: 700, by: 13) {
            let ls: [WrapFlowLayout.Line] = f.lines(sizes, width: w)
            XCTAssertEqual(ls.flatMap(\.items), Array(0..<30))
            for l in ls where l.items.count > 1 { XCTAssertLessThanOrEqual(l.width, w + 0.01) }
            // given back the width it measured, it breaks where it did
            XCTAssertEqual(f.lines(sizes, width: max(ls.map(\.reach).max() ?? 0, 0)).map(\.items), ls.map(\.items))
        }
    }

    /// What a view answers when it is offered a width, as a layout round it hears it.
    private func size<V: View>(_ view: V, offered width: CGFloat?) -> CGSize {
        let said = Said()
        _ = NSHostingView(rootView: Asker(width: width, said: said) { view }).fittingSize
        return said.size
    }
    private func chip(_ w: CGFloat) -> some View { Color.clear.frame(width: w, height: 10) }

    func testTheFlowSaysHowNarrowItGets() {
        let flow = WrapFlowLayout(spacing: 8) { chip(40); chip(120); chip(50); chip(50) }
        XCTAssertEqual(size(flow, offered: nil), CGSize(width: 284, height: 10))
        // offered nothing it is as wide as its widest item, and as tall as its lines are at that width
        XCTAssertEqual(size(flow, offered: 0), CGSize(width: 120, height: 46))
        // an item wider than the offer: the same, never the offer
        XCTAssertEqual(size(flow, offered: 100), CGSize(width: 120, height: 46))
        XCTAssertEqual(size(flow, offered: 120), CGSize(width: 120, height: 46))
        XCTAssertEqual(size(WrapFlowLayout(spacing: 8, firstOwnLine: true) { chip(120); chip(50) }, offered: 100), CGSize(width: 120, height: 28))
        XCTAssertEqual(size(WrapFlowLayout(spacing: 8, firstOwnLine: true) { chip(20); chip(50) }, offered: 100), CGSize(width: 100, height: 28))
        // an item that wraps itself takes the offer
        let words = size(WrapFlowLayout(spacing: 8) { Text("Words enough for more than one line at this width") }, offered: 100)
        XCTAssertLessThanOrEqual(words.width, 100); XCTAssertGreaterThan(words.height, 20)
    }

    /// A settings row asks its control how narrow it gets: chips too wide for the room beside the label go under it, others stay.
    func testAFlowTooWideForItsRowGoesUnderTheLabel() throws {
        func places(chips: CGFloat, card: CGFloat) throws -> (label: CGRect, chip: CGRect) {
            let stage = Stage(SCard(title: "Card") {
                SRow(label: "When", first: true) {
                    WrapFlowLayout(spacing: 6) { ForEach(0..<3, id: \.self) { i in self.chip(chips).labelEdgeWatch("chip \(i)") } }
                }
            }, Variant(width: card))
            XCTAssertEqual(stage.cut, [])
            return (try XCTUnwrap(stage.frames.first { $0.label == "When" }).frame, try XCTUnwrap(stage.frames.first { $0.label == "chip 0" }).frame)
        }
        for card in [CGFloat(320), 340] {
            let wide = try places(chips: 170, card: card)
            XCTAssertGreaterThanOrEqual(wide.chip.minY, wide.label.maxY); XCTAssertEqual(wide.chip.minX, wide.label.minX, accuracy: 0.5)
            let narrow = try places(chips: 50, card: card)
            XCTAssertGreaterThanOrEqual(narrow.chip.minX, narrow.label.minX + SRow<EmptyView>.labelWidth); XCTAssertLessThan(narrow.chip.minY, narrow.label.maxY)
        }
        let roomy = try places(chips: 170, card: 460)
        XCTAssertGreaterThanOrEqual(roomy.chip.minX, roomy.label.minX + SRow<EmptyView>.labelWidth)
    }

    func testAMeterNeverReadsAsNothingNorPastItsEnd() {
        func lit(_ p: Double?) -> Int { UsageMeterValue(name: "w", percent: p, tone: .green).lit(of: 12) }
        XCTAssertEqual([lit(nil), lit(0), lit(0.4), lit(50), lit(100), lit(140), lit(-3)], [0, 0, 1, 6, 12, 12, 0])
        XCTAssertEqual(UsageMeterValue(name: "Week", percent: 38, tone: .green, stale: true, elapsed: 31).spoken, "38%, old numbers, 31% of the window gone")
        XCTAssertEqual(ElapsedTick.x(0, in: 100), 0.75); XCTAssertEqual(ElapsedTick.x(100, in: 100), 99.25)
        XCTAssertEqual(PaceTick.x(0, in: 100), 1); XCTAssertEqual(PaceTick.x(50, in: 100), 50); XCTAssertEqual(PaceTick.x(140, in: 100), 99)
        // a bar with no width yet: the tick at its start, never before it
        XCTAssertEqual(ElapsedTick.x(50, in: 0), 0.75); XCTAssertEqual(PaceTick.x(50, in: 0), 1)
    }

    func testANumberThatIsNoneIsNeitherDrawnNorSaid() {
        for x in [Double.nan, .infinity, -.infinity] {
            let v = UsageMeterValue(name: "Week", percent: x, tone: .green, elapsed: x)
            XCTAssertEqual(v.spoken, "no number"); XCTAssertEqual(v.share, 0); XCTAssertEqual(v.lit(of: 12), 0)
            XCTAssertEqual(ElapsedTick.x(x, in: 100), 0.75)
            // (drawn: a trap in the numbers or a frame of no size would end the test here)
            let stage = Stage(VStack {
                UsageMeterBar(v); UsageMeterBar(v, style: .segments(12)); PaceBar(elapsed: x).overlay { PaceTick(projected: x, barHeight: 3, over: false) }
            }, Variant())
            XCTAssertNotNil(stage.png())
            XCTAssertEqual(PaceBar(elapsed: x).spoken, "no number")
        }
        XCTAssertEqual(PaceBar(elapsed: 30.6).spoken, "31% of the window gone")
        XCTAssertEqual(UsageMeterValue(name: "Week", percent: 1e300, tone: .green).spoken, "no number")
        // endless is past the end; what is no number is nowhere
        XCTAssertEqual(PaceTick.position(.infinity), 1); XCTAssertEqual(PaceTick.position(.nan), 0)
    }

    func testMovementFollowsReduceMotion() {
        XCTAssertNil(FaceTheme.std.animation(.quick, reduceMotion: true))
        XCTAssertNotNil(FaceTheme.std.animation(.quick, reduceMotion: false))
    }

    func testColoursGoToSwiftUIAndBack() {
        for t in LevelTone.allCases {
            let c = LevelPalette.color(t).inSRGB, back = TokenColor(LevelPalette.color(t).color)
            XCTAssertEqual(c.red, back.red, accuracy: 0.01); XCTAssertEqual(c.green, back.green, accuracy: 0.01); XCTAssertEqual(c.blue, back.blue, accuracy: 0.01)
        }
        var t = FaceTheme.std
        t.text = .hex(0x123456)
        XCTAssertEqual(t.ink.text.red, Double(0x12) / 255, accuracy: 0.002)
    }

    func testASecureFieldShowsDots() { XCTAssertEqual(WellField.dots("abc"), "•••") }

    func testTheStaleIconIsAPictureWithWords() {
        let i = StaleIcon.image(description: "Old numbers")
        XCTAssertFalse(i.isTemplate); XCTAssertEqual(i.accessibilityDescription, "Old numbers"); XCTAssertEqual(i.size, NSSize(width: 16, height: 16))
    }

    func testTheStaleIconsMarkIsReadOnItsAmber() throws {
        for light in [false, true] { for hc in [false, true] {
            XCTAssertGreaterThanOrEqual(StaleIcon.markColor(light: light).contrast(on: StaleIcon.amber(light: light, highContrast: hc)), 4.5)
        } }
        // the middle of the mark's stroke, in the colour asked for
        func ink(_ i: NSImage) throws -> NSColor {
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            i.draw(in: NSRect(x: 0, y: 0, width: 16, height: 16))
            return try XCTUnwrap(rep.colorAt(x: 8, y: 7))
        }
        let dark = try ink(StaleIcon.image(description: "d")), white = try ink(StaleIcon.image(amber: StaleIcon.amber(light: true), mark: .white, description: "d"))
        XCTAssertLessThan(dark.brightnessComponent, 0.35); XCTAssertGreaterThan(white.redComponent, 0.8); XCTAssertGreaterThan(white.blueComponent, 0.7)
    }
}

private final class Said: @unchecked Sendable { var size = CGSize.zero }

/// A layout that offers its one view a width and keeps the answer.
private struct Asker: Layout {
    let width: CGFloat?
    let said: Said
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        said.size = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        return said.size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { subviews[0].place(at: bounds.origin, proposal: proposal) }
}
