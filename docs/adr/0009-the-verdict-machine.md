# 9. One state machine and one rule flow give the Verdict

**Status:** accepted; replaces ADR 0004 on what `snapshot` shows before the first `judge`

Spec 14's [`rules/verdict-state.md`](https://github.com/reconbot/blinkengraphs/blob/main/rules/verdict-state.md) puts the Verdict in one state: Off, Paused, Offline, Checking or Judged. Before it, the same question was answered by flags read in several places (`pathUp`, `sincePauseS`, a nil `shown`), and some combinations showed "All clear" with nothing measured.

- `VerdictMachine` holds the state and the `Settler`. Its one input is what a run of the rules saw; its one output is the Verdict shown. A test runs every sequence of three inputs through it and checks that "All clear" always has evidence behind it.
- `Measurements.judge` runs the machine on the platform's clock. `snapshot` runs a copy at the last `judge`'s clock, so a Pause, a lost path or a new Link shows at once while Settling's time passes only in `judge`. No reader sees Findings that haven't settled.
- `Snapshot.state` tells the apps what they show. They color by severity only where `state.isVerdict`.
- `judgeSettled` is for demos and fixtures, which show one moment: it judges as if that moment had lasted `sustain_s`.
- `Verdict.flow` lists the rules in order, each with its check, what it reads, its Finding and where the walk goes next. `evaluate` and `walk` are two readings of one run; they were two copies of the rules held together by a test.
- The walk always has the same steps in the same order, each with an id, its exit (next step, DNS, or the Verdict) and whether it was reached, so an app can draw it as a fixed flow chart. A list, as on the Mac, leaves out the steps that weren't reached. `Rule.step` finds the step of a Finding Settling still shows after its step passed.

## Consequences

- `VerdictInput` loses `pathUp`, `viaMissing`, `sincePauseS` and `windowS`; `FaultDomain` and `Rule` gain `checking`: a breaking release. `RuleStep` gains steps and loses its public initializer.
- `Measurements` is Paused until `resume` is called, so a demo or fixture calls it first.
