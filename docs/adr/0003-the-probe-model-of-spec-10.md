# 3. The Probe model of spec 10

**Status:** accepted

Spec 10.0.0 makes every measurement a Probe written as a URL ([spec `docs/probe-model.md`](https://github.com/reconbot/blinkengraphs/blob/main/docs/probe-model.md)). `BlinkengraphsCore` follows it: `Probe` is the normalized URL, `Diagnostics` and `ProbeGroup` list Probes with their options, `ProbeConfig.schedule` says which run, and the Verdict reads Diagnostics members by `Role`. This records what the rules left to the implementation.

## Refused beyond the vectors

`vectors/probe-url/normalize.json` is the authority. `Probe.init` also refuses what the rules don't mention and no scheme can use:

- a port on `icmp`, `trace`, `public` or `dns://system`;
- a path on any scheme but `http` and `https`;
- a host that is neither an address nor RFC 1123 labels (underscores allowed), user info, a repeated parameter, an empty value.

If the spec later allows one of these, its vector decides.

## One grace for every key

Spec `rules/history.md` gives each Probe its own `g = ⌈timeout_ms / 1000⌉ + 1`. `History` keeps one: the longest among the Probes running. A Row is then written no sooner than the spec allows for any Probe, and later than it must be only for Probes with a shorter timeout than the slowest. The history vectors use one timeout each, so they can't tell the two apart.

## Local Probes have a last read, not History

`Measurements.setLast` takes a local Probe's Metrics for the Local rules, and the app supplies `upload_peak_bps`. The kit keeps no History for local series: iOS runs no local Probes, and the macOS app draws its Meters from its own readings. `HistoryCodec` stores a value as a whole number below 65 535, which fits a round trip in ms and not a byte rate. Keeping local series needs a wider record first.

## Themes are read here

`Theme` and `ThemeCatalog` read `tokens/themes/*.tokens.json` (spec `tokens/README.md`): the format check, the fallback to blinkengraphs for a missing path, style values clamped to their ranges, and which Theme an Appearance draws. Both apps need the same answers, and none of it needs a UI framework. The spec has no Theme vectors; `SpecDataTests` reads every shipped Theme.

## Consequences

- `Probe(target:protocol:)`, `Defaults.ProbeGroup`, `Sample`, `TargetLayout` and `Readout` are gone: a breaking release. `ProbeLayout` and `ShownLatency` replace the last two.
- `HistoryKey` is a Link and `<url>#<series>`. Files written before decode to nothing, which is the spec's upgrade: History is cleared, nothing is migrated.
