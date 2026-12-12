// What the Capacity widget reads and puts on its plate, shared by the widget (Widget.swift, a sandboxed extension), cl_audit's checks and
// its render pictures. The widget reads one file for capacity, usage-n-uf/capacity.json, which the agent writes (Sources/CapacityWidgetWriter.swift):
// frames of what is drawn (Modules/audit_ui/CapacityWidgetValue.swift). It reads no profile, no record, no preference and no Claude file for it,
// and draws it with the module's own views (Modules/audit_ui/CapacityWidgetViews.swift: the timeline of the Dashboard's card and its words).
// The look is the one setting both widgets share (widget.json: the plate), WidgetLook's.
//
// A file that isn't there, isn't ours, is too large or is of a version this build doesn't know is no frame at all: the widget says "Open cl_audit".

import SwiftUI
import audit_ui

enum CapacityWidgetFeed {
    /// The widget's kind, and the click: cl_audit's Dashboard (the app handles the address, Sources/IconApp.swift).
    static let kind = CapacityWidgetFile.widgetKind
    static let clickURL = URL(string: "cl-audit://dashboard")

    static var file: URL { AgentFiles.folder.appendingPathComponent("capacity.json") }

    /// The file in `dir` (a check passes its own throwaway folder), or nil.
    static func load(from dir: URL = AgentFiles.folder) -> CapacityWidgetFile? {
        let url = dir.appendingPathComponent("capacity.json")
        // (a regular file under the cap, read whole: a link or something huge is none of ours)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path), attrs[.type] as? FileAttributeType == .typeRegular,
              (attrs[.size] as? Int ?? .max) <= CapacityWidgetFile.maxBytes, let data = try? Data(contentsOf: url) else { return nil }
        if case .file(let f) = CapacityWidgetFile.decode(data) { return f }
        return nil
    }

    /// What the widget's timeline holds: the entries from `now`, each with the frame in force then; with no file, one entry with no frame.
    static func entries(_ file: CapacityWidgetFile?, from now: Date) -> [(date: Date, frame: CapacityWidgetFrame?)] {
        guard let file else { return [(now, nil)] }
        return file.entries(from: now).map { ($0.date, $0.frame) }
    }

    /// Sample numbers for the widget gallery (the sketch's five accounts, as of `now`).
    static func demo(now: Date = Date()) -> CapacityWidgetFrame {
        func h(_ hours: Double) -> Date { now.addingTimeInterval(hours * 3600) }
        var f = CapacityWidgetFrame(at: now)
        f.unit = "Ultra"; f.total = 188; f.ceiling = 310; f.full = 3; f.counted = 5; f.accounts = 5
        f.cells = [.init(level: 0.08, wide: true), .init(level: 0.7, wide: true), .init(level: 1, wide: false), .init(level: 1, wide: false), .init(level: 1, wide: false)]
        f.readAt = h(-0.03)
        f.paceWeek = 175; f.paceFrom = 2; f.paceOf = 2; f.cover = .toEveryReset
        f.changes = [.init(at: h(30), name: "Work", amount: 95, end: false), .init(at: h(84), name: "Main", amount: 55, end: false),
                     .init(at: h(168), name: "Side", amount: -50, end: true)]
        f.spend = .init(month: now, plans: 540, credits: 12)
        f.renewals = [.init(at: h(96), name: "Test", price: 20)]
        let past = [CapacityPoint(at: h(-48), value: 130), CapacityPoint(at: h(-24), value: 160), CapacityPoint(at: now, value: 188)]
        let future = [CapacityPoint(at: now, value: 188), CapacityPoint(at: h(30), value: 120), CapacityPoint(at: h(30), value: 215),
                      CapacityPoint(at: h(84), value: 150), CapacityPoint(at: h(84), value: 205), CapacityPoint(at: h(168), value: 90)]
        let ceiling = [CapacityPoint(at: now, value: 310), CapacityPoint(at: h(168), value: 310), CapacityPoint(at: h(168), value: 260)]
        f.chart = CapacityChart(from: h(-48), to: h(168), now: now, past: past, future: future, ceiling: ceiling,
                                ticks: [CapacityTick(at: h(30), kind: .back, name: "Work", nameHides: false, amount: "+95%"),
                                        CapacityTick(at: h(84), kind: .back, name: "Main", nameHides: false, amount: "+55%"),
                                        CapacityTick(at: h(167), kind: .end, name: "Side", nameHides: false, amount: "ends −50%")],
                                days: [], renewals: [CapacityMark(at: h(96), text: "$20", name: "Test")], unitLabel: "100% · 1 Ultra",
                                ceilingLabel: "310% all full", summary: "Capacity over the last two days and the next 7 days.")
        return f
    }
}

extension CapacityInk {
    /// The widget's colours on a plate: the plate's ink, and the green, amber and blue of the Dashboard's face of the same lightness.
    /// `dark`: the system plate's scheme (the others are dark or light by themselves).
    static func of(_ plate: WidgetLook.Plate, dark: Bool) -> CapacityInk {
        let t = WTheme.of(plate)
        let light = plate == .silver || (plate == .system && !dark)
        return light
            ? CapacityInk(text: t.ink, soft: t.muted, back: Color(red: 0x13 / 255, green: 0x80 / 255, blue: 0x3a / 255),
                          caution: Color(red: 0x8a / 255, green: 0x4f / 255, blue: 0), unit: Color(red: 0x0a / 255, green: 0x6a / 255, blue: 0xa1 / 255))
            : CapacityInk(text: t.ink, soft: t.muted, back: WKit.green, caution: WKit.amber, unit: Color(red: 0x38 / 255, green: 0xbd / 255, blue: 0xf8 / 255))
    }
}

/// The widget's face: the module's view on the plate's colours, as the Claude usage widget's `WidgetContent`. The plate behind it is the caller's
/// (the widget's container background, or a picture's `WidgetPlate`).
struct CapacityWidgetContent: View {
    let frame: CapacityWidgetFrame?
    let look: WidgetLook
    let size: CapacityWidgetSize
    var now = Date()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        CapacityWidgetView(frame: frame, now: now, size: size, ink: .of(look.plate, dark: scheme == .dark))
    }
}
