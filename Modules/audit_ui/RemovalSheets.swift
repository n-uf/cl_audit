// audit_ui · the two sheets that take something away: Remove an account (what always goes, and a choice to keep or delete its folders)
// and Uninstall cl_audit (the same for every profile), with Claude that must be closed first. What goes, whether it may, and the doing
// are the app's (Sources/Removal.swift, Sources/Uninstall.swift); the choices are the sheets' own, off each time they open.
import CLUI
import SwiftUI

private struct RemovalBullet: View {
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Circle().fill(Color.secondary.opacity(0.6)).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0.height / 2 + 4 }
            Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct AlwaysRemoved: View {
    let list: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ALWAYS REMOVED").font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
            ForEach(list, id: \.self) { RemovalBullet(text: $0) }
        }
    }
}

// MARK: - Remove an account

public struct RemoveAccountValue: Equatable {
    public var name: String
    public var always: [String]
    /// What keeping its folders means, and what deleting them does (or why it can't).
    public var keepDetail: String
    public var deleteDetail: String
    public var canDelete: Bool
    /// Which Claude runs couldn't be checked: the folders stay until it can be (nil: it could).
    public var unchecked: String?
    /// Claude still using the folders, a line each; `itsWindow`: its Claude window among them.
    public var running: [String]
    public var itsWindow: Bool
    /// Remove can be pressed.
    public var ready: Bool

    public init(name: String, always: [String], keepDetail: String, deleteDetail: String, canDelete: Bool, unchecked: String?, running: [String],
                itsWindow: Bool, ready: Bool) {
        self.name = name; self.always = always; self.keepDetail = keepDetail; self.deleteDetail = deleteDetail; self.canDelete = canDelete
        self.unchecked = unchecked; self.running = running; self.itsWindow = itsWindow; self.ready = ready
    }
}

public struct RemoveAccountActions {
    let opened: () -> Void
    let closed: () -> Void
    let checkAgain: () -> Void
    let quitWindow: () -> Void
    /// Removes it. `stillDeleting`: asked again after the click-time look, right before the folders go; `dismiss` closes the sheet.
    let remove: (_ deleteFolders: Bool, _ stillDeleting: @escaping () -> Bool, _ dismiss: @escaping () -> Void) -> Void

    public init(opened: @escaping () -> Void, closed: @escaping () -> Void, checkAgain: @escaping () -> Void, quitWindow: @escaping () -> Void,
                remove: @escaping (_ deleteFolders: Bool, _ stillDeleting: @escaping () -> Bool, _ dismiss: @escaping () -> Void) -> Void) {
        self.opened = opened; self.closed = closed; self.checkAgain = checkAgain; self.quitWindow = quitWindow; self.remove = remove
    }
}

/// Remove an account: what always goes, and a choice to keep or delete its folders.
public struct RemoveAccountSheet: View {
    /// What the sheet watches while it is open (which Claude runs, the folders' sizes).
    @StateObject private var owner: LiveOwner
    let value: (_ owner: LiveOwner, _ deleteFolders: Bool) -> RemoveAccountValue
    let actions: (LiveOwner) -> RemoveAccountActions
    @State private var deleteFolders = false
    @State private var checking = false
    @Environment(\.dismiss) private var dismiss

    public init(owner: @autoclosure @escaping () -> LiveOwner, value: @escaping (_ owner: LiveOwner, _ deleteFolders: Bool) -> RemoveAccountValue,
                actions: @escaping (LiveOwner) -> RemoveAccountActions) {
        self._owner = StateObject(wrappedValue: owner()); self.value = value; self.actions = actions
    }

    public var body: some View {
        let v = value(owner, deleteFolders), actions = actions(owner)
        VStack(alignment: .leading, spacing: 14) {
            Text("Remove “\(v.name)”").font(.system(size: 15, weight: .semibold))
            AlwaysRemoved(list: v.always)

            VStack(spacing: 1) {
                option(selected: !deleteFolders, title: "Keep its folders", detail: v.keepDetail) { deleteFolders = false }
                option(selected: deleteFolders, title: "Delete its folders too", detail: v.deleteDetail, disabled: !v.canDelete) { deleteFolders = true }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .faceWindow(radius: 6)

            if deleteFolders, let why = v.unchecked { box(why, lines: [], actions, quit: false) }
            else if deleteFolders, !v.running.isEmpty { box("Close Claude first: it's using these folders", lines: v.running, actions, quit: v.itsWindow) }

            HStack(spacing: 10) {
                Button("Cancel") { actions.closed(); dismiss() }.buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
                Spacer()
                Button(deleteFolders ? "Remove and delete folders" : "Remove") { actions.remove(deleteFolders, { deleteFolders }, { dismiss() }) }
                    .buttonStyle(.pill(.red, compact: true))
                    .disabled(!v.ready)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear(perform: actions.opened)
        .onDisappear(perform: actions.closed)
    }

    private func option(selected: Bool, title: String, detail: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                LEDRadio(on: selected).padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 12.5, weight: selected ? .medium : .regular))
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(selected ? 0.1 : 0.03))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }

    /// Why the folders stay for now: which Claude runs couldn't be checked, or Claude still uses them and must be closed first.
    private func box(_ why: String, lines: [String], _ actions: RemoveAccountActions, quit: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(why).font(.system(size: 12, weight: .semibold)).foregroundStyle(.red)
            ForEach(lines.indices, id: \.self) { Text(lines[$0]).font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle) }
            HStack {
                if quit { Button("Quit its Claude window", action: actions.quitWindow).buttonStyle(.pill(.red, compact: true)) }
                Spacer()
                Button {
                    checking = true; actions.checkAgain()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { checking = false }
                } label: { Text(checking ? "Checking…" : "Check again") }
                .buttonStyle(PillButtonStyle(tint: nil, compact: true)).disabled(checking)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.red.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.red.opacity(0.35)))
    }
}

// MARK: - Uninstall

/// What goes with cl_audit when asked, by profile id: Claude Code folders, and the data of their own Claude windows.
public struct UninstallChoice: Equatable, Sendable {
    public var config: Set<String> = []
    public var window: Set<String> = []
    public init() {}
    public var isEmpty: Bool { config.isEmpty && window.isEmpty }
}

public struct UninstallValue: Equatable {
    public struct Profile: Equatable, Identifiable {
        public let id: String, name: String
        /// Deleting its Claude Code folder, in words (nil: it is never deleted, `configLine`), and why it can't go now.
        public let config: String?, configLine: String, configBlock: String?
        /// Deleting its own Claude window's data, in words (nil: it has none that goes, `windowLine`).
        public let window: String?, windowLine: String
        public init(id: String, name: String, config: String?, configLine: String, configBlock: String?, window: String?, windowLine: String) {
            self.id = id; self.name = name; self.config = config; self.configLine = configLine; self.configBlock = configBlock
            self.window = window; self.windowLine = windowLine
        }
    }
    public var always: [String]
    public var profiles: [Profile]
    public var unchecked: String?
    public var running: [String]
    public var ready: Bool
    /// What it is doing now; nil: nothing yet.
    public var working: String?
    public init(always: [String], profiles: [Profile], unchecked: String?, running: [String], ready: Bool, working: String?) {
        self.always = always; self.profiles = profiles; self.unchecked = unchecked; self.running = running; self.ready = ready; self.working = working
    }
}

public struct UninstallActions {
    let opened: () -> Void
    let closed: () -> Void
    let checkAgain: () -> Void
    let uninstall: (UninstallChoice) -> Void
    public init(opened: @escaping () -> Void, closed: @escaping () -> Void, checkAgain: @escaping () -> Void, uninstall: @escaping (UninstallChoice) -> Void) {
        self.opened = opened; self.closed = closed; self.checkAgain = checkAgain; self.uninstall = uninstall
    }
}

/// Settings ▸ General ▸ Uninstall cl_audit…: what always goes, a choice per profile for its folders (off by default),
/// and Claude that must be closed first.
public struct UninstallSheet: View {
    @StateObject private var owner: LiveOwner
    let value: (LiveOwner, UninstallChoice) -> UninstallValue
    let actions: (LiveOwner) -> UninstallActions
    @State private var choice = UninstallChoice()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.face) private var face

    public init(owner: @autoclosure @escaping () -> LiveOwner, value: @escaping (LiveOwner, UninstallChoice) -> UninstallValue,
                actions: @escaping (LiveOwner) -> UninstallActions) {
        self._owner = StateObject(wrappedValue: owner()); self.value = value; self.actions = actions
    }

    public var body: some View {
        let v = value(owner, choice), actions = actions(owner)
        VStack(alignment: .leading, spacing: 14) {
            Text("Uninstall cl_audit").font(.system(size: 15, weight: .semibold))
            AlwaysRemoved(list: v.always)
            VStack(alignment: .leading, spacing: 1) {
                ForEach(v.profiles) { profileRow($0, working: v.working != nil) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .faceWindow(radius: 6)
            Text("Dock: cl_audit's pins go; your other pins stay as they are.").font(.system(size: 11)).foregroundStyle(.secondary)
            if let why = v.unchecked { box(why, lines: [], actions) }
            else if !v.running.isEmpty { box("Close Claude first: it's using folders that would be deleted", lines: v.running, actions) }
            HStack(spacing: 10) {
                Button("Cancel") { dismiss() }.buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
                    .disabled(v.working != nil)
                Spacer()
                if let w = v.working { ProgressView().controlSize(.small); Text(w).font(.system(size: 11.5)).foregroundStyle(.secondary) }
                Button(choice.isEmpty ? "Uninstall" : "Uninstall and delete folders") { actions.uninstall(choice) }
                    .buttonStyle(.pill(.red, compact: true)).disabled(!v.ready)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear(perform: actions.opened)
        .onDisappear(perform: actions.closed)
    }

    private func profileRow(_ p: UninstallValue.Profile, working: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(p.name).font(.system(size: 12.5, weight: .medium))
            if let c = p.config {
                check(c, on: choice.config.contains(p.id), disabled: p.configBlock != nil, note: p.configBlock, working: working) { toggle(\.config, p.id) }
            } else {
                Text(p.configLine).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if let w = p.window {
                check(w, on: choice.window.contains(p.id), working: working) { toggle(\.window, p.id) }
            } else {
                Text(p.windowLine).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04))
    }

    private func toggle(_ path: WritableKeyPath<UninstallChoice, Set<String>>, _ id: String) {
        if choice[keyPath: path].contains(id) { choice[keyPath: path].remove(id) } else { choice[keyPath: path].insert(id) }
    }

    private func check(_ title: String, on: Bool, disabled: Bool = false, note: String? = nil, working: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: on ? "checkmark.square.fill" : "square").foregroundStyle(on ? face.danger : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 11.5))
                    if let note { Text(note).font(.system(size: 10.5)).foregroundStyle(.secondary) }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(disabled || working).opacity(disabled ? 0.5 : 1)
    }

    /// Why no folder goes for now: which Claude runs couldn't be checked, or Claude uses folders that are about to go.
    private func box(_ why: String, lines: [String], _ actions: UninstallActions) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(why).font(.system(size: 12, weight: .semibold)).foregroundStyle(.red)
            ForEach(lines.indices, id: \.self) { Text(lines[$0]).font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle) }
            Button("Check again", action: actions.checkAgain).buttonStyle(PillButtonStyle(tint: nil, compact: true))
        }
        .padding(10)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }
}
