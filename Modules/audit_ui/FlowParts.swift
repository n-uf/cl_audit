// audit_ui · what the pages of a flow (Switch, Restore, Import, Export) are made of beside cl_ui's cards: the line at the top with the
// keys that lead out, a step, a row's words, a list behind its key and the counts of an import.
import CLUI
import SwiftUI

/// The line at the top of a flow's page: the display and the keys on one line; when they don't fit the page, the keys go under the
/// display (`stacks`: one under the other if they still don't fit).
struct FlowTop<Keys: View>: View {
    let words: DisplayWords
    let width: CGFloat
    var stacks = true
    @ViewBuilder let keys: () -> Keys

    var body: some View {
        let display = DisplayWindow(text: words.text, dim: DisplayWindow.narrowed(words.dim, width: width), tone: words.tone, height: 24, size: 10)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { display; Spacer(minLength: 6); keys() }
            VStack(alignment: .leading, spacing: 8) { display; HStack(spacing: 10) { keys() } }
            if stacks { VStack(alignment: .leading, spacing: 8) { display; VStack(alignment: .leading, spacing: 8) { keys() } } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// How far a flow's step got.
public enum FlowStepState: Equatable { case pending, now, waiting, done, failed }

/// One step: its mark (a done one green with a check, a failed one red, the current one mint, one that waits for the person amber), its
/// title, a muted line, and a small display of what was checked.
struct FlowStep: View {
    let number: Int
    let state: FlowStepState
    let title: String
    let detail: String
    var check: DisplayWords? = nil
    @Environment(\.face) private var face

    private var ring: Color {
        switch state {
        case .now: return FaceTheme.mint
        case .waiting: return FaceTheme.ledAmber
        case .done: return FaceTheme.ledOn
        case .failed: return FaceTheme.ledRed
        case .pending: return face.muted.opacity(0.6)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle().stroke(ring, lineWidth: 1.2)
                switch state {
                case .done:
                    Circle().fill(FaceTheme.ledOn)
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.black.opacity(0.75))
                case .failed:
                    Circle().fill(FaceTheme.ledRed)
                    Image(systemName: "exclamationmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.black.opacity(0.75))
                default:
                    Text("\(number)").font(.system(size: 11, weight: .semibold)).foregroundStyle(state == .pending ? face.muted : ring)
                }
            }
            .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(state == .failed ? face.danger : face.text)
                if !detail.isEmpty { Text(detail).font(.system(size: 11.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true) }
                if let check { DisplayWindow(text: check.text, tone: check.tone, height: 18, size: 9) }
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What a run waits for before anything is written (another run, a restore that stopped).
public struct FirstThing: Equatable {
    public let title: String, words: String
    public init(title: String, words: String) { self.title = title; self.words = words }
}

struct FirstThingRow: View {
    let first: FirstThing
    @Environment(\.face) private var face

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle().stroke(FaceTheme.ledAmber, lineWidth: 1.2)
                Text("1").font(.system(size: 11, weight: .semibold)).foregroundStyle(FaceTheme.ledAmber)
            }
            .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(first.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(face.text).fixedSize(horizontal: false, vertical: true)
                Text(first.words).font(.system(size: 11.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A row's own words, as wide as the row.
struct FlowValue: View {
    let text: String
    var color: Color? = nil
    @Environment(\.face) private var face

    init(_ text: String, color: Color? = nil) { self.text = text; self.color = color }

    var body: some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(color ?? face.soft).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A small line under a row's words.
struct FlowNote: View {
    let text: String
    var color: Color? = nil
    @Environment(\.face) private var face

    init(_ text: String, color: Color? = nil) { self.text = text; self.color = color }

    var body: some View {
        Text(text).font(.system(size: 10.5)).foregroundStyle(color ?? face.muted).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Files by their names, behind a key: the first forty, then how many more.
struct FlowNames: View {
    let list: [String]
    @State private var open = false
    @Environment(\.face) private var face

    var body: some View {
        Button(open ? "Hide the list" : "Show the list") { open.toggle() }.buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(face.muted).fixedSize()
        if open {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(list.prefix(40).enumerated()), id: \.offset) { _, s in
                    Text(Self.shortName(s)).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(face.muted)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                }
                if list.count > 40 { Text("…and \(list.count - 40) more").font(.system(size: 10.5)).foregroundStyle(face.muted) }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(face.text.opacity(0.05)))
        }
    }

    /// "local_<uuid>.json" as "session 0123abcd" (no title is ever read); a transcript by its path.
    static func shortName(_ s: String) -> String {
        if s.hasPrefix("local_"), s.hasSuffix(".json") { return "session " + s.dropFirst("local_".count).prefix(8) }
        return s
    }
}

/// A pop-up of a few choices, as wide as its row.
struct FlowMenu<Items: View>: View {
    let text: String
    @ViewBuilder let items: () -> Items

    var body: some View { Menu { items() } label: { MenuWell(text: text, fill: true) }.faceMenuFill() }
}

/// A secure field drawn as a well, like the address field.
struct WellSecure: View {
    let placeholder: String
    @Binding var text: String
    @Environment(\.face) private var face

    var body: some View {
        SecureField("", text: $text, prompt: Text(placeholder).foregroundColor(Color.white.opacity(0.32)))
            .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(Color.hex(0xececee))
            .environment(\.colorScheme, .dark)
            .padding(.horizontal, 9).frame(height: 22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(WellShape(well: Well(stops: Well.flat(face.menuFill), inner: .black(0.75), lip: face.light ? .white(0.6) : .white(0.05)), radius: 4))
    }
}

/// "3 sessions", "1 session".
func counted(_ k: Int, _ one: String, _ many: String) -> String { "\(k) \(k == 1 ? one : many)" }

public enum ImportWords {
    /// "25 sessions · 12 entries", "1 session", "12 entries": a zero part is left out; nil when both are zero.
    public static func counts(sessions: Int, entries: Int) -> String? {
        var parts: [String] = []
        if sessions > 0 { parts.append(counted(sessions, "session", "sessions")) }
        if entries > 0 { parts.append(counted(entries, "entry", "entries")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
