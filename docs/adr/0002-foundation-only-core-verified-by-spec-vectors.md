# 2. A Foundation-only Swift core, verified by the spec vectors

**Status:** accepted

Moved from blinkengraphs-ios ADR 0001.

`Sources/BlinkengraphsCore` implements Probe stats, the Hop Trace table, Meter scaling and the Verdict in Swift with Foundation only. Platform code (Network.framework, sockets, IOKit, SwiftUI) lives in each app and feeds it.

- Foundation-only means `swift test` runs every spec vector on Linux as well as macOS, so the rules can be checked without Xcode.
- The core implements the Local rules for macOS. iOS runs no local Probes, so they never fire there.

## Semantics the vectors require but `rules/verdict.md` does not state

- **Rule 1 also suppresses the DNS rule** (vector `lan-down`: system DNS at 100% loss, no DNS Finding).

It belongs in the spec's prose; until then it is pinned here and by the vectors.
