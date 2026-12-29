// The bench: every control in every face, contrast, state and width, drawn into PNGs (its first argument is the folder) and judged by
// the audits. Run by scripts/gallery.sh after the gallery's own pictures; `swift test` judges the same things without the pictures.
//   --quick   a few variants only

import AppKit
import cl_ui
import Foundation

@MainActor func bench() -> Bool {
    let args = CommandLine.arguments.dropFirst()
    let out = args.first { !$0.hasPrefix("--") } ?? FileManager.default.currentDirectoryPath
    let quick = args.contains("--quick")
    try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

    var bad = 0
    func report(_ what: String, _ faults: [String]) {
        print("\(faults.isEmpty ? "ok" : "FAIL"): \(what)\(faults.isEmpty ? "" : ", \(faults.count) faults")")
        for f in faults.prefix(12) { print("  \(f)") }
        bad += faults.count
    }

    let variants = quick ? Variant.all.filter { $0.width == 340 && $0.state == .idle } : Variant.all
    var cut: [String] = [], spoken: [String] = [], blank: [String] = []
    for v in variants {
        let stage = Stage(Samples.sheet(), v)
        cut += Audits.cutLabels(stage, v)
        spoken += Audits.accessibility(stage, v)
        if let png = stage.png(), png.count > 10_000 { try? png.write(to: URL(fileURLWithPath: "\(out)/\(v).png")) } else { blank.append("\(v): no picture") }
    }
    report("a picture of each of \(variants.count) looks", blank)
    report("no label is cut or runs past the edge", cut)
    report("every control has a name, and says its value and whether it is chosen", spoken)
    for f in Face.allCases { report("Increased Contrast on \(f.title)", Audits.contrast(f)) }
    for f in Face.allCases { report("words at 4.5:1 without it on \(f.title)", Audits.wordContrast(f)) }
    var moved: [String] = []
    for v in [Variant(width: 460), Variant(face: .silver, highContrast: true, width: 340)] {
        for c in Change.all { moved += c.faults(v) }
        moved += LiveSwitch.faults(v)
    }
    report("nothing moves more than \(Change.slack) pt in \(Change.all.count + 1) changes", moved)
    return bad == 0
}

let green = MainActor.assumeIsolated { bench() }
print("done")
exit(green ? 0 : 1)
