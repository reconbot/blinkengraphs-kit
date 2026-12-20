# 8. tvOS is a supported platform

**Status:** accepted.

An Apple TV app diagnoses the network the TV itself is on, over Ethernet or Wi-Fi. It needs the same Probes, Verdict and History as iOS, so the package declares `.tvOS(.v18)` beside iOS 18 and macOS 15.

- Nothing here changes for it: `BlinkengraphsNet` uses Darwin sockets, Network.framework and dnssd, all of which tvOS has.
- CI builds the package for the iOS and tvOS device SDKs, because `swift test` on macOS never compiles against them.
- Code that tvOS lacks, such as CoreTelephony and MetricKit, stays in the apps, as ADR 0006 already requires.
