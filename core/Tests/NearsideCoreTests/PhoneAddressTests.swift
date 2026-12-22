import Foundation
@testable import NativeAdb
import Testing
@testable import NearsideCore

/// Finding the phone when mDNS doesn't reach the computer (PhoneAddress, Neighbours).
@Suite struct PhoneAddressTests {
    @Test func theNetworkIsEveryOtherAddressOfTheSlash24() {
        let all = Neighbours.addresses(around: "192.168.0.63")
        #expect(all.count == 253)
        #expect(all.first == "192.168.0.1" && all.last == "192.168.0.254")
        #expect(!all.contains("192.168.0.63") && !all.contains("192.168.0.0") && !all.contains("192.168.0.255"))
    }

    @Test func onlyIPv4AddressesHaveANetwork() {
        #expect(Neighbours.addresses(around: "fe80::1").isEmpty)
        #expect(Neighbours.addresses(around: "192.168.0").isEmpty)
        #expect(Neighbours.addresses(around: "192.168.0.300").isEmpty)
        #expect(Neighbours.addresses(around: "phone.local").isEmpty)
    }

    @Test func storedAddressesParse() {
        #expect(PhoneAddress.parse("192.168.0.76:38391") == PhoneAddress.Endpoint(host: "192.168.0.76", port: 38391))
        #expect(PhoneAddress.parse("192.168.0.76") == nil)
        #expect(PhoneAddress.parse("192.168.0.76:0") == nil)
        #expect(PhoneAddress.parse("192.168.0.76:70000") == nil)
        #expect(PhoneAddress.parse("phone.local:5555") == nil)
    }

    @Test func wirelessDebuggingIsReadFromThePhone() {
        let on = "37123\n42: wlan0    inet 192.168.0.76/24 brd 192.168.0.255 scope global wlan0\\       valid_lft forever"
        #expect(Native.wirelessDebugging(on) == PhoneAddress.Endpoint(host: "192.168.0.76", port: 37123))
        // Wireless debugging off: no port. Not on Wi-Fi: no wlan0 address.
        #expect(Native.wirelessDebugging("\n42: wlan0    inet 192.168.0.76/24 brd 192.168.0.255") == nil)
        #expect(Native.wirelessDebugging("37123\n") == nil)
        #expect(Native.wirelessDebugging("37123\nDevice \"wlan0\" does not exist.") == nil)
    }

    /// A phone's reply to `Discovery.ask`, as Android sends it: a PTR answer, then an A and the
    /// SRV record, their names compressed.
    private func reply(instance: String, port: UInt16) -> [UInt8] {
        func label(_ s: String) -> [UInt8] { [UInt8(s.utf8.count)] + Array(s.utf8) }
        var m: [UInt8] = [0, 0, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 2]
        m += label("_adb-tls-connect") + label("_tcp") + label("local") + [0] // at 12
        let ptr = label(instance) + [0xC0, 12]
        m += [0, 12, 0, 1, 0, 0, 0x11, 0x94, 0, UInt8(ptr.count)]
        let instanceAt = UInt8(m.count)
        m += ptr
        let hostAt = UInt8(m.count)
        m += label("Android") + [0xC0, 34] // "local"
        m += [0, 1, 0x80, 1, 0, 0, 0, 120, 0, 4, 192, 168, 0, 76]
        m += [0xC0, instanceAt, 0, 33, 0x80, 1, 0, 0, 0, 120, 0, 8, 0, 0, 0, 0, UInt8(port >> 8), UInt8(port & 0xFF), 0xC0, hostAt]
        return m
    }

    @Test func thePhonesAnswerGivesItsPort() {
        let found = Discovery.answers(reply(instance: "adb-ABC123-xYz", port: 33833), type: Discovery.connectType)
        #expect(found.map(\.name) == ["adb-ABC123-xYz"] && found.map(\.port) == [33833])
        // Only the service asked for.
        #expect(Discovery.answers(reply(instance: "adb-ABC123-xYz", port: 33833), type: Discovery.pairingType).isEmpty)
    }

    @Test func aBrokenAnswerIsIgnored() {
        let whole = reply(instance: "adb-ABC123-xYz", port: 33833)
        for length in 0..<whole.count { #expect(Discovery.answers(Array(whole[0..<length]), type: Discovery.connectType).isEmpty) }
        // A name pointing at itself.
        #expect(Discovery.answers([0, 0, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0xC0, 12, 0, 33], type: Discovery.connectType).isEmpty)
    }

    @Test func aRenamedPhoneIsStillThePhone() {
        #expect(Discovery.isAdbName("adb-ABC123-xYz") && Discovery.isAdbName("adb-ABC123-xYz (2)"))
        #expect(!Discovery.isAdbName("") && !Discovery.isAdbName(" (2)") && !Discovery.isAdbName("adb-ABC (x)") && !Discovery.isAdbName("adb;rm"))
    }

    @Test func aStoppedPairingStopsLooking() async throws {
        let offer = try #require(DirectPairingOffer.make(computerName: "test"))
        let search = Task.detached { offer.complete(within: 60) }
        search.cancel()
        let started = Date()
        #expect(await search.value == nil)
        #expect(Date().timeIntervalSince(started) < 15)
    }
}
