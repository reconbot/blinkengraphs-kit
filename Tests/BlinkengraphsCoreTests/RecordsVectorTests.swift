import Foundation
import Testing
import BlinkengraphsCore

struct RecordsVector: Decodable {
    struct Case: Decodable {
        let name: String
        let json: RecordValue
        let csv: String?
    }
    let header: String?
    let cases: [Case]
}

@Test func recordsVectors() throws {
    for (file, v) in try Spec.vectors("records", as: RecordsVector.self) {
        if let header = v.header {
            #expect(header == (file.hasPrefix("row") ? Records.rowHeader : Records.resultHeader), "\(file)")
        }
        for c in v.cases {
            let record = try #require(Record(c.json), "\(file): \(c.name)")
            // A record conforms when what it writes parses to the case's json.
            let written = try JSONDecoder().decode(RecordValue.self, from: Data(record.jsonLine.utf8))
            #expect(written == c.json, "\(file): \(c.name)")
            #expect(record.jsonLine.hasSuffix("}\n") && !record.jsonLine.dropLast().contains("\n"), "\(file): \(c.name)")
            if let csv = c.csv { #expect(record.csvLine == csv, "\(file): \(c.name)") }
        }
    }
}

@Test func aRowRecordFromAStoredRowLeavesOutWhatItHasNoValueFor() {
    let network = RowRecord(key: "icmp://1.1.1.1#latency", interface: "en0", gateway: "192.168.1.1", archive: "A1",
                            start: 0, stepS: 300, row: Row(values: [10, 20, nil]), network: true)
    #expect(network.n == 2 && network.lost == 1 && network.min == 10 && network.max == 20 && network.avg == 15)
    #expect(network.loss == 1.0 / 3)
    let lostOnly = RowRecord(key: "icmp://gateway#latency", interface: "en0", gateway: nil, archive: "A3",
                             start: 0, stepS: 86_400, row: Row(values: [nil]), network: true)
    #expect(lostOnly.min == nil && lostOnly.p95 == nil && lostOnly.loss == 1)
    let local = RowRecord(key: "cpu://#busy", interface: "en0", gateway: nil, archive: "A1",
                          start: 0, stepS: 300, row: Row(values: [5]), network: false)
    #expect(local.lost == nil && local.loss == nil)
}

@Test func timesWriteWholeSecondsUnlessFine() {
    #expect(RecordTime.seconds(1_797_253_201).rfc3339 == "2026-12-14T13:00:01Z")
    #expect(RecordTime.milliseconds(1_797_253_201_250).rfc3339 == "2026-12-14T13:00:01.250Z")
    #expect(RecordTime(rfc3339: "2026-12-14T13:00:01.25Z") == .milliseconds(1_797_253_201_250))
    #expect(Records.number(12) == "12" && Records.number(0.25) == "0.25")
}
