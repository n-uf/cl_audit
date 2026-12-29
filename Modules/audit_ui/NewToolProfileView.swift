// audit_ui · ＋ Add profile: whose profile it is (Claude, Codex or Antigravity) over that provider's own page. Claude's is
// NewAccountView as it is; a tool's is here: who it is, its folder, and for Antigravity its command and the leave to run
// it. What is checked and added is the app's (Sources/NewToolProfile.swift).
import CLUI
import SwiftUI

/// Which page is under the switch.
public struct NewProfileValue: Equatable {
    public var provider = NewProfileView.claude
    /// The Claude setup has made a folder: it is finished or cancelled before another program is picked.
    public var locked = false
    public init(provider: String = NewProfileView.claude, locked: Bool = false) { self.provider = provider; self.locked = locked }
}

public struct NewProfileView: View {
    public nonisolated static let claude = "claude", codex = "codex", antigravity = "antigravity"
    static let providers = [claude, codex, antigravity]
    static func title(_ provider: String) -> String { provider == codex ? "Codex" : provider == antigravity ? "Antigravity" : "Claude" }
    static let lockedHelp = "Finish or cancel the Claude setup first"

    @ObservedObject var live: LiveValue<NewProfileValue>
    let pick: (String) -> Void
    let claudePage: () -> NewAccountView
    let toolPage: (String) -> NewToolProfileView
    @Environment(\.face) private var face
    @Environment(\.accessibilityReduceMotion) private var still

    public init(live: LiveValue<NewProfileValue>, pick: @escaping (String) -> Void, claudePage: @escaping () -> NewAccountView,
                toolPage: @escaping (String) -> NewToolProfileView) {
        self.live = live; self.pick = pick; self.claudePage = claudePage; self.toolPage = toolPage
    }

    public var body: some View {
        let v = live.value
        VStack(spacing: 0) {
            PillPicker(options: Self.providers, selection: Binding(get: { v.provider }, set: { pick($0) }), title: { Self.title($0) })
                .disabled(v.locked).opacity(v.locked ? 0.5 : 1)
                .help(v.locked ? Self.lockedHelp : "Which program the profile is for")
                .padding(.top, 10).padding(.bottom, 2)
            ZStack {
                if v.provider == Self.claude { claudePage().transition(.opacity) }
                else { toolPage(v.provider).id(v.provider).transition(.opacity) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .animation(face.animation(.standard, reduceMotion: still), value: v)
    }
}

public struct NewToolProfileValue: Equatable {
    public var antigravity = false
    public var name = "", label = ""
    public var colour = "", colours: [ColourOption] = []
    /// The folder chosen (nil: none yet), and what there is to know about it.
    public var folder: String?, folderNote: String?
    /// Antigravity: the `agy` that would be run (nil: none found), and whether cl_audit may run it.
    public var program: String?, programPicked = false, consent = false
    /// Why the last pick was refused.
    public var problem: String?
    /// What it waits for, or what Add does.
    public var hint = "", ready = false
    public init() {}

    var title: String { antigravity ? "Antigravity" : "Codex" }
}

public struct NewToolProfileActions {
    public var setName: (String) -> Void = { _ in }, setLabel: (String) -> Void = { _ in }, setColour: (String) -> Void = { _ in }
    public var chooseFolder: () -> Void = {}
    public var chooseProgram: () -> Void = {}, autoProgram: () -> Void = {}
    public var setConsent: (Bool) -> Void = { _ in }
    public var cancel: () -> Void = {}, add: () -> Void = {}
    public init() {}
}

public struct NewToolProfileView: View {
    @ObservedObject var live: LiveValue<NewToolProfileValue>
    let actions: NewToolProfileActions
    @Environment(\.face) private var face

    public init(live: LiveValue<NewToolProfileValue>, actions: NewToolProfileActions) { self.live = live; self.actions = actions }

    static let consentLabel = "Allow cl_audit to run agy usage --json for this home"
    static let addTitle = "Add profile"
    static let chooseFolderTitle = "Choose folder…", changeFolderTitle = "Change…"

    public var body: some View {
        let v = live.value
        VStack(spacing: 0) {
            GeometryReader { geo in
                ScrollView {
                    SettingsColumns(width: max(0, geo.size.width - 32), groups: [[AnyView(profileCard(v))], [AnyView(sourceCard(v))]])
                        .padding(.horizontal, 16).padding(.vertical, 14)
                }
            }
            actionBar(v)
        }
    }

    func profileCard(_ v: NewToolProfileValue) -> some View {
        SCard(title: "Profile", info: "The new profile: one \(v.title) on this Mac.") {
            SRow(label: "Name", info: "What cl_audit calls this profile.", first: true) {
                SField(placeholder: "name", text: Binding(get: { v.name }, set: { actions.setName($0) }), width: nil)
            }
            SRow(label: "Icon label", info: "Up to 6 letters for this profile's icons and badge.") {
                SField(placeholder: "LABEL", text: Binding(get: { v.label }, set: { actions.setLabel($0) }), width: nil, mono: true,
                       transform: { String($0.uppercased().filter { !$0.isWhitespace }.prefix(6)) })
            }
            InSettingsColumn { columnWidth in
                SRow(label: "Colour", info: "The profile's colour inside cl_audit.", stacked: columnWidth < NewAccountView.swatchesInline) {
                    SwatchRow(options: v.colours, selected: v.colour) { if let c = $0 { actions.setColour(c) } }
                }
            }
        }
    }

    func sourceCard(_ v: NewToolProfileValue) -> some View {
        SCard(title: v.title, info: v.antigravity
                ? "Antigravity's limits come only from its own command, agy usage --json, run for this home."
                : "Codex writes its limits into the session logs under its folder (CODEX_HOME).") {
            SRow(label: v.antigravity ? "Home folder" : "CODEX_HOME", first: true, stacked: true) {
                VStack(alignment: .leading, spacing: 6) {
                    PathText(path: v.folder ?? "", none: "No folder chosen")
                    Button { actions.chooseFolder() } label: {
                        SteadyTitle(title: v.folder == nil ? Self.chooseFolderTitle : Self.changeFolderTitle, other: Self.chooseFolderTitle)
                    }
                    .buttonStyle(PillButtonStyle(tint: nil, compact: true))
                }
            }
            if let note = v.folderNote { SRowLine(text: note) }
            if v.antigravity {
                SRow(label: "agy", info: "Antigravity's command. Found by itself where it installs; Choose… picks another. Nothing is run while you set this up.", stacked: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        PathText(path: v.program.map { "Found · \($0)" } ?? "")
                        HStack(spacing: 6) {
                            Button("Choose…") { actions.chooseProgram() }.buttonStyle(PillButtonStyle(tint: nil, compact: true))
                            Button("Auto") { actions.autoProgram() }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).disabled(!v.programPicked)
                                .accessibilityLabel(ToolProfileSettingsPage.autoProgramLabel)
                        }
                    }
                }
                SRow(label: Self.consentLabel, stacked: true) {
                    SSwitch(isOn: Binding(get: { v.consent }, set: { actions.setConsent($0) }), on: "allowed", off: "not allowed")
                }
            } else {
                SRowLine(text: "Reads session logs only; never opens auth.json.")
            }
            SRowLine(text: "This Mac only.")
            if let p = v.problem { SRowLine(text: p, color: face.danger).transition(.opacity) }
        }
        .modifier(SmoothChange(value: v.problem))
    }

    private func actionBar(_ v: NewToolProfileValue) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { cancelKey; Spacer(minLength: 6); hint(v).lineLimit(1); addKey(v) }
            VStack(alignment: .trailing, spacing: 8) {
                hint(v).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) { cancelKey; Spacer(minLength: 6); addKey(v) }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Color.black(face.light ? 0.03 : 0.12))
        .overlay(alignment: .top) { EngravedRule() }
    }

    private var cancelKey: some View {
        Button("Cancel", action: actions.cancel).buttonStyle(.plain).foregroundStyle(.secondary).fixedSize()
    }
    private func hint(_ v: NewToolProfileValue) -> some View {
        Text(v.hint).font(.system(size: 11.5)).foregroundStyle(.secondary)
    }
    private func addKey(_ v: NewToolProfileValue) -> some View {
        Button(Self.addTitle, action: actions.add).buttonStyle(.primaryKey(compact: true)).disabled(!v.ready).fixedSize()
    }
}
