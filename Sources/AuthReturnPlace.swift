// The settings model's part of AuthReturn: what page it shows (to be remembered when a sign-in starts) and showing a remembered
// place again. No view here: the place is the model's selection, its Switch key and the card to scroll to.

import Foundation

extension SettingsModel {
    /// The page Settings shows, as a sign-in's start remembers it (AuthReturn.WindowState): its id, the Switch page's key and
    /// whether it is a profile's own page (which has the Accounts card).
    func shownPage() -> (selection: String?, switching: String?, isProfile: Bool) {
        (selection, switching, accounts.contains { $0.id == selection })
    }

    /// Settings on the place a sign-in left: its page selected (the Switch page's key first), the card scrolled to once it is drawn.
    /// false when the page is gone (the profile was removed, the setup finished): Settings ▸ General (or first run) shows instead.
    @discardableResult
    func landOn(_ place: AuthReturn.Place) -> Bool {
        landing = true
        defer { landing = false }
        // the reload replaces the profiles with the saved ones: not while anything typed is unsaved (waiting for Apply, or typed a
        // beat ago and not autosaved yet), which the reload would drop; only a window the person opened by choice gets here
        if accounts == saved, !saving, !autosaving { reloadIfClean() }
        if let key = place.switching { switching = key }
        let target = place.selection ?? homeSelection
        guard isValid(target) else {
            if !isValid(selection) { selection = homeSelection }
            return false
        }
        selection = target
        scrollTo = accounts.contains { $0.id == target } ? place.section : nil
        return true
    }

    /// The selection changed with a sign-in pending: another page than the one it left is the person going elsewhere, so there
    /// is no way back to the place to keep.
    func leftSignInPage() {
        guard !landing, let p = AuthReturn.pending, p.place.page == .settings, selection != (p.place.selection ?? homeSelection) else { return }
        AuthReturn.clear()
    }
}
