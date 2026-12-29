// A control never moves, grows or shrinks when it, or one beside it, changes state: each change is played on a stage and every watched
// label is compared with where it was, to half a point.

import cl_ui
import SwiftUI

/// The step a change is at; the view it is played in redraws with it.
@MainActor final class Script: ObservableObject { @Published var step = 0 }

/// A change: a control at each of its steps, with a marker beside it and one under it that must stay where they are.
@MainActor public struct Change {
    public let name: String
    let steps: Int
    let view: @MainActor (Int) -> AnyView
    public init<V: View>(_ name: String, steps: Int, @ViewBuilder _ view: @escaping @MainActor (Int) -> V) { self.name = name; self.steps = steps; self.view = { AnyView(view($0)) } }

    private struct Played: View {
        @ObservedObject var script: Script
        let change: Change
        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    change.view(script.step).labelEdgeWatch("[control]")
                    Text("·").labelEdgeWatch("[beside]")
                }
                Text("·").labelEdgeWatch("[under]")
            }
            .padding(10)
        }
    }

    /// The most a frame may differ.
    public static let slack: CGFloat = 0.5

    static func moved(_ a: [LabelFrame], _ b: [LabelFrame]) -> [String] {
        guard a.map(\.label) == b.map(\.label) else { return ["other labels: \(a.map(\.label)) became \(b.map(\.label))"] }
        return zip(a, b).compactMap { x, y in
            let d = [abs(x.frame.minX - y.frame.minX), abs(x.frame.minY - y.frame.minY), abs(x.frame.width - y.frame.width), abs(x.frame.height - y.frame.height)].max() ?? 0
            return d > slack + 0.001 ? "\(x.label) went from \(x.frame) to \(y.frame)" : nil
        }
    }

    /// Plays the change and says what moved, and what never got watched.
    public func faults(_ v: Variant) -> [String] {
        let script = Script()
        let stage = Stage(Played(script: script, change: self), v)
        let start = stage.frames
        var bad = start.count >= 3 ? [] : ["\(name), \(v): nothing is watched"]
        for s in 1..<steps {
            script.step = s
            stage.settle(0.03)
            // (while it moves, and once it has)
            for _ in 0..<2 {
                bad += Self.moved(start, stage.frames).map { "\(name), \(v), step \(s): \($0)" }
                stage.settle(0.14)
            }
        }
        return bad
    }

    private static let moments: [(Bool, SSwitch.Moment)] = [(false, .changing(to: false)), (true, .changing(to: true)), (true, .failing), (false, .failed(why: "It could not be removed, since it is open")), (false, .changing(to: false))]
    private static func dot(_ s: String) -> AnyView { AnyView(Image(systemName: s)) }
    private static func lineFields(_ state: CLControlState) -> AnyView {
        AnyView(SCard(title: "Card") {
            SRow(label: "Name", first: true) { SField(placeholder: "Name", text: .constant("Sample"), width: nil).labelEdgeWatch("[line field]") }
            SRow(label: "Short name") { SField(placeholder: "Short name", text: .constant("S"), width: 60).labelEdgeWatch("[short field]") }
        }
        .controlState(state))
    }
    /// (an `AnyView` like the rest: the conformance of a `some View` from another module may be another actor's, so it can't be a change's own)
    private static func sheet(_ state: CLControlState) -> AnyView { AnyView(Samples.sheet().controlState(state)) }

    public static let all: [Change] = [
        Change("a switch turned", steps: 3) { s in SSwitch(isOn: .constant(s % 2 == 1), on: "shown and alerted", off: "left out") },
        Change("a switch with short words", steps: 3) { s in SSwitch(isOn: .constant(s % 2 == 1), on: "a long phrase that may not fit a narrow column", off: "off", onShort: "on") },
        Change("a slow switch: working, failing, failed", steps: moments.count) { s in SSwitch(isOn: .constant(moments[s].0), on: "shown", off: "hidden", moment: moments[s].1) },
        Change("a slow switch in a card", steps: moments.count) { s in
            SCard(title: "Card") {
                SRow(label: "Slow", first: true) { SSwitch(isOn: .constant(moments[s].0), on: "shown", off: "hidden", moment: moments[s].1) }
                SRow(label: "Next") { SSwitch(isOn: .constant(true), on: "on", off: "off") }
            }
        },
        Change("the lamp key", steps: 4) { s in LEDSwitchKey(on: s == 1 || s == 2, pulse: s == 2 ? FaceTheme.ledOn : nil, failing: s == 3) {} },
        Change("a picker", steps: 3) { s in PillPicker(options: [0, 1, 2], selection: .constant(s), title: { ["Std", "Black", "Silver"][$0] }) },
        Change("a stretched picker", steps: 3) { s in SSegments(options: [0, 1, 2], selection: .constant(s), title: { ["On", "Off", "Auto"][$0] }) },
        Change("a picker of equal segments", steps: 3) { s in
            PillPicker(options: [0, 1, 2], selection: .constant(s), size: 9, segmentWidth: PillPicker<Int>.equalWidth(["Short", "A longer one", "Mid"], size: 9, padding: 8),
                       title: { ["Short", "A longer one", "Mid"][$0] })
        },
        Change("key segments", steps: 3) { s in KeySegments(choices: [.init(id: "0", title: "Option"), .init(id: "1", title: "Command"), .init(id: "2", title: "Other…")], selected: "\(s)") { _ in } },
        Change("tabs", steps: 3) { s in SegTabs(options: [0, 1, 2], selection: .constant(s), title: { ["Chat", "Keys", "Models"][$0] }) },
        Change("page keys", steps: 2) { s in PageKeys(options: [0, 1], selection: .constant(s), title: { ["Dashboard", "Settings"][$0] }) },
        Change("a strip of keys", steps: 3) { s in KeyPicker(options: [0, 1, 2], selection: .constant(s), title: { ["Day", "Week", "Month"][$0] }) },
        Change("chips", steps: 3) { s in WrapChips(items: [("Mornings", s > 0), ("Evenings", s > 1), ("Weekends", s == 0)]) { _ in } },
        Change("faces", steps: 3) { s in FacePicker(chosen: .constant(Face.allCases[s])) },
        Change("tiles", steps: 3) { s in
            TileGrid(tiles: (0..<3).map { .init(id: $0, title: ["Bars", "Twin rings", "Number and week bar"][$0], picture: dot("circle")) }, selected: s) { _ in }
        },
        Change("swatches", steps: 3) { s in SwatchRow(swatches: (0..<3).map { .init(id: $0, title: "\($0)", color: .orange) }, selected: s, none: "None") { _ in } },
        Change("a pair of pictures", steps: 2) { s in DotChoice(options: [.init(id: 0, title: "none", picture: dot("app")), .init(id: 1, title: "while open", picture: dot("app.badge"))], selection: .constant(s)) },
        Change("a profile tile", steps: 2) { s in TileKey(selected: s == 1) { TileText(title: "Personal", sub: "signed in") } },
        // (the style, the letters, the marker and the muting change; the badge keeps its place)
        Change("a badge", steps: Samples.badges.count) { s in Samples.badge(Samples.badges[s]) },
        Change("the stepper", steps: 3) { s in ValueStepper(text: ["5 min", "30 min", "1 hour"][s], values: ["5 min", "30 min", "1 hour"], down: {}, up: {}) },
        Change("a check that ends", steps: 3) { s in DoctorRow(label: "The helper", status: [.checking, .ok, .problem][s], detail: "Looked at just now", first: true) },
        Change("numbers that get old", steps: 3) { s in UsageMeterBar(UsageMeterValue(name: "Week", percent: [40, 96, 40][s], tone: s == 1 ? .crimson : .green, stale: s == 2), style: .segments(12), height: 9) },
        Change("an age", steps: 3) { s in StaleAgeBadge(age: ["59m", "1h", "12d"][s]) },
        Change("a field", steps: 3) { s in WellField(placeholder: "Name", text: .constant(["", "Sample", "A longer sample"][s]), takesFocus: false, cursor: s == 1 ? .snapshotCaret : .snapshot) },
        Change("a line field that gets the focus and gives it back", steps: 3) { s in lineFields(s == 1 ? .focused : .idle) },
        // every control on the sheet, from state to state
        Change("the pointer, a press, the focus, unavailable", steps: CLControlState.allCases.count) { s in sheet(CLControlState.allCases[s]) },
    ]
}

// MARK: - A switch really turned

/// A slow switch pressed as a person presses it: it works for a while and then fails, and nothing moves from start to end.
@MainActor public enum LiveSwitch {
    private struct Row: View {
        @State private var on = false
        var body: some View {
            SCard(title: "Card") {
                SRow(label: "Slow", first: true) {
                    SSwitch(isOn: $on, on: "shown", off: "hidden", progress: { _, since in Date().timeIntervalSince(since) < 1 ? .working : .failed("It could not be shown") })
                }
                SRow(label: "Next") { Text("·").labelEdgeWatch("[next]") }
            }
        }
    }

    public static func faults(_ v: Variant) -> [String] {
        let stage = Stage(Row(), v), start = stage.frames
        func key() -> Stage.Element? { stage.elements.first { $0.label == "Slow" && $0.role != "AXStaticText" } }
        guard start.contains(where: { $0.label == "[next]" }) else { return ["the slow switch's row isn't watched"] }
        guard let switchKey = key() else { return ["no switch called \"Slow\" to press"] }
        let press = NSSelectorFromString("accessibilityPerformPress")
        guard switchKey.object.responds(to: press) else { return ["the switch can't be pressed by a screen reader"] }
        switchKey.object.perform(press)
        var bad: Set<String> = [], polled: [String] = []
        func look(_ until: Date, orBack: Bool) {
            while Date() < until, !(orBack && turns(polled) == there) {
                stage.settle(0.05)
                bad.formUnion(Change.moved(start, stage.frames).map { "a slow switch, pressed, \(v): \($0)" })
                if let k = key() { polled.append(k.value) }
            }
        }
        // it takes some two seconds, on a busy machine many more; then a little longer, for what moves late (the reason fading in)
        look(Date().addingTimeInterval(deadline), orBack: true)
        look(Date().addingTimeInterval(0.8), orBack: false)
        // it went on and came back; anything else, and the press did nothing and this proves nothing
        if switchKey.value != "0" || turns(polled) != there { bad.insert("the pressed switch said \(switchKey.value), then \(turns(polled)): it should go on and come back") }
        return bad.sorted()
    }

    /// The longest a switch may take to go on and come back.
    static let deadline: TimeInterval = 15
    static let there = ["1", "0"]

    /// What a pressed switch said, look after look, as the turns it took. The looks before it first says it is on show only that the
    /// press hasn't come through yet: they are no turn. One that never goes on took none.
    public static func turns(_ polled: [String]) -> [String] {
        polled.drop { $0 == "0" }.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
    }
}
