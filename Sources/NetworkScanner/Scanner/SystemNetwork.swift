import Darwin
import Foundation

enum IPv4 {
    static func string(_ v: UInt32) -> String {
        "\(v >> 24 & 0xFF).\(v >> 16 & 0xFF).\(v >> 8 & 0xFF).\(v & 0xFF)"
    }

    static func value(_ s: String) -> UInt32? {
        let parts = s.split(separator: ".").compactMap { UInt32($0) }
        guard parts.count == 4, parts.allSatisfy({ $0 < 256 }) else { return nil }
        return parts[0] << 24 | parts[1] << 16 | parts[2] << 8 | parts[3]
    }

    /// `in_addr.s_addr` is network byte order.
    static func value(_ addr: in_addr) -> UInt32 { UInt32(bigEndian: addr.s_addr) }
}

enum MAC {
    static func string(_ bytes: some Collection<UInt8>) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
    }
}

/// Reads interface, routing and ARP information straight from the kernel.
enum SystemNetwork {

    static func currentNetwork() -> NetworkInfo? {
        let route = defaultRoute()
        let candidates = ipv4Interfaces()
        let chosen = candidates.first { $0.index == route?.interfaceIndex }
            ?? candidates.first { $0.name == "en0" }
            ?? candidates.first
        guard let iface = chosen else { return nil }
        let gateway = route.flatMap { $0.interfaceIndex == iface.index ? IPv4.string($0.gateway) : nil }
        return NetworkInfo(
            interfaceName: iface.name,
            interfaceIndex: iface.index,
            ipAddress: IPv4.string(iface.ip),
            ip: iface.ip,
            netmask: iface.netmask,
            macAddress: linkAddress(of: iface.name),
            gateway: gateway
        )
    }

    // MARK: Interfaces

    private struct Interface { let name: String; let index: UInt32; let ip: UInt32; let netmask: UInt32 }

    private static func ipv4Interfaces() -> [Interface] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }

        var result: [Interface] = []
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            let flags = Int32(ifa.ifa_flags)
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  let mask = ifa.ifa_netmask,
                  flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0
            else { continue }
            let name = String(cString: ifa.ifa_name)
            // Skip VPN/tunnel style interfaces – they don't host a scannable LAN.
            guard !name.hasPrefix("utun"), !name.hasPrefix("ipsec"), !name.hasPrefix("awdl"),
                  !name.hasPrefix("llw"), !name.hasPrefix("bridge") else { continue }
            let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { IPv4.value($0.pointee.sin_addr) }
            let nm = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { IPv4.value($0.pointee.sin_addr) }
            guard ip >> 16 != 0xA9FE else { continue } // 169.254/16 link-local
            result.append(Interface(name: name, index: if_nametoindex(ifa.ifa_name), ip: ip, netmask: nm))
        }
        return result
    }

    private static func linkAddress(of name: String) -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  String(cString: ifa.ifa_name) == name else { continue }
            let mac = addr.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { macFromSockaddrDL(UnsafePointer($0)) }
            if let mac {
                return mac
            }
        }
        return nil
    }

    // MARK: Routing table

    private static func routingDump(flags: Int32) -> [UInt8] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_FLAGS, flags]
        var length = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &length, nil, 0) == 0 else { return [] }
        return Array(buffer.prefix(length))
    }

    /// Walks routing messages, handing the header and the raw sockaddr list that follows it.
    private static func forEachRouteMessage(_ buffer: [UInt8], _ body: (rt_msghdr, [UnsafeRawPointer]) -> Void) {
        buffer.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset + MemoryLayout<rt_msghdr>.size <= raw.count {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: rt_msghdr.self)
                let msgLen = Int(header.rtm_msglen)
                guard msgLen > 0, offset + msgLen <= raw.count else { break }

                var addrs: [UnsafeRawPointer] = []
                var sa = offset + MemoryLayout<rt_msghdr>.size
                for bit in 0..<RTAX_MAX where header.rtm_addrs & (1 << bit) != 0 {
                    guard sa < offset + msgLen else { break }
                    let ptr = base + sa
                    addrs.append(ptr)
                    let len = Int(ptr.load(as: UInt8.self))
                    sa += len > 0 ? (1 + ((len - 1) | (MemoryLayout<UInt32>.size - 1))) : MemoryLayout<UInt32>.size
                }
                body(header, addrs)
                offset += msgLen
            }
        }
    }

    private static func defaultRoute() -> (gateway: UInt32, interfaceIndex: UInt32)? {
        var found: (UInt32, UInt32)?
        forEachRouteMessage(routingDump(flags: RTF_GATEWAY)) { header, addrs in
            guard found == nil, addrs.count >= 2,
                  header.rtm_addrs & RTA_DST != 0, header.rtm_addrs & RTA_GATEWAY != 0 else { return }
            let dst = addrs[0], gw = addrs[1]
            guard dst.load(fromByteOffset: 1, as: UInt8.self) == UInt8(AF_INET),
                  gw.load(fromByteOffset: 1, as: UInt8.self) == UInt8(AF_INET) else { return }
            let dstIP = IPv4.value(dst.loadUnaligned(as: sockaddr_in.self).sin_addr)
            let gwIP = IPv4.value(gw.loadUnaligned(as: sockaddr_in.self).sin_addr)
            if dstIP == 0, gwIP != 0 { found = (gwIP, UInt32(header.rtm_index)) }
        }
        return found
    }

    /// Resolved entries of the kernel ARP cache: IP → MAC.
    static func arpTable(interfaceIndex: UInt32) -> [UInt32: String] {
        var table: [UInt32: String] = [:]
        forEachRouteMessage(routingDump(flags: RTF_LLINFO)) { header, addrs in
            guard UInt32(header.rtm_index) == interfaceIndex, addrs.count >= 2,
                  addrs[0].load(fromByteOffset: 1, as: UInt8.self) == UInt8(AF_INET),
                  addrs[1].load(fromByteOffset: 1, as: UInt8.self) == UInt8(AF_LINK) else { return }
            let ip = IPv4.value(addrs[0].loadUnaligned(as: sockaddr_in.self).sin_addr)
            let mac = addrs[1].withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { macFromSockaddrDL(UnsafePointer($0)) }
            if let mac, mac != "FF:FF:FF:FF:FF:FF" { table[ip] = mac }
        }
        return table
    }

    private static func macFromSockaddrDL(_ sdl: UnsafePointer<sockaddr_dl>) -> String? {
        let alen = Int(sdl.pointee.sdl_alen), nlen = Int(sdl.pointee.sdl_nlen)
        guard alen == 6 else { return nil }
        let dataOffset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data)!
        let bytes = UnsafeRawPointer(sdl) + dataOffset + nlen
        let mac = (0..<alen).map { bytes.load(fromByteOffset: $0, as: UInt8.self) }
        return mac.allSatisfy({ $0 == 0 }) ? nil : MAC.string(mac)
    }
}
