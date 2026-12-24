# 10. `via` names a kind of interface, and the engine sends each Probe on its own Link

The spec lets any network Probe, a Hop Trace included, name the adapter it runs on (`rules/probe.md`, "Parameters"). `Probe` parsed `via`, but `ProbeEngine` ignored it, both apps refused it, and Hop Traces ran on the default route alone.

- **An adapter is a `LinkKind`:** `Wi-Fi`, `Cellular` or `Ethernet`. It is what a person can pick, what `NWPathMonitor(requiredInterfaceType:)` watches, and what `NWParameters` pins by. A BSD name such as `en0` is none of these. The cost: of two wired adapters on a Mac, only the one the OS prefers can be named.
- **A Probe with `via` runs on that Link alone.** One without runs on the default route and, for every scheme but `trace` and `public`, on each other Link the app measures (iOS ADR 0017).
- **Naming the adapter is consent.** `measuresLink` isn't asked, so a Hop Trace set to Cellular runs while Wi-Fi carries the default route.
- **An adapter that isn't up sends nothing** (`unreachable`), and `Measurements.link(of:)` is nil, so no other Link's readings stand in.
- **Diagnostics' `via` moves `route`,** the Link the Verdict judges, and the Public Address lookups with it. Without that adapter the Verdict is Offline, "Ethernet not connected".
- **`setConfig` keeps the last reported paths.** Path watchers report only changes, so a restart that forgot them measured nothing until the network next changed.
