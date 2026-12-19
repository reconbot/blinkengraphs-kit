# 6. BlinkengraphsNet: how both Apple apps send Probes

**Status:** accepted. Amends ADR 0001, which kept Network.framework in the apps.

The macOS app needs the same Probes as iOS: ICMP, TCP and DNS over BSD sockets pinned to an interface, HTTP and HTTPS over `NWConnection`, `dns://system` through dnssd, and the Public Address lookups. Copying iOS's code would let the two drift, so it moved here unchanged as a second product.

- **`BlinkengraphsNet`** holds `Sockets`, `HTTPProbe`, `ProbeRunners`, `SystemDNS` and `PublicAddressLookup`. It depends on `BlinkengraphsCore` and on Darwin frameworks, so each file is inside `#if canImport(Network)` and the target builds empty on Linux. `swift test` there still runs every vector.
- **What stays in each app:** watching the path and Links (iOS reads CoreTelephony for its SIMs; macOS reads routes its own way), scheduling Rounds, and UI.
- `LinkKind` replaces iOS's `LinkPath.Kind`: Network.framework pins a connection by interface type, so each app maps its Links to it.
- `DNSRecord` moved into `BlinkengraphsCore`, where Linux tests reach it.
- Nothing here has tests of its own yet: it needs a network. The iOS app's CI build and its device tests cover it, as before the move.
