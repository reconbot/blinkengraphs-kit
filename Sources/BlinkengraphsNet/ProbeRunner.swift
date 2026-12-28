// Darwin only: Network.framework, BSD sockets and dnssd. On Linux this file builds empty, so
// BlinkengraphsCore's tests still run there.
#if canImport(Network)
import BlinkengraphsCore
import Darwin
import Foundation

public typealias ProbeOutcome = Measurements.Outcome
/// They moved to BlinkengraphsCore (ADR 0011); an app file that imports only this module still finds them.
public typealias LinkKind = BlinkengraphsCore.LinkKind
public typealias LinkPath = BlinkengraphsCore.LinkPath
public typealias RoutePath = BlinkengraphsCore.RoutePath

/// A send that fails because no route exists for the host's IP version.
public func noRoute(_ e: Int32) -> Bool { e == ENETUNREACH || e == EAFNOSUPPORT || e == EADDRNOTAVAIL }

/// Runs blocking socket work off the cooperative pool, which must not block.
public func offPool<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { cont in
        DispatchQueue.global(qos: .utility).async { cont.resume(returning: work()) }
    }
}

/// One Round of one Probe on one Link, ready to send.
public struct ProbeRun: Sendable {
    public var probe: Probe
    /// The host as an address: resolved for a name, the Link's for `gateway`. Unused by `dns://system`.
    public var address: String
    /// Non-zero pins the Probe to that Link's interface.
    public var interface: UInt32
    /// The same pin for Network.framework, which takes an interface type.
    public var kind: LinkKind?
    public var timeout: Duration
    /// The Captive-portal member sends a GET (spec rules/probe.md, "HTTP and HTTPS").
    public var role: Role?

    public init(probe: Probe, address: String, interface: UInt32, kind: LinkKind?, timeout: Duration, role: Role?) {
        self.probe = probe; self.address = address; self.interface = interface; self.kind = kind
        self.timeout = timeout; self.role = role
    }
}

/// Sends each scheme's Probe (spec rules/probe.md, "Schemes"). A Hop Trace and a Public Address
/// are whole lookups of their own, run by the Monitor.
public struct ProbeRunners: Sendable {
    public let dnsQueryName: String
    public let systemDNSDomain: String

    public init(dnsQueryName: String, systemDNSDomain: String) {
        self.dnsQueryName = dnsQueryName; self.systemDNSDomain = systemDNSDomain
    }

    public func run(_ r: ProbeRun) async -> ProbeOutcome {
        let probe = r.probe, address = r.address, interface = r.interface, timeout = r.timeout
        // Local Network Privacy gates TCP and UDP to the LAN (TN3179), but Apple names no errno for a
        // denied send; EHOSTUNREACH and EPERM are the assumption, and only the Gateway is on the
        // LAN. TN3179 doesn't mention ICMP: an iPhone let it through, and Macs have been reported
        // to refuse it, so for ICMP ProbeEngine asks for evidence first (`Gateway.refusedPing`).
        func failed(_ e: Int32) -> ProbeOutcome {
            if noRoute(e) { return .notSent(.unreachable) }
            return probe.isGateway && (e == EHOSTUNREACH || e == EPERM) ? .notSent(.denied) : .failure
        }
        switch probe.scheme {
        case .icmp:
            switch await offPool({ Sockets.echo(to: address, interface: interface, timeout: timeout) }) {
            case .reply(_, .echoReply, let ms): return .success(ms: ms)
            case .sendFailed(let e): return failed(e)
            case .reply, .timeout: return .failure
            }
        case .tcp:
            guard let port = probe.port.flatMap({ UInt16(exactly: $0) }) else { return .failure }
            switch await offPool({ Sockets.tcpConnect(to: address, port: port, interface: interface, timeout: timeout) }) {
            // A reset is an answer: the port is closed, the host is there.
            case .connected(let ms), .refused(let ms): return .success(ms: ms)
            case .failed(let e): return failed(e)
            case .timeout: return .failure
            }
        case .dns:
            if probe.isSystemDNS {
                return await SystemDNS.run(domain: systemDNSDomain, interface: interface, timeout: timeout)
            }
            guard let type = DNSRecord.code(probe.recordType) else { return .failure }
            let name = probe.queryName ?? dnsQueryName, port = UInt16(exactly: probe.port ?? 53) ?? 53
            switch await offPool({
                Sockets.dnsQuery(name, type: type, server: address, port: port, interface: interface, timeout: timeout)
            }) {
            case .answer(let ms): return .success(ms: ms)
            case .timeout: return .failure
            case .sendFailed(let e): return failed(e)
            }
        case .http, .https:
            return await HTTPProbe.run(probe, address: address, kind: r.kind, get: r.role == .captivePortal, timeout: timeout)
        case .trace, .public, .cpu, .memory, .disk, .net:
            return .failure
        }
    }
}
#endif
