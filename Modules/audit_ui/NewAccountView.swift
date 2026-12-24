// audit_ui · New profile: one page in Settings. Wide windows: three columns (who it is and its parts on this Mac · its account and Claude
// Code folder · the steps: Sign in, the Claude window with its "desktop app is open" look, the Dock icon). Narrower: one column with
// the action bar pinned at the bottom; very narrow: labels above controls. Each check sits under the field it's about; one button does
// the next step. What is checked, made and taken back is the app's (Sources/NewAccountSetup.swift, NewAccount.swift).
import AddressPrivacy
import AppKit
import CLUI
import SwiftUI

public struct NewAccountValue {
    /// A step's mark: done green with a check; current green; held amber; failed red "!"; to come grey.
    public enum Step: Equatable { case todo, now, done, bad, warn, held }
    public enum Tone: Equatable { case muted, ok, caution, danger }

    public struct Line: Equatable {
        public let text: String, tone: Tone
        public init(_ text: String, _ tone: Tone = .muted) { self.text = text; self.tone = tone }
    }
    /// The Account pop-up's label: words, or an address (drawn as AddressPrivacy draws it).
    public struct Account: Equatable {
        public let text: String, address: String?, ok: Bool, warns: Bool
        public init(text: String, address: String?, ok: Bool = false, warns: Bool = false) { self.text = text; self.address = address; self.ok = ok; self.warns = warns }
        var tint: Color? { warns ? FaceTheme.ledAmber : ok ? Color(nsColor: LevelInk.green) : nil }
    }
    /// A folder in a pop-up: another profile's, the one chosen, one that can be, or one that can't.
    public struct Folder: Identifiable, Equatable {
        public enum Kind: Equatable { case taken, current, free, unfit }
        public var id: String { path }
        public let path: String, title: String, kind: Kind
        public init(path: String, title: String, kind: Kind) { self.path = path; self.title = title; self.kind = kind }
    }
    public struct Shared: Identifiable, Equatable {
        public let id: String, title: String, on: Bool
        public init(id: String, title: String, on: Bool) { self.id = id; self.title = title; self.on = on }
    }

    /// Step 1's lines, once its folder is in place or the sign-in is under way.
    public enum SignIn: Equatable {
        case waiting
        /// Signed in; `already`: in a folder that was connected as it is; the note says which other profiles have the account too.
        case done(address: String, already: Bool, note: String?)
        case failed(String, danger: Bool)
        case toDo
    }
    /// Step 2's lines.
    public enum Window: Equatable {
        case later
        /// The window's folder isn't made yet: the desktop-app line, and what its keys are.
        case folder(Line?, help: String, keys: Keys)
        /// Its own sign-in, checked against Claude Code's.
        case same, signedIn, other(String), signIn(String, open: Bool)
        public enum Keys: Equatable { case failed, held, setUp }
    }

    // the profile
    public var name = "", newFolder = "", template = ""
    public var nameFixed = false, nameProblem: String?
    public var colour = "", colours: [ColourOption] = []
    // on this Mac
    public var windowOn = true, usualWindow = false, windowLine: Line?
    public var dockIcon = true, menuBar = false, menuBarWords = ""
    /// Its removal, or the window switch turning off, is under way.
    public var busy = false, removing = false
    // its account
    public var asking = false, waiting = false, unnamed = true
    public var email = "", emailPlaceholder = "", canSignIn = false
    public var account = Account(text: "", address: nil)
    /// The other profiles' accounts (each its address and its words) and the ones found signed in on this Mac, with their folder.
    public var others: [ChoiceOption] = [], free: [Folder] = []
    /// Something is made: the folder and the account are fixed; signing in again in the folder this setup made is all that is left.
    public var fixed = false, canSignInAgain = true
    /// Claude Code isn't installed: the line that offers it.
    public var install: String?
    public var accountLine: Line?
    // its folder
    public var newFolderChosen = true, existingFolder: String?
    /// A red line about the profile or its folder holds them.
    public var blocked = false
    public var folderFixed: String?, folderLine: Line?
    public var shareFrom = "", sharedItems: [Shared] = [], made = false
    // the steps
    public var signInStep: Step = .now, signInDetail = "", signIn: SignIn?
    public var windowStep: Step = .todo, windowStillOpen = false, window: Window = .later, sidebarWords = AttributedString()
    public var finishStep: Step = .todo, finishTitle = "", finishDetail = ""
    /// The Claude window's look at the desktop app is under way.
    public var looking = false
    // the bar
    public var error: String?, hint = ""
    /// Everything is done but the last step; it can be made now; why it can't, or what can follow later.
    public var ready = false, canFinish = false, finishHelp = ""
    public var cancelKey = "", cancelSummary = ""
    public init() {}
}

public struct NewAccountActions {
    public var opened: () -> Void = {}, closed: () -> Void = {}
    public var setName: (String) -> Void = { _ in }, setColour: (String) -> Void = { _ in }
    public var setWindow: (Bool) -> Void = { _ in }, setDockIcon: (Bool) -> Void = { _ in }, setMenuBar: (Bool) -> Void = { _ in }
    // the account: the address row, another profile's account, the sign-in
    public var ask: () -> Void = {}, stopAsking: () -> Void = {}, setEmail: (String) -> Void = { _ in }, signIn: () -> Void = {}, cancelSignIn: () -> Void = {}
    public var pickOther: (_ address: String) -> Void = { _ in }, showInstallHelp: () -> Void = {}
    // the folder
    public var useNewFolder: () -> Void = {}, useFolder: (String) -> Void = { _ in }, chooseFolder: () -> Void = {}
    /// Something that held a chosen folder may have cleared: it is connected then.
    public var connect: () -> Void = {}
    public var setShareFrom: (String) -> Void = { _ in }, share: (_ item: String) -> Void = { _ in }
    // the window's step
    public var setUpWindow: (_ anyway: Bool) -> Void = { _ in }, checkAgain: () -> Void = {}, quitDesktopApp: () -> Void = {}, openWindow: () -> Void = {}
    /// Cancel was pressed (a look under way is called off), then confirmed; Create.
    public var askCancel: () -> Void = {}, cancel: () -> Void = {}, finish: () -> Void = {}
    public init() {}
}

/// The add-account page.
public struct NewAccountView: View {
    /// The looks and lines that live as long as the page.
    @StateObject private var owner: LiveOwner
    @ObservedObject var live: LiveValue<Void>
    let value: (LiveOwner) -> NewAccountValue
    let actions: (LiveOwner) -> NewAccountActions
    /// The folders to pick from, and the ones items can be linked from (a path and its words): looked at when they show.
    let folders: (LiveOwner) -> [NewAccountValue.Folder]
    let shareSources: () -> [ChoiceOption]
    let claudeMissing: () -> ClaudeMissingLine
    let privacy: AddressPrivacy

    /// `live`: the app's side changed.
    public init(owner: @autoclosure @escaping () -> LiveOwner, live: LiveValue<Void>, value: @escaping (LiveOwner) -> NewAccountValue,
                actions: @escaping (LiveOwner) -> NewAccountActions, folders: @escaping (LiveOwner) -> [NewAccountValue.Folder],
                shareSources: @escaping () -> [ChoiceOption], claudeMissing: @escaping () -> ClaudeMissingLine, privacy: AddressPrivacy) {
        self._owner = StateObject(wrappedValue: owner()); self.live = live; self.value = value; self.actions = actions; self.folders = folders
        self.shareSources = shareSources; self.claudeMissing = claudeMissing; self.privacy = privacy
    }

    public var body: some View {
        NewAccountPage(v: value(owner), actions: actions(owner), folders: { folders(owner) }, shareSources: shareSources, claudeMissing: claudeMissing, privacy: privacy)
    }

    /// The ten colour swatches (SwatchRow: 24 pt each with 2 pt between) beside the label column, with the card's padding:
    /// narrower, the Colour row stacks so they stay one row.
    static let swatchesInline: CGFloat = 450
}

struct NewAccountPage: View {
    let v: NewAccountValue
    let actions: NewAccountActions
    let folders: () -> [NewAccountValue.Folder]
    let shareSources: () -> [ChoiceOption]
    let claudeMissing: () -> ClaudeMissingLine
    let privacy: AddressPrivacy
    @State private var confirmCancel = false
    @State private var confirmQuit = false
    @State private var checking = false
    @Environment(\.face) private var face

    /// The page's columns for a width: three (who it is and its parts · Account · steps), two (every card · steps) or
    /// one (the cards, then the steps, with the next action pinned at the bottom). A column is never narrower than
    /// `column`, so nothing runs off the window or gets cut; a card narrower than `rowsFit` stacks its rows (the label
    /// on its own line, the control the card's full width under it), so addresses and paths show whole.
    struct Columns: Equatable { let count: Int; let widths: [CGFloat] }
    static let column: CGFloat = 340
    static let rowsFit = SRow<EmptyView>.stackBelow   // Claude Code's rows side by side from here (Settings uses it too)
    static let smallRowsFit: CGFloat = 330     // the small cards' rows (a name, swatches, a switch) fit down to here
    static let pad: CGFloat = 16, gap: CGFloat = 12

    static func columns(for w: CGFloat) -> Columns {
        let avail = w - 2 * pad
        if avail - 2 * gap >= 3 * column {
            let a = avail - 2 * gap
            let steps = min(400, max(column, a * 0.3))
            let rest = a - steps
            let first = max(column, min(380, rest * 0.42))
            return Columns(count: 3, widths: [first, rest - first, steps])
        }
        if avail - gap >= 2 * column {
            let a = avail - gap
            let steps = min(400, max(column, a * 0.42))
            return Columns(count: 2, widths: [a - steps, steps])
        }
        return Columns(count: 1, widths: [max(0, min(700, w - 28))])
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let c = Self.columns(for: w)
            Group {
                if c.count == 3 { three(c, w) } else if c.count == 2 { two(c, w) } else { one(c) }
            }
        }
        .onAppear(perform: actions.opened)
        .onDisappear(perform: actions.closed)
        // an existing folder chosen while a name or a red line held it: connected as soon as they clear
        .onChange(of: v.name) { _ in actions.connect() }
        .onChange(of: v.blocked) { _ in actions.connect() }
        .alert("Cancel the new profile\(v.name.isEmpty ? "" : " “\(v.name)”")?", isPresented: $confirmCancel) {
            Button(v.cancelKey, role: .destructive, action: actions.cancel)
            Button("Keep setting up", role: .cancel) {}
        } message: { Text(v.cancelSummary) }
        .alert("Quit the desktop app?", isPresented: $confirmQuit) {
            Button("Quit them", role: .destructive, action: actions.quitDesktopApp)
            Button("Not now", role: .cancel) {}
        } message: { Text("Every Claude window closes, with the Claude Code sessions in its Code tab. Unsent messages there may be lost.") }
    }

    /// The steps and their keys speak in progress colours, never the profile's (a pink profile's current step was pink):
    /// the current step and the key that moves it on are green (FaceTheme.ledOn, a switch that's on), a done step green
    /// with a check, a held one amber, a failed one red, one still to come grey.
    private var go: Color { FaceTheme.ledOn }

    private func color(_ t: NewAccountValue.Tone) -> Color? {
        switch t {
        case .muted: return nil
        case .ok: return face.ok
        case .caution: return face.caution
        case .danger: return face.danger
        }
    }
    private func line(_ l: NewAccountValue.Line) -> some View { SRowLine(text: l.text, color: color(l.tone)) }

    // MARK: layouts

    /// Three columns: who it is and its parts on this Mac · Account · steps.
    private func three(_ c: Columns, _ w: CGFloat) -> some View {
        ScrollView {
            HStack(alignment: .top, spacing: Self.gap) {
                VStack(spacing: 10) {
                    profileCard(stacked: c.widths[0] < Self.smallRowsFit, width: c.widths[0])
                    onThisMacCard(stacked: c.widths[0] < Self.smallRowsFit)
                }
                .frame(width: c.widths[0])
                folderCard(stacked: c.widths[1] < Self.rowsFit).frame(width: c.widths[1])
                stepsPanel(bar: true).frame(width: c.widths[2])
            }
            .frame(width: max(0, w - 2 * Self.pad), alignment: .topLeading)   // never wider than the window
            .padding(.horizontal, Self.pad).padding(.vertical, 14)
        }
    }

    /// Two columns: Profile, On this Mac and Account, in that order · the steps.
    private func two(_ c: Columns, _ w: CGFloat) -> some View {
        ScrollView {
            HStack(alignment: .top, spacing: Self.gap) {
                VStack(spacing: 10) {
                    profileCard(stacked: c.widths[0] < Self.smallRowsFit, width: c.widths[0])
                    onThisMacCard(stacked: c.widths[0] < Self.smallRowsFit)
                    folderCard(stacked: c.widths[0] < Self.rowsFit)
                }
                .frame(width: c.widths[0])
                stepsPanel(bar: true).frame(width: c.widths[1])
            }
            .frame(width: max(0, w - 2 * Self.pad), alignment: .topLeading)
            .padding(.horizontal, Self.pad).padding(.vertical, 14)
        }
    }

    /// One column: the cards, then the steps under them; the next action stays pinned at the bottom.
    private func one(_ c: Columns) -> some View {
        let cw = c.widths[0]
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    profileCard(stacked: cw < Self.smallRowsFit, width: cw)
                    onThisMacCard(stacked: cw < Self.smallRowsFit)
                    folderCard(stacked: cw < Self.rowsFit)
                    stepsPanel(bar: false)
                }
                .frame(maxWidth: 700)
                .padding(14)
                .frame(maxWidth: .infinity)
            }
            actionBar(hint: true)
        }
    }

    // MARK: cards

    /// Profile: who it is (name and colour), in rows like Settings ▸ Profile. `width`: the card's column; narrower than
    /// `swatchesInline`, the Colour row stacks (its label above) so its ten swatches stay one row.
    private func profileCard(stacked: Bool, width: CGFloat) -> some View {
        SCard(title: "Profile", info: "The new profile: one Claude account, with its Claude Code folder and, if you want them, a Claude window, a Dock icon and a menu bar icon. Its click and panel settings start as \(v.template).") {
            SRow(label: "Name", info: "What cl_audit calls this profile. Its Dock icon is “cl_audit \(v.name.isEmpty ? "<name>" : v.name)”, and a new Claude Code folder is \(v.name.isEmpty ? "~/.claude-<name>" : v.newFolder).", first: true, stacked: stacked) {
                SField(placeholder: "e.g. personal", text: Binding(get: { v.name }, set: { actions.setName($0) }), width: nil).disabled(v.nameFixed)   // (not while a sign-in waits)
            }
            // (the locked note is said once, under Folder, the last locked row: it covers the name too)
            // a red line only (the name taken, or emptied after a connect); no name yet is Account's one grey line
            if let clash = v.nameProblem { SRowLine(text: clash, color: face.danger) }
            SRow(label: "Colour", info: "The profile's colour in the launcher, on the dashboard and in its panels.", stacked: stacked || width < NewAccountView.swatchesInline) {
                // Settings ▸ Profile's own swatch row: the colours in one row
                SwatchRow(options: v.colours, selected: v.colour) { if let c = $0 { actions.setColour(c) } }
            }
        }
    }

    /// On this Mac: the profile's three parts here, one switch row each with the words profile settings use, in the order the
    /// sketch reads (the largest to the smallest): its Claude window, its Dock icon, its menu bar icon. A part that's on says
    /// in one grey line what it comes with (the window: its sign-in and sidebar; the menu bar: where its look is set); the
    /// Dock icon's click and look start as the template profile's. Profile settings keep each part's own card.
    private func onThisMacCard(stacked: Bool) -> some View {
        SCard(title: "On this Mac", info: "This profile's things on this Mac: a Claude window signed in to its account, a Dock icon and a menu bar icon showing its usage. Each can change later in the profile's settings.") {
            SRow(label: "Claude window", info: "On: a Claude window for this profile, opened from the dashboard or its Dock icon. A folder other than ~/.claude gets its own window, with its own sign-in and Code sidebar; ~/.claude uses the usual Claude app.\nOff: none, and no window sign-in step; Claude Code in Terminal still works.\nIts folder is made in the Claude window step, after Sign in, once the desktop app is closed.\nTurned off, the window this setup started is quit and the folder it made is removed.", first: true, stacked: stacked) {
                SSwitch(isOn: Binding(get: { v.windowOn }, set: { actions.setWindow($0) }),
                        on: v.usualWindow ? "the usual Claude app" : "its own window", off: "none")
                    .disabled(v.busy)
            }
            // one line under the window: the switch's note, else its clash, else (nothing to warn of) what it comes with
            if let l = v.windowLine { line(l) }
            SRow(label: "Dock icon", info: "On: Create installs “cl_audit \(v.name.isEmpty ? "<name>" : v.name)” and puts it in the Dock; how it runs, its click and its look start as \(v.template) and are in the profile's settings afterwards.\nOff: nothing is installed and the Dock isn't touched; cl_audit still reads the usage for the dashboard, the launcher and alerts.", stacked: stacked) {
                SSwitch(isOn: Binding(get: { v.dockIcon }, set: { actions.setDockIcon($0) }), on: "shows the usage", off: "no Dock icon")
            }
            SRow(label: "Menu bar", info: "On: an icon for this profile in the menu bar, drawn by the cl_audit agent, like its Dock icon. It starts as Two bars in the level colours, with the profile's label and a countdown when full.\nOff: none; the usage is read either way.", stacked: stacked) {
                SSwitch(isOn: Binding(get: { v.menuBar }, set: { actions.setMenuBar($0) }), on: "shows the usage", off: "no icon")
            }
            if v.menuBar { SRowLine(text: v.menuBarWords) }
        }
    }

    /// Claude Code: the account first, in a pop-up like Settings ▸ Login, then the folder that comes with it. A folder
    /// holds one sign-in, so an account is always picked with its folder: an account signed in in a folder no profile
    /// uses connects that folder as it is; "Sign in to another account…" signs in, with the address filled in, in a
    /// new folder (~/.claude-<id>). Folders are used where they are: Claude Code names a folder's Keychain sign-in
    /// after its path, so moving one would lose it.
    private func folderCard(stacked: Bool) -> some View {
        SCard(title: "Account", info: "The claude.ai account this profile is for, and the Claude Code folder its sign-in, settings and history live in: one folder, signed in to one account. Folders are used where they are; Claude Code names a folder's Keychain sign-in after its path, so a moved folder would lose it.") {
            SRow(label: "Account", info: "The claude.ai account this profile is for.\nAn account that a Claude Code folder on this Mac is signed in to, and that no profile uses, comes with its folder.\nAn account another profile has can be this profile's too. Picking it signs in to it in this profile's own folder, and both profiles then show the same numbers.\nSign in to another account… opens Claude Code's own sign-in in Terminal. Typing the address is optional: it only fills it in.\nThe claude.ai account open in the browser is the one it uses. It is checked afterwards by its account and organisation ids.", first: true, stacked: stacked) {
                accountValue
            }
            if let l = v.accountLine { line(l) }
            claudeMissing()           // Sign in needs Claude Code: say so when it isn't there
            SRow(label: "Folder", info: "The Claude Code folder for this profile: its sign-in, settings and history live there. It follows the account; picking one by hand shows who is signed in there. New folder: ~/.claude-<name>, with the items below linked from another folder.", stacked: stacked) {
                folderPopup
            }
            if let fixed = v.folderFixed { SRowLine(text: fixed) }
            if let l = v.folderLine { line(l) }
            if v.newFolderChosen { shareRows(stacked: stacked) }
        }
    }

    /// The account the folder is signed in to, or the one about to be: a pop-up of the ones there are, the address row of a sign-in to
    /// another, or "signing in…" while one runs.
    @ViewBuilder private var accountValue: some View {
        if v.asking {
            // the address is optional: empty, Sign in runs the same sign-in and the account picked in the browser is taken
            // dimmed (its lamp dark) until it can act (signInWait); without Claude Code it isn't greyed: the click says why
            AddressRow(email: Binding(get: { v.email }, set: { actions.setEmail($0) }), canSignIn: v.canSignIn, placeholder: v.emailPlaceholder,
                       signIn: actions.signIn, cancel: actions.stopAsking, privacy: privacy)
                .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
        } else if v.waiting {
            HStack(spacing: 8) {
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    LED(color: FaceTheme.ledAmber, lit: Int(ctx.date.timeIntervalSinceReferenceDate * 2) % 2 == 0)
                }
                Text("signing in…").font(.system(size: 12)).foregroundStyle(face.caution).lineLimit(1)
                Spacer(minLength: 6)
                Button("Cancel") { actions.cancelSignIn() }.buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
            }
            .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
        } else {
            let shown = v.account
            Menu {
                // the other profiles' accounts (in use, then standby), then the ones found on this Mac. Once a folder is
                // made or connected, the account comes with it: only signing in again in the folder this setup made is left
                ForEach(Array(v.others.enumerated()), id: \.offset) { _, o in
                    Button(o.title) { actions.pickOther(o.id) }.disabled(!v.canSignInAgain)
                }
                ForEach(v.free) { a in
                    if a.kind == .current {
                        Toggle(a.title, isOn: .constant(true))
                    } else {
                        Button(a.title) { actions.useFolder(a.path) }.disabled(v.fixed)
                    }
                }
                Divider()
                if let install = v.install { Button(install) { actions.showInstallHelp() } }
                Button("Sign in to another account…") { actions.ask() }
                    .disabled(v.install != nil)      // greyed, with the line above saying why
            } label: {
                MenuWell(text: shown.text, tint: shown.tint, icon: shown.warns ? "exclamationmark.triangle.fill" : nil, fill: true, address: shown.address)
            }
            .faceMenuFill()
            .disabled(v.unnamed || !v.canSignInAgain)     // the name comes first (the line under it says so)
            .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
        }
    }

    /// The Folder pop-up: a new folder, or one on this Mac with who is signed in there (other profiles' dimmed).
    private var folderPopup: some View {
        Menu {
            if v.newFolderChosen {
                Toggle("New folder   \(v.newFolder)", isOn: .constant(true))
            } else {
                Button("New folder   \(v.newFolder)") { actions.useNewFolder() }
            }
            ForEach(folders()) { f in
                switch f.kind {
                case .taken: Button(f.title) {}.disabled(true)
                case .current: Toggle(f.title, isOn: .constant(true))
                case .free, .unfit: Button(f.title) { actions.useFolder(f.path) }.disabled(f.kind == .unfit)
                }
            }
            Divider()
            Button("Choose another folder…") { actions.chooseFolder() }
        } label: {
            MenuWell(text: v.newFolderChosen ? "New folder \(v.newFolder)" : v.existingFolder ?? "Choose…", mono: true, fill: true)
        }
        .faceMenuFill()
        .disabled(v.fixed || v.waiting)          // another folder never replaces one a sign-in is waiting on
    }

    /// A new folder only: which folder to link items from (a pop-up), and which items (keys under the label).
    @ViewBuilder private func shareRows(stacked: Bool) -> some View {
        let done = v.made                                    // the links are made with the Claude Code folder (Sign in)
        SRow(label: "Share from", info: "The Claude Code folder the items below are linked from, so edits there show up in this profile too. Sign-in, plugins and usage stay separate.", stacked: stacked) {
            Menu {
                Picker("", selection: Binding(get: { v.shareFrom }, set: { actions.setShareFrom($0) })) { ForEach(shareSources()) { Text($0.title).tag($0.id) } }
                    .pickerStyle(.inline).labelsHidden()
            } label: { MenuWell(text: v.shareFrom, mono: true, fill: true) }
            .faceMenuFill()
            .disabled(done)
            .alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
        }
        SRow(label: "Shared", info: "Linked into the new folder from the folder above. Lit keys are shared; the rest start empty in the new folder.", stacked: true) {
            WrapChips(items: v.sharedItems.map { ($0.title, $0.on) }) { actions.share(v.sharedItems[$0].id) }
            .disabled(done)
        }
    }

    // MARK: steps

    /// Step 1's lines once its folder is in place (or the sign-in is under way): Claude Code's sign-in in Terminal.
    @ViewBuilder private func signInLines(_ s: NewAccountValue.SignIn) -> some View {
        switch s {
        case .waiting:
            Text("Waiting for the browser…").font(.system(size: 11.5)).foregroundStyle(face.caution)
                .fixedSize(horizontal: false, vertical: true)
        case .done(let address, let already, let note):
            // the address in the drawn form (the stand-in while Show emails is off, never "hidden address" or real
            // text under a blur), as the Account field shows it; then the shared note, muted, with no address in it
            HStack(spacing: 0) {
                Text("Signed in as ")
                AccountValue(text: address, size: 11.5, reserve: false, privacy: privacy)
                if already { Text(", already in the folder") }
            }
            .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let note { BoxNote(text: note, size: 11.5, tone: .muted).fixedSize(horizontal: false, vertical: true) }
        case .failed(let why, let danger):
            // how the last sign-in window ended without an account: red for a failure, amber otherwise (as under Account)
            Text(why).font(.system(size: 11.5)).foregroundStyle(danger ? face.danger : face.caution)
                .fixedSize(horizontal: false, vertical: true)
        case .toDo:
            sub("Sign in from Account: Terminal opens, then approve in the browser")
        }
    }

    /// Step 2's lines: before Sign in, what it waits for; while the window's folder isn't made, the desktop-app look and
    /// its keys; then the window's own sign-in, checked against Claude Code's by account id.
    @ViewBuilder private var windowLines: some View {
        switch v.window {
        // the step waits, its keys off, until Sign in is done: never two steps live while Terminal waits for the browser
        case .later: sub("After Sign in")
        case .folder(let line, let help, let keys): windowFolder(line, help: help, keys)
        default:
            switch v.window {
            case .same: Text("Signed in to the same account").font(.system(size: 11.5)).foregroundStyle(face.ok)
                .fixedSize(horizontal: false, vertical: true)
            case .other(let words):
                Text(words).font(.system(size: 11.5)).foregroundStyle(face.caution).fixedSize(horizontal: false, vertical: true)
            case .signIn(let words, let open):
                HStack(spacing: 5) {
                    if open { ProgressView().controlSize(.mini) }
                    sub(words)
                }
                // its own key, here in its step (the foot has only Create): another profile's account too opens it (shared seats)
                Button(open ? "Show Claude window" : "Open Claude window", action: actions.openWindow)
                    .buttonStyle(.pill(go, compact: true)).disabled(v.busy || v.waiting)   // (never while Cancel or the switch removes its folder)
                    .padding(.top, 2)
            default: sub("Signed in")
            }
            // the one grey line: Code session records stay in the data folder they were made in
            Text(v.sidebarWords).font(.system(size: 10.5)).foregroundStyle(face.muted).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }

    /// Step 2 while the window's folder isn't made: the desktop-app line (checking, closed, open, or couldn't check), then its
    /// keys. Open (amber: it holds the step, it isn't a failure): Quit the desktop app, Check again or Continue anyway;
    /// couldn't check (red): Check again; otherwise Set up the Claude window, which looks again and makes the folder.
    @ViewBuilder private func windowFolder(_ line: NewAccountValue.Line?, help: String, _ keys: NewAccountValue.Window.Keys) -> some View {
        if let line {
            Text(line.text).font(.system(size: 11.5)).foregroundStyle(color(line.tone) ?? .secondary)
                .fixedSize(horizontal: false, vertical: true)
                .help(help)
        }
        if keys == .held { sub("The window's folder is made once the desktop app is closed.") }
        WrapFlowLayout(spacing: 8, alignment: .top) {
            switch keys {
            case .failed: checkAgain
            case .held:
                Button("Quit the desktop app") { confirmQuit = true }.buttonStyle(.pill(FaceTheme.ledAmber, compact: true))
                checkAgain
                Button("Continue anyway") { actions.setUpWindow(true) }
                    .buttonStyle(PillButtonStyle(tint: nil, compact: true)).disabled(v.looking || v.busy)
            case .setUp:
                Button(v.looking ? "Checking…" : "Set up the Claude window") { actions.setUpWindow(false) }
                    .buttonStyle(.pill(go, compact: true)).disabled(v.looking || v.busy)
            }
        }
        .padding(.top, 2)
    }

    private func sub(_ s: String) -> some View {
        Text(s).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    /// The steps, in their own panel: beside the cards (three or two columns, with the action bar at its foot) or under
    /// them (one column, where the action bar is pinned to the window's bottom instead).
    private func stepsPanel(bar: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // 1 Sign in (its Claude Code folder first), 2 the Claude window (only with one), then the Dock icon
            stepRow(1, state: v.signInStep, title: "Sign in", detail: v.signInDetail) {
                if let s = v.signIn { signInLines(s) }
            }
            if v.windowOn {
                stepRow(2, state: v.windowStep, title: v.usualWindow ? "Claude window (the usual Claude app)" : "Claude window",
                        note: v.windowStillOpen ? "still open" : nil, detail: nil) {
                    windowLines
                }
            }
            stepRow(v.windowOn ? 3 : 2, state: v.finishStep, title: v.finishTitle, detail: v.finishDetail) { EmptyView() }

            if bar { actionBar(hint: false).padding(.top, 8) }
        }
        .padding(14)
        .background(RaisedShape(finish: face.module, radius: face.moduleRadius))
    }

    /// A step: its mark (done green with a check; current green; held amber; failed red "!"; to come grey), its title, one
    /// grey line and what it holds.
    private func stepRow<C: View>(_ n: Int, state: NewAccountValue.Step, title: String, note: String? = nil, detail: String?,
                                  @ViewBuilder extra: () -> C) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                switch state {
                case .done: Circle().fill(Color(nsColor: LevelInk.green)); Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.black.opacity(0.7))
                case .bad: Circle().fill(Color.red); Text("!").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                case .warn: Circle().fill(face.caution); Text("!").font(.system(size: 12, weight: .bold)).foregroundStyle(.black.opacity(0.7))
                case .now: Circle().strokeBorder(go, lineWidth: 2); Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(go)
                case .held: Circle().strokeBorder(face.caution, lineWidth: 1.5); Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(face.caution)
                case .todo: Circle().strokeBorder(Color.secondary.opacity(0.7), lineWidth: 1.5); Text("\(n)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    if let note { Text("· " + note).font(.system(size: 12)).foregroundStyle(face.caution) }
                }
                if let detail { Text(detail).font(.system(size: 11.5)).foregroundStyle(Color.secondary).lineLimit(2) }
                extra()
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .overlay(alignment: .top) { if n > 1 { Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1) } }
    }

    /// Looks again right away (it also looks every 2 s), with a short "checking" state so the click shows.
    private var checkAgain: some View {
        Button {
            checking = true
            actions.checkAgain()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { checking = false }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.clockwise").font(.system(size: 9.5, weight: .semibold))
                    .rotationEffect(.degrees(checking ? 360 : 0)).animation(checking ? .linear(duration: 0.8) : nil, value: checking)
                Text(checking ? "Checking…" : "Check again")
            }
        }
        .buttonStyle(PillButtonStyle(tint: nil, compact: true))
        .disabled(checking)
    }

    /// Cancel on the left, Create on the right. When that doesn't fit one line (the steps panel in a narrow column), the buttons go on a line of their own
    /// below, still on the right, so no word is ever broken.
    private func actionBar(hint: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { cancelButton; Spacer(minLength: 6); actionNote(hint: hint); actionButtons }
            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 8) { cancelButton; Spacer(minLength: 6); actionNote(hint: hint) }
                HStack(spacing: 8) { actionButtons }
            }
        }
        .padding(.horizontal, hint ? 16 : 0).padding(.vertical, hint ? 10 : 0)
        .background(hint ? Color.black(face.light ? 0.03 : 0.12) : Color.clear)
        .overlay(alignment: .top) { if hint { EngravedRule() } }
    }

    private var cancelButton: some View {
        Button(v.removing ? "Cancelling…" : "Cancel") { actions.askCancel(); confirmCancel = true }
            .buttonStyle(.plain).foregroundStyle(.secondary).disabled(v.busy).fixedSize()
    }

    /// The error, else (in the window-wide bar) what comes next.
    @ViewBuilder private func actionNote(hint: Bool) -> some View {
        if let e = v.error { Text(e).font(.caption).foregroundStyle(.red).lineLimit(2) }
        else if hint { Text(v.hint).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1) }
    }

    /// The one key at the foot: Create, in every case. Signing in is the Account card's (its Sign in key), the
    /// window's keys are its step's: no key here repeats one. Create waits only on what the profile needs: its Claude Code
    /// folder (made by Sign in) and, with its own window, that window's folder (step 2); a sign-in still to do can follow
    /// from Settings, so the key is plain until the steps are done, green then.
    @ViewBuilder private var actionButtons: some View {
        // one word in every case (the Dock icon off too: the step above says what it does)
        if v.ready {
            Button("Create", action: actions.finish).buttonStyle(.primaryKey(compact: true)).disabled(!v.canFinish)
        } else {
            Button("Create", action: actions.finish).buttonStyle(.pill(go, compact: true)).disabled(!v.canFinish).help(v.finishHelp)
        }
    }
}

/// Signing in to another account, in one line like the Folder row: the address in a well as wide as the value column,
/// then Sign in and Cancel at the row's end, the same height as a pop-up and its key. In a narrow column Cancel is a
/// small × instead of wrapping. Return signs in, Esc cancels.
struct AddressRow: View {
    @Binding var email: String
    let canSignIn: Bool
    /// The field's grey words; New profile's says the address is optional.
    let placeholder: String
    let signIn: () -> Void
    let cancel: () -> Void
    let privacy: AddressPrivacy

    /// The field never gets narrower than this beside its keys: an address has to stay readable while it's typed.
    static let fieldMin: CGFloat = 160

    var body: some View {
        // one line with Cancel, one line with ×, or (narrow) the field on its own line with the keys under it. The
        // field's ideal width is fixed, so the column decides the form, not the address typed (no jump mid-typing).
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { field.frame(minWidth: Self.fieldMin, idealWidth: Self.fieldMin, maxWidth: .infinity); signInKey; cancelKey }
            HStack(spacing: 6) { field.frame(minWidth: Self.fieldMin, idealWidth: Self.fieldMin, maxWidth: .infinity); signInKey; closeKey }
            VStack(alignment: .leading, spacing: 6) {
                field
                HStack(spacing: 6) { signInKey; closeKey }
            }
        }
    }

    private var field: some View {
        AddressWellField(placeholder: placeholder, text: $email, onSubmit: signIn, onCancel: cancel, privacy: privacy)
    }
    private var signInKey: some View {
        Button("Sign in", action: signIn)
            .buttonStyle(.pill(FaceTheme.ledOn, compact: true)).disabled(!canSignIn).fixedSize()
    }
    private var cancelKey: some View {
        Button("Cancel", action: cancel).buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize()
    }
    private var closeKey: some View {
        Button(action: cancel) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
            .buttonStyle(PillButtonStyle(tint: nil, compact: true)).fixedSize().help("Cancel")
    }
}
