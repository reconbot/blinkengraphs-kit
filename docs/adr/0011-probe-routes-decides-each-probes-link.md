# 11. ProbeRoutes decides which Link each Probe goes out on

`ProbeEngine` held the choice of Link, settling, sockets and timers together, in a target that builds only on Apple platforms and had no tests. A restart that forgot the reported paths got through (ADR 0010), and so did a gate that every Round passed first: while the default route was settling or down, a Probe set to another adapter stopped too. The spec keeps it on its adapter whichever carries the default route (`rules/probe.md`, "via"), and every other Link goes on measuring (`rules/history.md`, "Link settle").

- **`ProbeRoutes`, in `BlinkengraphsCore`, makes every such choice.** The watchers' reports go in; `round` gives the sends, and the Probes that send nothing with the reason. It is a value that takes the time as an argument, so `swift test` covers it on Linux. `ProbeEngine` sends, times and stores.
- **Each Link settles on its own.** No Link waits for the default route's, a Probe without `via` on the other Links included.
- **A result counts only if its Link held for the whole Round.** Before, one sent on the old default route was recorded when the new one had settled by the time the answer came.
- **With no default route, only a Probe that names an adapter runs.** The Verdict stays Offline.
- `RoutePath`, `LinkPath` and `LinkKind` moved to `BlinkengraphsCore` with it. `BlinkengraphsNet` keeps their names as aliases, so no app changes.
