// Darwin only: Network.framework and getifaddrs. On Linux this file builds empty, so
// BlinkengraphsCore's tests still run there.
#if canImport(Network)
import BlinkengraphsCore
import Darwin
import Foundation
import Network

extension NWPath {
    /// The path's IPv4 Gateway, when it is a router (not a 464XLAT translator). A cellular Link
    /// has none, whatever first hop the OS reports (spec rules/probe.md, "Hosts").
    public var routerGateway: String? {
        guard availableInterfaces.first?.type != .cellular else { return nil }
        return gateways.lazy.compactMap { endpoint -> String? in
            guard case .hostPort(.ipv4(let a), _) = endpoint else { return nil }
            let ip = a.rawValue.map(String.init).joined(separator: ".")
            return Gateway.isRouter(ip) ? ip : nil
        }.first
    }
}

/// Watches each kind of adapter on its own, so one is seen while another carries the default
/// route: what `ProbeEngine.apply(_:_:)` takes.
public final class LinkWatcher: Sendable {
    public typealias Name = @Sendable (NWInterface) -> String
    private let monitors: [(kind: LinkKind, monitor: NWPathMonitor)]
    private let name: Name

    /// `name` is what a Link calls its interface, the BSD name unless an app tells more apart, as
    /// iOS does its SIMs.
    public init(kinds: [LinkKind], name: @escaping Name = { $0.name }) {
        monitors = kinds.map { ($0, Self.monitor($0)) }
        self.name = name
    }

    /// Reports each kind's Link, or nil when that kind has no working path, on a queue of its own.
    public func start(_ onChange: @escaping @Sendable (LinkKind, LinkPath?) -> Void) {
        for (kind, monitor) in monitors {
            monitor.pathUpdateHandler = { [name] in onChange(kind, Self.link(kind, $0, name: name)) }
            monitor.start(queue: DispatchQueue(label: "blinkengraphs.link.\(kind.rawValue)"))
        }
    }

    /// Reports `kind` again: `name` changed its answer, which the OS doesn't call a path change.
    public func recheck(_ kind: LinkKind) {
        guard let monitor = monitors.first(where: { $0.kind == kind })?.monitor else { return }
        monitor.pathUpdateHandler?(monitor.currentPath)
    }

    /// A stopped watcher can't start again.
    public func stop() { monitors.forEach { $0.monitor.cancel() } }

    /// The Link of one kind now, for a command that runs once.
    public static func current(_ kind: LinkKind) async -> LinkPath? {
        for await path in monitor(kind) { return link(kind, path, name: { $0.name }) }
        return nil
    }

    private static func monitor(_ kind: LinkKind) -> NWPathMonitor {
        switch kind {
        case .wifi: NWPathMonitor(requiredInterfaceType: .wifi)
        case .wired: NWPathMonitor(requiredInterfaceType: .wiredEthernet)
        case .cellular: NWPathMonitor(requiredInterfaceType: .cellular)
        }
    }

    private static func link(_ kind: LinkKind, _ path: NWPath, name: Name) -> LinkPath? {
        guard path.status == .satisfied, let i = path.availableInterfaces.first else { return nil }
        let gateway = path.routerGateway
        return LinkPath(kind: kind, link: Link(interface: name(i), gateway: gateway), index: UInt32(i.index), gateway: gateway,
                        ipv4: path.supportsIPv4, ipv6: path.supportsIPv6)
    }
}

/// The IPv4 and IPv6 addresses an interface holds, IPv4 first, link-local IPv6 left out.
public enum InterfaceAddresses {
    public static func read(_ name: String) -> [String] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return [] }
        defer { freeifaddrs(head) }
        var v4: [String] = []
        var v6: [String] = []
        var cursor = head
        while let ifa = cursor?.pointee {
            defer { cursor = ifa.ifa_next }
            guard String(cString: ifa.ifa_name) == name, let addr = ifa.ifa_addr else { continue }
            let family = Int32(addr.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
            else { continue }
            let text = String(cString: host)
            if family == AF_INET { v4.append(text) } else if !text.hasPrefix("fe80") { v6.append(text) }
        }
        return v4 + v6
    }
}
#endif
