// audit_ui · Diagnostics: what cl_audit found out about itself, in sections, each finding with whether it is fine; looked at again, copied or
// saved as a file with everything that names a person taken out. What is looked at, the redaction and where the file goes are the app's
// (Sources/Doctor.swift). Settings ▸ General ▸ About opens the sheet.
import CLUI
import SwiftUI

public enum DoctorStatus: CaseIterable, Sendable {
    case ok, note, warning, failed

    var word: String {
        switch self {
        case .ok: return "OK"
        case .note: return "Note"
        case .warning: return "Check"
        case .failed: return "Failed"
        }
    }
    var symbol: String {
        switch self {
        case .ok: return "checkmark"
        case .note: return "info"
        case .warning: return "exclamationmark"
        case .failed: return "xmark"
        }
    }
    func color(_ face: FaceTheme) -> Color {
        switch self {
        case .ok: return face.ok
        case .note: return face.muted
        case .warning: return face.caution
        case .failed: return face.danger
        }
    }
}

public struct DoctorValue: Equatable {
    public struct Finding: Equatable {
        public var name: String, status: DoctorStatus, detail: String
        public init(name: String, status: DoctorStatus, detail: String) { self.name = name; self.status = status; self.detail = detail }
    }
    public struct Section: Equatable {
        public var title: String, findings: [Finding]
        public init(title: String, findings: [Finding]) { self.title = title; self.findings = findings }
    }
    /// None until the first look is done.
    public var sections: [Section]
    /// When: "14:02".
    public var checked: String?
    public var running: Bool
    /// Why the file wasn't saved.
    public var problem: String?

    public init(sections: [Section], checked: String?, running: Bool, problem: String?) {
        self.sections = sections; self.checked = checked; self.running = running; self.problem = problem
    }

    /// The worst of it in a few words, and its colour's status.
    var summary: (words: String, status: DoctorStatus) {
        let all = sections.flatMap(\.findings).map(\.status)
        func n(_ s: DoctorStatus) -> Int { all.filter { $0 == s }.count }
        if all.isEmpty { return ("Looking…", .note) }
        if n(.failed) > 0 { return ("\(n(.failed)) failed" + (n(.warning) > 0 ? ", \(n(.warning)) to check" : ""), .failed) }
        if n(.warning) > 0 { return ("\(n(.warning)) to check", .warning) }
        return ("Nothing wrong", .ok)
    }
}

public struct DoctorActions {
    let run: () -> Void
    /// Whether it is on the clipboard.
    let copy: () -> Bool
    let export: () -> Void
    let close: () -> Void
    public init(run: @escaping () -> Void, copy: @escaping () -> Bool, export: @escaping () -> Void, close: @escaping () -> Void) {
        self.run = run; self.copy = copy; self.export = export; self.close = close
    }
}

/// The sheet. It keeps its size, and its keys their places, whatever is found: the findings scroll.
public struct DoctorView: View {
    /// The app's run of it, kept while the sheet is open.
    @StateObject private var owner: LiveOwner
    let value: (LiveOwner) -> DoctorValue
    let actions: (LiveOwner) -> DoctorActions
    let sheetFace: Face
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var still
    static let width: CGFloat = 560, listHeight: CGFloat = 400

    public init(owner: @autoclosure @escaping () -> LiveOwner, value: @escaping (LiveOwner) -> DoctorValue, actions: @escaping (LiveOwner) -> DoctorActions, face: Face) {
        self._owner = StateObject(wrappedValue: owner()); self.value = value; self.actions = actions; self.sheetFace = face
    }

    public var body: some View {
        let v = value(owner), actions = actions(owner), face = FaceTheme.of(sheetFace)
        VStack(alignment: .leading, spacing: 12) {
            DoctorHead(value: v)
            // (a little wider than what is around it: the cards' edges and shadows aren't cut, and the cards line up with the rest)
            ScrollView { DoctorFindings(sections: v.sections).padding(.vertical, 3).padding(.horizontal, 4) }
                .padding(.horizontal, -4)
                .frame(height: Self.listHeight)
                .overlay { if v.sections.isEmpty { ProgressView().controlSize(.small).transition(.opacity) } }
                .opacity(v.running && !v.sections.isEmpty ? 0.55 : 1)
            // (what is wrong stands where what leaves with the report is said: two lines of room, whichever it is)
            Text(v.problem ?? "A copy or a file of this leaves out addresses, account ids, keys, folders of yours, your name and your profiles' names.")
                .font(.system(size: 11)).foregroundStyle(v.problem == nil ? face.muted : face.danger).lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28, alignment: .topLeading)
                .help(v.problem ?? "")
            HStack(spacing: 8) {
                Button(action: actions.run) { Text(v.running ? "Looking…" : "Run again").frame(width: 62) }.buttonStyle(.sentenceKey()).disabled(v.running)
                Button {
                    if actions.copy() { copied = true }
                } label: { Text(copied ? "Copied" : "Copy redacted report").frame(width: 126) }
                    .buttonStyle(.sentenceKey()).disabled(v.checked == nil)
                Button(action: actions.export) { Text("Export JSON…").frame(width: 90) }.buttonStyle(.sentenceKey()).disabled(v.checked == nil)
                Spacer(minLength: 8)
                Button("Done", action: actions.close).buttonStyle(.sentenceKey(next: true)).keyboardShortcut(.cancelAction)
            }
        }
        .animation(face.animation(.standard, reduceMotion: still), value: v)
        .animation(face.animation(.standard, reduceMotion: still), value: copied)
        .padding(16).frame(width: Self.width)
        .background(ChassisBackground())
        .face(sheetFace)
        .onAppear(perform: actions.run)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            copied = false
        }
    }
}

/// The title, and the outcome at a glance.
struct DoctorHead: View {
    let value: DoctorValue
    @Environment(\.face) private var face

    var body: some View {
        let s = value.summary
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Diagnostics").font(.system(size: 15, weight: .semibold)).foregroundStyle(face.text)
                Text("cl_audit looks at itself and at your profiles' setup. It only reads, and changes nothing.")
                    .font(.system(size: 11.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 6) {
                    Circle().fill(s.status.color(face)).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text(s.words).font(.system(size: 12, weight: .semibold)).foregroundStyle(face.text)
                }
                Text(value.checked.map { "checked \($0)" } ?? " ").font(.system(size: 11)).monospacedDigit().foregroundStyle(face.muted)
            }
            .lineLimit(1).fixedSize()
        }
    }
}

/// Every section, a card each.
struct DoctorFindings: View {
    let sections: [DoctorValue.Section]
    var body: some View {
        VStack(alignment: .leading, spacing: SettingsColumns.spacing) {
            ForEach(sections, id: \.title) { s in
                SCard(title: s.title) {
                    ForEach(Array(s.findings.enumerated()), id: \.element.name) { i, f in DoctorRow(finding: f, first: i == 0) }
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A finding: its badge and name in columns of their own, and what was found beside them, on as many lines as it takes.
private struct DoctorRow: View {
    let finding: DoctorValue.Finding
    let first: Bool
    @Environment(\.face) private var face

    var body: some View {
        VStack(spacing: 0) {
            if !first { Rectangle().fill(face.hairline).frame(height: 1) }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                DoctorBadge(status: finding.status)
                Text(finding.name).font(.system(size: 12)).foregroundStyle(face.soft).frame(width: 138, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                Text(finding.detail).font(.system(size: 12)).foregroundStyle(face.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(finding.name), \(finding.status.word): \(finding.detail)")
    }
}

/// Whether it is fine, as a sign, a word and a colour.
struct DoctorBadge: View {
    let status: DoctorStatus
    @Environment(\.face) private var face

    var body: some View {
        let c = status.color(face)
        HStack(spacing: 4) {
            Image(systemName: status.symbol).font(.system(size: 8, weight: .bold)).frame(width: 9)
            Text(status.word).font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(c).lineLimit(1)
        .frame(width: 58, height: 17)
        .background(Capsule().fill(c.opacity(face.light ? 0.12 : 0.16)))
    }
}
