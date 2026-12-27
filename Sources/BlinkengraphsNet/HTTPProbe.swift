// Darwin only: Network.framework, BSD sockets and dnssd. On Linux this file builds empty, so
// BlinkengraphsCore's tests still run there.
#if canImport(Network)
import BlinkengraphsCore
import Foundation
import Network
import Security

/// An `http` or `https` Probe (spec rules/probe.md, "HTTP and HTTPS"): each Round opens a new
/// connection to the address the app resolved, sends a HEAD, and times from the start of the
/// connection to the arrival of the response headers. Any status is a success. A TLS failure is
/// a failure: a name is checked against the certificate, an IP host against its IP addresses.
public enum HTTPProbe {
    /// `get` sends a GET and counts the body, as the Captive-portal member needs.
    public static func run(_ probe: Probe, address: String, kind: LinkKind?, get: Bool, timeout: Duration) async -> ProbeOutcome {
        await Exchange(probe: probe, address: address, kind: kind, get: get).run(timeout: timeout)
    }
}

extension NWParameters {
    /// Holds a connection to one kind of interface; nil goes wherever the OS routes it.
    func pin(to kind: LinkKind?) {
        switch kind {
        case .wifi: requiredInterfaceType = .wifi
        case .cellular: requiredInterfaceType = .cellular
        case .wired: requiredInterfaceType = .wiredEthernet
        case nil: break
        }
    }
}

/// One connection and one request. Every callback, the timeout and the teardown run on `queue`.
private final class Exchange: @unchecked Sendable {
    private let queue = DispatchQueue(label: "blinkengraphs.http")
    private let connection: NWConnection
    private let request: Data
    private let get: Bool
    private var continuation: CheckedContinuation<ProbeOutcome, Never>?
    private var reply = HTTPReply()
    private var start = ContinuousClock.now
    /// When the response headers were complete.
    private var headersAt: ContinuousClock.Instant?

    private static let noRoute: [POSIXErrorCode] = [.ENETUNREACH, .ENETDOWN, .EADDRNOTAVAIL, .EAFNOSUPPORT]

    init(probe: Probe, address: String, kind: LinkKind?, get: Bool) {
        self.get = get
        let https = probe.scheme == .https
        let parameters: NWParameters
        if https {
            let tls = NWProtocolTLS.Options()
            // The connection goes to an address, so a name is given for SNI and the certificate
            // check. An IP host, and `gateway`, are checked as the address itself.
            if probe.literalFamily == nil, !probe.isGateway {
                sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, probe.host)
            }
            parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        } else {
            parameters = NWParameters(tls: nil, tcp: NWProtocolTCP.Options())
        }
        parameters.pin(to: kind)
        let port = UInt16(exactly: probe.port ?? (https ? 443 : 80)) ?? 443
        connection = NWConnection(host: NWEndpoint.Host(address), port: NWEndpoint.Port(rawValue: port) ?? .https, using: parameters)
        var host = probe.isGateway ? address : probe.host
        if host.contains(":") { host = "[\(host)]" }
        if let port = probe.port { host += ":\(port)" }
        request = Data("\(get ? "GET" : "HEAD") \(probe.path.isEmpty ? "/" : probe.path) HTTP/1.1\r\nHost: \(host)\r\nUser-Agent: blinkengraphs\r\nAccept: */*\r\nConnection: close\r\n\r\n".utf8)
    }

    func run(timeout: Duration) async -> ProbeOutcome {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                self.continuation = continuation
                start = .now
                connection.stateUpdateHandler = { [self] state in
                    switch state {
                    case .ready:
                        connection.send(content: request, completion: .contentProcessed { [self] error in
                            if error != nil { finish(.failure) }
                        })
                        receive()
                    case .waiting(let error):
                        // Local Network Privacy refused it: not sent, so not a failure.
                        // https://developer.apple.com/documentation/network/nwpath/unsatisfiedreason/localnetworkdenied
                        if connection.currentPath?.unsatisfiedReason == .localNetworkDenied {
                            finish(.notSent(.denied))
                        } else if case .posix(let code) = error, Self.noRoute.contains(code) {
                            finish(.notSent(.unreachable))
                        } else {
                            finish(.failure)
                        }
                    case .failed:
                        finish(.failure)
                    default:
                        break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + .milliseconds(Int(timeout.milliseconds))) { [self] in
                    // A GET whose headers came in time is a success, with the body read so far.
                    if headersAt != nil { answered() } else { finish(.failure) }
                }
            }
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [self] chunk, _, complete, error in
            guard continuation != nil else { return }
            if let chunk { reply.append(chunk) }
            if headersAt == nil, reply.hasHeaders {
                headersAt = .now
                if !get { return answered() }
            }
            if reply.isComplete { return answered() }
            if complete || error != nil || reply.isFull {
                return headersAt == nil ? finish(.failure) : answered()
            }
            receive()
        }
    }

    private func answered() {
        guard let headersAt, let status = reply.status else { return finish(.failure) }
        finish(.success(ms: (headersAt - start).milliseconds,
                        details: ProbeDetails(httpStatus: status, bodyBytes: get ? reply.bodyBytes : nil)))
    }

    private func finish(_ outcome: ProbeOutcome) {
        guard let continuation else { return }
        self.continuation = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
        continuation.resume(returning: outcome)
    }
}
#endif
