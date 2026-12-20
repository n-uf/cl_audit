# Contract cases

Test cases for reading Claude usage, taken from cl_audit's own checks. They let another tool (a Rust reader, a TypeScript
reader, anything) test its own Claude reader against the same answers cl_audit gives. The file the agent writes for
other tools is described in `docs/contract/usage-file.md`; the cases cover the rules behind it.

Every case is pure: an input, and what must come out. No network, no clock (times are fixed), no files, no secrets.

## Files

One file per area, in `cases/`:

| File | What it covers |
|---|---|
| `usage.json` | Anthropic's usage reply read into numbers: the 5-hour window and the week (ISO, epoch seconds or milliseconds), a model's own week, plans with no 5-hour limit, credits (`spend` and `extra_usage`, `decimal_places`, out of credits), Claude Code's own answer. A missing number is `null`, never 0. |
| `profile.json` | Anthropic's `/api/oauth/profile` reply: the plan (paid, none, not clear), the account id, organisation id and address, and how a usage tier sizes a plan. |
| `seats.json` | Seat identity (account id + organisation id), the seat key, counting one account once however many profiles share it, "which account does this reading belong to", and the sign-in race (a reading held until its account is known). |
| `verdicts.json` | When numbers are old, when a limit is full and which limit holds a profile back, the status file's decoding and what a reader may show of it, credits age, the pace of a limit and when its mark is drawn. |
| `backoff.json` | When the reader tries again: the busy (429) backoff, other failures, the account lookup's retries, and the poll of Claude's status feed. |
| `status.json` | Claude's own status feed (`status.claude.com`, `summary.json`) read into the parts a reader cares about, when it is stale, and which failed reads it may explain. |

## A case

```json
{
  "id": "usage-both-windows",
  "rule": "five_hour and seven_day read as percent and reset time; the reply's own numbers, not rounded",
  "source": "Checks/reader/main.swift:161",
  "op": "usage.parse",
  "input": { "body": { "five_hour": { "utilization": 42, "resets_at": "2027-01-15T10:00:00Z" } } },
  "expected": { "fiveHour": 42, "fiveHourResetsAt": 1800007200 }
}
```

- `id`: unique across all files.
- `rule`: the rule, in a sentence.
- `source`: `<file>:<line>` in this repository where cl_audit's own check for the rule lives (under `Checks/`, `Sources/` or
  `Vendor/`). The suite checks the line exists. It points at the nearest check, not always at the exact line of a case.
- `op`: which operation to run (list below).
- `input`: the operation's input. Raw JSON as Anthropic sends it wherever the case is about a reply.
- `expected`: what must come out.

Each file is `{ "format": 1, "area": ..., "describes": ..., "cases": [...] }`. A reader must refuse a `format` it does not know.

## Reading `expected`

- An object in `expected` names only the keys that are asserted. A key the reader's answer has and `expected` does not name
  is not looked at.
- An absent key and `null` are the same: "unknown, no value". Percents and times that are unknown are `null`, never 0.
- An array must have the same length, and each element must match in order.
- Numbers match within 0.000001 (relative above 1). Booleans and strings must be equal exactly.
- All times are seconds since 1970-01-01 UTC. The clock is fixed: `now` is in the input, or, where an operation needs
  one and the input names none, 1800000000 (2027-01-15T08:00:00Z). Case times are written relative to it (the 5-hour
  reset in the cases is 1800007200, 10:00Z; the week's reset is 1800259200, 2027-01-18T08:00Z).
- Names of people and accounts are samples: profiles Work, Main, Side, Lab, Test; addresses at example.com; ids such as
  `acct-test-1`, `org-test-1`.

## Operations

`usage.parse`
: `input.body` (JSON, or `bodyText` for text that may not be JSON) is the usage endpoint's reply. Output, or `null` when
  the reply holds no limit: `fiveHour`, `fiveHourResetsAt`, `weekly`, `weeklyResetsAt` (percent and epoch seconds, `null`
  when unknown), `noFiveHour` (true: the plan has no 5-hour limit), `scoped` (`name`, `percent`, `resetsAt`), `credits`
  (`enabled`, `used`, `cap`, `currency`, `out`; amounts in whole units).

`usage.claude_code`
: Claude Code's `get_usage` control answer: `input.requestId` and `input.lines` (the output lines, JSON objects). Output:
  `usage` (as `usage.parse`, or `null`) and `saidNoLimits` (the answer is a success with no limits at all).

`profile.parse`
: `input.body` is the profile reply. Output: `plan` (`orgType`, `tier`, `billing`, `status`, `subscriptionCreatedAt`,
  `hasMax`, `hasPro`, `verdict`: `paid`, `none` or `unclear`; `null` if the body is not an object), `accountId`,
  `organizationId`, `email`.

`plan.size`
: `input` has `name`, `organizationType`, `organizationTier`, `userTier` (any may be missing). Output:
  `weeklyMultiple` (the plan's week as a multiple of Pro's: 20x is 10, 5x is 5, a Pro plan is 1, unknown `null`),
  `isTeam`, `isShown`.

`seat.key`
: `{account, organization}` to the seat key `<account>/<organisation>`, lower case.

`seat.compare`
: `{a, b}`, each `{account, email, organization, organizationName}`. Output `compare` (`seat`: same seat; `seatNotKnown`:
  the same account but a seat cannot be told; `different`) and `sameAccount` (the one owner rule).

`seat.group`
: `profiles`: `[{id, name, seat: {account, organization}}]`. Output: `count` and `accounts: [{key, profiles: [ids]}]`
  in order of first profile. A seat is counted once however many profiles share it.

`reader.belongs`
: `linked` (the profile's own seat: `account`, `organization`, `email`, or `null`) and a `clue` (`{seat}` or
  `{address, expected}`). Output: `notLinked`, `unknown`, `same` or `other`.

`reader.script`
: Runs cl_audit's reader state machine (the pure one that decides what to ask next, with no network) through events.
  `pollSeconds`, `linked` and `steps`. Each step has `event` and optionally `at` (seconds on the script's own clock;
  default: the same time as the step before) and `observe: true` (append a snapshot of the state after this step to
  `observed`). Events: `tick`; `sign_in` (`key`, `expiresInSeconds`, `plan`); `lookup` (`key`, `email`, `account`,
  `organization`, `expected`: the account lookup for a token answered); `lookup_failed`; `usage` (`key`, `fiveHour`,
  `weekly`: a good read); `usage_failed` (`failure`: `rate_limited`, `sign_in_rejected`, `unexpected_reply`,
  `claude_code_no_numbers`, `http:<n>` or `network:<text>`); `folder_signed_in` (`seat`). Output: `final` (the snapshot
  after all steps) and `observed`. Snapshot keys: `state`, `failing`, `inFlight`, `backoffSeconds`, `nextTryAfterSeconds`,
  `nextLookupAfterSeconds` (seconds after the last step's time), `weekly`, `fiveHour`, `held` (a reading is held until its
  account is known), `unconfirmed`, `numbersOwner`, `numbersAccount`, `numbersOrganization`, `loginEmail`.
  When a read is busy (`rate_limited`) the reader first asks Claude Code for the numbers (a second channel); a script
  that wants the backoff to apply says so by following it with `claude_code_no_numbers`.

`limit.current`
: `percent`, `resetsAt`, `now`: the number as it still means something. A passed reset gives `null` and `null`.

`limit.full`
: `percent`, `resetsAt`, `readAt`, `mode` (`acts`: fresh numbers only, with `freshForSeconds`; `display`: dated and the reset
  still ahead, however old) and `now`. Output `full` and `rounded100`.

`limit.blocker`
: `fiveHour`, `fiveHourResetsAt`, `weekly`, `weeklyResetsAt`, `now`. Output `kind` (`five_hour`, `week` or `null`),
  `resetsAt`, `alsoFull`.

`limit.has_five_hour`
: `fiveHour`, `weekly`, `refusedOn` (optional: `five_hour` or `unknown`). Output `hasFiveHour`.

`age.thresholds`
: `pollMinutes`. Output `freshForSeconds` and `greyAfterSeconds`.

`record.decode`
: `input.file` (a status file as JSON, or `fileText`). Output: the decoded record's keys (`null` when it is not a record).
  Times come back as epoch seconds; times in the file are epoch seconds too.

`record.shown`
: `file`, `pollMinutes`, `now`. Output: the record as a reader may show it (same keys as `record.decode`, after dropping
  what a passed reset, an expired sign-in or an old full limit takes away), plus `age` (`fresh`, `lastKnown`, `hidden`,
  `undated`), `numbersShown`, `acts` and `grey`.

`credits.old`
: `creditsAt`, `pollMinutes`, `now`. Output `old`.

`pace.compute`
: `limit` (`five_hour` or `week`), `now`, `snapshots` (`at`, `five`, `fiveResetsAt`, `week`, `weekResetsAt`). Output (or
  `null` when there is no pace): `percentNow`, `perHour`, `points`, `spanSeconds`, `projectedAtReset`, `resetsAt`,
  `reachesAt`.

`pace.holds`
: `projected`, `reachesAt`, `resetsAt`, `percent`, `limitResetsAt`, `now`. Output `holds` (the mark is drawn) and `over`.

`claude_status.parse`
: `feed` (the status page's `summary.json`, or `feedText`), `now`, `at` (when it was fetched; default `now`). Output, or
  `null` when it is not a summary: `overall`, `overallText`, `claudeCode`, `claudeAI`, `api` (`operational`, `degraded`,
  `partialOutage`, `majorOutage`, `maintenance`, `unknown`), `incident` (`name`, `status`, `startedAt`), `hasProblem`,
  `isOutage`, `stale` (fetched over 30 minutes before `now`), `problem` and `failureReason` (words; absent when stale or
  no problem).

`claude_status.backoff`
: `failures` in a row. Output `seconds` until the next poll.

`claude_status.service_side`
: `state` (a status file's `state`). Output `serviceSide`: a failure on the service's side (busy, an HTTP 5xx, an odd
  reply), which Claude's status may explain.

## Running

From the repository root:

```
Checks/run.sh contract
```

The suite loads every `cases/*.json`, runs each case through cl_audit's real Swift functions and fails on any mismatch.
It also checks that case ids are unique, every `source` line exists, and every operation above is used by at least one
case. `Checks/run.sh scan` leak-scans this folder like the rest (sample data only).

## Running your own reader against them

Read each file, run each case's `op` with `input` through your reader, and compare with `expected` by the rules above.
A reader is correct on a rule when every case under it passes. If a case contradicts your reader, the case wins until the
cl_audit change that made it is reviewed; open an issue on `n-uf/cl_audit` if you think a case is wrong.

## Not in the cases

Rules that are not pure input to output are not here, and a reader needs its own check for them: the Keychain read of
Claude Code's sign-in, Claude Code's process answering `get_usage`, the sign-in race beyond held / unconfirmed / folder
change, the actual HTTP calls, the files the agent writes and when it rewrites them, the Capacity widget's drawn frames,
the waiting-on-you lines and the limit marks' jump driver.
