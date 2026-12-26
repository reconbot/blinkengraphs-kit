# 12. What both apps copied lives here

The iOS and macOS apps each kept a copy of the same Swift, some of it line for line. The copies had begun to differ: iOS gave a cellular Link no Gateway, as the spec says (`rules/probe.md`, "Hosts"), and the Mac's copy didn't. Neither app has tests of its own for them.

- **`BlinkengraphsCore`:** `HopReading` (the sweep under the pointer in a Hop Trace), `ThemeLibrary` (the user's Theme files), `Diagnostics.signInURL` and `Probe.isSendable(on:)`. `swift test` covers them.
- **`BlinkengraphsNet`:** `LinkWatcher`, `NWPath.routerGateway` and `InterfaceAddresses`. CI only compiles these.
- **`LinkWatcher` amends ADR 0007,** which left all path watching to the apps because iOS names a cellular Link by its data SIM. That is now its `name` argument, and `recheck` reports again when the SIM changes. Watching the default route stays in each app: what they show of it differs.
- **Not shared:** the SwiftUI views. The Hop latency graph looks alike in both, but iOS slides and eases it (iOS ADR 0030, 0031) and the Mac doesn't.
