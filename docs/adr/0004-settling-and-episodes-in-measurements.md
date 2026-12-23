# 4. Settling and Episodes live in Measurements

**Status:** accepted; ADR 0009 replaces what `snapshot` shows before the first `judge`

Spec 11 to 13.2 add Settling ([`rules/verdict.md`](https://github.com/reconbot/blinkengraphs/blob/main/rules/verdict.md), "Settling") and Episodes ([`rules/episodes.md`](https://github.com/reconbot/blinkengraphs/blob/main/rules/episodes.md)). `Settler` and `Episodes` implement them and pass their vectors on their own. `Measurements` also runs them, so both apps get the same timing without copying it.

## How the apps drive it

- `judge(now:clock:)` runs the rules and settles them. The app calls it once per Diagnostics `interval_ms` while measuring; `clock` is a monotonic clock such as `ContinuousClock`, `now` is Unix seconds for Episodes.
- `snapshot(now:)` stays a pure read. Its `findings` are the settled Verdict once `judge` has run since the last Pause. During a Pause, and before the first `judge` after one, they are the rules' own Findings, which read "Resuming measurements" then.
- A `judge` during a Pause, or with Diagnostics off, resets Settling and closes every open Episode.
- Only the default-route Link's Verdict is settled and kept. The other Links in `Snapshot.links` show their rules' own Findings: they feed the Networks strip, not the Verdict.
- The app stores `episodes.list` beside Raw and hands it back with `restoreEpisodes` at launch. `advance` drops Episodes that A3 no longer covers.

## Consequences

- `Finding` gains `rule`, nil only for All clear; `Defaults` requires `verdict`, so this release needs spec 13.2.0 or later.
- Headlines name a member's URL, not its host: a breaking change for anything matching headline text.
- The spec's Records (`rules/records.md`) are `Record` and its four kinds. A Verdict record carries the settled Verdict, as `snapshot` gives it.
