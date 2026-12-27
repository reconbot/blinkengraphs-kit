import Testing
import BlinkengraphsCore

private struct PublicAddressVector: Decodable {
    struct Input: Decodable {
        var family: IPFamily
        var dns_txt: [String]?
        var https_body: String?
    }
    var input: Input
    var expected: PublicAddressReading
}

@Test func publicAddressVectors() throws {
    for (name, v) in try Spec.vectors("public-address", as: PublicAddressVector.self) {
        let got = PublicAddress.read(family: v.input.family, dnsTXT: v.input.dns_txt, httpsBody: v.input.https_body)
        #expect(got == v.expected, "\(name)")
    }
}

@Test(arguments: ["\u{1b}[31m1", "13335 (example)", "", "-1", "99999999999"])
func anASNThatIsNotANumberCountsAsNone(_ asn: String) {
    let reading = PublicAddress.read(family: .ipv4, dnsTXT: ["remote_ip: 192.0.2.1", "asn: \(asn)"], httpsBody: nil)
    #expect(reading == PublicAddressReading(state: .single, address: "192.0.2.1", source: .dns))
}
