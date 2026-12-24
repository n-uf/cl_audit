// SwitchView: the Switch page (Switch.swift), opened from the dashboard's at-limit box, the alert's Switch button and
// the Dock and menu bar menus. It says what stays, what follows and what will happen. Read-only for now: the switch
// itself comes in a later build, so its key is off and one grey line says so.

import AddressPrivacy
import AppKit
import audit_ui
import Combine
import ProfileCore
import UserNotifications

/// The alert's Switch button (Reader.swift posts it, main.swift's --post-alert gives it its button), answered here in
/// cl_audit's own window: the Switch page. A tap on the alert itself only brings cl_audit forward, as before.
extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        defer { done() }
        guard let key = response.notification.request.content.userInfo[SwitchAlert.keyField] as? String else { return }
        if SwitchAlert.isQuiet(response.actionIdentifier) {
            // Cancel switch on "the switch is waiting for you": the runner's own cancel, only while Claude Code's sign-in waits
            // (a cl_audit started just for this button has no switch to cancel and quits again below)
            if response.actionIdentifier == SwitchAlert.cancelSwitch {
                DispatchQueue.main.async { if self.launched { self.manager.cancelWaitingSwitch(key) } }
            }
            // started just for this button: show nothing, quit. (A Later within 5 s of opening cl_audit yourself quits it
            // too, but only while none of its windows is on screen yet.)
            DispatchQueue.main.async { if Date().timeIntervalSince(self.launchedAt) < 5 { self.quietLaunch = true; self.quitIfQuiet() } }
            return
        }
        guard SwitchAlert.opensPage(action: response.actionIdentifier, category: response.notification.request.content.categoryIdentifier) else { return }
        DispatchQueue.main.async {
            if self.launched { self.manager.closePalette(); self.manager.showSwitch(key) } else { self.pendingSwitch = key }
        }
    }

    /// cl_audit at the front: its alerts still show.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }
}

/// An alert with a Switch account… button: one category for every alert (its words name no account), and the target
/// rides along in the alert's userInfo.
enum SwitchAlert {
    static let category = "switch"
    static let action = "switch"
    static let later = "later"
    /// "the other account is back"'s Stay (26.11.13 and earlier): an old alert's button still needs no window.
    static let stay = "stay"
    /// Categories older builds registered: taken away when the categories are set again.
    static let retired: Set<String> = ["switchBack", "switchWaitingLinked"]
    static let keyField = "switch"
    /// "the switch is waiting for you" (SwitchWaiting.swift): Show switch (the `action` above) and Cancel switch.
    static let waitingCategory = "switchWaiting"
    static let cancelSwitch = "cancelSwitch"

    /// A response that opens the Switch page: the Show/Switch button of any alert, or a plain click on "the switch is waiting
    /// for you" (the other alerts' plain click only brings cl_audit forward, as before).
    static func opensPage(action: String, category: String) -> Bool {
        action == self.action || (action == UNNotificationDefaultActionIdentifier && category == waitingCategory)
    }

    /// A button that needs no window: Stay, Later, Cancel switch.
    static func isQuiet(_ action: String?) -> Bool { action == stay || action == later || action == cancelSwitch }
}

/// What the settings app shows when it starts. An alert's Stay or Later can start it in the background (macOS hands
/// the button to cl_audit): then it does that, shows nothing and quits, instead of opening the Dashboard.
enum LaunchPlan: Equatable {
    case quiet              // started only for Stay or Later
    case waitForAlert       // started by an alert: its button may still be on its way; shown after a moment unless quiet
    case show

    static func decide(launchAction: String?, launchIsDefault: Bool?) -> LaunchPlan {
        if SwitchAlert.isQuiet(launchAction) { return .quiet }
        if launchAction != nil || launchIsDefault == false { return .waitForAlert }
        return .show
    }
}

extension SwitchAlert {

    /// The alerts' categories: Switch account… and Later; Show switch and Cancel switch.
    static func categories() -> [UNNotificationCategory] {
        [UNNotificationCategory(identifier: category,
                                actions: [UNNotificationAction(identifier: action, title: SwitchWords.button, options: [.foreground]),
                                          UNNotificationAction(identifier: later, title: "Later", options: [])],
                                intentIdentifiers: [], options: []),
         UNNotificationCategory(identifier: waitingCategory,
                                actions: [UNNotificationAction(identifier: action, title: SwitchWaiting.showButton, options: [.foreground]),
                                          UNNotificationAction(identifier: cancelSwitch, title: SwitchWaiting.cancelButton, options: [])],
                                intentIdentifiers: [], options: [])]
    }

    /// Registers the alerts' categories (`categories()`), kept with any others but the per-account ones older builds made
    /// ("switch.<key>"), and waits until macOS has the one asked for (up to 2 s): setting categories doesn't say when it's
    /// done, and an alert added before would show without its buttons. The target rides in each alert's userInfo. Never on
    /// the main thread.
    @discardableResult
    static func register(center: UNUserNotificationCenter = .current(), wanting: String? = nil) -> String {
        func current() -> Set<UNNotificationCategory> {
            var got: Set<UNNotificationCategory> = []
            let done = DispatchSemaphore(value: 0)
            center.getNotificationCategories { got = $0; done.signal() }
            _ = done.wait(timeout: .now() + 2)
            return got
        }
        let ours = Set(categories().map(\.identifier))
        var set = current().filter { !$0.identifier.hasPrefix("switch.") && !ours.contains($0.identifier) && !retired.contains($0.identifier) }
        categories().forEach { set.insert($0) }
        center.setNotificationCategories(set)
        let wanted = wanting ?? category
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline, !current().contains(where: { $0.identifier == wanted }) { usleep(100_000) }
        return wanted
    }
}

extension SwitchTileDisplay {
    /// The display beside a profile's tile (audit_ui's: TileDisplay.swift): its switch's, else its restore's, else a restore that stopped
    /// half way (also one cl_audit stopped in: its page finishes it or undoes it).
    init(entry: AccountEntry, model: SettingsModel) {
        let runners: [any ObservableObject] = [model.switchRunner(of: entry.id) as (any ObservableObject)?, model.restoreRunner(of: entry.id)].compactMap { $0 }
        // (it names accounts: drawn again when Show emails changes)
        self.init(live: LiveValue([model, AddressPrivacy.shared] + runners) { Self.shown(entry, model)?.value }, open: { Self.shown(entry, model)?.open() })
    }

    private struct Shown {
        let value: TileDisplayValue
        /// What a click does (nothing while its page is open already).
        var open: () -> Void = {}
    }

    private static func shown(_ entry: AccountEntry, _ model: SettingsModel) -> Shown? {
        if let r = model.switchRunner(of: entry.id) { return switching(entry, model, r) }
        if let r = model.restoreRunner(of: entry.id) { return restoring(entry, model, r) }
        return stopped(entry, model)
    }

    private static func switching(_ entry: AccountEntry, _ model: SettingsModel, _ runner: SwitchRunner) -> Shown? {
        let open = model.selection == SettingsModel.switchID && model.switching == runner.key
        let to = runner.targetShort ?? "the other account"
        switch runner.phase {
        case .waiting:
            return Shown(value: .init(top: "Switching ●", bottom: "to \(to)", tone: .mint, topLit: true)) { model.showSwitch(runner.key) }
        case .reached where open: return Shown(value: .init(top: "Switched to", bottom: to, tone: .mint))
        case .other(let e) where open: return Shown(value: .init(top: "Signed in as", bottom: AccountNames.short(e), tone: .amber))
        case .timedOut where open: return Shown(value: .init(top: "No sign-in", bottom: "try again", tone: .amber))
        case .failed where open:
            let w = SwitchRunner.failedWords(runner.receipt, moved: runner.movedShown)
            return Shown(value: .init(top: w.l1, bottom: w.l2, tone: .warn))
        case .ready where open:
            return Shown(value: .init(top: "Switch from", bottom: AccountNames.short(AccountView.of(Store.status(for: entry)).numbersOwner ?? "its account"), unlit: true))
        default: return nil
        }
    }

    /// While a restore of the profile runs, its page is open, or it stopped half way: "Restoring ● / 52 of 86", "Restored / 86 back",
    /// amber "Restore stopped / Finish or undo".
    private static func restoring(_ entry: AccountEntry, _ model: SettingsModel, _ runner: RestoreRunner) -> Shown? {
        let open = (model.selection == SettingsModel.restoreID || model.selection == SettingsModel.importID) && model.restoring == runner.key
        let imp = runner.isImport, stoppedWords = imp ? "Import stopped" : "Restore stopped"
        switch runner.phase {
        case .closing, .writing, .undoing, .sidebar:
            return Shown(value: .init(top: runner.undoing || runner.phase == .undoing ? "Undoing ●" : imp ? "Importing ●" : "Restoring ●",
                                      bottom: runner.phase == .writing ? "\(runner.progress.done) of \(runner.progress.total)" : "the window", tone: .mint, topLit: true)) { model.showRestore(runner.key) }
        case .done where open:
            return Shown(value: .init(top: imp ? "Imported" : "Restored", bottom: "\(runner.receipt?.back ?? 0) \(imp ? "files" : "back")", tone: .ok))
        case .stopped: return Shown(value: .init(top: stoppedWords, bottom: "Finish or undo", tone: .amber)) { model.showRestore(runner.key) }
        case .failed where open: return Shown(value: .init(top: stoppedWords, bottom: "nothing written", tone: .warn))
        case .ready where open: return Shown(value: .init(top: imp ? "Import from" : "Restore from", bottom: imp ? "a file" : "a backup", unlit: true))
        default: return stopped(entry, model)
        }
    }

    private static func stopped(_ entry: AccountEntry, _ model: SettingsModel) -> Shown? {
        model.unfinishedRestore(of: entry.id).map { u in
            Shown(value: .init(top: u.importedFrom != nil ? "Import stopped" : "Restore stopped", bottom: "Finish or undo", tone: .amber)) { model.showRestore(finishing: u) }
        }
    }
}

/// One standby account in the card's Switch account menu: its offer (Switch.swift). Never its usage: a standby account
/// isn't read.
struct CardTray: Identifiable {
    let offer: SwitchOffer
    var id: String { offer.key }
}

extension AccountEntry {
    /// The standby accounts the card's Switch account menu lists, in the order a full limit offers them (AccountBook.offerOrder).
    func cardTrays(now: Date = Date()) -> [CardTray] {
        switchOffers(now: now).map { CardTray(offer: $0) }
    }
}

