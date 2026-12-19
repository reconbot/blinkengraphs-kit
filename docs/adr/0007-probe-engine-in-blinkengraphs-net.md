# 7. ProbeEngine schedules Probes for both Apple apps

The macOS app needs the same network measuring as iOS: Rounds on the spec's grid, settling after a path change, name lookups every 60 s, VPN split-tunnel routes, Hop Trace sweeps, Public Address lookups, other Links pinned by interface, Settling once per Diagnostics interval, and History saved every 5 s. That was the iOS `Monitor`, so it moved here as `ProbeEngine` in `BlinkengraphsNet`.

- **The app owns the path watchers.** It reports the default route as a `RoutePath` and each other working Link as a `LinkPath` through `apply`. iOS names a Link by its data SIM (iOS ADR 0014) with CoreTelephony, which macOS lacks, so watching stays in each app.
- **Local schemes are the app's.** The engine skips `cpu://`, `memory://`, `disk://` and `net://`; the macOS app samples them and calls `recordLocal`.
- **Hooks for what differs:** `supports` drops Probes the app can't send, `measuresLink` asks whether to measure a Link besides the default route (iOS asks before cellular), and `stop()` returns its save so iOS can hold a background task until it ends.
- Episodes now load and save with History (`episodes.json`), which the iOS Monitor never did.
