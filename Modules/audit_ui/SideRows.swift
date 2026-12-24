// audit_ui · the pages' rows for a moved session's side files.
//
//   SideRows        Import of a move (and Restore of its backup): each kind the file carries as a row with its count and size, on for a
//                   move like its memory (the project MCP servers off until added); once it ran, what was written and what waits for a
//                   folder.
//   SideExportRow   Export ▸ Move to another Mac: what goes in, the keys found in it, Rewind as a row of its own with its size (off).
//
// Their words and what a choice does are the app's (Sources/SessionsSideViews.swift).
import CLUI
import SwiftUI

public struct SideValue: Equatable {
    /// One kind, by its id, and its row.
    public struct Kind: Equatable, Identifiable {
        public let id: String, row: ComingValue
        public init(id: String, row: ComingValue) { self.id = id; self.row = row }
    }
    public struct Note: Equatable {
        public let text: String, caution: Bool
        public init(_ text: String, caution: Bool = false) { self.text = text; self.caution = caution }
    }
    public var kinds: [Kind]
    public var notes: [Note]
    public init(kinds: [Kind], notes: [Note] = []) { self.kinds = kinds; self.notes = notes }
}

public struct SideRows: View {
    @ObservedObject var live: LiveValue<SideValue?>
    let choose: ((_ kind: String, _ add: Bool) -> Void)?
    @Environment(\.face) private var face

    public init(live: LiveValue<SideValue?>, choose: ((_ kind: String, _ add: Bool) -> Void)?) { self.live = live; self.choose = choose }

    public var body: some View {
        if let v = live.value {
            Group {
                ForEach(v.kinds) { k in ComingRow(value: k.row, choose: choose.map { set in { set(k.id, $0) } }) }
                ForEach(v.notes.indices, id: \.self) { i in SRowLine(text: v.notes[i].text, color: v.notes[i].caution ? face.caution : face.muted) }
            }
        }
    }
}

public struct SideExportRow: View {
    let files: ComingValue
    let rewind: ComingValue
    let setRewind: ((Bool) -> Void)?

    public init(files: ComingValue, rewind: ComingValue, setRewind: ((Bool) -> Void)?) { self.files = files; self.rewind = rewind; self.setRewind = setRewind }

    public var body: some View {
        ComingRow(value: files, choose: nil)
        ComingRow(value: rewind, choose: setRewind)
    }
}
