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
    private var received = Data()
    private var start = ContinuousClock.now
    /// When the response headers were complete, and where the body begins.
    private var headers: (at: ContinuousClock.Instant, end: Int)?

    private static let headerEnd = Data("\r\n\r\n".utf8)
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
                    if headers != nil { answered() } else { finish(.failure) }
                }
            }
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [self] chunk, _, complete, error in
            guard continuation != nil else { return }
            if let chunk { received.append(chunk) }
            if headers == nil, let end = received.range(of: Self.headerEnd)?.upperBound {
                headers = (ContinuousClock.now, end)
                if !get { return answered() }
            }
            if headers != nil, bodyComplete { return answered() }
            if complete || error != nil || received.count > 65_536 {
                return headers == nil ? finish(.failure) : answered()
            }
            receive()
        }
    }

    private var head: String {
        String(decoding: received.prefix(headers?.end ?? 0), as: UTF8.self).lowercased()
    }

    private var status: Int? {
        let parts = head.split(separator: "\r\n").first?.split(separator: " ") ?? []
        return parts.count > 1 && parts[0].hasPrefix("http/") ? Int(parts[1]) : nil
    }

    private var body: Data { received.suffix(from: min(headers?.end ?? received.count, received.count)) }

    private func header(_ name: String) -> String? {
        head.split(separator: "\r\n").dropFirst().first { $0.hasPrefix(name + ":") }
            .map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) }
    }

    /// Whether the whole body has arrived; without a length, the server closing says so.
    private var bodyComplete: Bool {
        guard let status = status else { return true }
        if status == 204 || status == 304 || status < 200 { return true }
        if header("transfer-encoding")?.contains("chunked") == true {
            return body.suffix(5) == Data("0\r\n\r\n".utf8)
        }
        if let length = header("content-length").flatMap({ Int($0) }) { return body.count >= length }
        return false
    }

    /// The body's length, without chunk framing.
    private var bodyBytes: Int {
        guard header("transfer-encoding")?.contains("chunked") == true else { return body.count }
        var total = 0, rest = body[...]
        while let lineEnd = rest.range(of: Data("\r\n".utf8)) {
            let sizeText = String(decoding: rest[..<lineEnd.lowerBound], as: UTF8.self).split(separator: ";").first ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16), size > 0 else { break }
            total += min(size, rest.distance(from: lineEnd.upperBound, to: rest.endIndex))
            guard rest.distance(from: lineEnd.upperBound, to: rest.endIndex) >= size + 2 else { break }
            rest = rest[rest.index(lineEnd.upperBound, offsetBy: size + 2)...]
        }
        return total
    }

    private func answered() {
        guard let headers, let status = status else { return finish(.failure) }
        finish(.success(ms: (headers.at - start).milliseconds,
                        details: ProbeDetails(httpStatus: status, bodyBytes: get ? bodyBytes : nil)))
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
