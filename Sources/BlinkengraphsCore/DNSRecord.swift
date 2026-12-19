import Foundation

/// DNS record types by number, for a `dns://` Probe's `type` (RFC 1035 and its successors).
public enum DNSRecord {
    private static let codes: [String: UInt16] = [
        "A": 1, "NS": 2, "CNAME": 5, "SOA": 6, "PTR": 12, "MX": 15, "TXT": 16, "AAAA": 28, "SRV": 33,
        "DS": 43, "DNSKEY": 48, "SVCB": 64, "HTTPS": 65, "CAA": 257,
    ]

    /// Nil for a type no app can ask for; `TYPE65` names any type by number (RFC 3597).
    public static func code(_ type: String) -> UInt16? {
        codes[type] ?? (type.hasPrefix("TYPE") ? UInt16(type.dropFirst(4)) : nil)
    }
}
