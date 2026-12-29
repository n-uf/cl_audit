// The bench's audits as assertions: every control, in every face, contrast, state and width. And each audit proved: it finds a fault
// planted for it.

import cl_ui
import CLUIAudit
import SwiftUI
import XCTest

@MainActor final class BenchTests: XCTestCase {
    func testEveryLookCutsNoLabelAndNamesEveryControl() {
        XCTAssertEqual(Variant.all.count, 3 * 2 * 5 * 4)
        for v in Variant.all {
            let stage = Stage(Samples.sheet(), v)
            XCTAssertEqual(Audits.cutLabels(stage, v), [])
            XCTAssertEqual(Audits.accessibility(stage, v), [])
        }
    }

    func testNothingMovesWhenAStateChanges() {
        for v in [Variant(width: 460), Variant(face: .black, width: 372), Variant(face: .silver, highContrast: true, width: 340)] {
            for c in Change.all { XCTAssertEqual(c.faults(v), []) }
        }
    }

    func testASlowSwitchReallyPressedMovesNothing() { XCTAssertEqual(LiveSwitch.faults(Variant()), []) }

    /// Looks before the press comes through are no turn; a press that does nothing, or a switch that stays on, is still told.
    func testASlowSwitchsTurnsAreCountedFromWhenItGoesOn() {
        XCTAssertEqual(LiveSwitch.turns(["0", "0", "1", "1", "0", "0"]), ["1", "0"])
        XCTAssertEqual(LiveSwitch.turns(["1", "0"]), ["1", "0"])
        XCTAssertEqual(LiveSwitch.turns(["0", "0"]), [])
        XCTAssertEqual(LiveSwitch.turns(["0", "1", "1"]), ["1"])
        XCTAssertEqual(LiveSwitch.turns(["1", "0", "1"]), ["1", "0", "1"])
    }

    func testIncreasedContrastReachesAA() { for f in Face.allCases { XCTAssertEqual(Audits.contrast(f), []) } }

    // MARK: The audits see a fault

    func testAPlantedCutIsFound() {
        let wide = Stage(PillPicker(options: [1, 2, 3], selection: .constant(1), title: { _ in "A long title in a segment" }), Variant(width: 320))
        XCTAssertTrue(wide.cut.contains { $0.reason == "it runs past the edge" }, "\(wide.cut)")
        let narrow = Stage(PillPicker(options: [1, 2], selection: .constant(1), segmentWidth: 40, title: { _ in "Too long" }), Variant())
        XCTAssertTrue(narrow.cut.contains { $0.reason == "it is wider than its place" }, "\(narrow.cut)")
        let word = Stage(ColumnHead(text: "Notifications").frame(width: 60), Variant())
        XCTAssertTrue(word.cut.contains { $0.reason.contains("is broken") }, "\(word.cut)")
        let line = Stage(Text("Two words and more of them").lineLimit(1).frame(width: 60, alignment: .leading).cutLabelWatch("Two words and more of them", font: .body), Variant())
        XCTAssertTrue(line.cut.contains { $0.reason == "a line is lost" }, "\(line.cut)")
    }

    func testAPlantedNamelessControlIsFound() {
        let v = Variant(), stage = Stage(Button {} label: { Circle().frame(width: 10, height: 10) }.buttonStyle(.plain), v)
        XCTAssertTrue(Audits.accessibility(stage, v).contains { $0.contains("with no label") })
    }

    func testAPlantedMoveIsFound() {
        let jumps = Change("a label that gets wider", steps: 2) { s in Text(s == 0 ? "On" : "Off, and more").labelEdgeWatch("word") }
        XCTAssertFalse(jumps.faults(Variant()).isEmpty)
        let hair = Change("a move of 0.8 pt", steps: 2) { s in Text("On").padding(.leading, s == 0 ? 0 : 0.8) }
        XCTAssertFalse(hair.faults(Variant()).isEmpty)
    }

    /// The contrast rules are strong enough to refuse the faces as they are without Increased Contrast.
    func testTheNormalFacesWouldNotPass() {
        for f in Face.allCases { XCTAssertFalse(Audits.contrast(FaceTheme.of(f)).isEmpty, f.rawValue) }
    }
}
