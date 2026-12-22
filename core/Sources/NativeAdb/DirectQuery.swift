#if canImport(Darwin)
import Darwin
private typealias SockLen = socklen_t
#elseif os(Windows)
import WinSDK
private typealias SockLen = Int32
#endif
import Foundation

/// Asks one phone, at an address already known, what it advertises: an mDNS query sent straight
/// to it instead of to the whole network. Phones answer these when the question asks for a
/// unicast reply (the QU bit). For computers the phone's multicast doesn't reach, where
/// `Discovery.browse` finds nothing.
extension Discovery {
    /// What `host` (an IPv4 address) advertises as `type`, asked up to `tries` times for
    /// `timeout` each. Blocking: call it off the main thread.
    public static func ask(_ host: String, _ type: String, timeout: TimeInterval = 0.7, tries: Int = 3) -> [Service] {
        #if os(Windows) || canImport(Darwin)
        #if os(Windows)
        guard TCPSocket.started else { return [] }
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd != INVALID_SOCKET else { return [] }
        defer { closesocket(fd) }
        var wait = DWORD(timeout * 1000) // milliseconds here
        #else
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return [] }
        defer { Darwin.close(fd) }
        var wait = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - timeout.rounded(.down)) * 1_000_000))
        #endif
        let waitSize = MemoryLayout.size(ofValue: wait)
        _ = withUnsafeBytes(of: &wait) {
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, $0.baseAddress!.assumingMemoryBound(to: CChar.self), SockLen(waitSize))
        }
        var to = sockaddr_in()
        #if os(Windows)
        to.sin_family = ADDRESS_FAMILY(AF_INET)
        #else
        to.sin_family = sa_family_t(AF_INET)
        #endif
        to.sin_port = UInt16(5353).bigEndian
        guard inet_pton(AF_INET, host, &to.sin_addr) == 1 else { return [] }
        // Connected: only this address's answers arrive.
        let connected = withUnsafePointer(to: &to) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, SockLen(MemoryLayout<sockaddr_in>.size)) }
        }
        guard connected == 0 else { return [] }

        let query = question(type).map { CChar(bitPattern: $0) }
        var buffer = [CChar](repeating: 0, count: 9000) // mDNS's largest message
        for _ in 0..<tries {
            #if os(Windows)
            _ = send(fd, query, Int32(query.count), 0)
            let n = Int(recv(fd, &buffer, Int32(buffer.count), 0))
            #else
            _ = send(fd, query, query.count, 0)
            let n = recv(fd, &buffer, buffer.count, 0)
            #endif
            guard n > 0 else { continue }
            let found = answers(buffer[0..<n].map { UInt8(bitPattern: $0) }, type: type)
            if !found.isEmpty { return found.map { Service(name: $0.name, host: host, port: $0.port) } }
        }
        #endif
        return []
    }

    /// The query: one PTR question for "`type`.local", asking for a unicast reply.
    static func question(_ type: String) -> [UInt8] {
        var bytes: [UInt8] = [0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0] // one question
        for label in "\(type).local".split(separator: ".") { bytes += [UInt8(label.utf8.count)] + Array(label.utf8) }
        return bytes + [0, 0, 12, 0x80, 1] // PTR; QU + class IN
    }

    /// The services of `type` in a reply, from its SRV records. The bytes come from the network:
    /// anything malformed ends the reading, keeping what came before.
    static func answers(_ m: [UInt8], type: String) -> [(name: String, port: UInt16)] {
        func u16(_ at: Int) -> Int? { at + 1 < m.count ? Int(m[at]) << 8 | Int(m[at + 1]) : nil }
        /// The labels of the name at `start`, and where what follows it begins.
        func name(_ start: Int) -> (labels: [String], end: Int)? {
            var labels: [String] = [], at = start, end: Int?
            for _ in 0..<64 { // bounded: compression pointers may loop
                guard at < m.count else { return nil }
                let length = Int(m[at])
                if length == 0 { return (labels, end ?? at + 1) }
                if length >= 0xC0 {
                    guard let target = u16(at) else { return nil }
                    if end == nil { end = at + 2 }
                    at = target & 0x3FFF
                } else {
                    guard length < 0x40, at + 1 + length <= m.count else { return nil }
                    labels.append(String(decoding: m[(at + 1)..<(at + 1 + length)], as: UTF8.self))
                    at += 1 + length
                }
            }
            return nil
        }
        guard let questions = u16(4), let a = u16(6), let b = u16(8), let c = u16(10) else { return [] }
        var at = 12
        var found: [(name: String, port: UInt16)] = []
        for _ in 0..<questions {
            guard let q = name(at) else { return [] }
            at = q.end + 4
        }
        let suffix = "\(type).local".lowercased()
        for _ in 0..<(a + b + c) {
            // Name, then type (2), class (2), TTL (4), data length (2), data.
            guard let owner = name(at), let kind = u16(owner.end), let length = u16(owner.end + 8),
                  owner.end + 10 + length <= m.count else { break }
            let data = owner.end + 10
            at = data + length
            // SRV (33): priority (2), weight (2), port (2), host.
            guard kind == 33, length >= 7, let port = u16(data + 4), port > 0, let instance = owner.labels.first,
                  owner.labels.dropFirst().joined(separator: ".").lowercased() == suffix,
                  isAdbName(instance), !found.contains(where: { $0.name == instance }) else { continue }
            found.append((instance, UInt16(port)))
        }
        return found
    }

    /// adb's service names are "adb-<serial>-<random>": letters, digits, "-" and "_" only, then
    /// " (2)" and so on when the phone found its name taken and renamed itself.
    static func isAdbName(_ name: String) -> Bool {
        var base = Substring(name)
        if name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards) {
            let number = name[open.upperBound...].dropLast()
            guard (1...3).contains(number.count), number.allSatisfy({ ("0"..."9").contains($0) }) else { return false }
            base = name[..<open.lowerBound]
        }
        return !base.isEmpty && name.count <= 128 && base.unicodeScalars.allSatisfy {
            ($0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0))) || $0 == "-" || $0 == "_"
        }
    }
}
