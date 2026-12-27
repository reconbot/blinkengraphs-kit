import Foundation
import Testing
import BlinkengraphsCore

private func reply(_ text: String, by size: Int = .max) -> HTTPReply {
    var reply = HTTPReply(), rest = Data(text.utf8)
    while !rest.isEmpty {
        reply.append(Data(rest.prefix(size)))
        rest = Data(rest.dropFirst(size))
    }
    return reply
}

private let chunked = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n"

@Test(arguments: [1, 3, 7, Int.max]) func aReplyReadsTheSameHoweverItIsCut(size: Int) {
    let plain = reply("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello", by: size)
    #expect(plain.status == 200 && plain.isComplete && plain.bodyBytes == 5)
    let parts = reply(chunked + "5;x=y\r\nhello\r\n1\r\n!\r\n0\r\n\r\n", by: size)
    #expect(parts.isComplete && parts.bodyBytes == 6)
    let empty = reply("HTTP/1.1 204 No Content\r\n\r\n", by: size)
    #expect(empty.status == 204 && empty.isComplete && empty.bodyBytes == 0)
}

@Test func aBodyWithNoLengthEndsWhenTheServerCloses() {
    let open = reply("HTTP/1.1 200 OK\r\n\r\n<html>")
    #expect(!open.isComplete && open.bodyBytes == 6)
}

@Test func headersThatHaveNotEndedAreNotAReply() {
    let half = reply("HTTP/1.1 200 OK\r\nServer: x\r\n")
    #expect(!half.hasHeaders && half.status == nil && !half.isComplete)
}

/// The size line is the sender's word for it.
@Test(arguments: ["7fffffffffffffff", "7ffffffffffffffe", "ffffffffffffffffffff", "-5", "-8000000000000000", "+1", "", "zz"])
func aChunkSizeIsNotTrusted(size: String) {
    let r = reply(chunked + size + "\r\nx")
    #expect(!r.isComplete && (0...1).contains(r.bodyBytes))
}

@Test(arguments: ["9223372036854775807", "-1", "99999999999999999999"]) func aLengthIsNotTrusted(length: String) {
    #expect(reply("HTTP/1.1 200 OK\r\nContent-Length: \(length)\r\n\r\nx").bodyBytes == 1)
}

@Test func aReplyThatNeverEndsIsCut() {
    var headers = HTTPReply(), body = reply(chunked)
    for _ in 0..<100 {
        headers.append(Data(repeating: 65, count: 16_384))
        body.append(Data("1\r\na\r\n".utf8))
        body.append(Data(repeating: 13, count: 16_384))
    }
    #expect(headers.isFull && !headers.hasHeaders)
    #expect(body.isFull && body.bodyBytes <= HTTPReply.limit)
}

@Test func garbageIsNoStatus() {
    #expect(reply("SSH-2.0-x\r\n\r\n").status == nil)
    #expect(reply("HTTP/1.1\r\n\r\n").status == nil)
    #expect(reply("HTTP/1.1 99999999999999999999\r\n\r\n").status == nil)
}
