# Changelog

All notable changes to cl_audit are listed here, newest first.

cl_audit uses calendar versions, `YY.M.R` (see README ▸ Versioning): the year and month of the
release date, then a counter within that month. The number can't signal a breaking change, so read
the notes before updating.

## Unreleased

- **Codex and Antigravity profiles in the menu bar**: **In the menu bar** on a tool's page (off until you switch it on) puts its
  icon among the Claude profiles', in the one order and with the same looks. Its menu has the limits by group, the credits,
  **Open Terminal** (Codex), **Refresh now**, **Dashboard** and **Settings…**. cl_audit's Dock menu lists these profiles with
  Claude's, and someone with only these tools is no longer offered **Set up cl_audit…** there. Their 5-hour and weekly percents
  are kept in the limit history, and removing a profile removes its history.
- **The data folder stays yours alone**: cl_audit sets its folder to owner-only whenever it writes there, also when it was
  started with a looser umask.
- **Codex and Antigravity profiles on the Dashboard and in the launcher**: each has its own card in the grid of Claude's, a key in
  the top strip and a row in the launcher, in the one order you can drag. Antigravity's card shows its limits by group (Gemini, Claude
  and GPT) and asks **Enable reading** or **Disable** before anything runs `agy`; a Codex card shows its credits and opens Codex in
  **Terminal** on its folder when you ask. A click on a tool's row or card head opens its page. Someone with only these tools sees
  their cards, not "No profiles yet". The **Other tools** card is gone: these profiles take its place.
- **Codex and Antigravity profiles in Settings**: their tiles stand beside the Claude profiles in one order you can drag, and each
  has its own page: name, colour and badge, on or off, the folder it reads, alerts (level and "back" notice), and for Antigravity
  whether cl_audit may run `agy`. **＋ Add profile** asks whose profile it is: Claude, Codex or Antigravity. Removing one removes it
  from cl_audit only; the program's folder is left as it is. Badges say the program once there are two.
- **Newer shared libraries**: cl_audit is now built with cl_kit 26.12.7, cl_ui 26.12.3 and agent-usage 0.4.0. The update check's
  request now goes through cl_kit's SafeNet: HTTPS only, a capped reply, and nothing cached or kept.
- **Encrypted `.dmg` exports require a longer password**: new encrypted `.dmg` exports now require at least 12 characters for the
  password (up from 8); older 8–11 character `.dmg` exports still open and import as before.
- **The widget can read only what it draws**: its sandbox opens one folder of summaries, written for it without folders, account ids or
  tokens, and no longer cl_audit's whole folder with your profile list, records and backups. A profile whose name is an address reads
  "hidden address" on the Claude usage widget; on Capacity that follows Show emails, as before.
- **Requests with your sign-in keep nothing on the disk**: OAuth requests to Anthropic use an ephemeral session with no disk cache or
  cookies, and any earlier `Cache.db*` files in cl_audit's cache folders are removed on startup.
- **A profile can be turned off without removing it**: Settings ▸ a profile ▸ Profile ▸ **Enabled**. Off, cl_audit doesn't read it, shows it
  nowhere but in Settings and sends no alerts for it; its Dock and menu bar icons go. Its folder, sign-in, history, backups and
  settings are kept, and turning it on brings it back as it was. Claude and your other programs don't notice.
- **Backups can take much less room**: Settings ▸ General shows what they really take on the disk and offers **Make compact**, which keeps
  what several backups share once and compresses the older ones. Each is compared byte by byte first, its original stays until two
  later starts have proved the copy, and it goes to the Trash only when you say so. New backups in an empty backups folder are compact from
  the start. An older cl_audit doesn't see compact backups.
- **cl_audit asks before a compact backup goes**: over 10 GB it offers the oldest ones that may go, and backups of removed profiles stay
  until you move them to the Trash. One an unfinished switch or restore needs is never offered.
- **Settings says when a newer cl_audit is out**: about once a day, while it's open, cl_audit asks GitHub for the latest release, with nothing
  about you in the request. "26.12.3 is out" on Settings ▸ General ▸ About opens its page; nothing is downloaded or installed. **Updates**
  there turns it off, and then nothing is asked.
- **Diagnostics**: Settings ▸ General ▸ About ▸ **Diagnostics…** looks at cl_audit itself, its agent, your profiles' folders and account records,
  shared readings, the Waiting on you helper, the backups and the Dock icons, and says what is fine and what isn't. It only reads. The
  report can be copied or saved as JSON to send to someone, without addresses, ids, keys, folders, your name or your profiles' names.
- **An encrypted export that macOS won't open without saying why** now says that macOS gave no reason, where it said nothing.
- **The list of backups that may go leaves the page once it isn't true any more**: it stayed when another look found others.
- **The billing history stays small**: past months are put away compressed, with every line kept.
- **cl_audit takes less room itself**: its program is a fifth smaller (15 MB, in the app and in its background agent alike), with nothing you
  see or wait for changed.
- **A status line dated ahead of the Mac's clock counts as every other reading does**: up to five seconds, where it was a minute.
- **The Dock icon apps are small programs of their own**: each was a whole copy of cl_audit; now it is a program of under 1 MB that
  draws the icon and hears the click, with no sign-in, Keychain, network or program-running code in it and no entitlement. The panels a
  click opens are shown by cl_audit's background agent, and look and work as before; if the agent isn't running, a click opens cl_audit.
  cl_audit makes the icon apps again once, by itself, after the update.
- **The shared libraries are the 2.0 ones** (cl_kit, cl_ui, agent-usage's consumer library): nothing you see changes. A sign-in's token
  now sits in a type that can't be printed, logged or saved, and numbers read directly from Anthropic are shared with your other programs
  only when Anthropic's own reply for that sign-in named the account.
- **Your programs share what they measured**: cl_audit keeps each account's limits in a small file of its own that other
  programs of yours can read, and shows a newer reading of theirs (cl_quick's, once its matching update is out) with its own time and
  source. The files hold percents, times and an opaque key: never an address, a name, a path or a token, and nothing leaves the
  Mac. Each limit is the newest anyone saw, and a limit only cl_audit reads stays beside it. With no numbers of its own (a first
  start, a Terminal sign-in that is gone) cl_audit shows theirs. While theirs are fresh it leaves out up to two scheduled reads in
  a row, and Claude Code is only ever asked by one of the programs at a time. Alerts and history still go by cl_audit's own reads
  only.
- **A busy Anthropic is left alone**: when its reply names a time to come back, cl_audit waits for it, also at Refresh now, and so
  do your other programs that share readings.
- **Uninstalling moves things to the Trash instead of deleting them**: the Dock icon apps and cl_audit's folder with its
  settings, saved usage and **session backups**, which were deleted for good before, and in a backups folder of your own only the
  backups cl_audit made. What can't be moved stays, is named with the reason, and can be tried again.
- **Dragging cl_audit to the Trash asks only when it's really gone**: after 5 seconds, so an update or Put Back never brings the
  question up (and takes it away if it stands). It is now **Move Data to Trash** or **Keep Data**, and either one ends the background
  agent for good.
- **Codex and Antigravity limits on the Dashboard**, for those signed in to them on this Mac: one read-only card. With Claude alone
  nothing changes. Antigravity's come from its own command, which runs only after you press Show limits.
- **Billing remembers what you said and when**: prices, dates and cancellations are also kept with their history in a private file,
  taken over from your settings with nothing lost (the settings as they were are kept beside it). A row says so when something
  recorded contradicts itself. Capacity and the month's total work as before, and an older cl_audit still reads its settings.
- **A sign-in you stopped no longer leaves a stuck Terminal window behind, or gets in the way of the next one**: if you
  cancelled (or it timed out) before its window appeared, the window could open later, say "no such file" and stay open. It
  now closes itself without starting a sign-in (cl_kit 26.12.5; cl_quick needs its matching update).
- **A full limit's card takes its wide layout in two columns again**: in the Segmented and Pace looks, a dashboard card
  as narrow as two columns make it at the window's smallest (448 pt) drew the narrow one, with a small box and countdown.
- **The words beside a full limit no longer run into its bar**: on the dashboard's cards, the Dock icon's panels,
  Settings ▸ Accounts' boxes and the preview under Settings ▸ Dock icon ▸ Usage panel, each row is now its name, bar and
  percentage on one line with the reset words ("in 47 h 59 min", "full · resets 13:35") under them, and the bars start and
  end together. The name's column is as wide as the widest name, so a long model name is shown whole; where the full box
  then doesn't fit beside the rows, it goes under them. The Usage panel preview no longer spills past its card.
- **A dashboard row's bars line up again beside a full limit**: since 26.12.1 the card with a full limit had slots a few
  points shorter than its neighbours', so its second bar sat higher than theirs. A one-limit row's full box also has room
  for its "back" line now.
- **Usage parsing and read timing run in an open-source library**: how Anthropic's usage reply, Claude Code's answer, the profile
  reply and Claude's status page are read, and when the reader reads, now live in
  [agent-usage](https://github.com/n-uf/agent-usage) (Rust), which this app links in. Nothing you see changes. The library is
  never given a login; the Keychain read, the network requests and running `claude` stay in the app.
- **A tick for the time gone is on every limit bar**: the thin tick that shows how much of a limit's window has gone now
  sits across the 5-hour, weekly and model-scoped (Fable) bars in the menu bar menu's rows, the Dock icon's panel in every
  look, the dashboard cards' Glow and Numbers looks, Settings ▸ Accounts' boxes, the launcher's account rows, a card's other
  rows while one limit is full, and the widget (its Glow look, its Fable week and its rows of many profiles). The Pace and
  Segments cards had it only with Mark picked. It is white in the app and in the plate's ink in the widget. None for old
  numbers, a window that is over or its first percent, and a full limit shows none either, now also on the Pace and
  Segments cards with Mark picked.
- **Time gone is Mark unless you picked Bar**: the dashboard cards' and the widget's Time gone settings now start as Mark.
  A Bar that an older version saved without your picking it reads as Mark; a Bar you pick from now on stays Bar.
- **Glow's two ticks differ by shape**: the time-gone tick is a small, thin one (1.5 pt wide, 2 pt proud of the bar above and
  below), and the tick where the limit is heading stays inside the bar, so the two can't be taken for each other.
- **VoiceOver** says "31% of the window gone" on each bar that carries the tick.
- **The medium widget with one profile shows its labels whole**: with the Fable limit shown, "5-hour", "Week" and "Fable" and
  their numbers no longer cut ("5-h…") or wrap ("34 / %"); each limit's name and number sit over its bar and the reset words under it.
- **The app, its agent and every Dock icon app are smaller**: code nothing uses and the symbols are left out of the program.
- **The saved usage files are yours alone**: each profile's record in `status/` (it holds the accounts' addresses) and the copy
  beside it can now be read by your user only (0600, was 0644), the ones already there too. What is in them hasn't changed, so a
  script of yours that reads them goes on working.
- **What cl_audit's data takes on the disk**: `/Applications/cl_audit.app/Contents/MacOS/UsageDock --measure-storage` prints it by
  category (backups of your profiles and of removed ones, restores, billing, limit history, shared readings, Dock icon apps),
  apart from what clones share. It only looks, and prints sums: no name, path or address.

## 26.12.1 — 2026-12-15

- **Back from a browser sign-in, cl_audit lands on the page you left**: while a sign-in is waiting, and for 2 minutes after
  it ended, a click, a double-click or a press and hold on cl_audit's Dock icon, ⌘-Tab, Settings… in the menu bar and a click
  on the profile's own Dock icon all bring the window to the Settings page and card the sign-in was started from (the
  profile's Accounts card, the Switch page, New profile, first run), with its result there, instead of the launcher or the
  Dashboard. Opening the Dashboard from its own key or menu item ends it, and a plain Dock click works as before. A sign-in
  that finishes never reopens a window you closed and never swaps the page you are on; the profile's own Dock icon goes
  to cl_audit only while its Terminal login is open and for the first 2 minutes, then it shows the usage peek again.
- **Cards in a row of the Dashboard line up**: the Capacity card in the first place now ends where the profile cards beside it
  do, top and bottom, whatever their heights (its chart grows into the room, and any rest is empty space inside the card);
  there is no setting for it, and nothing to change.
- **A settings label is never cut**: "Show Claude's status problems" (Settings ▸ General ▸ Privacy) read "Show Claude's stat…". A row's label column now
  grows to the card's longest label and a longer one wraps onto a second line, in every Settings page and card; a control
  that doesn't fit beside its label (the When full choice in a narrow menu bar card) goes under it; tile names and the
  sign-in and moved-account notes wrap too, and a tile keeps its height whichever one is chosen. The Render check fails
  when a picture of one shows a label cut.
- **Plans have a list price until you type yours**: a Billing row with no price typed uses its plan's list price (Ultra
  $200, Max $100, Pro $20 a month), shown in the price field with a small "list" beside it. The month's total, the Capacity card, the widget,
  the menu bar item and the launcher block count it, so "No price set" and "1 not priced" now appear only for a plan whose
  size isn't known. Type a price to override it; clear the field to go back.

- **The Capacity timeline shows when money goes out**: a renewal inside the 7 days is a tick on the axis with its label
  ("Work $200", same-day ones together), and when the next renewal is further away the row says so at the right edge
  ("Work renews 23 Dec · $200 ›"), in the Dashboard's card, its popover and the large widget.

- **Billing: two switches in place of Active | Cancelled, and rows that line up**: each paid account's row in Settings ▸
  General ▸ Billing (and on the account's own page in Settings ▸ the profile ▸ Accounts) now has a **billing** switch,
  lit while the plan is billed (off is what Cancelled was), and a new **capacity** switch. Switch capacity off and the
  account is left out of everything in Capacity: the total, "when all are full", the timeline and the next resets, the
  widget, the menu bar item and the launcher block. Its row in the Capacity card stays, dimmed, saying "Not counted:
  capacity switched off in Billing". Billing's month total is not changed by it. A team seat has the capacity switch too. The
  dates, prices and switches now line up from row to row ("Renews" and "Ends" rows no longer sit differently), and
  typing a price or a day no longer pushes anything: the "$" and "est." stay where they are and the hint ("Return saves ·
  Esc undoes") is always whole, in Settings and in the Dashboard's popover (where the price goes under the date to give
  it room). With every account switched off, Capacity says "Every account is switched off" and still shows the month's
  money in the card, the launcher block and the widget; the menu bar item stays quiet, and a switched-off account's reset
  week no longer holds the item's state for up to 30 minutes. An ended plan has no switch.

- **The menu bar says when a profile is signed out**: its icon reads "WORK sign in" in amber instead of two empty bars, and
  its menu says why instead of "No numbers yet": "Terminal is signed out", "Terminal's sign-in has expired" or "Terminal is
  signed in to another account". The icon's tooltip says the same.

- **Capacity in the menu bar**: it is on after the update (Always); turn it off, or have it show only when little is
  left, in Settings ▸ General ▸ Capacity ▸ Menu bar item. One item after your profiles' icons (or on its own when no
  profile has one in the menu bar) says what is left across
  all your accounts and when the next reset brings something back: "188% · Sat 09:00 +95%", with a small gauge. Only
  resets that bring something back are listed (a full account's may, at your pace). Below the level you choose it lights
  up and counts down instead ("7% · in 1 d 6 h +95%"), and only when that is also a small share of what all your accounts
  hold when full, so a single Pro account is not lit all week; a week that has just reset does not light it before its
  new reading is in. With every account full it shows the total alone. With no account with a plan, or every plan ended,
  it is not in the bar. Its menu has the numbers, who brings the next reset back, the
  timeline, Open the Dashboard and Capacity settings, which opens Settings ▸ General at the Capacity card even when
  cl_audit isn't running. Each profile's own menu has "All accounts … · 3 of 5 full" and "Next reset …" under its
  limits. Settings ▸ General ▸ Capacity ▸ Menu bar item chooses Always, Only when little is left, or Off, and the level;
  a change works at once. With Show emails off no address appears in the bar, its tooltip or what VoiceOver reads, and an
  address in its menu is the blurred stand-in a click shows.

- **A Capacity widget**: a second macOS widget, next to Claude usage, with the Capacity card's numbers on the desktop or in
  Notification Center. Large: the total, how many accounts are full, a timeline of up to two days back (once every counted account has readings) and 7 ahead with each
  reset and what it brings back, the next changes, what you use and whether it covers that, and the month. Medium: the
  number, the next three changes, covered or not and the spend. Small: the number, how many are full, and "Covered" or the
  next reset. Add it from Edit Widgets; its look is the one Settings ▸ General ▸ Widget sets for both widgets, and a click
  opens the Dashboard. It keeps right on its own while cl_audit isn't looking: it says how old a reading is, and when a
  reset has passed with no new reading it says the week has reset instead of showing a made-up number. With Show emails
  off it never holds an address. Settings ▸ General ▸ Capacity has a line saying where to add it.

- **A Capacity card on the Dashboard adds up what is left across your accounts**: one number in one unit, a share of a
  week of the plan you compare with ("188% of an Ultra week left · 3 of 5 full", with "of 310% when all are full" under
  it), a timeline of it over the past two days and the next 7 days with each reset marked by the account and what it
  brings back, one line on the pace you use and whether it covers that, and a row per account with its plan, its own
  bar, what it adds, when it resets and when it renews. Where it sits is Settings ▸ General ▸ Capacity ▸ On the
  Dashboard, and a change shows at once: on top (the default), as a short first card (a click opens the whole card),
  above usage history, in a compact **top panel** between the title and the Dashboard and Settings keys (the total,
  the next reset and how many are full; it gives up parts in order when the window is narrow, the total last), or off.
  A state with nothing to add up says so in words instead of a number: no account with a plan, no reading yet, every
  account signed out, every plan ended, no plan of a known size. An account signed out or without a plan, one whose
  week has reset and waits for its next read, and a plan that ended, stay in the list, dimmed, with the reason. Old
  readings still count and say how old they are. Accounts shown by their email address stay hidden until you click
  one, and a long name or address has a line of its own. The card keeps up with the profiles: it comes back when the
  first profile is added, takes a change that came a moment after the last read, and does nothing while the window
  can't be seen. A click on an account's payment in the list ("Renews 22 Dec est. · $200") opens its renewal or end
  day, price and its billing and capacity switches in place, the same fields as Settings ▸ General ▸ Billing.

- **The launcher shows Capacity on top**: the palette a click on cl_audit's Dock icon opens has a Capacity block above the
  search field: the total ("188% of an Ultra week · 3 of 5 full"), the timeline with the 100% line, and one line with what
  you use a week and whether that is covered, and at the right the month's total and the next renewal. A click on it opens
  the Dashboard at its capacity card (scrolled to it when it sits below the fold). The accounts, the search field and the
  keys (↑↓, ↩, ⌘↩, ⌘1–9, typing a filter) are as before: the block takes none of them, stays put while you type, and is one
  button for VoiceOver. The launcher opens as fast as it did, with the numbers it had; they are made fresh while it is open,
  whether the Dashboard is open or not, and nothing is read once both are shut. On a short screen the accounts scroll and the
  block and the search field stay. Settings ▸ General ▸ Capacity ▸ **In the launcher** switches it off (no block, no gap).
  With **Show emails** off the account that renews next is said as "hidden address". A plan with no price is said ("1 not
  priced") beside the month's total, and an estimated renewal is spoken as estimated. Typing a filter leaves the panel the
  size it was opened with and the block where it is, and the first opening doesn't change size when the numbers come in.

- **A cancelled plan's end day is no payment**: a plan cancelled with a typed end day no longer counts that month's payment
  on the end day itself because of the hour it was made at (the days are compared, in any time zone); the Capacity card, the
  launcher's block and Billing agree.

- **A hidden email address shows on a click, not when the pointer is on it**: with Show emails off, the address is drawn as a
  blurred stand-in. Pointing at it used to reveal it, which made it easy to show by accident while moving the mouse across a
  screen you are sharing. Now the pointer only turns into a pointing hand over it, and a click shows the address (a second
  click, moving the pointer off it, or switching away hides it again). In a row you can click, a click on the address only
  shows it, and a click anywhere else on the row does what it did. Account titles that open a menu (Settings ▸ Accounts) keep
  the address outside the menu while it is hidden: click the address to show it, click the arrows beside it to open the menu.
  The account rows of the menu bar icon's menu and of the dashboard's Switch account menu still show the address while the
  pointer is on the row. ⌃⌄ now only stands beside a title that opens a menu.
- **A profile Claude Code signed out says "Terminal is signed out", with its Sign in key**: when Anthropic refuses to renew a
  sign-in, Claude Code empties the saved one. cl_audit took that for a sign-in it couldn't read yet, and kept the old numbers
  with "the sign-in can't be read yet", as if it would pass. It now shows the profile as signed out on every screen, and with
  the profile's alerts on tells you once.
- **An account whose Claude plan has ended says so, everywhere**: a profile whose account has no Claude plan any more
  (a fixed-term plan that ran out) used to show "No numbers yet", "Usage service busy · retrying later", grey bars or "MAX ·
  READING…" for good. cl_audit now asks Anthropic which plan the account has, and when there is none it says so on every
  screen and stops reading its usage every few minutes; it looks again about every hour, and the moment a plan is back it
  reads as usual. Nothing alerts for it.
  - The menu bar icon and the Dock icon show the profile's label and "ended" in place of the bars, ring or numbers, in every
    style. The menu bar menu says "Plan ended · no Claude plan on this account since 11 Dec", and "No plan to read" under the
    account.
  - The dashboard card's badge reads "NO PLAN" over "SINCE 11 DEC", and its limits give way to one line: "This account's plan
    ended on 11 Dec. Its limits come back when it has a plan again." The Dock icon's panel says the same line. The palette's
    row says "Plan ended 11 Dec"; the widget says "Plan ended". Refresh now looks again at once.
  - A busy service alone never counts as "no plan", and neither does Claude Code's own record of the plan, which can lag a day
    behind.

- **A busy usage service no longer leaves a profile without numbers: Claude Code is asked next**: when Anthropic's usage
  service turns a read away (busy, a server error, an answer cl_audit can't read, a connection that failed or timed out), cl_audit now asks
  Claude Code, signed in to the same profile, for the same numbers right away, instead of waiting for the next try. Only if
  that has nothing either does the wait before the next try apply, as before (from 2 minutes, at most 10 in all).
  - The numbers show as usual; the refresh button's tip says "numbers from Claude Code" when they came this way.
  - Not asked when your Mac has no internet, or when the profile's sign-in was refused (that still goes the way it did:
    expired, renewed by Claude Code when it can).
  - One such ask at a time across all profiles. It sends nothing to a model, keeps no conversation and runs none of the
    profile's hooks or tools.

- **The usage service busy: the next try at most 10 minutes away**: when Anthropic's usage service turns a read away
  (429), the wait before the next try still grows from 2 minutes, but stops at 10 minutes in all (it was the read interval
  plus up to 30). A profile whose own read interval is longer keeps it.
- **Time gone: a thin bar above each limit's bar**: how much of a limit's window has passed (the 5 hours, or the week from
  one reset to the next) shows as a thin neutral bar above its usage bar, in place of the white tick. When the usage bar runs
  past the thin one, the limit is being used faster than time passes. The thin bar stays the same grey-white at every level,
  has no glow and follows the face's ink, so it reads in Silver too.
  - Each place that shows it has its own **Time gone** setting, **Mark** (the white tick, as before) or **Bar**, right under
    its look picker and only while the look draws time gone: the dashboard cards (Pace or Segmented; Bar by default), the
    widget (Pace or Segmented; Bar by default) and each profile's Dock icon (Pace bars; Mark by default, as the icon is tiny).
    The Dock icon's thin bar is 1.5 points high and clear of the numbers.
  - The Segmented look shows time gone too, on the cards and in the widget: the thin bar above the segments, or the tick
    across them, with the chip ("on pace") and "31% of the window gone" as in the Pace look.
  - Old numbers show no time bar, no tick, no chip and no "of the window gone" words (their line stays "resets in 4 days").
    A limit that is 100% used shows no chip, nor does one whose window
    has barely begun (less than 1% gone). VoiceOver reads the pace on each limit: "Week 38%, resets in 4 days, 31% of the
    window gone, on pace".
  - Not changed: the Glow look's projection tick, Rings, Numbers, the menu bar icon, the menus' rows and the panels by the
    Dock icon (their Pace look keeps the tick).
- **Old numbers show a warning sign in the menu bar**: when a profile's numbers are old (its menu says "48 MIN OLD"), its
  menu bar icon no longer draws hatched grey bars, which read like a level; an amber warning triangle and the age take
  their place: "WORK ⚠ 48m", then "3h", "2d". In every icon style (bars, ring, numbers); in the system's colours, the
  menu bar's ink. A full limit's countdown still shows after the triangle. The menu, card and Dock tile stay as they were.
- **Settings no longer says "Icons are up to date"**: after you add a profile or turn on Usage in the Dock, the line beside
  the profile tiles stays empty when the Dock icons needed no change, instead of that note staying there for good.
  "Added …" after a new profile stays as it was.
- **cl_audit says when Claude itself has a problem**: while Claude Code, claude.ai or the Claude API has an open incident on
  status.claude.com, a small amber dot (red for an outage) sits on each profile's menu bar icon and after its name on the
  dashboard card, with one line saying what it is: "Claude reports a problem: Elevated errors on Claude Code · since 14:10".
  The line is in the icon's menu and under the card's bars, and a click on it opens status.claude.com.
  - When the problem ends, the dot goes at once and the line stays, muted, for 30 minutes: "Claude resolved a problem at 15:02: …".
  - A refresh that fails on Anthropic's side (the usage service busy, a server error) while Claude reports a problem says so
    instead of "usage service busy", in the same one line and the problem's colour: "Last refresh failed · Claude reports a
    problem: Elevated errors on Claude Code · next try in 2 min", and old numbers' amber line "Numbers from 14:02 · Claude
    reports a problem: … · next try in 2 min". A failure that is your Mac's (no connection, a timeout) keeps its own words.
  - The menu bar icon's dot is its own small mark over the icon, so the System look's icon keeps the menu bar's ink in the
    dark, light and highlighted states. A click on the line in the icon's menu closes the menu.
  - Nothing is shown when nothing is reported or the status page can't be read: it never says "all fine".
  - The background agent reads the public status page at most every 5 minutes, once for all profiles (and once right after a
    failed refresh), with no cookies and nothing about you or your accounts in the request.
  - Settings ▸ General ▸ Privacy ▸ "Show Claude's status problems" turns all of it off (on by default); off, the page isn't read.
- **Where each limit is heading, and what moved the week**: on the dashboard card a limit's bar gets a small tick where it
  will stand at the reset if the present rate holds, and the line under it says so ("resets in 2 h 9 min · ≈61% at reset").
  The week's rate is the last 24 hours', the 5-hour's its window so far; in the first hours after a reset there is too
  little to tell, so no tick.
  - Past the end the tick sits at the end in red, and the line says when the bar fills: "100% by 22:29".
  - The tick is drawn on the Glow bars; the other looks show the words only.
  - While the week rose 5 points or more in the last 6 hours, one line under the bars says so ("+15 points since 16:29 ·
    atlas · 3 sessions · Opus 5.5 ›"); a click opens the usage history on a new Limit card at that jump. The card lists the
    week's jumps, newest first (when, how many points, what ran on this Mac in that time, the tokens), and beside the
    chosen one the likely drivers: the projects and models by their share of the tokens. A Limit key beside the other
    charts' turns the card on or off; it starts off.
  - It is an estimate: the percent is Anthropic's and the tokens are Claude Code's session files', so the card says
    "likely" and never "used 15%". With no session on this Mac in that time (claude.ai, the Claude app or another Mac), it
    says that instead of naming a project.
- **A week that jumps gets an alert**: when a profile's week rises 15 points or more within an hour, cl_audit sends one
  Mac alert, at the profile's alerts switch: "Claude Work's week rose 18 points in the last hour", with the likely
  drivers under it ("Likely: project atlas · Opus 5.5 · 3 sessions"). The drivers are the projects and models that used the most
  tokens in that hour, an estimate: Anthropic gives the percent and Claude Code's session files the tokens, so they
  don't match exactly.
  - One alert per spike: a week that goes on rising is the same spike, and the next one needs the week to have been quiet
    for 20 minutes. None for old numbers or at a profile's first reading.
  - With Usage history off there are no drivers to name, and the alert says where the week is now.
  - cl_audit keeps a small record of each profile's percents for this (two weeks at most, in its own folder, readable
    only by you, no addresses and no message text).
- **An Overview of your Claude use in the usage history**: the first chart, with its own key beside the others, shows for 7 d,
  30 d or all time: sessions, replies, tokens, active days, your streak (and your best), the hour and weekday you use Claude most
  and your favourite model, with a 26-week map of replies per day (point at a day for its count). It counts the profiles the keys
  above it leave on.
  - "All" starts at the oldest session Claude Code still keeps on this Mac and says so ("since 3 Nov"). Days before it are shown
    as a small grey dot in the map, not as quiet days, because Claude Code's own clean-up deletes the terminal's old sessions.
  - It is worked out on this Mac from the session files cl_audit already reads (time, model, token counts and session id of each
    reply; never your messages), only while the Overview is showing, and never leaves the Mac. Days and hours are your Mac's
    own, in the time zone it is in now.
  - It counts this Mac's session files only: sessions on another Mac or in claude.ai aren't in them, so a streak here can be
    shorter than yours.
- **Usage credits alerts at 50%, 80% and the cap**: with a spending cap, a profile with alerts on tells you as its spend
  crosses half the cap ("Claude Work has spent $82.00 of $164.00 in usage credits (50%)"), 80%, and the cap itself
  ("Claude Work reached its usage-credits cap ($164.00)", which stands in for "out of usage credits"). Each comes once a
  month, as the spend crosses it. A level already passed when cl_audit first reads the profile, or when the cap changes,
  isn't alerted, and a refund doesn't bring a level's alert back.
- **An alert when credits are spent while the plan has room**: Claude should spend usage credits only once a limit is
  used up (the 5-hour, the week, or a model's own week such as Fable's). If the spend goes up at two reads in a row while
  none is full, you get one alert: "Claude Work is spending usage credits while its plan has room", with "5-hour at 42%,
  week at 61% · $3.10 spent since 14:02". For a quarter hour after a full limit resets, the spend going up doesn't count
  (credits spent before the reset can show up late). It comes again only after two reads in which the spend didn't go up,
  or a quarter hour with no rise. "Claude Work is using usage credits" now comes only with a limit full.
- The credits alerts are never sent for numbers older than the read interval, and come once for profiles that share an
  account.
- **An alert when Terminal's sign-in is lost**: a profile whose Terminal sign-in was working tells you once when it's gone
  ("Claude Work's Terminal sign-in is gone", once a second read a minute later still finds none), or when
  it expired and won't come back by itself ("Claude Work's Terminal sign-in expired"): Anthropic refused it before its
  time, or cl_audit's own renewal failed twice in a row while the Mac was online. The everyday lapse of an unused
  profile's sign-in, which Claude Code renews the next time it runs, sends nothing, and neither does a renewal that failed
  offline. Sign in again from cl_audit to keep reading its usage.
- All of these come under the profile's own alerts switch, like the others.
- **Waiting on you sits under Claude window**: in Settings ▸ a profile, the WAITING ON YOU card comes right after CLAUDE
  WINDOW instead of after Sessions. It stays its own card and shows with the Claude window off too, since it watches
  every Claude Code session on the profile, the ones in Terminal included.
- **Credits look like the limits**: on the dashboard card and the Dock icon's panel, Credits is a third row drawn in the
  card's own look (a bar, segments, a third ring or a third number), across the whole card, also under a FULL panel.
  - It reads "of $164" and then what's spent this month, where a limit's percent sits. The amount's colour follows how much of the cap is used: grey at $0, amber under 80%, red from 80%.
  - While the plan pays, the words after "Credits" say so in grey: "not in use now", or "not used this month" at $0. What was spent shows on the bar in a calm slate grey, filled to the exact amount ($20.60 of $164 fills one and a half segments, never rounded up). The help always says the month ("Spent $20.60 of $164 this month").
  - Credits are spent only once a plan limit is used up, so only then does the row say "in use now" in amber, with the bar in amber: an amber lamp before "Credits" and the bar's partly filled segment breathe (the next empty one when the amount sits exactly on a segment's end), and the FULL panel ends with "on credits". From 80% of the cap it says what's left in red ("in use · $16 left"), and the segments past 80% turn red.
  - Used up (the cap reached, or out of credits): all red, a steady red lamp, and the FULL panel says "credits used up". Nothing moves.
  - Only Credits ever moves, never the 5-hour or the week, and not with Reduce motion or while cl_audit isn't the active app.
  - The amber "Using usage credits" line under the bars is gone from the card and the panel. The menu bar's menu keeps its line.
- **Old numbers are said plainly**: once a profile's numbers are older than three of its reads (and at least 30 minutes),
  their bars are hatched and the percents dimmed on the dashboard card, the Dock icon's panel, the menu bar menu and the
  menu bar and Dock icons. The card's badge and the menu say how old in amber ("43 min old"), and an amber line under the
  bars says when they're from and why: "Numbers from 14:02 · the usage service is busy, next try in 2 min".
  - Fresh numbers always say when they were read: "Updated 14:02" on the card's badge, "Updated 14:02 · 12 min ago" in
    the menu and the Dock icon's panel.
  - A refresh that failed while the numbers are still recent says so in grey under the bars: "Last refresh failed: usage
    service busy · next try in 2 min".
- **Settings shows the version and build at the top**: while nothing is being saved, the display in the top strip reads
  them as About's Version row has them ("26.12.0 · build 1735"), so a glance tells which build is open; it can be selected
  and copied. After a change it still shows "Saved · …" for a moment, then the version again. Its tooltip still says
  settings save as you change them.
- **The bars of a dashboard row line up**: the cards in a row now share fixed slots, the strip first (Claude window and
  Dock icon, or the usage-only Profile strip, one height for all), then one slot per limit, Credits counting as one. A card
  with fewer limits than its neighbours leaves the rest blank, a full week's rows take a slot each with the WEEK FULL box
  beside them, and Waiting on you comes under the slots. One card per row (a narrow window) has no blank slots; the
  Dock icon's panel and the widget are unchanged.
- **Reorder profiles from the dashboard's top strip**: drag a profile's key left or right, as the tiles in Settings. The
  others move aside, a lit socket shows where it lands, and letting go saves the order, so the cards, the menu bar, the
  widget and everything else follow ("Saved · order"). A click still shows or hides the profile.
- **Waiting on you in Settings is open, like the other cards**: no longer folded to one line.
  - One row per setting, each with its ⓘ: the switch, then while it's on "Notify when" (Off, Needs you, Finished too) and, while it notifies, Sound. The explanations moved into the ⓘ.
  - When turning it on or off, Details now shows the change to the profile's Claude Code settings file like a diff: the file's path, then exactly what cl_audit adds (green) or removes (red) under hooks. Nothing else from your file shows, so a token or key of yours never appears there. If the change can't be made, Details says why.
  - A click anywhere on the Details line opens it, and anywhere on the card's "WAITING ON YOU" line opens the list, not only on the arrow.
  - The card's open list also scrolls with the trackpad or the mouse wheel, a row at a time. At its first or last row, the scroll moves the dashboard instead.
  - With Notify when set to Finished too, the open list has a filter under its header: All, Needs you or Finished, each with its count. The card remembers the choice for each profile and starts on All. With Needs you there's no filter.
- **Calmer account notes**: amber is now only for things that need you.
  - After Sign in again on the same account, the in-use box says "Signed in." in grey, and the line goes after a few seconds. When Terminal signs in to the Claude app's account, which ends the mismatch, it says "Signed in as ann@example.com." in grey, for a few seconds too. Only another account is still amber, with its address, and stays.
  - When another profile has the account in use too, Settings ▸ Accounts says so in the IN USE box itself, as its last line in a calm blue: "Also in use in “Studio”, so both show these numbers." (or "Also on standby in “Studio”."). It used to be two amber lines under the list.
  - The Switch page and New profile say it in the same words as before, now in grey instead of amber. It is still never a block, and in New profile it no longer looks like a passed check.
- **The Dock icon card has one Open Claude switch**:
  - The card's rows: Usage in the Dock, Dock app runs, Usage shows for, Open Claude, Press and hold, Usage panel, then the looks as before.
  - Open Claude on (the default): a Dock click shows the usage for "Usage shows for", then opens Claude ("after the usage"). With Usage shows for at NONE, Claude opens at once ("at once"). Starting the Dock icon opens Claude, and quitting it quits Claude; its menu still has "Quit and keep Claude window". Off ("usage only"): a click shows the usage only, and the dashboard and the menus open Claude.
  - Usage shows for goes down to NONE only while Open Claude is on. With it off, the shortest is 0.25 s, as before.
  - Open Claude shows only while the profile's Claude window is set up and on. With the Claude window off, nothing about Claude's window shows in the Dock icon card: no Open Claude, no Claude open dot, and no "With Claude" in Dock app runs.
  - Runs is now "Dock app runs", the Dock icon's own app, not Claude: At login, With Claude (was "With its window"), When you start it (was "When started"). Its line under it stays.
  - The Click pop-up, Opens from and With Dock icon are gone. The Claude window card keeps its switch and its line, and the Default profile key where it had one.
  - A click no longer opens the large details panel. Press and hold opens it, and so do a double-click and ⌥-click.
  - Your settings carry over. Click ▸ Usage, then Claude becomes Open Claude on, with its duration kept. Click ▸ Open Claude becomes Open Claude on with Usage shows for at NONE. Click ▸ Details panel becomes off, and so does Opens from ▸ Only when asked, whatever the click was. Dock app runs keeps its choice. On a profile without a Claude window, With Claude shows and works as When you start it, which is what it did there, and comes back when the window is turned on.
  - A profile whose Click was Details panel, or whose Opens from was Only when asked, now has Open Claude off, so its Claude window no longer quits with the Dock icon.
  - If With Dock icon was off and a click opened Claude, Open Claude is now on, so quitting the Dock icon now quits Claude too. Turn Open Claude off if you don't want that.

## 26.12.0 — 2026-12-01

- **Use a week reset**: when your week runs low, cl_audit offers Claude's week resets through Claude Code itself.
  - It opens Terminal in the profile's own Claude Code folder running `claude "/limit-reset weekly"`. Claude Code shows the resets left and asks before using one. cl_audit doesn't count or use resets itself.
  - The menu bar menu has "Use a week reset…" after the week line, from 95% of the week and while it's full. cl_quick uses the same rule (cl_kit 26.11.11).
  - While the week is full, the card has a green USE RESET key above Switch account, and the Dock panel has one in its keys row.
  - It shows only when Claude Code offers week resets on that folder, and the folder has a Claude Code sign-in that reads. Usage-only profiles get it too.
  - Claude Code offers them only once Claude turns the feature on for the account, so for most accounts it doesn't show yet.
  - When Claude Code ends there, cl_audit reads that profile's usage again at once.
  - Nothing changes on the menu bar icon, the Dock icon or the alerts.
  - A key or another provider set in your login shell is left out of that run, as with Sign in.
- **cl_kit 26.11.11**: the week reset's rule and its Terminal script come from the kit, shared with cl_quick. Reading a sign-in's stored text is now cl_audit's own code; it works as before.
- **Usage credits as a third bar**: while usage credits are on for an account, a Credits bar shows under the 5-hour and week bars on the card and in the Dock panel, and as a third row in the menu bar menu.
  - With a spending cap: "$6.40 of $10", the bar filled to the share spent, and "this month" under it. Amber from 80% of the cap, crimson once the cap is reached or the credits run out.
  - In the menu bar menu the row lines up with the 5-hour and week rows: the bar in their bar column, then "$6.40 of $10 this month" (the "this month" left out when it doesn't fit).
  - Without a cap: no bar, just "$6.40 this month". With a cap but no amount spent in the reply: "Cap $10". With no amounts or no currency: "On". No amount is ever made up.
  - Credits read a while ago (the usual three missed reads) are drawn grey, as old numbers are, even under fresh numbers from Claude Code's status line.
  - Hidden while credits are off. Nothing changes on the menu bar icon or the Dock icon, and the "Using usage credits" line stays as it was.
- **Waiting on you**: a profile's Claude Code sessions that need your OK or an answer, or have finished a turn, listed under its usage. Off until you turn it on in Settings ▸ the profile.
  - On the card: one line under the bars, "› WAITING ON YOU" and the count of sessions that need you (a finished turn doesn't count). A click opens it, and the card remembers that per profile. Open, it shows at most 3 rows (the folder, the reason, how long it has waited): the ones that need you first, the longest waiting first, then the turns that ended, the newest first. With more, the up and down keys move the rows one at a time and "1–3 of 5" says where you are. The card never grows past 3 rows. With nothing waiting there's no line at all.
  - In the menu bar: a small amber count after the profile's icon while something needs you, and the rows in its menu under the Week line (3, then "2 more").
  - A turn that ended shows as Finished, Paused (its background tasks still running) or Stopped (it ended on an error). These don't count as needing you.
  - Notifications, per profile: Off, Needs you (the default), or + Finished, which adds a turn that finished, paused or stopped. A repeat replaces the earlier notification instead of stacking, and it goes away when the session moves on. Claude app sessions get no Finished notification, since the app sends its own. Sessions found waiting when cl_audit starts show without a notification, except ones under 2 minutes old. The sound can be turned off.
  - It needs Claude Code 2.1.326 or later. Turning it on checks the version first and says so if it's older.
  - Turning it on, or setting Notifications from Off, has macOS ask whether cl_audit may notify, if you haven't answered yet. If notifications for cl_audit are off in System Settings, the card says so.
  - In Settings ▸ the profile, WAITING ON YOU is folded to one line with its state ("on · needs you") and opens in place. Turning it on asks first: cl_audit adds a small helper to that profile's Claude Code settings, and turning it off removes it. A copy of the settings file is kept before each change. Your own settings stay as they are.
  - Only sessions on this Mac that have waited 6 s or more are listed. Cloud and SSH sessions aren't. When Claude Code's settings for the profile switch such helpers off, Settings says so and leaves that setting alone.
  - What's kept: a small log per profile in cl_audit's own folder with each wait's session id, its folder's path, why it waits and when. Never what a session says, a prompt or a tool's input. The list and the notifications show only the folder's last name. Folder names aren't hidden by Show emails.
  - The copies of a profile's Claude Code settings file kept before each change are whole copies, readable only by you, in cl_audit's own folder. Removing the profile removes them.
  - Removing a profile, moving it to another Claude Code folder, or uninstalling cl_audit takes the helper out of that profile's Claude Code settings. If the settings can't be changed when you turn it off, Settings says why and offers "Turn off anyway".

## 26.11.89 — 2026-11-29

- **Finding accounts on this Mac** now uses cl_kit's sources (26.11.9), the same as cl_quick's. The accounts found are the same.
  - Fixed: New profile's Folder pop-up no longer offers ~/.claude-switch, claude-transplant's store of accounts, as a Claude Code folder, nor names like ~/.claudeX or ~/.claude.old: only ~/.claude and ~/.claude-* folders. ~/.claude stays first.
  - An export still scrubs the addresses and ids in every ~/.claude* record, those folders included.
  - Only Claude Code's own backup names are read (.claude.json.backup, or with a time after it), and no link inside a folder is followed to a transcript or a session.
- **The Dock tile plug-in** (what draws a profile's icon inside the Dock) is built from its own few files: 791 KB instead of 20.6 MB.
  - It holds no sign-in, Keychain, process or network code, and the build fails if any reaches it.
  - It reads a profile leniently, so an entry the app can't read still draws a tile, with its unreadable fields at their defaults.
  - It draws the same face as the Dock icon app, from the same record.
- **Account rows in the menu bar menu and the dashboard's Switch account menu**, while addresses are hidden:
  - Moving to an address with the arrow keys doesn't show it, and nothing stays shown after the menu closes.
  - The words after an address (" · Terminal", the "…" after "Sign Terminal in to") are smaller and quieter.
- **Terminal's account follows cl_kit's one account rule, the same as cl_quick's.**
  - Claude Code's .claude.json is only a guess. Anthropic's answer for the sign-in cl_audit reads with is the verified word, and it wins when the two disagree.
  - So numbers that Anthropic says are this sign-in's now show under that account, where before they hid behind "Numbers for another account".
  - When the file and Anthropic's answer disagree, or the sign-in changes, cl_audit asks Claude Code itself once: a short claude in the profile's own folder that sends no message and keeps nothing. At most once every 10 minutes per profile, never for a standby account, never while a sign-in renewal runs, and only once the file has been left alone for a few seconds. At start-up only a profile whose file and Anthropic's answer disagree asks.
  - If Claude Code says another account than the sign-in read, those numbers hide again and the sign-in is read afresh.
  - A .claude.json that names an address but no account id now counts as signed in to that address. (Not yet in the quick look for a new sign-in, which still waits for an account id: a follow-up.)
  - A personal plan and a Team seat on one address stay apart: when only one side names the organisation, cl_audit no longer borrows it from the other.
  - The line "Claude Code's record has no address: sign in again in Claude Code." is gone; such numbers now show under Anthropic's account, or hide with the usual "Numbers for another account" line.
- A standby account whose organisation is found later no longer carries its old week onto that seat (the week was read before the seat was known).
- **New profile** puts the Claude window, the Dock icon and the menu bar in one ON THIS MAC card, under Profile, then Account, then the steps.
  - It gains a **Menu bar** switch, on to start. A new profile's icon is Two bars in the level colours, with its label and a countdown when full. Style and colours are set in Settings afterwards.
  - The colours sit in one row, as in Settings.
  - "Set when the folder was made" is said once, under Folder.
  - Profile settings keep their own Claude window, Dock icon and Menu bar cards.
- **New profile's steps** are now Sign in, Claude window, then the Dock icon.
  - **Sign in** makes the Claude Code folder and its links first. The Claude app may stay open: it never writes that folder.
  - **Claude window** (only with one) waits for the Claude app to close before it makes the window's folder, with Quit, Check again and Continue anyway. Then it checks the window's own sign-in.
  - A step waiting on the Claude app is amber, not red. Red is for failures.
  - The steps use progress colours: the current step green, a done one green with a check, one to come grey. They are never the profile's colour (a pink profile's current step was pink).
  - Until the profile has a name, every Sign in is off (the Account pop-up and its keys), and "Name the profile first." is a grey hint, not red.
  - Account is the one place to choose. Picking an account found on this Mac, or a folder in Folder, connects that folder as it is at once. Another choice can still replace it until something is made.
  - The Claude window step waits until Sign in is done.
  - The foot has Cancel and **Create**, which waits only on the folders the profile needs. A sign-in can follow from Settings.
- **New profile's Account pop-up** lists the other profiles' standby accounts too, as "Plan · Name's standby", after the accounts in use.
  - The accounts found on this Mac now come last, before Sign in to another account.
- **A usage-only profile's tile** shows its folder again, with "usage only" after it.
- **Menu bar icons** follow the profile order: a new profile's icon lands after the others, and a ⌘-drag goes back into that order.
  - If macOS keeps moving them, cl_audit stops after three tries, and a ⌘-drag stays until the profiles change.
- **Settings ▸ Accounts:** with a standby account selected, a click on the account in use clears the selection.
- **Settings ▸ Sessions ▸ Backups** shows at most three backups and scrolls for the rest, so the card stays its size.
- **Steppers** are one control: a display fitted to the widest value, so General ▸ Backups' two rows line up; they read "3 backups" and "30 days".

## 26.11.88 — 2026-11-23

- **The Claude app and Terminal on different accounts** now read in two names only: the Claude app and Terminal.
  - It is a warning in amber, not red: Terminal's numbers still work.
  - Settings ▸ Accounts puts both accounts in one amber band at the top, which says why the Claude app's account has no numbers.
  - Each account carries a TERMINAL | APP badge: its own half green, the missing half red.
  - Terminal's account has Sign the app in, which opens the Switch page.
  - The Claude app's account has Sign Terminal in. The two keys are one width.
  - If cl_audit doesn't know the Claude app's address yet, that row says to open the Claude window once.
  - The Switch page opens for Terminal's account even when something is missing, and says what.
  - The struck-through sign-in chips and the red "Terminal is signed in to …" lines are gone.
  - The dashboard card, the menu bar row and the Dock panel name Terminal's account, then say "Claude window on another account ›" in amber under it.
  - They keep Terminal's numbers above that line, and its alerts still come. The widget doesn't name the account, so it shows none.
  - While a switch waits for the Claude app, no numbers show under the app's account. Numbers whose account isn't known show nowhere.
  - A full limit never offers Terminal's own account: its numbers are the full ones.
  - That line is a link to the profile's Settings ▸ Accounts, at the band.
  - Show window turns amber on the card and the Dock panel.
  - The Dock panel names Terminal's account, marked "· Terminal", and shows the TERMINAL | APP badge by the name.
  - The Dock panel's keys sit in one row: Show window, Sign in, Dashboard and the gear.
  - Its old "Can't read …" and "Terminal: …" lines and its full-width key are gone.
  - In the split, the Dock panel shows no plan capsule.
- A profile's Claude Code settings are now two cards, ACCOUNTS and FOLDER (with Share from and Shared).
- Each section header's line is the only line under it.
- When the cl_audit agent isn't running, the Dock panel says so in full sentences and asks you to open cl_audit.
- Keys no longer end in "…" (Sign in, Export, Move to Trash, Pick folder). Menu items and links keep theirs.
- In New profile, Sign in to another account no longer needs an address. Leave it empty and pick the account in the browser.
- New profile's Claude Code card is now called Account.
- The note after the standby list is tidied reads "The standby list was tidied. Each account is listed once per plan."
- A profile's saved status and what its Dock icon shows now come from cl_kit, the code cl_audit shares with cl_quick, so both apps read and draw them the same way. Nothing you see changes, and Dock icons from earlier versions still read the new files.
- Renew sign-in and sign-out now run Claude Code with only a known list of settings from your Mac's environment. Ones like NODE_OPTIONS, model overrides, telemetry export and cloud credentials are no longer passed on. The CLAUDE_CODE_CERT and CLIENT settings still are.
- The quick chat now lives in cl_quick, and cl_audit no longer has one of its own.
  - Quick chat opens cl_quick on that profile's Claude Code folder.
  - Without cl_quick it reads Get cl_quick… and opens its site.
  - The ⌥Space shortcut and the Quick chat card are gone.
  - Empty old quick chat folders go to the Trash once, on their own.
  - Folders that still hold chats stay.
  - Settings ▸ General ▸ Backups shows how many are left, with Show in Finder and Move to Trash….
- **One account can now be in several profiles.** Each profile keeps its own Claude Code folder.
- Every profile on a shared account shows that account's numbers.
- An amber note says which other profiles have the account. It never stops Finish, a sign-in or a switch.
- New profile's Account pop-up lists the other profiles' accounts as choices. Picking one signs in to it in the new profile's own folder.
- A sign-in that lands on another profile's account is taken. It is no longer refused.
- Importing or moving profiles keeps an account that another profile has too.
- An account several profiles share is read once per read interval.
- Its limit alerts come once for the account, not from every profile on it.
- Before a switch to an account another profile's Claude window is on, the Switch page says that window shows the same sidebar.
- With Show emails off, the address field of Sign in to another account… shows the stand-in while you aren't typing in it.
- New profile's Sign in step draws the signed-in address as the stand-in, like the Account pop-up.
- New profile's Claude window switch is no longer locked once the folder is made.
- Turned on afterwards, its Claude window step checks that the desktop app is closed, then makes the window's folder.
- Turned off, it quits only the window this setup started and removes only the folder it made.
- A window this setup didn't start is never quit, and the switch says why.
- Create waits only for what the switch needs.

## 26.11.87 — 2026-11-21

- **Hidden addresses now show nothing of themselves.** With Show emails off, an address in a sentence, a menu row, an alert or a tooltip reads "hidden address", and where Settings draws one (an account's title, the Account pop-up, the Switch page, first run) it draws one fixed blurred stand-in, the same for every account, and the address itself only while the pointer is on it. The Switch account menus in Settings, the menu bar and the dashboard card (now a native menu) keep their rows apart while hidden: each account row draws the stand-in and shows its address only while the menu highlights it; the Dock icon's own menu is drawn by the Dock, which may show only the rows' titles ("hidden address"). The Forget… question says "hidden address" and holds the address in a label you reveal by pointing at it. A short name (a menu's "Switch to …", "Keep …") is "hidden address" too, no longer a first letter and three dots, and an account known only by its id ("account 1a2b3c4d") is hidden like an address. The setting is the same one in the same place (Show emails, key `showEmails` of `local.usage-n-uf`, the older `blurEmails` still read), and an unset one means hidden, with one exception so that nothing changes under you: the first time this version starts on a Mac where cl_audit was already set up (its profiles file is there) and neither key is stored, it stores Show emails on, once; a fresh install starts hidden and stays so. A move's Emails setting follows the same rule (a Mac with nothing stored counts as hidden), and Undo of an import that took it puts the setting back as it was.
- Lines kept in a record or a receipt no longer outlive the setting: "Usage: Claude Code on …" and the split's sentence ("cl_audit can't read … 's usage: Claude Code in Terminal is signed in to …") are built when they are shown (the status record keeps only the fact), and so are the Sessions card's backup titles ("Before switch to …"), quick chat's switch offer and its "switched to" line, the Switch page's notes (what stayed, what was left, why the window stays closed, a stopped switch, which says "its account" when the account it went for isn't one of the profile's), so turning Show emails off hides them at once, in the menus, the Dock icon's panel, the dashboard's cards and the pages. No error, note, notification or log names a folder under a window's claude-code-sessions (its folders are the account's and organisation's ids), whatever the setting: a folder that can't be made, a session that doesn't move, an Undo that can't put one back, and every other failed file operation say what failed in fixed words from the error's code ("the system refused it (no permission)", "the volume is read-only"), never the system's own text, which names the path. A switch that can't plan for an account not yet signed in here says "That account" instead of naming it. A personal organisation named after its address or account id ("<address>'s Organization") is shown as "Personal" and never proposed as a profile name; first run proposes no name made from a hidden address.
- **In earlier versions, some lines could still show an address while Show emails was off.** Until now "hidden" showed each address's first letter, its domain and roughly its length (`y•••••@example.com`) in sentences, menus, tooltips and alerts; from 26.11.71 Settings drew that mask form (`y•••@example.com`) under a blur, and through 26.11.70 New profile's Login pop-up drew the real address under a blur, which can be recovered from a picture. A title that was only an account's id prefix ("account 1a2b3c4d") was shown in clear. If you shared such a picture, treat the addresses in it as seen. From this version a hidden address leaves none of that in what is drawn, spoken or written.
- A sign-in you stop (Cancel, another sign-in starting, quitting) while Terminal is still opening its window no longer leaves Claude Code's login to start late: once the window shows, its script ends, and its login with it. Each sign-in also keeps its own small files, so a late one can never write into the next sign-in's. (From cl_kit 26.11.2, the shared sign-in.)

## 26.11.86 — 2026-11-21

- Two changes made within the same second (two re-points of a session's folder, say) now keep their order, so Undo always takes back the later one; before, either could come first.

## 26.11.85 — 2026-11-21

- The dashboard's profile keys, the usage chart's legend and series, the Dock panel's Claude key and the card's Open window key take the profile's own colour too. A profile with none gets an unlit strip, an unlit legend light, a plain key (Open window keeps a neutral light for "window open") and a grey series in the charts (a shade of its own for each such profile), never orange.

## 26.11.84 — 2026-11-21

- The shared modules (ProfileCore, Runs and ClaudeAuth with the shared sign-in) moved, with their history and their checks, to their own repository, [cl_kit](https://github.com/n-uf/cl_kit). cl_audit builds a tagged release of it from source, copied into `Vendor/cl_kit-<tag>/`; nothing changes in the app.

## 26.11.83 — 2026-11-21

- Clicking an item of a Dock icon's right-click menu while its app isn't running (new in 26.11.82) no longer crashes the macOS process that draws the Dock's third-party icons, which made them all redraw; the item now does what it says.

## 26.11.82 — 2026-11-21

- A Dock icon's right-click menu now works while its app isn't running: the profile's usage, Quick chat, Open or Quit Claude window, Refresh now, Dashboard and Profile settings (done by cl_audit's agent, which normally always runs). A Dock icon app you start (a click, or macOS reopening it) quits by itself a minute or two after you leave it, while the Dock draws its icon, its Claude window left as it is.

## 26.11.81 — 2026-11-21

- When Claude Code's sign-in can't open (in a switch, the default profile's page or first run), cl_audit now says why: a sign-in already open for that folder (finish or close it first), or cl_audit couldn't tell whether one is open, instead of always "Terminal didn't open."
- The same light now stands before a profile's name in the launcher, the menu bar's menu and the Dock icon's panels, so a profile's colour reads the same everywhere; a profile with no colour of its own shows it dark there too, where those places used to show orange.

## 26.11.80 — 2026-11-21

- Settings ▸ Dock icon ▸ Runs now says it has no effect while the Dock draws the icon itself, and applies only when the Dock can't (Dock Tiles turned off, say); the line under it says which is the case now.
- Settings ▸ Claude window: an older profile's window that's on with no data folder named says "none named yet", not "none yet (made when the window is turned on)".
- Switch account keeps the scheduled tasks (and their sessions) with the old account, and says why, when the new account's tasks file, or the old one's while it has tasks to move, holds task state it can't read (anything but an object or null), or the new account has the same task with `enabled` set to anything but `false` (a `0` used to count as paused and was replaced).

## 26.11.79 — 2026-11-21

- New profile's Sign in, and the sign-in keys in Settings (Sign in with another account, the plain Sign in, signing back in to the profile's own account), now follow Claude Code's sign-in window to its end: it closes itself once you are signed in, declined, timed out or replaced by another sign-in, and the page says which. A sign-in cl_audit couldn't confirm is no longer shown as signed in, another profile's account is refused in words, and only the address you typed is ever filled in.
- After a sign-in ends on another account than the one wanted, or one cl_audit couldn't confirm, Settings says what happened: Claude Code is now on that account, the profile uses it, and the account before is on standby to switch back to. A second sign-in on a folder waits for the one that is open (also the switch's and the menus'), and a profile's folder that is `~`, the home folder, relative or another profile's is refused.
- Terminal no longer collects a leftover profile for every sign-in window cl_audit opened: they are removed when cl_audit starts and quits, and when it is uninstalled.

## 26.11.78 — 2026-11-21

- Settings ▸ Claude window: a window that's on but whose data folder was deleted outside cl_audit shows that folder as missing, not "none yet".
- Each profile's tile in Settings and its card header on the dashboard now show a small light in the profile's colour, before its name (dark for a profile with no colour of its own: none picked and its Dock icon coloured by usage or graphite). The card header's flat dot becomes that light.

## 26.11.77 — 2026-11-21

- Settings ▸ Claude window, for a profile made with the window off, no longer says its sign-in is kept or shows a data folder that doesn't exist: turned on, the window gets its own folder and asks for a sign-in on its first start.
- Picking a folder for a moved session that cl_audit refuses (nothing written) no longer hides the Undo of the last real re-point on the Sessions page.
- When a move to the default profile stopped part way, is being undone or was left as it is, its steps and Result now say so too, as the line at the top does: no spinner on the move step and no "working…" while nothing runs.
- When Claude Code in Terminal is signed out, the card's heading says "signed out, last on …'s account" instead of "signed in to …'s account".
- Remove and Uninstall name a process cl_audit can't read as "A process cl_audit can't read (it may be Claude Code)" instead of a Terminal session.
- Quick chat's wait after a switch now also sees a move between one login's personal seat and its Team seat (same address), so the question goes on; an organisation it can't read still holds it back.
- In the MCP servers list, an `env` option cl_audit doesn't know hides the rest of that command line and flags the server, so nothing after it can show.

## 26.11.76 — 2026-11-21

- Dock icons no longer run as apps just to show the usage: the Dock now draws each profile's usage itself, so a Dock icon has no running dot and no ⌘-Tab entry until you click it, and a click opens it as before. Its open dot for the Claude window stays. After an update, or for a new profile, a Dock icon app may start once for about a minute so the Dock can use it. If the Dock still can't draw it (Dock Tiles turned off under Login Items & Extensions in System Settings, say), the Dock icon app runs as before, about two minutes after cl_audit starts, until the Dock draws it again.
- A switch now settles the scheduled tasks before any session moves. When they can't move at that moment (the new account got a differing copy since you pressed Switch, or its tasks file can't be written, or the old account's file changed), they stay together with their sessions, the other sessions move, and the switch goes on to the sign-in and says why the tasks stayed; it used to stop part way, with those tasks' sessions already moved. What changed now counts what actually moved. A switch stopped part way (the Claude window opened) may now have moved the tasks already: Undo puts them back, as before.
- New profile with the Claude window off: Create (or Connect, for an existing folder) no longer stops after its first click and says nothing; it goes on to sign-in, and when it can't go on it says why. The Create key reads "Checking…" while it looks, and the Claude window switch, locked once the folder is made, says so and that Cancel starts over.
- In Settings ▸ Accounts, the row of the account Claude Code in Terminal is signed in to (while the Claude app is on another) now also selects when its account isn't on the standby list (Claude Code was switched to it elsewhere, for example in cl_quick): Switch account then closes the profile's Claude window, moves its sessions to that account (from the Claude app's own account and organisation) and opens no sign-in, since Claude Code is on it already. The window opens again with only its own sign-in left, and the Switch page says so. A finished move of this kind has no Undo (the backup made first keeps a copy); one that stops part way can be undone as usual.

## 26.11.75 — 2026-11-21

- In Settings ▸ Accounts, the row of the account Claude Code in Terminal is signed in to (while the Claude app is on another) now selects on a click like every standby account, and its Switch account key opens the Switch page, when that account is on the profile's standby list. It did nothing on a click.

## 26.11.74 — 2026-11-21

- A switch no longer stops on a scheduled task the new account already has as a paused copy that differs only in whether it's on, when it last ran or which session it notifies: the task moves, and the copy in use takes the paused one's place, as claude-transplant does. A copy that is switched on is still refused (both would run), and a task's settings are now compared exactly (true and 1 are different).
- When the scheduled-tasks file of the account being switched from can't be read, the switch now says the tasks stay and why, as it does for the new account's file; and it suggests removing one of two copies only when the reason is a task both accounts have.

## 26.11.73 — 2026-11-21

- Two backups of one profile made in the same second (a switch right after Back up now, say) no longer fail now and then (with "couldn't start a backup" or "a backup with that name is there already"): each gets a name of its own.

## 26.11.72 — 2026-11-21

- The note under the account on the Dock icon's details panel ("Usage: Claude Code on …", or why Claude Code's account is shown) is drawn in the normal secondary grey instead of the faint one, so it reads on every face.

## 26.11.71 — 2026-11-20

- With emails hidden, New profile's Account pop-up now shows the address in the same short form as the rest of Settings (first letter, dots, domain) under the blur. It used to blur the full address, which can be read back from a picture: screenshots or recordings of that pop-up taken with earlier versions may show the whole address.
- A standby account brought over by a move with no organisation recorded now also gets it as soon as cl_audit finds it on this Mac, so it can be switched to.
- When Claude Code renews its own expired sign-in, the numbers now also come back within about a minute when its only status line since came in that first minute (it waited up to 10 minutes then).
- A setup file that disappears while an export copies it no longer leaves an empty folder in the file, which made its import refuse the whole file; a skill (or other setup item) gone whole that way is listed as left out, not counted as carried.
- For a move, the Export page now says when a Code-tab file of 64 MB or more is left out (a move keeps the ones it can't read, so they aren't counted there); a zip's or an image's line names the two apart.

## 26.11.70 — 2026-11-20

- Right after Claude Code moves between one login's personal and Team seats, numbers read from the seat it left (the Keychain can keep the old sign-in for a moment) no longer show as the new seat's: the reading's organisation is now compared too, and the line says the numbers are another account's until the next read.
- A sign-in change is now followed within seconds also in a Claude Code folder that was deleted and made again, and in one (or the Claude app's logs folder) that wasn't there yet when cl_audit started.
- The Claude app signed out and then back in to the same account now shows as signed in again as soon as its log says its sessions started for that account, not only after a newer sign-in transition or settings write.
- When Claude Code renews its own expired sign-in while it runs, the numbers come back within about a minute (its status line says it works, so the sign-in is read again), not after up to 10 minutes of "sign-in expired".
- A standby account remembered without its organisation (found only by its id, or kept from an older list) now gets it as soon as cl_audit finds it on this Mac, so it can be switched to.
- The widget decides whose numbers it shows from the profile's record alone, as the card does: a reading of the profile's account under a changed address no longer leaves the widget empty.

## 26.11.69 — 2026-11-20

- A hook written as `cd ~/.claude/skills/x && ./run.sh` now counts as running that script: an export keeps the skill out of a zip like any other script a hook runs, and an import accepts it with settings.json.
- An encrypted export no longer fails when two exports of the same name are made at once: it tries once more under a name of its own, and when hdiutil gives no reason the message says so.
- An export no longer stops when two of a session's file names become the same once an address in them is replaced: the second gets a free name beside it.
- Export's key count for an encrypted disk image now includes Code-tab entries whose keys sit in their connection settings (the image keeps those settings; a zip leaves them out).
- An encrypted export now leaves out a Code-tab file cl_audit can't read (UTF-16 text, say), as a zip already did: the ids in it couldn't be replaced. A move keeps it as it is. The Export page says how many.

## 26.11.68 — 2026-11-20

- A move to the default profile that stopped half way now has "Leave it as it is" on its card in Settings ▸ General, as a stopped restore and a stopped switch do: what the move did stays, nothing is undone, and both profiles can switch again, also when its backup is gone and Undo no longer applies.

## 26.11.67 — 2026-11-20

- Clearer words in many places: the Restore page's steps no longer say the window opens when it stays as it is, and it no longer says "0 entries"; a move's restore says the sign-ins never travel; a reading for another account says "sign in to read again"; a signed-out Claude Code no longer reads as "signed in to" its last account; the Claude window and Terminal say why they don't open when the profile's folder is gone; a switch says which sessions it held because their record couldn't be read, says a part-way Undo by kind and count, and no longer promises what its backup keeps; the scheduled tasks reasons name whose file it is; and the busy line no longer guesses which run holds the lock.

## 26.11.66 — 2026-11-20

- A restore or import that stopped half way now has "Leave it as it is" on its page, as a stopped switch does: what it wrote stays, nothing is undone, the backup isn't touched, and the profile can switch, restore and import again, also when its backup is gone and neither Finish nor Undo can complete.
- A server-managed settings cache Claude Code can't read (one being written, cut off, too big, not a plain file) is now ignored as Claude Code ignores it, so the Claude window's sessions no longer show as deleted while it's written.

## 26.11.65 — 2026-11-20

- Keep for, Would be deleted and the clean-up notes now read settings.json and the managed settings files byte for byte as Claude Code does: a file with a stray invalid character inside a string now counts with its own period (it was "can't be read"), and one saved as UTF-16BE or UTF-32, or with a trailing comma, now counts as one Claude Code can't read (it showed the file's period).

## 26.11.64 — 2026-11-20

- Exports now carry only the Claude window's MCP settings, and the sidebar records carry only the sidebar's sections and groups. Exports made with earlier versions also hold its other settings (permission opt-ins, trusted folders, folder permission modes, this Mac's paths); restoring or importing them now adds only the MCP settings and ignores the rest.
- Import and Restore list each MCP server's whole command line and the names of its env variables (never a value), and flag a server that runs a shell, interpreter or launcher, sets a variable that changes what a program loads, or holds an argument that looks like a key.

## 26.11.63 — 2026-11-20

- When Claude Code's record names its account without an address, the numbers are now matched to it by the account's id, so its own numbers still show and another account's never pass as the profile's. Where the id isn't known either, no numbers show, and the profile says why: "Claude Code's record has no address: sign in again in Claude Code."

## 26.11.62 — 2026-11-20

- Remove, Uninstall and New profile no longer delete or set up a folder when cl_audit can't see which Claude Code is running: they say they couldn't check. A Claude Code it can't read, or another user's (as with `sudo claude`) on one of your folders, now keeps those folders from being deleted. They decide on a fresh look at the moment you click, and a Cancel during that look calls it off.

## 26.11.61 — 2026-11-20

- When a switch leaves a profile's Claude Code on another profile's account, quick chat no longer sends what you typed there; it says why and keeps it.

## 26.11.60 — 2026-11-20

- Quick chat notices a move between a login's seat with no organisation and its Team seat: it starts Claude Code again on the new seat, keeps no limit from the other one, and sends a question waiting for a switch.

## 26.11.59 — 2026-11-20

- Importing an export, or restoring a backup, no longer refuses the whole file when a project's folder is named like a sign-in: Claude Code names a project's folder after its path, so a repo called oauth-proxy (or a tool result's folder called credentials-check) made every import and restore of that profile fail with "named like a sign-in". Among the sessions the rule is now the files' rule, as a backup and an export take them: a file named like a sign-in still refuses the whole file, and so does a folder named like one outside the sessions (Claude Code's setup keeps its own rule: only the excluded names).

## 26.11.58 — 2026-11-19

- A running Claude Code started with an empty or relative CLAUDE_CONFIG_DIR, or with two different ones, now counts as "couldn't check which folder it uses", not as another folder's.

## 26.11.57 — 2026-11-19

- Claude Code 2.1.326's archive record for a session (archived.json, in the session's own folder) travels with its session, so an archived session stays archived: a switch leaves it in place, a backup and an export take it with the session, and Pick its folder moves it with the session (checked for a switch, a move to another Mac and Pick its folder). A restore or import adds it only where it is missing, and never over one that changed here. A project's connector-downloads/ (what its connectors fetched) goes into backups and exports as the project's own files: a key found in one now leaves out only that file, where before it left out all of the project's downloads and counted them as a session. Pick its folder leaves them with the project.

## 26.11.56 — 2026-11-19

- When cl_audit can't read how a running Claude Code was started, it now says it couldn't check which folder it uses, instead of taking it for the default folder's.

## 26.11.55 — 2026-11-19

- When Claude Code's folder is signed in to another profile's account, quick chat's header now names the profile's own account (it named the other profile's), and that other account's limit no longer shows it as full or holds what you type. When Claude Code hits a limit there, or while the Claude app and Claude Code are on different accounts, quick chat now says "Claude Code's account here has hit its limit." instead of "This account's week is full."; in the clash it also says whose account the folder is on and to move it back to the profile's own account on the Switch page (or, when the profile has no account of its own yet, to pick one there).
- Quick chat's older limit messages no longer carry a Switch account… key or the offer: they keep the words they had when that answer ended, and only the live message under the chat offers the switch.

## 26.11.54 — 2026-11-15

- Cancel on a new profile now quits only the Claude window started on the window folder that setup made, and deletes the folders only once that window has quit, also when the profile had connected an existing Claude Code folder (before, that window kept running on a deleted folder). If the window doesn't quit within a few seconds (it may be asking about work under way), nothing is removed and the page says so; quit it, then Cancel again. Cancel never quits the usual Claude window.

## 26.11.53 — 2026-11-15

- Making the default profile now opens the usual Claude window again when the move is done, if the move closed it; the old profile's own window stays closed, since its sessions now live in the usual window. If the move stops before anything is moved, each window it closed opens again. Before, both windows stayed closed. A restore, an import's folder pick and the default-profile move now close and reopen windows the way a switch does: a window that took longer than 45 seconds to answer and then closed counts as closed for the next try, so it opens again when that try ends.

## 26.11.52 — 2026-11-15

- Quick chat now restarts its Claude Code process when the profile's folder moves back to its own account, so it never keeps answering on another profile's account; a question waiting after Switch account… now goes as soon as Claude Code has moved.
- When the Claude app and Claude Code in Terminal are on different accounts, quick chat's header now names Claude Code's account, the one it answers on (it named the Claude app's).
- When Claude Code's folder is signed in to another profile's account (Work, say): the Dock icon's panel says "No usage: Terminal is on Work's account" instead of "Reading usage…" or "Sign-in expired", and no plan shows for it any more (the card, the Switch page, Settings ▸ Accounts, the Dock panel and menu, and the widget showed Work's). The Switch page says "Move Claude Code back to …" only before the move starts, and names the folder's address again for an old record (it said "its account").

## 26.11.51 — 2026-11-15

- An account switch now opens the profile's Claude window again once the switch is settled: when Claude Code reaches the account, after Undo or Leave it as it is, or when the switch stopped before moving anything. While moved sessions wait for that, the window stays closed (the Dock icon, the menu bar and the card open that switch's page instead) and the Switch page says so. Before, the switch never opened the window it had closed.

## 26.11.50 — 2026-11-15

- Every "whose account is this" check now follows New profile's one owner rule. A profile not linked yet whose folder is signed in to an account another profile remembers on standby by its address only now gets the "signed in to the same Claude account as …" line in Settings (before, only one with its ids counted), and moving to the default profile no longer offers to keep the old profile as a standby account the default profile already has that way. Account ids written in another case (a hand-edited file) now count as the same account everywhere; two seats with the same address in different organisations stay two accounts.

## 26.11.49 — 2026-11-15

- New profile now refuses another profile's standby account when you type its address (before, the address went ahead), and also one remembered only by its address when Claude Code signs in to it and at Finish (before, only a standby account with its ids was refused there). The refusals now name it as a standby account: "That's a standby account of “Work”. One profile per account."

## 26.11.48 — 2026-11-15

- When Claude Code's folder is signed in to another profile's account and you move it back to the profile's own account, the Switch page now says the other account stays with the profile it belongs to (it said it stays on this profile as a standby account), and the quick chat's full-limit line and key say "move Claude Code back" instead of "switch".

## 26.11.47 — 2026-11-15

- The Switch page now says "Will stay with ann: …" before you press Switch (it said "Left with ann: …" then), and keeps "Left with ann: …" for after a switch.
- When Claude Code's folder is signed in to another profile's account and the profile's own account is also on its standby list, the card's Switch account menu, the menu bar menu, the Dock icon's menu and the Switch page now list it once. In the menus it is the ticked account, "ann · move Claude Code back here", and choosing it still switches to it (the way back); Sign in… stays the lighter option that moves nothing.
- The Switch page now keeps "Will stay with …" until something has moved, also after a Cancel while the window closes or while the sign-in is waited for with nothing moved.

## 26.11.46 — 2026-11-15

- The Export page's result now repeats the line about files named like a Code-tab entry that were left out, not only the preview.
- When renewing a sign-in or signing out runs out of time, cl_audit now also stops the programs Claude Code started for it (a hook, an MCP server, a shell tool), not only Claude Code itself. When it ends normally, whatever it leaves running (its updater, say) is left alone, as before.

## 26.11.45 — 2026-11-15

- Backups now take the Claude window's Code-tab backlog and waiting input (the plain files in each account folder's `backlog` and `waiting-input` folders), and Restore (also the move to the default profile) puts each file back only where none is, and only into its own account's folder; one of an account whose folder isn't there stays in the backup, and the page says so. They are kept apart in the backup (`window-extra/`, listed on their own), so the backup format stays as it was: 26.11.43 and earlier still restore such a backup, everything but those two folders. Exports still leave them out.

## 26.11.44 — 2026-11-15

- The Switch page now says, before you press Switch, which files named like a Code-tab session will stay with the old account ("Left with ann: 2 files named like a Code-tab session that aren't one…"). After a switch that stopped before moving anything, it no longer says so, since nothing was left behind.
- The Switch page's account in use now has the same green lamp as the card, the menu bar and Settings: off while the sign-in can't be read, has run out, is gone, or is on another account than the folder's or on another profile's.
- In Settings ▸ Accounts, the lamp of the account in use now also goes off when Claude Code's folder is on another profile's account and that profile has since been renamed or removed. "Open" now opens that profile by its id, so it never opens another profile with the same name.
- When Claude Code's folder is signed in to another profile's account, the dashboard card, the Switch page, the Dock icon's usage panel and menu, and the menu bar menu now name the profile's own account instead of the other profile's, or none when the profile has none of its own.
- In Settings ▸ Accounts, when the Claude app's account is known only by its id and Claude Code is on another account, the account in use no longer offers a Sign in… key that fills in no address; its line says what to do, as on the card. Sign in… in the address menu then opens the sign-in with no address, instead of filling in Claude Code's own.
- The usage panel looks in Settings (a profile's Dock icon ▸ Usage panel) now draw the profile's bars and numbers as its Dock icon's panel has them, grey when the usage is old.
- The bars and percentages in the Dock icon's usage panel now turn grey when the usage is old (three missed reads, 30 minutes at the usual setting), as the menu bar's bars do.
- When the Claude app and Claude Code are on different accounts, the Dock icon's usage panel now says when the usage was last read instead of "Reading usage…".

## 26.11.43 — 2026-11-15

- An export now carries only the Claude app's real session entries and its scheduled-tasks.json from the window's account folders. A file named like an entry that isn't one stays out, and the Export page says so ("1 file left out: named like a Code-tab entry, but not a Code-tab session."). Before, any `local_` file went in, and a `local_….json` was counted as a session, though no import or restore ever put it back.
- A backup's line now says when it holds files the window doesn't keep itself ("84 sessions · 2 other files · …"). The backup still copies them, but never counts them as sessions, also in a backup made by an earlier version.
- Import counts a file's sessions by the same rule as Restore, so its count is what a restore can put back.

## 26.11.42 — 2026-11-15

- A switch now moves only the Claude app's real session entries (`local_<id>.json` files). A file named like one but not an id, a link or anything that isn't a file stays in the old account, and the switch says so ("Left with ann: 2 files named like a Code-tab session that aren't one (a link, a file not named by an id).") and, when it moves anything, counts them in its record. Before, a name that wasn't an id was moved and a link was followed.

## 26.11.41 — 2026-11-15

- The profile icon on the dashboard cards and in the palette now turns grey when the usage is old (three missed reads, 30 minutes at the usual setting), the same moment the Dock icon and the menu bar do, instead of after an hour.
- The green lamp by the account in use on the dashboard card now goes off when the sign-in can't be read, or is on another account than the folder's or on another profile's, as it already did in the menu bar, the Dock icon and Settings.
- The dashboard card's Sign in… key now follows the menus' rule. When the Claude app's account is known only by its id, the card says to sign Claude Code in Terminal in to the Claude app's account instead of offering a key that fills in no address; while a switch waits for the Claude app, Sign in… shows only when Terminal's sign-in has run out, is gone or is on another account.
- When Claude Code's folder is signed in to another profile's account, Sign in… now signs Terminal in to the profile's own account (the Claude app's, when it decided which account is in use) instead of the other profile's, on the dashboard card and in Settings. The menu bar menu, the Dock icon's menu and its panel now offer the same Sign in… there too.

## 26.11.40 — 2026-11-15

- The Claude app's sessions are found by one rule (the default profile's move and its counts, the accounts a window used and when, Restore's view of the window): folders named like an id, entries named `local_<id>.json`, never through a link; a window's "last used" now comes from its session entries alone, and its config.json and main.log are no longer read through a link.

## 26.11.39 — 2026-11-15

- A switch that can't write the new account's scheduled-tasks.json now leaves the tasks in the old account as they were and says nothing changed, instead of leaving a stopped switch open for an Undo with nothing to do (which also held back the profile's next switch).

## 26.11.38 — 2026-11-15

- A switch never writes over a scheduled-tasks.json that changed while it ran (or a link put in its place): it stops there and the tasks stay where they were. Undo puts a task file back only while it is still as the switch left it, and keeps the file's own permissions.

## 26.11.37 — 2026-11-15

- Only the background agent saves a profile's usage now. After a switch, the cl_audit window shows its own answer and asks the agent to read again, instead of saving it over the agent's. Refresh now always saves the agent's fresh reading, so a wrong or stale number can no longer stick on a Dock icon or the widget until the usage changes. While the agent isn't running, the Dock icons and the menu bar keep their last saved usage until it starts again, because the window no longer saves for them.
- Undoing a re-point now stops when cl_audit can't check whether Claude Code is using the sessions, instead of going ahead; the Export page counts every session as in use while it can't tell.

## 26.11.36 — 2026-11-15

- When cl_audit can't read which programs are running (another user's `claude`, as with `sudo claude`, included), it now says it couldn't check whether Claude Code is using a session, instead of treating it as not running.

## 26.11.35 — 2026-11-15

- Wording: the sentences that name a shortened key now use its new name (Import's "Undo import", the Code card's "Pick folder…", the default-profile page's "‹ Back"), and Show emails' hover text and the README say what Off really does: addresses left out of the dashboard's account lines, the launcher and the panels, masked like y•••@example.com in menus and sentences, blurred in Settings.

## 26.11.34 — 2026-11-15

- Quick chat no longer brings another account's usage back after an answer: Claude Code's own numbers count only while the profile's numbers are its own (not when the Claude app and Claude Code are on different accounts, when the account isn't confirmed, or when the folder is on another profile's account). A limit Claude Code says is full still holds what you type.
- A full-limit alert's switch offer never names the account already in use; it offers the same account as quick chat and the menus.
- Alerts (a limit at its level or full, back, usage credits) follow the same rule as every screen: none for numbers older than the read interval (a reading whose account was confirmed late).
- No duplicate alert when two profiles' folders are signed in to the same account: only the profile whose account it is alerts.

## 26.11.33 — 2026-11-15

- The dashboard card: when a profile has no numbers to show, it says why in one heading and one sentence (Terminal signed out, its sign-in expired, Terminal on another account or on another profile's account, the Keychain not handing the sign-in over, a switch with one step left), with one compact key. Standby accounts no longer sit on the card; while a limit is full, a compact Switch account key opens a menu of them, by address only. The refresh time sits in a badge, and every key is compact.
- Settings ▸ Accounts shows the profile's accounts as In use and Standby. Click anywhere on a standby account to pick it for a switch. An account in use that Claude Code in Terminal isn't signed in to is marked red, with Sign in….
- When the Keychain doesn't hand the sign-in over, the last numbers stay and the card asks you to unlock it, then Refresh now.
- After a switch, the waiting line now reads "Switching to … : one step left. Sign the Claude app in to … to finish." instead of "Switched to …".
- "Log in" is now "Sign in" across cl_audit. Claude Code's own `claude auth login` and `/login` keep their names.
- Menus no longer say "· in use": the account in use is ticked.
- Twelve long keys got short titles; what they used to spell out is in their hover text.
- A profile's Settings list their sections as Profile, Claude Code, Claude window, Alerts, Sessions.

## 26.11.32 — 2026-11-14

- Claude Code's sign-in, Renew sign-in and sign-out now run through one shared module, and never pass on a key, another provider, a base URL (`ANTHROPIC_BASE_URL`) or extra headers set in your shell, so a sign-in is never sent to another host. Sign-out gives up after two minutes instead of waiting for ever.
- The menu bar icon and the bars at the top of its menu now turn grey when the usage is old (three missed reads, 30 minutes at the usual setting), the same moment the Dock icon does.
- The green "in use" lamp in the menu bar menu, the Dock icon's menu and its panel now goes off when the sign-in has run out, is gone, can't be read, or is on another account than the folder's or on another profile's, as it already did in Settings.

## 26.11.31 — 2026-11-14

- The widget now decides whose usage it shows with the same rule as the menu bar and the Dock icon: when the Claude app and Claude Code are on different accounts, numbers whose account cl_audit couldn't confirm show there as read (never as full) instead of disappearing.

## 26.11.30 — 2026-11-14

- A switch no longer starts while a restore or an import of the same profile, or the move to the default profile, stopped half way; it says which one and where to finish or undo it.

## 26.11.29 — 2026-11-14

- When the Claude app and Claude Code in Terminal are on different accounts, cl_audit now says it can't read the app account's usage and which account Terminal is on, with "Log Claude Code in Terminal in to …" to fix it.

## 26.11.28 — 2026-11-14

- A switch no longer drops a scheduled task when the new account already has a different task with the same id: it leaves all the scheduled tasks, and their sessions, with the old account and says why.

## 26.11.27 — 2026-11-14

- The menus' "Switch to …" now offers first only a standby account cl_audit can recognise by its account, like the switch card and the alerts already did; a standby known only by its address is still listed and can be picked by hand.
- Under the hood, the rules for accounts, limits and times live in one shared module that the app, the widget and the checks all use; nothing else looks different.

## 26.11.26 — 2026-11-13

- The Dock icon's preview (in Settings and in the Dock) and the usage panel's preview in Settings no longer show sample numbers (23 %, 41 % and 58 %) for a profile that is signed out, expired, on another account than Claude Code or has no usage record yet: they show none, like the icon itself.

## 26.11.25 — 2026-11-13

- When the Claude app is on another account than Claude Code, cl_audit no longer shows Claude Code's usage as the profile's; it offers to log Claude Code in to the app's account.

## 26.11.24 — 2026-11-13

- **Fewer absolute promises, in the app and the README.** Restore's and import's "What happens" now say they are built
  not to overwrite, delete or move anything that is there, and the README no longer says that nothing is ever
  overwritten or that Undo takes back exactly everything: these features are experimental.

## 26.11.23 — 2026-11-13

- **README: the Experimental features.** A short section says that switching, import, export, restore and making the
  default profile can lose data and are for testing only, how the warning panel and the consent sheet work, what
  `consent.log` keeps, and that the license's No Liability clause applies; each of those sections points to it.
- Restore, import, the default profile and Undo no longer promise that nothing is ever overwritten or that Undo takes back exactly everything: they're experimental.

## 26.11.22 — 2026-11-11

- Account switching, import, export and Move to another Mac now carry an Experimental warning: they can lose data, so use them for testing only.
- Before account switching, import, restore, export or making the default profile runs, cl_audit now asks you to confirm the risk of data loss.

## 26.11.21 — 2026-11-11

- **Settings ▸ Accounts after a switch lists every account once.** While the Claude app is still on the account a switch
  left, that account stays IN USE (with no numbers), and the account Claude Code switched to gets a row of its own with
  the numbers ("Usage: Claude Code on …") and "Claude Code is on it; sign the Claude app in to finish". The other
  accounts stay on standby. The "was …, now on standby" note no longer names the account in use. While a switch runs, or
  when one is refused before anything (its folder gone), the card says so in one line, in the Switch page's words. The
  Sessions card no longer says a switch "stopped" (with Undo it and Leave it as it is) while it is only waiting for the
  sign-in.

## 26.11.20 — 2026-11-11

- **A switch that stops shows where.** The Switch page marks the step that actually failed (the window that didn't
  close, the backup or the move, Claude Code's sign-in), with the steps before it done; before, it marked the step after
  it. The tile beside the profile says "Stopped part way · 3 moved · Undo puts them back" when sessions had already moved,
  and "Not started · nothing changed" only when nothing did.
- **README: matches the one-folder switch.** The full-limit alert offers another account without a figure (standby
  accounts show no usage); a switch moves the Claude window's Code-tab sessions and scheduled tasks inside the folder,
  and you sign the Claude app in yourself; on a new Mac you sign in with Accounts ▸ Sign in with another account….

## 26.11.19 — 2026-11-11

- **The copy of the profiles file is always kept whole, and never stops settings from saving.** Before cl_audit changes the
  shape of its profiles file, it keeps a copy of the file as it was (`accounts.json.pre-<version>`, readable by you only).
  That copy is now written in full before it counts. If something already sits under its name, such as a link or a copy
  cut off part way, the copy goes under another name (`…-2`). Your settings save either way, and the Accounts card says so
  in one line only if no copy could be kept at all.

## 26.11.18 — 2026-11-11

- **One standby entry per account.** The Claude window can keep one account's sessions under several organisations
  (folders left by earlier moves), and each became its own standby entry: one account showed up to four times, and
  another profile's account in use could show too. Now each account is listed once, with the organisation its own sign-in
  record names (else that of the folder it last used), and an account another profile works on is never on this
  profile's list or offered to switch to. A list saved the old way is tidied once when cl_audit starts ("Standby list
  tidied: one entry per account." on the Accounts card); nothing else in it changes.
- **A copy before the profiles file changes shape.** When cl_audit rewrites its profiles file in a new shape (dropping
  the old kept-folder fields, tidying the standby lists), it first keeps the file as it was beside it, as
  `accounts.json.pre-<version>`, once per version and readable by you only. Ordinary saves make no copy.
- **A profile is one Claude Code folder, and switching signs in again on it.** A profile's folder holds one signed-in
  account at a time, the one in use. Its other accounts are standby: remembered on the profile (address, plan, when they
  were last in use), signed out, with no folder or Keychain item of their own, so nothing reads them and they show no
  usage (on the Accounts card, the dashboard's trays, the menus and the alert). **Switch to ultra-2** opens Claude Code's
  own sign-in in Terminal for the profile's folder with that address filled in, as cl_quick does; cl_audit watches the
  folder for up to 10 minutes and says whether it reached ultra-2, signed in as another account (the browser's), or timed
  out. The Switch page says first what that affects: Claude Code in Terminal and editors on that folder, running
  sessions included.
- **The switch moves the Claude window's sessions inside the one folder, the way claude-transplant does.** Before the
  sign-in, the profile's Claude window closes (its own quit), a backup is made, and its Code-tab sessions and scheduled
  tasks (with their skips and retries) move from the account in use to the one switched to, each checked, with a receipt;
  a session a running Claude Code owns stays where it is until a later switch. **Undo the move** puts them back until
  Claude Code is on the new account; a switch that stopped half way offers **Undo it** on the Sessions card, also for
  switches of 26.11.16 and earlier. Claude Code's transcripts stay in the folder. The Claude app's own sign-in is yours:
  the page says to sign it in to the new account when you open it; cl_audit never signs anything in or out.
- **The folder's account is the one in use, whoever signed it in, at once.** Sign in with `claude auth login` yourself, or
  from another app on the same folder, and within a second the profile works on that account and the one before stands
  by (the agent does this too while cl_audit's window is closed). One account belongs to one profile: another profile's
  account in use is refused, as before; an account on another profile's standby list moves to this one, with a line on
  both profiles' Accounts card.
- **The Switch page shows the profile's one account answer** too, as in 26.11.14, like every other screen. The Claude
  app on another account than Claude Code is said in the in-use box ("Usage: Claude Code on b…"), as in 26.11.14.
- **No Add account: a profile's accounts are found on this Mac**, as claude-transplant finds them: the Claude window's
  session folders, Claude Code's records and their backups, and the transcripts. Each one no profile has goes on standby
  by itself, named "address · organisation" or, until it is seen signed in, "account" and its first 8 characters.
  **Forget…** takes one off for good. **Sign in with another account…** runs Claude Code's sign-in with no address for a
  brand-new one. **Log in…** on the account in use (its box's key and its pop-up's item, the one key for a lost,
  expired or signed-out sign-in) is watched like a switch.
- **A full limit offers the standby account least used** by the week it left with, not known to be full (its week as last
  read when it left is kept for this and never shown), then the one most recently in use.
- **Gone with the standby accounts' numbers:** their kept sign-ins and the renewal of them, "the other account is back"
  and its Switch back offer, and the standby accounts' saved numbers (removed when cl_audit next cleans up). **Undo this switch** after a finished switch is gone: the way back is a
  switch the other way.
- **The folders kept for standby sign-ins** (`~/.claude-<name>`, made by 26.11.16 and earlier for each standby account and for
  the account in use) aren't used any more. Each one that is still there is listed under the profile's Accounts, **Folders
  from before**, with **Move to Trash…** (it asks first, says what is in it and names the folder's Keychain item, which
  cl_audit never touches: delete it in Keychain Access if you like) and **Keep it**. A folder that holds sessions is never
  offered for the Trash (Show in Finder instead). Nothing is deleted by itself. Your profiles file is read as it
  was: the standby accounts stay, without their folders.
- **A switch that stopped half way** says on the profile's Sessions card how many sessions sit under which account, with
  **Undo it**; its backup is kept from pruning meanwhile. Restore doesn't wait for it. Switches' backups stay listed and
  restorable.
- Credits: the account finding, the Claude app's account and the session move adapt claude-transplant 4.2.1
  (MIT, © 2026 Vitaliy Hayda); its notice is in the source files that adapt it and in the README.
- The default-profile move's **Keep as a standby account** remembers the old profile's account signed out; the old
  profile's folder, with its sessions and settings, stays exactly as it is.
- Claude Code's sign-in in Terminal now unsets `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `CLAUDE_CODE_OAUTH_TOKEN` and the
  Bedrock, Vertex and Foundry switches first, so a key in your shell's settings can't sign the folder in another way.
- Confirmed only from Claude Code 2.1.318's own program text, not by running it: the Keychain item of a folder other than
  `~/.claude` is `Claude Code-credentials-` and the first 8 hex characters of the SHA-256 of its path (the path as
  `CLAUDE_CONFIG_DIR` gives it).

## 26.11.17 — 2026-11-11

- **A deleted folder stays deleted.** Signing in (Log in…, a standby account's Sign in…, Sign in again, the switch's
  sign-in) made a profile's or a standby account's Claude Code folder again when you had deleted it, and signed it in.
  Now nothing starts and the screen says so in one line: "Its Claude Code folder is gone (~/.claude-…): nothing was
  signed in." (or, for a link, that it isn't a plain folder). A switch stops at its sign-in step with that line and
  Cancel. Only a new profile, and the first run, still make the folder you just chose.

## 26.11.16 — 2026-11-11

- **Old numbers no longer show as current.** While a profile's Claude Code sign-in had expired, every screen could show
  week 90% "in 0 min" and "Updated 169 h 43 min ago · Claude Code status line": numbers the status line had written a
  week earlier, long past their reset (the real week was 53%). Now the status line's numbers are used only when they
  were written in the last 15 minutes. A limit whose reset time has passed never shows its old percent, wherever
  cl_audit shows saved numbers (also numbers from Anthropic, and the widget); the other limit still shows.
- **An expired sign-in says so, with one key.** With the sign-in expired, even a moment ago, the menu bar, the Dock
  icon's menu and panel, the card, Settings and quick chat show no bars, "login expired" and **Log in…**. The menus'
  "Renew login now" item is gone (with Renew sign-in turned on in the profile's settings, it still renews by itself); the card's
  **Sign in…** is now **Log in…** like everywhere else.
- **Signed out shows no old numbers either.** With Claude Code signed out of a profile's folder, every screen shows no
  bars, "no Claude Code login" and **Log in…**; the numbers come back with the next good read.

## 26.11.15 — 2026-11-10

- **The Claude app's account shows after it switched accounts in place.** When the app switched to another account and
  back without restarting, Settings ▸ Accounts said "The Claude app is signed out or can't be read" while it was signed
  in. Now the app's settings file names the account; its log gives the organisation (else its sessions folder does) and
  whether it signed out (a sign-out newer than the settings file). Without a settings file, the log's own account line
  says it, as before.

## 26.11.14 — 2026-11-10

- **Every screen now shows the same account.** In 26.11.13 the menu bar, the Dock panel, Settings and the dashboard card
  could each give a different answer at the same moment: the menu bar named the profile's stored account beside another
  account's numbers, the Dock panel showed blank bars with "Signed in to another account: choose in its settings", and
  Settings showed the signed-in account in red with **Use this account**. Now cl_audit's agent decides the profile's
  account once and every screen shows that answer (the menu bar, the Dock icon's menu and panel, the card, Settings ▸
  Accounts, quick chat). "Signed in to another account: choose in its settings" and **Use this account** are gone.
- **The Claude app's signed-in account is the active one**, with the green lamp and "in use"; with the app signed out or
  not readable, Claude Code's account is, and a muted line says so. When Claude Code is on another account than the app,
  the numbers still show and say whose they are ("Usage: Claude Code on b…@example.com"). The app's account is read from
  its log (only its account lines, after its launch) and checked against its `config.json`, the way claude-transplant
  reads it; this was worked out from those files, not by running the Claude app.
- **A sign-in changed in Terminal or the Claude app shows within seconds**, without restarting cl_audit.
- **A standby account's old numbers aren't shown** once its kept sign-in has run out or its folder is gone: its box says
  when they were last read, with **Sign in again**. A standby account's kept sign-in is renewed only while its folder is
  there; the box no longer claims its limits stay current.
- **An account is never shown in use and on standby at once.** When the Claude app is on one of the profile's standby
  accounts, that account shows in use, and the card's trays, Settings ▸ Accounts, the menus and quick chat leave it out of
  the standby list; the in-use box's note about the stored account's own folder shows only under that account.
- **A Claude Code folder you deleted stays deleted.** cl_audit never starts Claude Code (Renew sign-in, logout, quick chat,
  Terminal, the Claude window) for a folder that isn't there, and never reads a kept folder that is gone: before, Renew
  sign-in could run for a deleted standby folder, and Claude Code would make it again, signed in. A sign-in you start
  yourself still makes its new folder first.
- The Dock panel says **Reading usage…** before the first read, then "Updated 1 min ago"; never a bare "Not yet".
- Credits: the Claude app's account reading adapts claude-transplant 4.2.1 (MIT, © 2026 Vitaliy Hayda); its notice is in
  `Sources/AppSignIn.swift` and the README.

## 26.11.13 — 2026-11-10

- **A move brings each session's side files.** Its task list, its plan, the prompts you typed in it (the up-arrow history, with
  pasted text) and its project folder's trust and allowed tools now travel with the session, in the encrypted disk image only.
  Rewind's copies of the files the sessions edited are a row of their own on the Export page, with their size, left out unless
  you include them. Keys found searches these too. Not carried: session environments (they hold tokens, and hooks write them
  again), the image cache, shell snapshots, debug files and old to-do lists.
- **Import puts them back without overwriting anything.** Each kind is a row on the Import page, on for a move (a project's MCP
  servers start left out, like the window's MCP settings). Files already there stay. The prompt history is added at the end of
  `history.jsonl`, pointed at each session's folder on this Mac; a folder's trust becomes its entry in `.claude.json` only when it
  has none, with every other byte of the file kept. Both are written only while Claude Code isn't running for that profile and
  its window is closed, and only for a folder that is on this Mac: a session whose folder you pick later gets them then. A Pick
  also points Rewind's saved paths at the new folder; that Pick's Undo takes back the prompt history and trust it added. Undo this
  import takes all of it back, leaving (and naming) anything changed since. A prompt already there is never added twice, and
  trust is never added for the top of the disk, `/Users` or your home folder. A folder's MCP servers travel in the image but start
  left out on Import.
- The side files stay with the imported backup, readable by your user only, as long as the import can be undone (30 days, or
  until the backup is deleted), so a Restore of that backup brings them too; then they are deleted. cl_audit never keeps a copy
  of `.claude.json`.
- A file with side files is format 6; a move without them stays at 5 or 4, so 26.11.12 still opens it.
- Confirmed only from Claude Code 2.1.318's own program text, not by running it: how it writes `history.jsonl` and `.claude.json`
  (a lock folder; the history appended and read from the end, `.claude.json` replaced whole), which fields mean trust
  (`hasTrustDialogAccepted`, `allowedTools`), how Rewind finds its copies (relative paths inside the session's folder, full paths
  outside it, each with its folder's real path), how a plan is named (the name the session's own lines give it) and where a
  session's task list is kept (`tasks/<session id>/`).

## 26.11.12 — 2026-11-09

- **A moved session opens in the right folder.** Import lists each session whose folder isn't on this Mac (Folder not here)
  with **Pick its folder on this Mac…**. A picked folder points the session there right after the import: its saved chat moves
  to the folder named for the new place, the folder paths inside it and in its Code-tab entry are updated (nothing else
  changes), and a worktree that isn't on this Mac is dropped so it runs in the project folder. That profile's Claude window
  closes for a moment while its entries change. Undo this import takes that back too (a session you have resumed since stays
  where it is, and Undo says so).
  Clone the code later if you like: Settings ▸ a profile ▸ Sessions ▸ Folder not here lists the imported sessions still
  waiting, each with **Pick its folder…**, and **Undo** takes back the last one. A folder path over 200 characters gets the same
  shortened name Claude Code gives it.
- **A move brings a checklist of your code.** The Export page's Code row reads each project with read-only git and warns about
  what is only on this Mac ("garden-app: 3 commits not pushed: push them before you move"), and about anything it couldn't
  read. It never runs a program a repo's own settings name (a filter, for one); such a repo is listed as not read. The list
  travels in the encrypted disk image only, with any user name, password or token taken out of the remote's address (an
  address it can't clean is left out, and says so). The new Mac's Import page shows it per project (where to clone it from,
  where it was, the branch, what wasn't pushed or committed on the old Mac) with the commands to copy; cl_audit never runs git
  there.
- **Memory files start as Add them when you import a move**; every other import still leaves them out unless you add them.
- Quick chat's info now says your own Claude Code answers, on the account in use, and counts against its limits.
- A move file with the code checklist is format 5: 26.11.11 and older refuse it ("from a newer cl_audit"). A move without it,
  and every other export, stays at the lower version as before.
- Confirmed only from the programs' own text, not by running them: that Claude Code files a session under its folder's name
  (and shortens a long one with that hash), that the Code tab runs a re-pointed session in its folder instead of refusing
  ("The project folder … no longer exists"), and which worktree fields it reads. The Claude window's own way of marking the
  sessions it imports ("Choose folder") isn't used: its values carry meanings cl_audit can't vouch for.

## 26.11.11 — 2026-11-09

- **Backups leave out the keys they find in your Claude Code settings and scripts.** Before a backup writes Claude Code's setup,
  cl_audit runs the same key check the Export page uses ("sessions mention API keys or tokens") over three things: settings.json,
  the scripts your hooks run (with the skills that hold them), and the plugin marketplaces file. It does not check CLAUDE.md or
  skills no hook runs, and it finds only the key shapes the Export page knows (GitHub, AWS, `sk-`, JWTs and the like), not any
  token. A hook or permission rule in settings.json that holds a key is left out of the backup whole (a blanked hook would make
  Claude Code ignore the whole restored file); any other value that looks like a key (an `apiKeyHelper` command such as
  `echo sk-…`, a value deep in the file) is blanked and its name stays. A script, a skill whose script holds a key (also one saved
  as UTF-16), or the marketplaces file that holds one is left out. Restore says which hooks, rules and values were left out or
  blank and which files are missing ("a hook held a key: left out of backups"), and so does Export when you export from a backup
  (the image then lacks them; export the profile as it is now to carry the keys). Nothing is ever run, and the files on your Mac
  are never changed. The key itself is never written down anywhere, only where it was.
- **A line on General ▸ Backups when you pick the backups folder.** Backups hold copies of Claude Code's settings and scripts,
  and a key found in settings.json or a script its hooks run is left out. The line shows once for each folder you pick, until
  you press Got it; a second folder shows it again, and cl_audit's own folder never does.
- A backup made by this version can name blanked values and left-out files in its `backup.json`; older versions ignore those
  lines and read the backup as before.

## 26.11.10 — 2026-11-09

- **Move to another Mac.** A new key on the Export page sets everything a new Mac needs in one click: all profiles, the
  encrypted disk image, Claude Code's setup, the window's MCP settings and scheduled tasks, and cl_audit's own profiles and
  settings. You can still change any row, and your choice for keys found stays. A move keeps your accounts' real identifiers,
  so on the new Mac each Code-tab entry and scheduled task goes back under its own account and shows up once you sign in
  there. That is why a move is only ever the password-protected disk image, never a zip. Sign-ins don't travel: you sign in
  again on the new Mac.
- **cl_audit's own profiles and settings travel.** Export can carry each profile's name, look, place in the order, Dock icon,
  folders and accounts (which one is in use), plus the General and backup settings, in the encrypted disk image only. Import
  makes the profiles that aren't on the new Mac, after the ones that are, and never changes one that is. A made profile always
  works in folders of its own, whatever the file says. It is made with its accounts, looks and settings, but not signed in:
  after the import, sign in to each account with Add account (the page lists them). No Dock icon yet: you put it in the Dock
  after the import, with a key on the page. Make the profiles before Close and import, which waits for them. Your settings
  stay unless you take the file's, and the page lists each one that differs. Undo is two steps: Undo this import, then Take
  back the profiles it made (their empty folders and the settings it took go with it).
- README ▸ Moving to another Mac now walks through both Macs step by step.
- A file with cl_audit's profiles, or a move, can't be opened by 26.11.9 or older: they say it is from a newer cl_audit. Every
  other export still opens there, and this version opens all of theirs.

## 26.11.9 — 2026-11-09

- **The Claude window's MCP settings and scheduled tasks travel too.** Export carries the window's `claude_desktop_config.json`
  (its MCP servers and other settings) in the encrypted disk image only: a zip leaves it out and says so. Each scheduled task's
  prompt travels with its task, and backups keep the prompts too. Import leaves the MCP settings out until you pick Add them,
  and the row lists each server and the program it runs (arguments and env values aren't shown); they are added only when this profile has no
  `claude_desktop_config.json` yet, and one that is here stays exactly as it is.
- **Backups no longer keep settings.json's env values or the window's MCP settings: they travel only in the encrypted
  export.** A backup's settings.json keeps the names under `env` with blank values; Restore says so. Backups made with 26.11.8
  still hold them. If you go back to 26.11.8 and restore a backup made by this version, it brings settings.json with blank env
  values without saying so.
- **Imported scheduled tasks come back paused.** Pick Add them, paused, and the file's tasks go into the account you work on
  now, each switched off so nothing runs twice; turn each on in the Claude window's scheduled tasks. A task file that is
  here stays as it is, and the page lists the tasks it lacks. The sessions a task ran now come in with it. Undo takes all of
  it back.
- Export now says when settings.json is over 8 MB and leaves it out, so you never get a file Import refuses.
- An export or backup that holds the MCP settings or a scheduled task's prompt can't be opened by 26.11.8 or older; one
  without them still can. This version opens theirs.

## 26.11.8 — 2026-11-09

- **Claude Code's setup travels: Export, Import, Backup and Restore carry it.** CLAUDE.md and the files it includes, skills, agents,
  commands, output styles, keybindings, settings.json with the scripts its hooks run, and the list of installed plugins. Export
  includes it by default; settings.json, its scripts and the plugin marketplaces travel only in the encrypted disk image, and so
  does a skill, agent or command that holds a script a hook runs. Import and Restore leave it out until you pick Add them, and
  add only what is missing: nothing here is replaced. Links are never followed. Undo takes it back.
- An older cl_audit can't open an export made by this one, and a backup made by this one isn't listed by an older one.

## 26.11.7 — 2026-11-09

- A settings file that names `cleanupPeriodDays` or `desktopSessionCleanupPeriodDays` twice is read the way Claude Code
  reads it: the last one counts.

## 26.11.6 — 2026-11-09

- **Sessions from the Claude window are kept at any age, and cl_audit now says so.** Since Claude Code 2.1.248 its
  clean-up keeps sessions started or last continued in the Claude window or Cowork, unless
  `desktopSessionCleanupPeriodDays` gives them a limit, you deleted or archived them in the window, or your
  organisation's managed settings (or an error in them), HIPAA or zero data retention make `cleanupPeriodDays` apply to
  everything. **Kept here** and **Keep for** say which sessions the number is for. While `cleanupPeriodDays` or
  `desktopSessionCleanupPeriodDays` in `settings.json` isn't a valid number, Claude Code skips its clean-up; cl_audit
  adds a note and still shows what would be deleted once it's fixed. When your organisation's managed settings use a
  policy helper, cl_audit can't see the period it sets, so it counts the Claude window's sessions as deleted too (the
  safe side). Restore,
  Import and the default-profile move show **Would be deleted** (instead of "Older than 30 days") with only the sessions
  Claude Code would really delete, and **Keep for 90 days** only when it would save some. Your organisation's settings
  are read, never changed.

## 26.11.5 — 2026-11-08

- **The first profile is the default profile** (issue #15): the one on `~/.claude` with the usual Claude app, what Claude
  shows when you open it from the Dock or Applications and what Claude Code in Terminal uses. First run offers a
  signed-in `~/.claude` first (**Use**); otherwise **Sign in…** signs Claude Code into `~/.claude` instead of making
  `~/.claude-account` with its own window. The step says that other accounts come later. A separate folder and its own
  window come only with profiles you add after the first.
- **Which Claude window a profile opens is saved with the profile** when it is made. Existing profiles behave as before.
- **Make the default profile what Claude opens** (a one-time card, never automatic) is offered when your first profile
  has its own Claude window, so Claude opened from the Dock shows other sessions. It closes both Claude windows, makes a
  backup of each first, moves the profile's sessions list and sidebar into the usual Claude app (and, for a profile on
  another folder, its transcripts after Claude Code is signed into `~/.claude`), never overwrites anything, and has an
  Undo. The page says what each window setting becomes. Nothing is deleted from the old window's folder. The old profile
  can stay as a standby account or be removed; after that the move can't be undone. If cl_audit quits part way, the card
  sends you to the move's restore to finish or undo it. **Not now** folds the card to one line.
- **Import, Restore and the Switch page say which window they write into:** "the usual Claude app", or "Main's own
  window, opened from its Dock icon".
- **The window kind is visible:** a line under the Claude window switch says which window it opens, a profile on its own
  window has an "own window" mark on its dashboard card and tile, and the Accounts card says so when the account in use
  is also the one the usual Claude app uses.
- **"In use" shown red although you are signed in:** cl_audit now says which part is missing: no Claude Code sign-in in
  this folder (or, when the numbers come from the account's kept sign-in elsewhere, "This folder has no Claude Code
  sign-in; the account's numbers come from another sign-in."), a sign-in cl_audit may not read yet (allow cl_audit Agent
  when macOS asks, then Refresh now), or a sign-in in a form it doesn't know. A sign-in made with Log in… is picked up
  within seconds instead of at the next scheduled read.
- **Cancelling a new profile never signs out `~/.claude`.**
- **A restore's Undo says it once** when the folder the restore wrote into has moved or been renamed, instead of one line
  per file.

## 26.11.4 — 2026-11-08

- **Export works on real data again.** It stopped on any id or address it couldn't explain ("an id nothing explains"),
  which Code-tab entries and Claude Code's leftover retention markers are full of. It now refuses only the accounts and
  addresses cl_audit knows (every profile's, replaced by a fingerprint wherever they appear, also in profile names); other
  ids and addresses are content, as in a transcript.
  - A zip leaves out each Code-tab entry's connection settings (the encrypted disk image keeps them), and says how many.
  - A retention marker travels with its transcript; one without it is left out and counted. Restore and Import write one
    only with its transcript.
  - Scheduled tasks are named by their display name when an import leaves their sessions out.
- Correction to 26.11.3's notes: besides your messages, quick chat sends a short system prompt of cl_audit's own
  (answer briefly, no tools); nothing else of yours is sent. The README's Dock icon menu lists Quick chat, in the menu's
  real order.

## 26.11.3 — 2026-11-08

- **Quick chat** (issue #11): a floating chat over any app, like ChatGPT's classic one in Claude's colours. A bar
  first; the first message opens it into a chat window that stays floating on every Space until Esc hides it. Your own
  Claude Code answers it, signed in to the account a profile has in use, so it counts against that account's limits and
  follows a switch. Answers stream as Markdown with Copy on code blocks; follow-ups go on in the same session; New chat
  starts again.
  - Opened by a shortcut (off until turned on; ⌥Space by default, checked for clashes, no Accessibility permission)
    or by **Quick chat** in a profile's menu bar and Dock icon menus.
  - A model picker (Haiku by default) and a thinking picker (off by default), and every answer says which model gave
    it. The account line shows the week in the level colours; a full limit offers **Switch account…** and sends what
    you typed once the switch is done.
  - If Claude Code stops mid-answer the window stays, keeps what arrived and offers Retry.
  - No tools, no MCP servers, no settings files; claude gets only an allowlisted part of the Mac's environment, with
    its telemetry off. Nothing but your messages is sent.
  - Settings ▸ General ▸ Quick chat lists where its chats, work folders and settings are, leaves the chats out of a
    profile's session counts and backups unless asked, and **Remove quick chat data…** moves them all to the Trash.

## 26.11.2 — 2026-11-08

This is 26.11.2.

- **A first-run page, instead of an automatic "main".** On a Mac with no profile, cl_audit no longer makes a profile
  called "main" on `~/.claude` by itself (the one with "not signed in yet" and every sign-in greyed). It opens
  **Set up cl_audit**: 1 Claude Code (found, with its version and place, or the install command with Copy and Check
  again), 2 the account (a signed-in Claude Code folder on this Mac, one click, or Sign in… through Claude Code's browser
  sign-in), 3 a name and colour prefilled from the account. The Dock menu and the empty dashboard and launcher offer
  "Set up cl_audit…". A Mac where 26.11.1 already made that "main" and it was never signed in gets the page too, and
  Done replaces it; a profile you have changed in any way, or signed in, is never touched.
- **Claude Code is found in more places, and looked for again.** Besides the usual folders and the login shell,
  cl_audit keeps looking exactly where 26.11.1 did, in the same order (so a Mac where it found `claude` gets the same
  one), then the login shell, and only after that `~/.volta/bin`, nvm's node versions, npm's own prefix and, as a last
  resort, the copy the Claude app keeps for itself (shown as "from the Claude app"; a real install is preferred). It
  looks again when cl_audit comes to the front, on Check again and before any sign-in, and, only while the first-run
  page or an "isn't installed" note is on screen, every few seconds (backing off to a minute), so installing Claude
  Code afterwards is noticed without a restart. Before, it looked once at launch.
- **A greyed sign-in now says why.** Wherever a sign-in needs Claude Code and it isn't installed, the key stays and a
  line beside it reads "Claude Code isn't installed on this Mac · Install…" (also in Add account and the Account
  pop-up); Install… opens the install help. The Dock menu's and the launcher's Log in and Terminal keys say it in a
  dialog instead of beeping.

## 26.11.1 — 2026-11-07

- **A fourth usage level: crimson from 95 %.** Green under 50 %, amber 50–79 %, red 80–94 %, and now a vivid crimson
  (#eb445b) from 95 % up, a full limit included, wherever a usage level shows: the menu bar icon and its menu, the
  dashboard cards and trays, the Switch page, the Dock icon's bars, rings and segments, and the widget. The level
  follows the number shown (94.5 reads 95, so it is crimson).
- **Backups of a profile's sessions.** Every switch that moves the sessions now makes a backup first, right after
  the window is known closed and before anything moves: the window's Code-tab list for both accounts with its
  scheduled tasks, its sidebar records (only the `epitaxyPrefs` part of its config, never the MCP settings), cl_audit's
  own records (ids only, never an address) and, on by default, Claude Code's transcripts. APFS clones, so it takes seconds and shares space with the
  originals (on another volume it is a full copy, and says so). Never a sign-in. The switch's receipt names the
  backup and the backup names the receipt; if it can't be made, nothing moves. The Switch page has a **Backup** card
  (before: when, what, a Transcripts switch, how long; after: "Made · Before switch to ultra-2 · 5 Nov 18:40 · 3 s")
  and step 1 reads "closed, backup made". Settings ▸ a profile has a **Sessions** card after Claude Code: what is
  kept here, **Keep for** (30 days, 90 days or a year: Claude Code's `cleanupPeriodDays`, other keys kept), the
  backups with Restore…, Show in Finder and Delete… and **Back up now**
  (with the window open it leaves out the Code-tab list and sidebar records). **General ▸ Backups** sets where they
  go and how many are kept (the last 3 and any under 30 days). The receipt records where the backup is; the
  window is checked closed again after the backup, and a switch whose backup can't be made stops at step 1.
- **Restore a backup, and Undo this switch puts back from it.** **Restore…** on a backup opens a Restore page: a
  preview first (nothing written, nothing ever overwritten) that counts, by session id across every account folder of
  the window's Code-tab list and by path for transcripts, what is back where it was, what is missing and would be
  restored, what was made after the backup, what changed since (the copy in the backup is only listed), what a running
  Claude Code session holds (left alone, listed), what the window deleted since (stays deleted) and which restored
  transcripts Claude Code's own clean-up would delete again (**Keep for 90 days**). Missing entries go into the folder
  of the account the profile works on now, never one it no longer uses; files are only ever created, never over a name
  that exists and never through a link, and a backup holding anything that isn't a plain file with one link, or
  anything named like a sign-in, refuses the whole restore. **Close and restore N** closes only that profile's window,
  writes with a receipt kept as it goes (**Stop, keep what's back**; a restore that stopped shows on the profile's tile
  and is finished from the same receipt), then arranges the sidebar with one Return as after a switch. **Undo this
  restore** takes back exactly what it put back (it closes the profile's window itself, on that click, and stops
  keeping what it took back if the window opens). A crash between a file and its line in the receipt is still known:
  each line before a write carries the hash the file must have, so Undo and finishing treat such a file as the
  restore's, and a restore stopped after its last file can still be finished. Backups a receipt names in another
  place are listed in the Sessions card too ("in ~/Old/backups"); receipts of finished restores go with their backup
  or after 30 days (a place on a disk that isn't plugged in says nothing about its backups); the backup an Undo this
  switch is about to restore from isn't pruned before that. Undo leaves a restored transcript a running session holds,
  and lists it; finishing a stopped restore sweeps its temp files also while the window is open and keeps a window
  file it can't check safely as "not done", so Undo still takes it back; each restore page has its own mark on the
  window, and a switch finishing never takes a restore's. A shorter copy of a backup file is shown as "Shorter copy", also on the Restored page. An Undo that leaves a transcript a running session holds stays open ("Undo again once it has ended"); one that can't tell which sessions run takes nothing back. One switch,
  restore or import at a time, none while a switch of the
  profile stopped half way ("Not yet · one thing first", with **Open the switch**) or while claude-transplant moves
  sessions. **Undo this switch…** is now the switch back plus a restore from the backup the switch made: the Switch
  page says so before it starts, and its last step opens the Restore page on that backup.
- **Export and Import of a profile's sessions.** Settings ▸ a profile ▸ Sessions has **Export…** and **Import…**. Export
  makes one file for another Mac or for keeping, in the backup format: a zip made with macOS's own `ditto`, or an
  AES-256 encrypted disk image (`hdiutil`, the password typed into a secure field, handed over on stdin, never stored or
  logged). It is made from the profile as it is now, one of its backups or all profiles, with accounts as a fingerprint of
  their id (`fp-` and 8 hex characters of the SHA-256) and never an address, an account id, a sign-in, an MCP setting,
  `settings.json` or a path of this Mac. The transcripts are searched for keys (GitHub tokens, AWS access keys, private
  keys, Anthropic, OpenAI, Slack, Google, Stripe and npm keys; counted by kind, never shown): a session that holds one is left
  out, or kept in an encrypted image if you say so. A transcript a running session holds is copied up to its last full
  line. The page previews per project folder and asks where in the Save panel. **Import** unpacks a file as a backup of the
  chosen profile (marked imported) and restores from it by exactly the rules of Restore: create-only, the window closed while
  entries are written, a receipt as it goes, **Undo last import** (under Sessions) takes back exactly what it added. Entries
  go into the folder of the account the profile works on now; sessions that scheduled tasks ran are left out, with the task's
  name; transcripts of a folder that isn't on this Mac are added and show once it is. The file is treated as hostile and the
  whole import is refused, with nothing written, on a link or device in it, a path outside its folder, an absolute or `..`
  name, two names that are one on this Mac, a sign-in name, a file its manifests don't name or a size that differs, a newer
  format, an unencrypted image, a wrong password, or more data than it declared (checked before and while unpacking). A zip
  must be exactly its central directory (the tool that unpacks it goes by the local headers, so each must agree and the records
  must tile the file), numbers no file can have are refused instead of trapped on, files with flags (immutable), ACLs, extended
  attributes or setuid bits are refused and what comes off an image is copied as data only, a zip bomb is stopped within a
  fifth of a second of writing by watching the volume's free space, and work folders are taken away when cl_audit quits and
  by a later launch if it was killed. Fingerprints are keyed by a random per-export key (a guessed address can't be checked
  against them), "this Mac" is a random install id, any address or unexplained id in a made export stops it, group names from a
  file are cleaned before they reach the sidebar helper's prompt, memory files from another Mac or profile are left out unless
  added, scheduled tasks' sessions are left out with their transcripts, and sessions and entries are counted apart ("25
  sessions · 12 entries"), never together as sessions. The key scan also finds a key right after an escaped newline in a
  transcript, and Supabase, GitLab, Hugging Face, Slack refresh and JWT tokens. Import unpacks a zip with cl_audit's own
  checked reader, not ditto (which writes a record hidden after a deflate stream's end): only the entries the directory
  names, each inflated to exactly its stated size, ending exactly at its last byte, with a matching CRC-32, written data-only;
  the bomb guard is exact. Memory files from any import file are left out unless you add them, and where a file says it came
  from earns no trust (and "Add them" doesn't carry over to the next file you choose). A file's time is read from the
  Unix extra that Finder's zips carry (UTC), so it is right in any time zone, and held to 1980 ... now; a name over 512
  bytes is refused, so an unpacked folder can always be taken away (by descriptors, whatever its depth); a 2,000-session
  file unpacks in under a second.
- **Switch page fits its columns.** The Move to / Leave with keys sit side by side when they fit and one under the
  other when they don't, instead of overhanging the card; the keys in the top bar wrap under the status display when
  the page is narrow; the account being switched to is printed in light text on its dark glass on the Silver face too.
- **A little use shows on segment meters.** Segments (the cards, panels, widget and the Dock icon's Segmented style)
  light the nearest number, but anything above 0 % lights the first one: 3 % no longer looks like nothing.
- **A profile can have more than one account.** Settings ▸ a profile ▸ Claude Code ▸ **Accounts** lists them, one
  box each with every limit its plan has as bars: the one in use (**IN USE**) and the others (**STANDBY**), whose
  limits come from a sign-in kept for each in a small Claude Code folder of its own and renewed by itself. **Add
  account** finds the accounts on this Mac (signed in in free Claude Code folders, or used by the profile's Claude
  window, with their addresses) and adds one with a click; **Sign in to another account…** makes a folder for a new
  one and opens Claude Code's own sign-in in Terminal. An account belongs to one profile; New profile still starts
  with one. Profiles saved before have their one account, in use; nothing changes for them.
- **Switching, clearer.** Display colours mean one thing each: green the account in use, mint switching and the
  account switched to, amber waiting or a warning, red a failure; only the account in use is lit. In Settings ▸
  Accounts the standby accounts are unlit, most room first; a click selects one (a mint row, a lit bar) and its
  **Switch account** key opens the Switch page. The Switch page lists every standby account under TO, most room
  first, and asks **Move them?** about the sessions every time, with nothing chosen (Sessions follow is gone). While
  it runs every block stays: each step shows its state, each sign-in what its check saw, and the line at the top how
  far it got, with **Cancel switch** always in sight and **Undo this switch…** once the profile is on the new
  account. A failure marks its step red and says where it stopped. A display beside the profile's tile reads
  "Switching ● to ultra-2", "Switched to ultra-2" or "Stopped half way · Undo it".
- **The card, the menus and the alerts follow the same pattern.** On a profile's dashboard card only the account in
  use is lit; the other accounts sit in **unlit trays** under its limits, most room first, their levels dimmed (an
  account with no numbers stays off the card). **While a limit is full, the tray with the most room is selected
  already**: its row lights mint across the card and its STANDBY display becomes the lit **Switch account** key,
  which opens the Switch page with it picked; click another tray to pick that one instead. With room left nothing is
  selected: a click selects a tray, a second click deselects it. The separate green "Switch to …" key under the
  full-limit box is gone. The **menu bar icon's and the Dock icon's menus** show the account in use with a lit green
  lamp ("ultra-1 · in use"; the Dock menu's first line is "Claude Main · ultra-1 in use") and have **Switch
  account ›**: the account in use ticked, then every other account, most room first, each with its week ("week
  12%", or "no numbers"); while a limit is full the best one also sits on the top level ("Switch to ultra-3…  week
  12%"). The old per-account "Switch to …" items are gone. The alerts' keys are **Switch account…** and **Switch
  back…**, and a new alert, **"Claude Main: the switch is waiting for you"** ("Step 3 of 5: finish the sign-in in the
  browser…"), says so once per step when a switch waits for your sign-in or your Return and its Switch page isn't in
  front, with **Show switch** and (at Claude Code's sign-in) **Cancel switch**; each switch waiting has its own, a
  step that ends in a moment never alerts, and none outlives cl_audit. No alert names an account.
- **Add account, redone.** **Add account** opens macOS's own menu with two lines a row: the address, then in grey
  what is known ("Ultra · Personal · signed in, ~/.claude-ultra-3 · limits once added", "Pro · Personal · needs a
  sign-in · used in Main's window in August"); another profile's account is greyed ("Work's · one profile per
  account"). Found accounts show no usage; one click adds one. **Sign in to another account…** names the folder it will
  use under the address field. A new account is a **standby box from the start**: **Signing in** (mint, with **Cancel**
  and **Show Terminal**), **Wrong account** (amber, with **Cancel** and **Sign in again…**: it says which account the
  sign-in came back as), **Not finished** (amber: 15 minutes under way with nothing new in the folder) and, once
  added, **Standby** with "No numbers yet…" until its limits show. A found account that needed a sign-in goes through
  the same states once you sign it in, without **Cancel** (only an account with no seat yet has it). A new sign-in
  isn't mistaken for the wrong account while Claude Code is still writing the folder. How a sign-in works is
  unchanged.
- **Another account with room, offered where a limit is full.** A profile's dashboard card shows its other
  accounts' limits, small, under its own. The full-limit alert says how much the other account has
  left ("The other account has 92% of its week left", never an address) and has a **Switch account…** button; the
  Dock icon's and menu bar icon's menus have **Switch account ›**. They open the new **Switch
  page**: both accounts' limits, what stays, what follows (the Claude window's sessions, sidebar and scheduled
  tasks, counted), and the steps. While cl_audit is at the front, its alerts now still show as banners.
- **Switching to another account.** The Switch page's **Close and switch** closes only that profile's Claude
  window, moves its Code sessions and scheduled tasks to the other account the way claude-transplant does (same
  ids, writes that never overwrite, originals parked in cl_audit's folder, a receipt; Cancel puts them back until
  Claude Code has signed in; a switch that stopped half way, even after a crash, shows on the Switch page with
  Undo), opens Claude Code's sign-in with the address filled in, then makes that account the
  one in use (the old one joins standby) and reopens the window for its own sign-in. No sign-in is ever copied.
  Each account keeps its own numbers through the switch; numbers read for one account never show under another's
  name, anywhere (Dock icon, card, menus, Settings).
  Once the window is on the new account, a session opens there ("cl_audit · arrange sidebar") that puts the moved
  sessions back in their groups and pins with the app's own sidebar tools: press Return in it. It archives itself
  when done, and running it again changes nothing. The link goes to that window's own process, so it never opens in
  another Claude window (macOS asks once to let cl_audit control Claude).
- **The other account is back.** When a standby account's full limit resets, one alert ("Claude Main: the other
  account is back · Its week starts again") offers **Switch back…** or **Stay**, and the dashboard card and the Dock
  and menu bar menus offer **Switch back to …** until then. Switching back is the same switch the other way; the
  sessions started on the second account go back too.
- **Every account's limits stay live.** The account in use signs in once to a folder of its own too (Settings ▸
  Accounts, or the Switch page's "Keep ultra-1's limits showing after the switch" before it leaves that account, with
  Skip), and its numbers come from there, so after a switch both accounts' limits keep showing.

## 26.11.0 — 2026-11-05

- **Profile windows come back after a Claude update.** Claude's quiet updates quit every window and reopen only the
  standard one. The cl_audit agent now reopens the profile windows the update closed (not ones you closed), in the
  background, as soon as the new version is installed, and says so in one alert.
- **Fable's weekly limit.** Max and Ultra plans and premium Team and Enterprise seats have a weekly limit of Fable's
  own; cl_audit now reads it from
  Anthropic's reply and shows it as a third row on the cards, the panels and the Dock menu. Full, the row turns red
  with when it's back, and it alerts like the other two ("Fable weekly limit full · Back Thu 09:00", "Fable is
  back"). It never takes the full-limit box: the other models still work. Each profile can leave it out (Profile ▸
  Fable's limit): off, it's neither shown nor alerted.
- **Usage credits.** While a profile is spending usage credits, its card, panels and Dock menu say "Using usage
  credits · $4.20 spent". Alerts when a profile starts spending them and when they run out.
- Three limits side by side in the Rings and Numbers designs are drawn a size smaller, so they fit the panels.
- **Menu bar icons, one per profile.** Like its Dock icon, each profile can have its own icon in the menu bar
  (profile settings ▸ Menu bar, off by default), drawn by the agent, so it works with or without Dock icons, with
  its own menu (limits, Open Claude window, Refresh now, Dashboard, Profile settings). Its look: six styles (two
  bars, bars + number, ring, ring + number, number, two numbers); colours in levels, **System** (drawn the way
  macOS draws its own icons), **Accent** (your Mac's accent colour) or the profile's; its label; the countdown or
  just red when a limit is full. The preview draws it the way your menu bar is now. ⌘-drag to arrange them.
- **Drag profiles into your order.** In Settings, drag a profile's tile left or right along the top, or drag its card
  on the dashboard; it's saved when you let go. The dashboard, the launcher (⌘1, ⌘2…), the menu bar icons, the widget, the usage history and its CSV,
  and cl_audit's Dock menu follow it. The Dock icons stay where you put them in the Dock.
- **Settings, grouped by subject.** General: cl_audit (Usage in the background, Privacy, About), How usage looks
  (Face, Dashboard cards, Widget), the Dock (App icon, Dock), each column with its subject printed at the top.
  "Opening and closing" and "Dock icon clicks" became one **Dock icon** card and a **Claude window** card;
  "Updates and alerts" is **Alerts**; "Emails" is **Privacy**. Pop-ups and text fields fill their row, so their
  right edges line up.
- **The agent has its own name.** It shows as **cl_audit Agent** in Activity Monitor, so it isn't mistaken for the
  cl_audit window. macOS restarts it if it's force-quit; to stop it, turn cl_audit off in System Settings ▸ General ▸
  Login Items & Extensions (Settings ▸ General ▸ Usage in the background ⓘ says so too).
- **A profile's settings in one pattern.** Each part is one card with its switch first: the **Dock icon** (when it
  runs, a click, the usage panel and the icon's look, which was a card of its own, with a preview strip), the
  **Claude window** (its switch, With Dock icon, Opens from) and the **Menu bar** (style and colours as tiles,
  label and when full as segments, a preview strip); a part that's off folds its card to the switch row, whose
  words say what's left. The two big keys at the foot of the Profile card are gone, and so are the column titles.
  Every row has its label in the same width with an (i), every on/off is the small switch with a few words, and at
  most one grey line under a row says what the current choice means. Small things (icon styles, menu bar styles
  and colours) are tiles; the usage panel keeps keys with one large preview, like General ▸ Card style.
- **One switch, and it shows a change under way.** Every on/off in cl_audit is the same lamp switch (Show emails,
  Notify at and Keep in order were plain ones). While a change is under way its lamp pulses, green turning on, red
  turning off, and its words say "turning on…" / "turning off…"; clicks wait until it's done. Instant settings
  pulse once, briefly. Usage in the Dock pulses until the Dock really has its icon or hasn't (no longer a fixed 10 s,
  and the key isn't dimmed meanwhile), In the menu bar until the agent has put the icon up or taken it down, Keep in
  order until the Dock matches. A change that can't be done blinks red twice and goes back, with one grey line saying
  why. With Reduce motion the lamp stays lit instead of pulsing.
- **Opens from** (profile ▸ Claude window): **Dock click too**, as before, or **Only when asked**: a click on the
  Dock icon never opens the Claude window, and neither does starting the Dock icon (a click on its stopped tile
  shows the usage instead); Open window on the dashboard, the Dock and menu bar menus and the details panel still
  do. The Click choices with Claude in them are off then, and the stored one comes back with Dock click too.
- Dashboard: the Open window key's light stays dark while the Claude window is closed and lights once it's open
  ("Show window"), like the switches above it; it no longer looks as if the window were running.
- **Widget** (macOS 14 and later): "Claude usage" in the widget gallery, with every profile's 5-hour and weekly
  limits and when a full one is back, in three sizes. Its look is in Settings ▸ General ▸ Widget, with the real
  widget as the preview: limits as Glow, Rings, Numbers, Segments or Pace (rows too); the System look or cl_audit's
  Std, Black and Silver faces. It fits itself to the size and the number of profiles, centred, with reset times and
  the next resets where there's room. It reads only what cl_audit saves.
- Widget, large size: one profile's limits are bigger and fill the height; three and four profiles are drawn a size
  larger, with the next resets below when they fit, so the blocks no longer sit apart with empty space between them.
  In rows, "100%" stays on one line.
- **Export the usage history as CSV.** The CSV key next to the period saves one row per day, profile and model
  (optionally per project, by folder name), with replies and each kind of token.
- **Cost estimate at API list prices** in the usage history's totals ("≈ $123 at list prices") and in the CSV:
  what the same tokens would cost on the API, per model, cache writes and reads priced apart. Not your bill;
  models without a published price are left out.
- **Another account signed in, noticed by itself.** When Claude Code is signed in to another account in a profile's
  folder (`claude auth login`), the agent sees its `.claude.json` change within half a minute and reads the new
  sign-in then: the old account's numbers go, and there's no red "Wrong account" waiting for Refresh now. One Keychain read, as
  at the start; the limit alerts start over for the new account, so the switch itself sends no "is back".
- **Changing a profile's account.** Profile ▸ Claude Code ▸ **Account** (it was Login) is now one row with a
  pop-up, the card's first: the account Claude Code there is signed in to (ticked), the profile's own account to log back in to when
  that isn't it, the accounts in unused Claude Code folders, other profiles' (dimmed), **Sign in to another account…** and **Renew
  sign-in by itself** (it was a row of its own). Sign in to another account… turns the row into the address and
  **Sign in** in place, opens Claude Code's own sign-in in Terminal with the address filled in, and links the
  profile to the new account by itself once it's done; name, look, Dock icon, Claude window and settings stay.
  Signed in elsewhere, **Use this account** shows under the pop-up, and the profile shows no numbers until you
  choose (they'd be the other account's). Refused, naming the profile, when another profile has that account. A
  **Claude window** row says when the window is on another account (the usual Claude app is checked too). After
  linking: when, what it was, what stays with the old account, and New profile to give it a profile again.
- **A profile's Claude Code card, like New profile's.** **Account** first, then **Folder**, then, for any folder
  but `~/.claude`, **Share from** and **Shared**: what the folder links to from another one, shown as it is today
  (cl_audit never moves or deletes real files; a grey line says to change the links in Finder). Its labels sit
  above their values, so accounts and paths get the card's full width.
- **New profile starts with the account.** Its Claude Code card leads with an **Account** pop-up, like a profile's
  Claude Code ▸ Account: accounts signed in in unused Claude Code folders (picking one connects its folder), other profiles'
  dimmed, and **Sign in to another account…**, which makes a new folder and opens Claude Code's sign-in with the
  address filled in. The result is checked by account and organisation ids (the browser decides the account);
  signed in to another address than the one typed, it says so. The folder is its own row, following the
  account and showing who is signed in in each. The Claude window step checks the usual Claude app too, and says
  its Code sidebar starts empty. The page is laid out like a profile's settings (one card per part, its switch
  first), its columns reflow to two and one in a narrower window, and it can sign in again with another address.
- **Claude's own plan name.** The plan badge, the panels and the menus show the plan as Claude names it ("Ultra"),
  read from the profile's `.claude.json` with the account it already reads; an Ultra account's sign-in says "max".
  Without that name, the sign-in's as before (Max, Pro, Team).
- **Plans without a 5-hour limit** (Ultra): Anthropic's reply has no 5-hour window for them, so the cards, panels,
  Dock and menu bar menus, the menu bar icon and the widget show the week alone instead of an empty 5-hour row.
- README: **Moving a profile to another account**, step by step: both sign-ins (Claude Code's is the one the usage
  comes from), linking, and, for the usual Claude app only, moving its Code sessions with claude-transplant.
- **cl_audit no longer grows to gigabytes of memory.** Reading the usage history kept every line it had read from
  Claude Code's session files until the read was over, and on a busy Mac the dashboard started a new read every
  minute beside the ones still running: cl_audit reached 1.7 GB in half an hour. Each line is now let go as soon as
  it's read, one read runs at a time, a session file is read only from where the last look stopped, and only while
  the dashboard's history can be seen. The history, totals and CSV are the same.
- **Usage history can be turned off** (Settings ▸ General ▸ Privacy ▸ Usage history, on by default). Off, cl_audit
  opens none of Claude Code's session files: the dashboard shows the limits only (no history charts, cost estimate or
  CSV) and the launcher's Dashboard row says "Limits". The limits come from Anthropic either way.

## 26.10.11 — 2026-10-27

- **When a limit is full, when it's back.** While a limit is at 100%, the profile's card shows the limits on the
  left and one box on the right for the full limit that holds it back: "5-hour full", how long until it's back
  ("in 1h 42m", updated as it goes) and when ("back at 15:28", or "back Thu 09:00", "back 11 Nov"). "Reset time
  unknown" when Anthropic doesn't say. The details panel has the same box, the launcher the countdown, the Dock
  menu both times, and the Dock icon becomes the countdown with a red frame. With nothing full, nothing changes.
  At the reset the agent reads the profile again at once.
- **Alerts:** the "limit full" alert says when it's back. New, per profile, on by default: **Notify when back**,
  one alert when a full limit resets ("Claude Work is back").
- **One background agent reads every profile's usage.** A helper inside cl_audit, its one background item,
  reads the usage, checks the account, renews the sign-in and sends every alert, for all profiles, whatever
  is open, quit or hidden. Quitting a Dock icon or a Claude window never stops a profile's usage or alerts
  any more. macOS starts the agent at login and again if it crashes; updates restart it with no new prompt.
  Alerts now come from cl_audit itself, so macOS asks once, when you open cl_audit (System Settings ▸
  Notifications ▸ cl_audit); the old per-profile entries there can be removed.
- **Dock icons only show.** A Dock icon draws what the agent saved and asks it for Refresh now and Renew login;
  it no longer reads the Keychain or the network. Usage in the Dock off quits the icon, unpins it and removes its
  app with what macOS keeps for it (no hidden app any more); turn it back on and it's installed again in the
  same place in the Dock, with its look and click settings. A usage only profile installs nothing at all.
  Apps older versions kept for profiles with Usage in the Dock off are removed once.
- **Opening and closing, simplified:** **Dock icon runs** At login, With its window or When started, and one
  switch, **Claude window opens and quits with the Dock icon**. The agent runs these, whether or not cl_audit
  is open (before, "start the Dock icon with its window" needed cl_audit running). Old settings carry over:
  Open at login on → At login; "start or quit the Dock icon too" → With its window; both off → When started;
  "open or quit the Claude window too" → the window switch.
- **One display in the dashboard's top strip:** the profile keys, one display and the refresh key. It shows one
  thing at a time, most important first: the agent won't start (red, with the numbers' age), starting the agent,
  paused after crashes, updating, a profile Anthropic didn't answer for, or "Updated · 2 min ago". No Start key:
  cl_audit starts its agent itself when its window opens and whenever it has been silent for 90 s, and the
  refresh key always works.
- **General settings, grouped:** column 1 is the app: Usage in the background (new: is usage being read, do alerts
  reach you, when it last read; the dashboard's red display opens it) and About (with the clean-up's last run and an
  Uninstall key). Column 2 is what you see: Emails, Face, Dashboard cards. Column 3 is the Dock: App icon (now one
  row of designs with Front panel's choices under it) and Dock. Every value starts on the same line and every row
  is one line, also in the narrowest column.
- **Settings columns** grow to their full width as the window widens; before, they dropped back to the narrowest
  width once a fourth column would have fit.
- **New profile:** a new profile's Dock icon is put in the Dock (it could otherwise be taken for one dragged
  out, and switched off). **Start reading usage** (Usage in the Dock off) installs nothing.
- **Fixed:** an alert could come again for the same limit and reset, because Anthropic's reset time differs by
  a fraction of a second between replies.
- **Fixed:** the details panel's content sat off to the left and stopped short on the right (its bottom row was
  wider than the panel). Every row now has the same inset on all sides, in every panel design and face; when
  room is short, "Updated 3 min ago" becomes "3 min ago".
- **Clean-up of older installs, once:** each Dock icon's own login item, and the hidden apps of usage only
  profiles.
- **Automatic clean-up:** the agent tidies up at login, after every change and every 6 hours: Dock icon apps no
  profile wants, second copies, what macOS keeps for them (now in all six places), saved usage of removed profiles,
  Dock pins of apps that are gone and old Terminal scripts. Only what is provably cl_audit's; never a Claude Code
  folder, a Claude window's data or a sign-in. General settings shows the last run.
- **Uninstall cl_audit…** (Settings ▸ General, the cl_audit menu, or `UsageDock --uninstall`): removes everything
  cl_audit made and moves it to the Trash; per profile you choose whether its folders go too. Dragged to the Trash
  instead, cl_audit offers once to remove its Dock icons, agent and settings.
- **Fixed:** restarting the agent could hang (launchctl waits for ever on a job that couldn't start).

## 26.10.10 — 2026-10-26

- **Fixed:** with Usage in the Dock off, quitting a profile's Claude window could quit its background app too
  (when Opening and closing linked the two), so its usage and alerts stopped until it was started again. With
  Usage in the Dock off a profile now always starts at login and its Claude window opens and quits on its own;
  the Opening and closing card fades whole under "Not in use · no Dock icon" with a **Show in the Dock** key.
  The saved choices are kept and apply again once the Dock icon is back.

## 26.10.9 — 2026-10-26

- **New profile without a Claude window:** no "Quit the desktop app" step. With Claude window off the only new
  folder is the Claude Code folder, which the desktop app never writes, so the open app no longer holds up
  Create; the remaining steps are numbered on from 1. With a Claude window the step is as before.

## 26.10.8 — 2026-10-26

- **What a profile includes:** two keys in a profile's settings, **Usage in the Dock** and **Claude window**, each
  with a line saying what the current choice does. With both off a profile is *usage only*: its usage shows on the
  dashboard, in the launcher and in alerts, with nothing in the Dock and no window. Turning either off never deletes
  anything (its app, window folder and sign-in are kept); that happens only in Remove profile. New profile has the
  same keys: without a Claude window its Claude app sign-in step drops out, and without Usage in the Dock the last
  step is **Start reading usage**, which doesn't touch the Dock.
- **No Dock icon card:** Usage in the Dock replaces Show in the Dock, **Open at login** moves to the top of Opening
  and closing, and what the profile is doing now, or the change going through, shows in the main display at the
  top ("Running · in the Dock", "Reading usage · every 2 min", "Restarting the Dock…", "Saved · Claude window off").
  Cards that don't apply fade with a strip and a key (Show in the Dock, Add Claude window).
- **Dashboard:** a usage only profile's card has no switches, just "Usage only · not in the Dock · no window"
  (with Start when it isn't reading).
- **Fixed:** after renaming a profile whose Dock icon was running, the Dock could keep the old name's icon and show
  the renamed one separately (and then switch it to hidden). The Dock put its old list back each time it restarted;
  cl_audit now restarts it so that it can't.
- **Profiles are linked to their Claude account:** each profile now records the Claude account seat (account and
  organisation) its Claude Code folder is signed in to, linked once and kept. One profile per seat: New profile
  refuses to finish when another profile already has the account it's signed in to, and a profile left out that way
  says so in its Profile card. A personal plan and a team seat on the same email are two seats.

## 26.10.7 — 2026-10-26

- **Fixed:** renaming a profile left a second Dock icon behind (the old name's, which then stayed in the Dock) and
  could switch the renamed one to hidden. A rename now moves the profile's Dock icon app to its new name and keeps
  its place in the Dock; leftover Dock entries of renamed or removed profiles are cleaned up.
- **Fixed:** changes to the Dock could be lost when several happened within seconds (the Dock put its older list
  back as it restarted), which could switch a profile's Dock icon to hidden. cl_audit now changes the Dock one change
  at a time and checks after each restart that the Dock kept it, trying again if not.
- **Unsaved name or label:** while a typed name or icon label isn't saved yet, its line turns into an amber
  hairline with "Return saves · Esc undoes" under it; Return and Esc are key caps you can also click. The label
  stays level with the typed text. When it can't be saved, the line and the reason (such as "Another profile is
  called “Work”") are red.
- **Fixed:** typing a profile's name or icon label and switching to another profile's tab before pressing Return
  showed the typed text in the other profile's field, where Return would have saved it to that profile. Each
  profile's settings now start fresh, and the typed text is saved to the profile it was typed for when you leave.

## 26.10.6 — 2026-10-25

- **Refresh key:** while the numbers update, its arrow itself lights up green and pulses, like an LED.

## 26.10.5 — 2026-10-25

- **Trying Dock icon styles is calm:** while a profile's Dock icon runs, its tile shows a new style, colour or
  frame at once, and nothing restarts; the closed-app picture and the Dock tile are brought up to date when it
  quits.
- **Refresh key:** while the numbers update, its arrow becomes a pulsing green LED.
- **Dashboard while starting:** Usage history says "Reading the session files…" until the first scan is done,
  instead of "No profile selected".
- **Fixed:** turning Show in the Dock on for a running Dock icon that had never been in the Dock was undone at
  once.
- **Fixed:** Settings could save an older copy of the profiles over changes made elsewhere (a Dock icon's own
  menu, Show in the Dock following the Dock); saves now keep those changes.

## 26.10.4 — 2026-10-25

- **Dock icons keep their look when closed:** a profile's Dock icon now looks the same while its app isn't
  running as while it runs, in the profile's own style, colour and frame (only the numbers and the Claude open
  dot are missing). Before, a closed Dock icon always showed Two numbers, with the colour and frame from the
  last Apply. Changing the style, colour or frame redraws it a moment after the last click; a pinned Dock icon
  then gets a fresh place in the Dock and the Dock restarts once, since the Dock otherwise keeps the old picture.
- **Icon preview:** Settings ▸ Icon ▸ Preview starts with the Dock icon as it looks while not running.

## 26.10.3 — 2026-10-25

- **App icon:** cl_audit has its own icon, no longer the same tile as the profiles' Dock icons, so it stands
  apart in the Dock. Six designs in General settings ▸ App icon: Front panel (the default), Stack, VU meter,
  Level meter, Knob and Monogram. Choosing Front panel opens its own choices under it, as in a profile's Icon
  settings: the plate (grey, grey with a lit frame, or orange), the display (cyan, bluish, orange, or green → red
  levels), the keys (classic, graphite, strip, round, plate-coloured, wide) and the slot (lit, light, dark). The
  chosen icon shows while cl_audit runs; while it's closed, the Dock shows the plain Front panel. Profile Dock
  icons don't change.

## 26.10.2 — 2026-10-25

- **Faces:** the cl_audit window now looks like the home site's hi-fi front panel, in three faces chosen in
  General settings ▸ Face: Std (dark, the default), Black and Silver (light). Buttons are keys, pickers are
  tracks with the chosen item raised, switches are keys with an LED, and status lines sit in glowing display
  windows. Std and Black keep the window dark and Silver light, whatever the Mac's appearance. The Dock icons
  and their panels don't change.
- **Show in the Dock follows the Dock:** drag a profile's Dock icon out of the Dock and its switch turns off
  (the icon keeps running in the background); keep it in the Dock by hand and the switch turns on. On means
  pinned, so the icon is there even while stopped. "Keep the Dock in order" no longer pins hidden icons.
- Clicking cl_audit's own Dock icon with its window open: behind other windows, the window comes to the front
  on the page it was showing; already in front, it goes to the Dashboard (it always went to the Dashboard).
- Hidden from the Dock, a profile's **Icon** and **Dock icon clicks** cards are faded and locked, each with a
  Show in the Dock key: nothing in the Dock to see or click. Everything about the running Dock icon app
  (Open at login, Opening and closing, updates and alerts) stays as it is.
- **Claude window** is no longer a setting: the profile using `~/.claude` opens the usual Claude app, every
  other profile its own Claude window. "None (Terminal only)" is gone; a profile set that way gets its own
  window.
- **Renew sign-in** (was Renew if expired) explains what it does: Claude Code swaps its short-lived access key
  when it runs, so the Dock icon runs it once with a tiny prompt when the key has run out.
- The window's top strip: on the dashboard, which profiles it shows and the last update with a refresh
  key; in Settings, whether everything is saved.
- No more Apply: a profile's name or icon label is saved when you press Return or click elsewhere (Esc puts
  it back), and its Dock icon app is renamed then.
- Release notes and the README say which Claude Code and Claude app versions a release was checked with
  (now Claude Code 2.1.310 and the Claude app 3.6556.2): a newer Claude version can change how Claude
  Code saves its login or the usage figures.

## 26.10.1 — 2026-10-24

- **Direct download:** each release now has a ready-built `cl_audit.zip` on its GitHub Release, and
  <https://github.com/n-uf/cl_audit/releases/latest/download/cl_audit.zip> always gets the newest.
  It isn't signed with an Apple Developer ID yet: the first time, allow it in System Settings ▸
  Privacy & Security ▸ Open Anyway. The Dock icon apps it makes for your profiles open without asking.
- Settings: changing a setting that has no picture of its own (Renew if expired, Claude window, Data
  folder, Folder, Refresh every, Notify at, Click, Show usage for, Press and hold, Show in the Dock,
  Open at login, Show emails) shows a short note at the bottom of the page saying what it now does.
  It floats over the page, so nothing moves, and closes after 6 s or with ×.

## 26.10.0 — 2026-10-24

First calendar-versioned release; earlier builds called themselves 0.2.

### Profiles
- A profile is one Claude setup: its Claude Code folder and sign-in, its Claude window and its
  Dock icon. "Account" now means only the claude.ai account it is signed in to.
- Add profile: a new or existing folder, sign in to Claude Code, then the Claude app; one profile
  per folder and window. Remove profile cleans up everything it installed, and can delete its folders.
- Ten profile colours.

### Dashboard
- Each card has two switches: **Claude window** (open or quit it) and **Dock icon** (start or quit
  it; pins are never touched, so the Dock is not restarted). A missing Dock icon gets Reinstall.
- A flipped switch stays put with a spinner until the change is done; quitting a window that
  Claude asks about shows "Claude is asking" with Show; a window that doesn't open offers Retry.
- Changes from Opening and closing are announced: "quits in 8 s", "waits for the window".
- Chart filters sit next to the period switch.

### Profile settings
- **Dock icon:** Show in the Dock (hiding restarts the Dock), Open at login, and what it is
  doing now, with Pin when it isn't pinned.
- **Opening and closing:** two questions decide whether the Dock icon follows the Claude window,
  the window follows the Dock icon, both or neither; a table shows what each action then does.
- **Claude open dot:** an orange dot on the icon while the profile's Claude window is open.
- Controls sit next to their labels in column-wide cards, with previews of what they change;
  every (i) opens a short explanation.

### Dock
- General settings ▸ Dock can keep the cl_audit icons together and at most one Claude pin
  (experimental: it rewrites the Dock).

### Fixes
- 100% fits inside every icon style.
- The panel preview card grows with taller designs (Pace, Segments).
- Claude windows are matched to profiles by their exact data folder.
- No more crash loop while the app draws, or crash on launch with a very wide card grid.
