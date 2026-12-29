// Finding a cut label: labels measure themselves, for checks only.

import AppKit
import SwiftUI

/// A label drawn so that part of it can't be read: a line lost (a one-line limit, too little height), a word broken across lines, a
/// title wider than its place, or one that runs past the edge of what holds it. Nothing here is ever drawn; it is reported through
/// `CutLabelsKey` for a check to read.
public struct CutLabel: Hashable, CustomStringConvertible, Sendable {
    public let label: String
    /// The width the label was given.
    public let width: CGFloat
    public let reason: String
    public var description: String { "\"\(label)\" at \(Int(width.rounded())) pt: \(reason)" }
}

/// Every cut label below a view (see `View.cutLabelWatch`, `View.collectingCutLabels`).
public struct CutLabelsKey: PreferenceKey {
    public static let defaultValue: [CutLabel] = []
    public static func reduce(value: inout [CutLabel], nextValue: () -> [CutLabel]) { value += nextValue() }
}

/// Where a watched label is drawn, in the space of the view that collects.
public struct LabelFrame: Hashable, Sendable {
    public let label: String
    public let frame: CGRect
}

private struct LabelFramesKey: PreferenceKey {
    static let defaultValue: [LabelFrame] = []
    static func reduce(value: inout [LabelFrame], nextValue: () -> [LabelFrame]) { value += nextValue() }
}

private struct LabelPlace { let label: String; let bounds: Anchor<CGRect> }
private struct LabelPlacesKey: PreferenceKey {
    static var defaultValue: [LabelPlace] { [] }
    static func reduce(value: inout [LabelPlace], nextValue: () -> [LabelPlace]) { value += nextValue() }
}

private struct ReportsCutLabelsKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// A check sets it (`View.collectingCutLabels`) so labels measure themselves; off in the apps, where nothing is measured.
    public var reportsCutLabels: Bool {
        get { self[ReportsCutLabelsKey.self] }
        set { self[ReportsCutLabelsKey.self] = newValue }
    }
}

private struct CutLabelWatch: ViewModifier {
    enum Way { case wrapping, oneLine, edgeOnly }
    let text: String
    var font: Font = .body
    var reserve: CGFloat = 0
    var tracking: CGFloat = 0
    var uppercase = false
    let way: Way
    @Environment(\.reportsCutLabels) private var on
    /// Only floating-point noise: the hidden copies are laid out in exactly the width the label was offered.
    private static var noise: CGFloat { 0.01 }

    func body(content: Content) -> some View {
        if on {
            content.background { if way != .edgeOnly { probe } }
                .anchorPreference(key: LabelPlacesKey.self, value: .bounds) { [LabelPlace(label: text, bounds: $0)] }
        } else {
            content
        }
    }

    private func copy(_ s: String) -> Text { Text(uppercase ? s.uppercased() : s).font(font).tracking(tracking) }

    private func report(_ bad: Bool, _ width: CGFloat, _ reason: String) -> some View {
        Color.clear.preference(key: CutLabelsKey.self, value: bad ? [CutLabel(label: text, width: width, reason: reason)] : [])
    }

    /// Hidden copies of the label, measured against the view they sit behind, which is as wide as the label was offered (less
    /// `reserve`, what shares the width: an (i)). A wrapping label: in that width with no line limit (taller than the view: a line is
    /// lost) and each word on one line (wider than that width: a word is broken). A label of one line: whole (wider: it doesn't fit).
    private var probe: some View {
        GeometryReader { g in
            let offered = max(1, g.size.width - reserve)
            ZStack(alignment: .topLeading) {
                if way == .oneLine {
                    copy(text).fixedSize().background(GeometryReader { w in
                        report(w.size.width > offered + 0.5, offered, "it is wider than its place")
                    })
                } else {
                    copy(text).frame(width: offered, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        .background(GeometryReader { h in report(h.size.height > g.size.height + 0.5, offered, "a line is lost") })
                    ForEach(Array(Set(text.split(separator: " ").map(String.init))), id: \.self) { word in
                        copy(word).fixedSize().background(GeometryReader { w in
                            report(w.size.width > offered + Self.noise, offered, "the word \"\(word)\" is broken")
                        })
                    }
                }
            }
            .hidden()
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// Reports (through `CutLabelsKey`, only while `reportsCutLabels` is on) when this view, a label of `text` in `font`, is
    /// drawn so that part of the text can't be read. Put it on a view as wide as the label was offered (the label's frame, or a
    /// `frame(maxWidth: .infinity, alignment: .leading)` round it), not on the text alone, whose own width is already tight;
    /// `reserve` is the width of what shares that view with the text (an (i) and its gap).
    public func cutLabelWatch(_ text: String, font: Font, reserve: CGFloat = 0) -> some View {
        modifier(CutLabelWatch(text: text, font: font, reserve: reserve, way: .wrapping))
    }

    /// The same for a label printed in spaced letters or in capitals.
    public func cutLabelWatch(_ text: String, font: Font, reserve: CGFloat = 0, tracking: CGFloat, uppercase: Bool = false) -> some View {
        modifier(CutLabelWatch(text: text, font: font, reserve: reserve, tracking: tracking, uppercase: uppercase, way: .wrapping))
    }

    /// The same for a label that is always one line in a place of its own (a segment): reported when it is wider than its place.
    public func cutLineWatch(_ text: String, font: Font, reserve: CGFloat = 0, tracking: CGFloat = 0, uppercase: Bool = false) -> some View {
        modifier(CutLabelWatch(text: text, font: font, reserve: reserve, tracking: tracking, uppercase: uppercase, way: .oneLine))
    }

    /// For a label that is always as wide as its text (a key's legend): only where it is drawn is watched, so a check that asks for
    /// `edges` finds it running past the edge.
    public func labelEdgeWatch(_ text: String) -> some View { modifier(CutLabelWatch(text: text, way: .edgeOnly)) }

    /// For a check: turns `reportsCutLabels` on below this view and hands `report` every cut label drawn in it, each time they change.
    /// `edges`: a label drawn past this view's left or right edge counts too (not for a view that scrolls sideways).
    public func collectingCutLabels(edges: Bool = false, _ report: @escaping @MainActor ([CutLabel]) -> Void) -> some View {
        environment(\.reportsCutLabels, true)
            .backgroundPreferenceValue(LabelPlacesKey.self) { places in
                GeometryReader { g in
                    Color.clear.preference(key: CutLabelsKey.self, value: !edges ? [] : places.compactMap { p in
                        let f = g[p.bounds]
                        guard f.minX < -0.5 || f.maxX > g.size.width + 0.5 else { return nil }
                        return CutLabel(label: p.label, width: min(f.maxX, g.size.width) - max(f.minX, 0), reason: "it runs past the edge")
                    })
                }
            }
            .onPreferenceChange(CutLabelsKey.self) { found in MainActor.assumeIsolated { report(found) } }
    }

    /// For a check: hands `report` where every watched label is drawn, each time one moves. Compared before and after a change, it
    /// shows a control that shifts.
    public func collectingLabelFrames(_ report: @escaping @MainActor ([LabelFrame]) -> Void) -> some View {
        environment(\.reportsCutLabels, true)
            .backgroundPreferenceValue(LabelPlacesKey.self) { places in
                GeometryReader { g in
                    Color.clear.preference(key: LabelFramesKey.self, value: places.map { LabelFrame(label: $0.label, frame: g[$0.bounds]) })
                }
            }
            .onPreferenceChange(LabelFramesKey.self) { frames in MainActor.assumeIsolated { report(frames) } }
    }
}
