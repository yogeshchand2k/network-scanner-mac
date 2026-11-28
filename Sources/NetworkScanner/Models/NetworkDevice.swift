import Foundation
import SystemConfiguration

struct NetworkDevice: Identifiable, Hashable, Sendable {
    var id: String { ipAddress }

    let ipAddress: String
    let ipValue: UInt32
    var macAddress: String?
    var vendor: String?
    var hostname: String?
    var mdnsName: String?
    var netbiosName: String?
    var friendlyName: String?
    var model: String?
    var services: [String] = []
    var openPorts: [UInt16] = []
    var latencyMs: Double?
    var isGateway = false
    var isCurrentDevice = false
    var isOnline = true
    var firstSeen = Date()
    var lastSeen = Date()

    var displayName: String {
        if isCurrentDevice, let name = Self.computerName { return name }
        if let name = friendlyName ?? mdnsName ?? netbiosName ?? hostname ?? vendor { return name }
        let kind = kind
        return kind == .unknown ? "Unknown Device" : kind.label
    }

    private static let computerName = SCDynamicStoreCopyComputerName(nil, nil) as String?

    /// Locally-administered MACs are randomised "Private Wi-Fi addresses" (iOS, Android, Windows).
    var hasPrivateMAC: Bool {
        guard let mac = macAddress, let first = UInt8(mac.prefix(2), radix: 16) else { return false }
        return first & 0x02 != 0
    }

    var kind: DeviceKind { DeviceKind.guess(for: self) }
}

enum DeviceKind: String, Sendable {
    case router, thisMac, mac, iPhone, iPad, watch, tv, speaker, printer, computer, phone, camera, iot, nas, unknown

    var symbol: String {
        switch self {
        case .router: "wifi.router"
        case .thisMac: "laptopcomputer.and.arrow.down"
        case .mac: "laptopcomputer"
        case .iPhone: "iphone"
        case .iPad: "ipad"
        case .watch: "applewatch"
        case .tv: "appletv"
        case .speaker: "hifispeaker"
        case .printer: "printer"
        case .computer: "desktopcomputer"
        case .phone: "smartphone"
        case .camera: "web.camera"
        case .iot: "sensor"
        case .nas: "externaldrive.connected.to.line.below"
        case .unknown: "questionmark.circle"
        }
    }

    var label: String {
        switch self {
        case .router: "Router"
        case .thisMac: "This Mac"
        case .mac: "Mac"
        case .iPhone: "iPhone"
        case .iPad: "iPad"
        case .watch: "Watch"
        case .tv: "TV / Media"
        case .speaker: "Speaker"
        case .printer: "Printer"
        case .computer: "Computer"
        case .phone: "Phone"
        case .camera: "Camera"
        case .iot: "Smart Device"
        case .nas: "Storage"
        case .unknown: "Device"
        }
    }

    static func guess(for d: NetworkDevice) -> DeviceKind {
        if d.isCurrentDevice { return .thisMac }
        if d.isGateway { return .router }

        let text = [d.friendlyName, d.mdnsName, d.netbiosName, d.hostname, d.model]
            .compactMap { $0?.lowercased() }
            .joined(separator: " ")
        let vendor = d.vendor?.lowercased() ?? ""
        let services = Set(d.services)

        if text.contains("iphone") { return .iPhone }
        if text.contains("ipad") { return .iPad }
        if text.contains("watch") { return .watch }
        if text.contains("macbook") || text.contains("imac") || text.contains("mac mini")
            || text.contains("macmini") || text.contains("mac-mini") || text.contains("mac studio")
            || text.contains("macpro") { return .mac }
        if text.contains("appletv") || text.contains("apple tv") || text.contains("chromecast")
            || text.contains("roku") || text.contains("firetv") || text.contains("bravia")
            || text.contains("tv") { return .tv }
        if text.contains("homepod") || text.contains("sonos") || text.contains("echo") { return .speaker }
        if text.contains("android") || text.contains("galaxy") || text.contains("pixel")
            || text.contains("oneplus") || text.contains("redmi") { return .phone }
        if text.contains("nas") || text.contains("synology") || text.contains("diskstation") { return .nas }

        if services.contains(where: { ["_ipp._tcp", "_ipps._tcp", "_printer._tcp", "_pdl-datastream._tcp"].contains($0) })
            || d.openPorts.contains(9100) { return .printer }
        if services.contains("_googlecast._tcp") || services.contains("_airplay._tcp") { return .tv }
        if services.contains("_raop._tcp") || services.contains("_spotify-connect._tcp") { return .speaker }
        if services.contains("_hap._tcp") || services.contains("_matter._tcp") { return .iot }
        if d.openPorts.contains(62078) { return .iPhone }
        if services.contains("_smb._tcp") || services.contains("_afpovertcp._tcp")
            || services.contains("_ssh._tcp") || d.openPorts.contains(445) || d.openPorts.contains(22) {
            return vendor.contains("apple") ? .mac : .computer
        }
        if d.openPorts.contains(554) { return .camera }

        if vendor.contains("espressif") || vendor.contains("tuya") || vendor.contains("shelly")
            || vendor.contains("philips") || vendor.contains("signify") || vendor.contains("nest") { return .iot }
        if vendor.contains("raspberry") || vendor.contains("intel") || vendor.contains("dell")
            || vendor.contains("lenovo") || vendor.contains("hewlett") || vendor.contains("asustek") { return .computer }
        if vendor.contains("sonos") || vendor.contains("bose") { return .speaker }
        if vendor.contains("samsung") || vendor.contains("xiaomi") || vendor.contains("oneplus")
            || vendor.contains("huawei") || vendor.contains("oppo") || vendor.contains("vivo") { return .phone }
        if vendor.contains("amazon") || vendor.contains("google") { return .iot }
        if vendor.contains("apple") { return .iPhone }
        if d.hasPrivateMAC { return .phone }
        return .unknown
    }
}

struct NetworkInfo: Equatable, Sendable {
    let interfaceName: String
    let interfaceIndex: UInt32
    let ipAddress: String
    let ip: UInt32
    let netmask: UInt32
    let macAddress: String?
    let gateway: String?

    var prefixLength: Int { netmask.nonzeroBitCount }
    var network: UInt32 { ip & netmask }
    var cidr: String { "\(IPv4.string(network))/\(prefixLength)" }

    /// Host addresses to scan. Very large subnets are clamped to the /24 containing this Mac.
    var scanRange: ClosedRange<UInt32> {
        let mask: UInt32 = prefixLength < 22 ? 0xFFFF_FF00 : netmask
        let net = ip & mask
        let broadcast = net | ~mask
        guard broadcast > net + 1 else { return ip...ip }
        return (net + 1)...(broadcast - 1)
    }
}
