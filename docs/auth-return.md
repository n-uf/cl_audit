# Coming back from a browser sign-in

Operator, 2026-12-13: "on cl_audit dock double click to move to the dashboard -> this interferes with the returning after auth in
browser -> perform inventory of all backs from the browser auth and ensure landing to the same settings always".

## The rule

A sign-in is started from a page and card. While it runs, and for **2 minutes after it ended**, every way back into cl_audit
lands on that page and card, with the sign-in's result or progress shown there. It never opens the launcher palette or the Dashboard
instead. Once the person deliberately goes elsewhere, or the grace is over, a plain Dock click opens the launcher and a double-click
opens the Dashboard, as before.

cl_audit never opens the browser itself for a sign-in (`NSWorkspace.open` is used only for web pages such as the install page and
Claude's status page). Every sign-in opens **Terminal** on Claude Code's own `claude auth login` for the profile's one folder,
and Claude Code opens the browser. The browser comes back to Claude Code on a local address, so there is **no URL scheme of
cl_audit's** in the way back; the only address cl_audit answers is `cl-audit://dashboard` (the Capacity widget's click).

## Where it lives

- `Sources/AuthReturn.swift`: the place, the pending return, the one decision (`AuthReturn.decide`), and its file
  (`auth-return.json` in the agent's folder: the folder signed in, the profile's id, the page ids, two dates; nothing secret).
  One pending return; the newest sign-in replaces an older one. A file, because a sign-in is started by the settings app, a
  profile's Dock icon app or the agent, and the first two answer a Dock click.
- Every sign-in starts through `ClaudeLogin.startLogin` or `SignInWindow.start`, and both write the pending return
  (`AuthReturn.begin`), so no flow can forget. `ClaudeLogin.logIn` (the launcher, the menu bar, a Dock icon, a Dashboard key)
  makes its start itself, with where the key was.
- `ManagerUI.arrive(_:)` (Launcher.swift) is the one place the settings app answers a return: it asks `decide`, then shows the
  place. `togglePalette` (every Dock click), `applicationDidBecomeActive`, Settings…, press-and-hold, a cold start, the end of a
  sign-in and the agent's records all call it. `showMain` ends a pending return unless it is the way back, so a flow that forgot
  to ask would at worst be a deliberate choice, never a wrong landing that stays.
- `SettingsModel.landOn(_:)` selects the page (the Switch page's key first), and the card is scrolled to
  (`AuthReturn.accountsCard` is the id of a profile page's Accounts card).

## Time

- **Grace: 2 minutes** after the sign-in ended. The result lines stay 10 s ("Signed in.") or 90 s (anything else) in the in-use box
  and the agent confirms the account within seconds; someone back from the browser, or double-clicking the Dock icon twice,
  is well inside it; a Dock click minutes later is a plain one.
- **Longest: 12 minutes** from the start for a sign-in that never says it ended: the sign-in window's own timeout (10 minutes)
  plus the grace.
- A login is not taken for ended in its first 25 seconds (Terminal and `claude auth login` take a moment to show).
- The end is known by: the sign-in window ending (S1, S2a, S4), the switch, first-run and default-profile pages seeing the account
  (S2b, S3, S5, S6), or a look every 3 seconds in the settings app while a return is pending at whether the login still runs
  (any start); the agent, deciding on a Dock icon's click, looks once, at that time.

## Deciding who returns where (profile Dock icons)

A profile's own Dock icon (its click is answered by the agent, DockIconPanel) starts a sign-in from its details panel (S10). Its click normally
shows the usage peek or the details panel. While that profile's sign-in is **waited for** (its Terminal login still runs) and
within **2 minutes of the start**, the click instead asks cl_audit to land on the place the sign-in left: for most starts
Settings ▸ that profile ▸ Accounts card, where the result shows; for one started from a Dashboard card (S7) the Dashboard. The panel
and the peek say nothing about a sign-in finishing. Chosen: once that Terminal login is closed (ended or cancelled), or the 2
minutes are over, a plain click shows the usage peek again, even with the pending return alive in its grace or a login left
running in Terminal for the 12 minutes: the peek is not locked away. (cl_audit's own Dock icon has no peek, and keeps landing for
the whole of the grace.) Another profile's icon is not affected. Dock icon apps have no sign-in rows in their Dock menu, so there is
no other start there.

A pending file whose dates lie more than 60 seconds ahead of the clock (a wrong date, a restored copy) is expired and removed, never
waited for; one that doesn't decode is removed too. A change to the file (an end, a clear) is made only while it still holds the
sign-in that was read (same folder, same start), so another process starting a new sign-in is never overwritten; it is written
under a private temp name, owner only from the start, and renamed in.

## What a return does to a window that is open

The person's own returns (R1–R3, R7, R8, R11) land on the place and bring the window forward; the page is reloaded only if nothing
there is waiting for Apply (`SettingsModel.reloadIfClean`). The system's (R4 ⌘-Tab, R5/R6 a sign-in finishing, also one started
from the menu bar or a Dock icon, S9/S10) never move a window: one on the place shows the result itself, one on any other page is
left as it is, a window the person closed stays closed after "Signed in." and only an activation (the person came back to cl_audit)
opens it, with nothing on it to lose.

## Starts

Every start opens Terminal (which opens the browser). "Place" is what `AuthReturn` remembers.

| # | Starts at (page and card) | Opens | End noticed by | Place remembered |
|---|---|---|---|---|
| S1 | Settings ▸ profile ▸ Accounts card: "+ Sign in with another account…" | Terminal, cl_audit's own sign-in window (`SignInWindow`) | the window's poll every 2 s (login exit, then the app's verified word) | that profile's Accounts card |
| S2a | Settings ▸ profile ▸ Accounts card: the red in-use box's "Sign in…", no address | the same | the same | that profile's Accounts card |
| S2b | Settings ▸ profile ▸ Accounts card: sign in again with an address | Terminal script (`SwitchRunner.signInAgain`, `ClaudeLogin.startLogin`) | its timer reads the folder's account and a marker file | the page shown (the Accounts card) |
| S3 | Settings ▸ Switch page (a standby account, or Terminal's account) | Terminal script (`SwitchRunner`) | its timer, as S2b | the Switch page and its key |
| S4 | Settings ▸ New profile (the draft's Account) | Terminal, sign-in window | as S1 | the New profile page (it scrolls itself); the draft stays in the model |
| S5 | First-run page, step 2 "Sign in…" | Terminal script on `~/.claude` | `followFirstRun` every few seconds | the first-run page |
| S6 | Settings ▸ Default profile page | Terminal script on `~/.claude` | the page's timer, 2 s | the default-profile page |
| S7 | Dashboard card: "Sign in" notice key (also "Sign in with another account") | Terminal script (`ClaudeLogin.logIn`) | the login no longer runs (looked at, 3 s) | the Dashboard |
| S8 | Launcher palette row: "Sign in" | the same | the same | that profile's Accounts card (the palette closes; it is no place to come back to) |
| S9 | Menu bar profile menu: "Sign in…", "Sign in to another account…" (the agent's process) | the same | looked at on a click, or by the settings app's timer | that profile's Accounts card |
| S10 | Profile Dock icon: details panel "Sign in" (the Dock icon's process) | the same | looked at on a click, or by the settings app's timer | that profile's Accounts card |
| S11 | any of S1–S6 with the window closed in between | | | the profile's Accounts card |

Not starts of a browser sign-in: the Claude app's own sign-in (done in the Claude window; cl_audit only reads its log and
`config.json`, and the Switch page's alert already opens the Switch page), "Use a week reset…" (Terminal runs Claude Code's
`/limit-reset`, no sign-in), and the plan-ended notices (words only, no key).

## Returns

"Before" is what 26.12 did; "now" is the landing while a sign-in is pending or in its grace.

| # | How the person or the system comes back | Reaches cl_audit as | Before | Now |
|---|---|---|---|---|
| R1 | Dock click, window closed, behind other windows or minimised | `applicationShouldHandleReopen` → `togglePalette` | closed: the launcher (the first-run page with no profile); behind: the window as it was; minimised: the window as it was | the place |
| R2 | Dock double-click: cl_audit has been in front for more than 0.5 s (measured from its activation, not from the first click) when the click comes, so a fast double-click from the background is two plain clicks (unchanged by this work) | the same, `wasInFront` | **the Dashboard** | the place |
| R3 | Press and hold on the Dock icon | `applicationDockMenu` with the button down | **the Dashboard** | the place |
| R4 | ⌘-Tab, the browser or Terminal handing control back, a click on the window | `applicationDidBecomeActive` | nothing moves; a closed window stays closed | the place (opened if closed; a window on another page is left as it is) |
| R5 | The sign-in finishing on its own: the window's end, the switch / first-run / default-profile page seeing the account, the login no longer running | `AuthReturn.endedNote` | the result line appears on whichever page is shown | nothing moves: a window on the place shows the result itself; a closed window stays closed; another page is left as it is |
| R6 | The agent saving the account's record | `Store.statusChanged` | the cards update where they are | as R5 |
| R7 | Settings… in the menu bar, a Dock icon's menu, ⌘, | `showSettingsWindow` | Settings ▸ General (`openDefault`), the place lost | the place (for another profile's page or card: that page, the return ends) |
| R8 | Click on the profile's own Dock icon | `IconHost` reopen, `DockIconPanels` | the usage peek or the details panel | the place, through cl_audit, while its Terminal login runs and within 2 minutes of the start; after that the peek again |
| R9 | Dashboard from its own key, the Window ▸ Dashboard item (⌘0), the Dock menu's Dashboard, the menu bar's Dashboard, the launcher's ⌘D; the Launcher menu item; the page keys; the Capacity widget (`cl-audit://dashboard`) | `showMain`, `openLauncher`, `application(_:open:)` | that page | that page: **the choice ends the pending return** |
| R10 | Another Settings page, a link to another card | selection change, `showMain` with a profile | that page | that page; the return ends |
| R11 | cl_audit started by the Dock click (it wasn't running); started by "Settings…" of a Dock icon's menu (`--settings`) | launch | the Dashboard; Settings ▸ General | the place (the same as R7 for `--settings`); started by the Capacity widget's link: the Dashboard (R9) |
| R12 | The grace over, or 12 minutes from the start | | the launcher / Dashboard as above | the same: plain again |

R2, R3 and R4 (the Dock when the window was closed) and R7 are the ones that landed wrong before; R1 lands wrong when the window
was closed (the launcher) and R8 always. R5 and R6 only moved nothing. R9 and R10 are the person's choice and still are.

The widget's address `cl-audit://dashboard` is treated as R9, not as a way back: someone clicking a Dashboard link asked for the
Dashboard.

## What is checked

`Checks/run.sh surfaces` drives `AuthReturn.decide` for every start row × every return (R1–R8, R9, R10) × seven times the sign-in can
be in (waiting with the login running, unknown, just started, ended and seen now, in the grace, past the grace, past the
longest), then the funnel (`ClaudeLogin.startLogin`), then the real window (`ManagerUI.arrive`): closed window, double-click, press and
hold, activation, Settings…, the Switch page's key, New profile's draft, a page that is gone, the Dashboard card's key, and after
the return is over a double-click opening the Dashboard and a Dock click the launcher. `Checks/run.sh signin` checks the sign-in
window's own funnel: its start leaves the Accounts card, its end starts the grace, Cancel and a replaced sign-in.

Only the real Mac can confirm: the Dock itself (single, double and press-and-hold clicks as macOS delivers them, and whether a
click also activates the app before the reopen), ⌘-Tab out of Terminal, a real browser sign-in end to end, and Spaces and full-screen.
