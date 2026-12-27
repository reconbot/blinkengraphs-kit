import BlinkengraphsCore
import Foundation
import Testing

/// Damaged copies of good replies, the same ones every run. A reader that traps ends the test run.
@Suite struct HostileReplyTests {
    /// SplitMix64 (https://prng.di.unimi.it/splitmix64.c).
    private struct Noise: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9e37_79b9_7f4a_7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
            z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
            return z ^ (z >> 31)
        }
    }

    private static func damaged(_ good: [UInt8], _ noise: inout Noise) -> [UInt8] {
        var bytes = good
        for _ in 0..<Int.random(in: 1...4, using: &noise) where !bytes.isEmpty {
            let at = Int.random(in: 0..<bytes.count, using: &noise)
            switch Int.random(in: 0..<4, using: &noise) {
            case 0: bytes[at] = [0, 0x7f, 0x80, 0xc0, 0xff].randomElement(using: &noise)!
            case 1: bytes[at] = UInt8.random(in: .min ... .max, using: &noise)
            case 2: bytes.removeSubrange(at...)
            default: bytes.insert(contentsOf: bytes[at...], at: at)
            }
        }
        return bytes
    }

    @Test func packetReaders() {
        var noise = Noise(state: 1)
        let echo = ICMP.echoRequest(identifier: 7, sequence: 9, payload: [1, 2, 3, 4])
        let header: [UInt8] = [0x45] + [UInt8](repeating: 0, count: 19)
        let error4 = header + [11, 0, 0, 0, 0, 0, 0, 0] + header + echo
        let error6 = [3, 0, 0, 0, 0, 0, 0, 0] + [0x60] + [UInt8](repeating: 0, count: 39)
            + ICMP6.echoRequest(identifier: 7, sequence: 9, payload: [1, 2, 3, 4])
        var txt = DNS.query(id: 1, name: "example.com", type: DNS.txt)
        txt[2] = 0x81; txt[7] = 1
        txt += [0xc0, 12, 0, 16, 0, 1, 0, 0, 0, 0, 0, 4, 3] + Array("abc".utf8)
        #expect(DNS.txtRecords(txt, id: 1) == ["abc"])
        for _ in 0..<20_000 {
            _ = ICMP.parse(Self.damaged(error4, &noise), includesIPHeader: true)
            _ = ICMP6.parse(Self.damaged(error6, &noise))
            let reply = Self.damaged(txt, &noise)
            _ = (DNS.parseResponse(reply, id: 1), DNS.txtRecords(reply, id: 1))
        }
    }

    @Test func httpReplies() {
        var noise = Noise(state: 2)
        let good = Array("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Length: 9\r\n\r\n7fff\r\nabcde\r\n5;a=b\r\nabcde\r\n0\r\n\r\n".utf8)
        for _ in 0..<5_000 {
            let bytes = Self.damaged(good, &noise), cut = Int.random(in: 0...bytes.count, using: &noise)
            var reply = HTTPReply()
            reply.append(Data(bytes[..<cut]))
            reply.append(Data(bytes[cut...]))
            #expect(reply.bodyBytes >= 0 && reply.bodyBytes <= bytes.count)
            _ = (reply.isComplete, reply.status)
        }
    }
}
