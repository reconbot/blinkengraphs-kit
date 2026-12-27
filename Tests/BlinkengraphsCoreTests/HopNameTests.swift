import BlinkengraphsCore
import Testing

@Suite struct HopNameTests {
    @Test(arguments: ["ae-1.r20.example.net", "xn--bcher-kva.example", "bücher.local", "Living Room.local"])
    func namesThatPrintAreShown(_ name: String) { #expect(HopName.shown(name) == name) }

    @Test(arguments: ["", "a\u{1b}[2Jb.example", "a\nb.example", "a\0b", "a\u{202e}b.example", "a\u{200b}b.example",
                      "a\u{2028}b", String(repeating: "a", count: 256)])
    func namesThatCouldRearrangeAScreenAreNot(_ name: String) { #expect(HopName.shown(name) == nil) }
}
