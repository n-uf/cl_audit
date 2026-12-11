# Design notes

Sketches and design pages for cl_audit, kept as single self-contained HTML files. Open one in a browser. They use
sample addresses only (ann@example.com and the like); no real accounts appear in them.

A sketch shows what was proposed at the time. The app and the CHANGELOG say what shipped.

## Current

- [ui-fixes-2026-11.html](ui-fixes-2026-11.html): approved 2026-11-15. The dashboard card, Settings ▸ Accounts and the
  card states (signed in, a different account in Terminal, signed out or expired, the Keychain not handing the sign-in
  over, a switch with one step left).

## App sketches

- [plan-ended-sketch.html](plan-ended-sketch.html): an account whose Claude plan ended (2026-12-11, from a real expiry): "ended"
  in the menu bar, "Plan ended · no Claude plan on this account since 11 Dec" in the menu, NO PLAN · SINCE 11 DEC on the card
  with one muted line, the launcher and Dock tiles; detected from Anthropic's profile answer, re-checked hourly; being built.
- [capacity-widget-sketch.html](capacity-widget-sketch.html): capacity across all accounts. Approved 2026-12-11 (sketch
  3), with a setting for where it shows on the Dashboard: the top (default), the first card, above usage history, the
  top panel (compact, in the header between the title and the page keys) or off; and a menu bar item for when the next
  N% comes back (approved); being built. What's left now as a percentage of an Ultra week (the plan to compare with is set in Settings; plan sizes
  from each account's usage tier), how many accounts are full, one timeline (last two days, now, the next seven at your
  pace) with every known reset, renewal and a cancelled account's end on it, Ultra ticks on the y-axis (100% always),
  whether your pace is covered, and the month's spend. Shown in the widget (three sizes), on top of the launcher (the
  Dock icon's click), as the Dashboard's top card, and a Settings ▸ General ▸ Capacity card.
- [accounts-two-apps-sketch.html](accounts-two-apps-sketch.html): Settings ▸ Accounts when the Claude app and Terminal
  are on different accounts. Approved 2026-11-23; being built. The split is a warning in amber: one zone from the panel's
  top edge with the ACCOUNTS header inside it, Terminal's account (its numbers, a TERMINAL | APP badge, not selectable,
  Sign the app in) and the Claude app's (Sign Terminal in, the two keys at one width), then the standby accounts with
  today's mint selection; red stays for signed out or expired. ACCOUNTS and FOLDER are their own sections (CLAUDE CODE
  goes), one line per section header. Also the after states, today vs proposed, the Dock icon's panel (one window key with
  the card) and its six-item menu, the dashboard card and the menu bar row.

- [waiting-on-you-sketch.html](waiting-on-you-sketch.html): "Waiting on you", round 3 (2026-11-30): per profile the
  Claude Code sessions that need a permission or an answer, or have just finished, in plain words (no hooks or files shown
  to the user). The card's list collapsed by default to "› WAITING ON YOU" and its count; open, a fixed window of 3 rows
  moved by small up and down keys or a scroll. The menu bar's count and its menu (3 rows, then a submenu); the
  notification; Settings ▸ the profile's WAITING ON YOU card (OFF | NEEDS YOU | + FINISHED) and the Claude Code
  permissions card (accepted in concept), both folded to one line by default; a two-sentence approval with Cancel and
  Allow. What a row's click does is still open. Built since (operator, 2026-12-01): WAITING ON YOU is not folded; it is
  open and built like the other cards (CLAUDE WINDOW: its switch's row first, the lines under it).

- [dock-open-claude-sketch.html](dock-open-claude-sketch.html): Settings ▸ a profile's Dock icon and Claude window
  cards (2026-12-01), round 14: exactly what the cards show after the update (today's cards dropped; a "what changes from today" table at the end), every row down to Usage panel: With Dock
  icon, Opens from and Click go; Open Claude is new ("after the usage", "at once" when Usage shows for is NONE, "usage
  only"); Runs stays as "Dock app runs" (At login · With Claude · When you start it); with the Claude window off nothing about
  it shows (no Open Claude, no Claude open dot, no With Claude); a row-by-row list. As the operator decided: one Open Claude switch in DOCK ICON, shown only when the
  profile's Claude window is set up and on (off: a Dock click shows the usage only; on: the usage, then Claude); the
  details panel stays on Press and hold; Click, Opens from and With Dock icon go; Dock app runs always shows, with its
  line; what saved settings become. Earlier rounds added a second switch, kept Click or hid Runs. Approved 2026-12-01,
  being built.

- [shared-account-sketch.html](shared-account-sketch.html): Settings ▸ Accounts when this profile's account is also in
  use (or on standby) in another profile (2026-12-01): one line inside the IN USE box under its numbers, in an info cyan
  (not amber, not the links' blue), instead of the amber lines under the list. Approved 2026-12-01, being built.
- [waiting-filter-slots-sketch.html](waiting-filter-slots-sketch.html): two proposals (2026-12-01). A filter on the
  card's open WAITING ON YOU list (All · Needs you · Finished with counts, the existing segmented control, shown whenever
  Notify when is + Finished), and fixed slots so the bars and keys of the cards in one dashboard row line up (one slot per
  limit, as many as the row's card with the most; fewer leaves a slot empty). Approved 2026-12-01; being built.
- [credits-bar-sketch.html](credits-bar-sketch.html): two proposals (2026-12-01). Credits drawn in the card's own look as a
  third limit row (pills at a limit, segments in Segmented, a third ring or number in the other looks). Round 3, the
  operator's pick "Running" (2026-12-01): while spending, an amber lamp, "spending this month" and a light running along the
  lit part, instead of the amber line under the bars; then near the cap ("$16 left", the segments past 80% red) and used up
  (all red, the lamp red and steady, no motion). Round 4: amber from the first cent (never green), Credits always a
  full-width bar (also under the FULL panel), "of $164" left and the amount right, and three ways to say which one pays now
  (lamps on the paying rows, "on credits" in the FULL panel, the plan badge). Round 5, the operator's pick: B, the FULL
  panel's "on credits", plus the Credits bar's next segment breathing while credits pay (only Credits ever pulses),
  replacing the running light; the parked bar option C (exact fill, dimmed amber). Approved 2026-12-01; built in 1822.
  Since then (the operator, 2026-12-02): the P mark gives way to words after "Credits" ("not in use now", "not used this
  month", "in use now", "in use · $16 left", "used up this month"), the bar is slate grey while not in use, and the amount's
  colour follows how much of the cap is used (grey $0, amber under 80%, red from 80%). The sketch now shows only this.
- [double-bar-pace-sketch.html](double-bar-pace-sketch.html): pace as a double bar (2026-12-05, the operator's idea): a
  thin neutral bar for the window's time gone above each limit's bar, in place of the Pace look's white tick, on the
  dashboard card, the macOS widget and the Dock icon; also over the Segments look. Approved 2026-12-06, all of it, with a
  per-surface setting "Time gone: Mark · Bar" beside each look picker (Bar on the dashboard and widget, Mark on the Dock
  icon by default); cl_quick's usage menu follows the same look.
- [new-profile-sign-in-first-sketch.html](new-profile-sign-in-first-sketch.html): New profile, signing in (2026-12-07),
  round 4, from what a sign-in can and can't do (a table: the browser decides the account, `--email` only pre-fills, a
  sign-in is a Keychain item named after its folder and is never copied, an existing signed-in folder is used where it is).
  So the Account pop-up goes: Folder first (new, or a signed-in folder no profile uses), then "Signed in" with a Sign in key;
  the sign-in panel says what happens, including coming back, and follows it live; yellow means needs you now (a solid
  yellow disc, a yellow lamp on the key), green only done; an account another profile has is one amber line. Rounds 1–3 lit
  the pop-up green, kept "Choose an account", and used a white disc for the current step.
- [settings-messages-toast-sketch.html](settings-messages-toast-sketch.html): Settings' grey line right of the profile tiles
  (saved, added, removed, cancelled, couldn't) moves into the floating note "What this does now" already uses (2026-12-07):
  failures red and kept until closed, the rest gone after 6 s; Saved and Saving stay in the status display only. Approved
  2026-12-07, with an addition: the top display shows the note's short title too ("CANCELLED · WORK"); being built.
- [stale-icon-sketch.html](stale-icon-sketch.html): old numbers in the menu bar icon (2026-12-05): the hatched bars read
  like a level, so one sign of "old" replaces what the icon draws: A an amber warning triangle, B an amber clock, C the
  age ("48m"), D the triangle and the age together (the operator's idea, recommended); today's hatched bars for
  comparison. D approved 2026-12-05.
- [stale-data-sketch.html](stale-data-sketch.html): old numbers said plainly (2026-12-01): hatched bars, dimmed numbers, an amber
  "43 min old" in the menu's header and the card's badge, and one amber line "Numbers from 14:02 · the usage service is busy,
  next try in 2 min"; today's grey bars and faint busy line for comparison. Approved 2026-12-01; being built, with an
  addition (the operator, no sketch): always a muted "Updated 14:02 · 12 min ago", and "Last refresh failed: … · next try
  in 2 min" in grey while the numbers are still recent.
- [accounts-dock-sketch.html](accounts-dock-sketch.html): the Accounts split in the Dock icon's panel and its six-item
  menu (option A, amber, ACCOUNTS inside the zone); approved 2026-11-22, shipped in 26.11.88.
- [profile-shows-on-sketch.html](profile-shows-on-sketch.html): New profile with ON THIS MAC (Claude window, Dock icon,
  Menu bar) and the cohesive sign-in steps; approved 2026-11-22, shipped in 26.11.89.
- [limit-resets-sketch.html](limit-resets-sketch.html): week resets as first decided (a ↺N count and an in-app USE
  RESET). Superseded 2026-11-29: Claude doesn't give resets to cl_audit, so "Use a week reset…" opens Terminal running
  Claude Code's own `/limit-reset weekly`, from 95% (cl_kit WeekReset).
- [ui-fixes-sketch-2026-11-22.html](ui-fixes-sketch-2026-11-22.html): the 2026-11-22 UI fixes round (the Backups list,
  one stepper with units, the in-use click, the usage-only tile's folder).
- [at-limit-sketch.html](at-limit-sketch.html): what a card shows while a limit is full.
- [inuse-look-sketch.html](inuse-look-sketch.html): how the account in use is marked.
- [switch-ux-sketch.html](switch-ux-sketch.html): the Switch page.
- [move-resume-gaps-sketch.html](move-resume-gaps-sketch.html), [session-move-sketch.html](session-move-sketch.html):
  moving sessions between profiles.
- [quick-chat-sketch.html](quick-chat-sketch.html), [quick-chat-followups-sketch.html](quick-chat-followups-sketch.html):
  quick chat.
- [large-widget-sketch.html](large-widget-sketch.html): the large widget.
- [strip-display-sketch.html](strip-display-sketch.html), [app-top-strip-sketch.html](app-top-strip-sketch.html): the
  usage strip.
- [app-icon-sketch.html](app-icon-sketch.html), [alpha-mark-sketch.html](alpha-mark-sketch.html): the app icon and
  mark.
- [login-security-badge-sketch.html](login-security-badge-sketch.html): the sign-in security badge.
- [profile-colours-sketch.html](profile-colours-sketch.html): where a profile's colour shows (dot, edge, edge and wash);
  not decided yet.
- [profile-colours-2-sketch.html](profile-colours-2-sketch.html): round 2, on today's Settings tile bar: a dot before the
  name plus a light or stronger tint of the key face, with or without a foot line; not decided yet.
- [settings-sidebar-1A.html](settings-sidebar-1A.html): the Settings sidebar, kept for later.

Older sketches (earlier rounds, kept for the record):

- [app-faces-sketch.html](app-faces-sketch.html): the app's faces (Dock icon, window, menu bar).
- [app-dock-off-sketch.html](app-dock-off-sketch.html): what a profile shows when its Dock icon is hidden.
- [app-watch-only-sketch.html](app-watch-only-sketch.html): what a profile includes, and a usage-only profile.
- [change-account-sketch.html](change-account-sketch.html), [change-account-sketch-2.html](change-account-sketch-2.html):
  changing a profile's account (Profile settings ▸ Claude Code), rounds 1 and 2.
- [cleanup-uninstall-updates.html](cleanup-uninstall-updates.html): clean-up, uninstall and Claude updates.
- [general-settings-sketch.html](general-settings-sketch.html): Settings ▸ General, with About in column 1.
- [profile-seat-design.html](profile-seat-design.html): profiles and Claude account seats.
- [profile-sketch.html](profile-sketch.html): a profile's Dock icon and Claude window.
- [settings-harmonize-sketch.html](settings-harmonize-sketch.html): profile settings in one pattern.
- [settings-widget-sketch.html](settings-widget-sketch.html), [sketch-round2.html](sketch-round2.html): settings,
  widget and menu bar sketches, and round 2.
- [unsaved-name-sketch.html](unsaved-name-sketch.html): a name or label changed but not saved.

## Theme proposals

Looks kept for later, not built.

- [theme-flat-graphite.html](theme-flat-graphite.html): Flat graphite (2026-12-07), the skin of the settings-messages sketch,
  which the operator liked: flatter than Std (no grain or engraving), soft two-stop keys, hairlines, a dark display with
  coloured text. A possible fourth face in cl_ui.

## Architecture

- [architecture/architecture-review.html](architecture/architecture-review.html): processes, files and the target
  layering (app, flow engines, ProfileCore, safe files).
- [architecture/profilecore-audit.html](architecture/profilecore-audit.html): the profile and account rules, and the
  steps to the shared library.
- [architecture/architecture-concept.html](architecture/architecture-concept.html): the earlier concept.
- [architecture/switch-atlas.html](architecture/switch-atlas.html): every screen around a switch.
- [architecture/session-move.html](architecture/session-move.html),
  [architecture/session-export.html](architecture/session-export.html): moving and exporting sessions.
- [architecture/transplant-research.html](architecture/transplant-research.html): what claude-transplant does
  (session transfer), as a reference.

## Site

Sketches for cl-audit.n-uf.com, in [site/](site/).

## Rules

- One profile, one folder: a profile has exactly one Claude Code folder, and cl_audit never creates extra or hidden
  folders for its accounts. Standby accounts are never read.
- No huge buttons: actions are compact keys.
