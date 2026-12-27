// SwitchView: the Switch page (Switch.swift), opened from the dashboard's at-limit box, the alert's Switch button and
// the Dock and menu bar menus. It says what stays, what follows and what will happen. Read-only for now: the switch
// itself comes in a later build, so its key is off and one grey line says so.

import AddressPrivacy
import AppKit
import audit_ui
import Combine
import ProfileCore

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

extension CardTray {
    /// The standby accounts the card's Switch account menu lists, in the order a full limit offers them (AccountBook.offerOrder).
    static func trays(for entry: AccountEntry, now: Date = Date()) -> [CardTray] {
        SwitchOffer.all(for: entry, now: now).map { CardTray(offer: $0) }
    }
}

