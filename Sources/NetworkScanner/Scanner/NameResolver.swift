import Foundation

/// Minimal DNS wire-format support, enough for unicast mDNS queries sent directly to a host.
struct DNSMessage {
    enum RecordType: UInt16 { case a = 1, ptr = 12, txt = 16 }

    struct Record {
        let name: String
        let type: UInt16
        let ptr: String?
        let txt: [String]
    }

    let records: [Record]

    static func query(_ name: String, type: RecordType) -> Data {
        var d = Data([0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        for label in name.split(separator: ".") {
            let bytes = Array(label.utf8.prefix(63))
            d.append(UInt8(bytes.count))
            d.append(contentsOf: bytes)
        }
        d.append(0)
        d.append(contentsOf: [UInt8(type.rawValue >> 8), UInt8(type.rawValue & 0xFF), 0x00, 0x01])
        return d
    }

    init?(_ data: Data) {
        let b = [UInt8](data)
        guard b.count >= 12 else { return nil }
        func u16(_ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
        let qd = u16(4), total = u16(6) + u16(8) + u16(10)
        var i = 12
        for _ in 0..<qd {
            guard let (_, next) = Self.readName(b, i), next + 4 <= b.count else { return nil }
            i = next + 4
        }
        var records: [Record] = []
        for _ in 0..<total {
            guard let (name, next) = Self.readName(b, i), next + 10 <= b.count else { break }
            let type = UInt16(u16(next))
            let rdLen = u16(next + 8), rd = next + 10
            guard rd + rdLen <= b.count else { break }
            var ptr: String?
            var txt: [String] = []
            if type == RecordType.ptr.rawValue {
                ptr = Self.readName(b, rd)?.0
            } else if type == RecordType.txt.rawValue {
                var j = rd
                while j < rd + rdLen {
                    let len = Int(b[j])
                    guard j + 1 + len <= rd + rdLen else { break }
                    if len > 0, let s = String(bytes: b[(j + 1)..<(j + 1 + len)], encoding: .utf8) { txt.append(s) }
                    j += 1 + len
                }
            }
            records.append(Record(name: name, type: type, ptr: ptr, txt: txt))
            i = rd + rdLen
        }
        self.records = records
    }

    /// Reads a possibly-compressed domain name, returning it and the offset just past it.
    static func readName(_ b: [UInt8], _ start: Int) -> (String, Int)? {
        var labels: [String] = []
        var i = start, end: Int?, jumps = 0
        while i < b.count {
            let len = Int(b[i])
            if len == 0 { return (labels.joined(separator: "."), end ?? i + 1) }
            if len & 0xC0 == 0xC0 {
                guard i + 1 < b.count, jumps < 16 else { return nil }
                if end == nil { end = i + 2 }
                i = (len & 0x3F) << 8 | Int(b[i + 1])
                jumps += 1
                continue
            }
            guard i + 1 + len <= b.count else { return nil }
            labels.append(String(decoding: b[(i + 1)..<(i + 1 + len)], as: UTF8.self))
            i += 1 + len
        }
        return nil
    }
}

struct DeviceNames: Sendable {
    var hostname: String?
    var mdnsName: String?
    var netbiosName: String?
    var friendlyName: String?
    var model: String?
    var services: [String] = []
}

enum NameResolver {

    static func resolve(ip: String) async -> DeviceNames {
        async let reverse = reverseDNS(ip)
        async let mdns = mdnsHostname(ip)
        async let netbios = netbiosName(ip)
        async let services = mdnsServices(ip)
        async let info = mdnsDeviceInfo(ip)

        var names = DeviceNames()
        names.hostname = await reverse
        names.mdnsName = await mdns
        names.netbiosName = await netbios
        names.services = await services
        let deviceInfo = await info
        names.friendlyName = deviceInfo.name
        names.model = deviceInfo.model

        if names.friendlyName == nil, let type = preferredService(in: names.services) {
            names.friendlyName = await instanceName(ip, serviceType: type)
        }
        return names
    }

    // MARK: Unicast DNS (router-provided names)

    static func reverseDNS(_ ip: String) async -> String? {
        await Task.detached(priority: .utility) { () -> String? in
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else { return nil }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let rc = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getnameinfo($0, socklen_t(MemoryLayout<sockaddr_in>.size), &host, socklen_t(host.count), nil, 0, NI_NAMEREQD)
                }
            }
            guard rc == 0 else { return nil }
            let name = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return name == ip ? nil : name
        }.value
    }

    // MARK: mDNS (Bonjour) – queried directly at host:5353, answered as legacy unicast

    private static func mdns(_ ip: String, _ name: String, _ type: DNSMessage.RecordType) async -> DNSMessage? {
        guard let data = await Prober.udp(ip, port: 5353, payload: DNSMessage.query(name, type: type)) else { return nil }
        return DNSMessage(data)
    }

    static func mdnsHostname(_ ip: String) async -> String? {
        let octets = ip.split(separator: ".").reversed().joined(separator: ".")
        let msg = await mdns(ip, "\(octets).in-addr.arpa", .ptr)
        return msg?.records.first { $0.type == DNSMessage.RecordType.ptr.rawValue }?.ptr
            .map { $0.replacingOccurrences(of: ".local", with: "") }
    }

    static func mdnsServices(_ ip: String) async -> [String] {
        let msg = await mdns(ip, "_services._dns-sd._udp.local", .ptr)
        let types = msg?.records.compactMap { $0.ptr?.replacingOccurrences(of: ".local", with: "") } ?? []
        return Array(Set(types)).sorted()
    }

    static func mdnsDeviceInfo(_ ip: String) async -> (name: String?, model: String?) {
        guard let msg = await mdns(ip, "_device-info._tcp.local", .ptr),
              let instance = msg.records.first(where: { $0.ptr != nil })?.ptr else { return (nil, nil) }
        var txt = msg.records.first { $0.type == DNSMessage.RecordType.txt.rawValue && $0.name == instance }?.txt
        if txt == nil {
            txt = await mdns(ip, instance, .txt)?.records.first { $0.type == DNSMessage.RecordType.txt.rawValue }?.txt
        }
        let model = txt?.first { $0.hasPrefix("model=") }.map { String($0.dropFirst(6)) }
        return (instance.components(separatedBy: "._device-info").first, model)
    }

    private static let friendlyServiceOrder = [
        "_companion-link._tcp", "_airplay._tcp", "_googlecast._tcp", "_raop._tcp",
        "_ipp._tcp", "_printer._tcp", "_smb._tcp", "_hap._tcp", "_spotify-connect._tcp", "_http._tcp",
    ]

    private static func preferredService(in services: [String]) -> String? {
        friendlyServiceOrder.first { services.contains($0) }
    }

    static func instanceName(_ ip: String, serviceType: String) async -> String? {
        guard let msg = await mdns(ip, "\(serviceType).local", .ptr),
              let record = msg.records.first(where: { $0.ptr != nil }), let ptr = record.ptr else { return nil }

        // Chromecast-style devices publish the user-facing name in TXT "fn=".
        if let fn = msg.records.first(where: { $0.name == ptr && !$0.txt.isEmpty })?.txt
            .first(where: { $0.hasPrefix("fn=") }) {
            return String(fn.dropFirst(3))
        }
        var name = ptr.components(separatedBy: ".\(serviceType)").first ?? ptr
        if serviceType == "_raop._tcp", let at = name.firstIndex(of: "@") { // "MACADDR@Living Room"
            name = String(name[name.index(after: at)...])
        }
        return name.isEmpty ? nil : name
    }

    // MARK: NetBIOS (Windows / Samba)

    static func netbiosName(_ ip: String) async -> String? {
        var q = Data([0x13, 0x37, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x20])
        // Encoded wildcard name "*" padded with NULs.
        q.append(contentsOf: [0x43, 0x4B] + Array(repeating: 0x41, count: 30))
        q.append(contentsOf: [0x00, 0x00, 0x21, 0x00, 0x01]) // NBSTAT, IN

        guard let data = await Prober.udp(ip, port: 137, payload: q, timeout: 1.0) else { return nil }
        let b = [UInt8](data)
        let countOffset = 56
        guard b.count > countOffset else { return nil }
        let count = Int(b[countOffset])
        for n in 0..<count {
            let e = countOffset + 1 + n * 18
            guard e + 18 <= b.count else { break }
            let suffix = b[e + 15], isGroup = b[e + 16] & 0x80 != 0
            if suffix == 0x00, !isGroup {
                let name = String(decoding: b[e..<(e + 15)], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                return name.isEmpty ? nil : name
            }
        }
        return nil
    }
}
