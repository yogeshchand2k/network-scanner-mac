import Foundation
import Network

/// Continuously browses common Bonjour service types over multicast DNS and maps every
/// advertising device's IPv4 address to its user-facing name, services and model.
@MainActor
final class BonjourDiscovery {
    struct Info: Sendable {
        var namesByType: [String: String] = [:]
        var model: String?

        var services: [String] { namesByType.keys.sorted() }

        var friendlyName: String? {
            for type in BonjourDiscovery.nameOrder { if let n = namesByType[type] { return n } }
            return namesByType.values.sorted().first
        }
    }

    nonisolated static let serviceTypes = [
        "_device-info._tcp", "_companion-link._tcp", "_airplay._tcp", "_raop._tcp", "_googlecast._tcp",
        "_spotify-connect._tcp", "_sonos._tcp", "_amzn-wplay._tcp", "_androidtvremote2._tcp",
        "_hap._tcp", "_matter._tcp", "_ipp._tcp", "_ipps._tcp", "_printer._tcp", "_pdl-datastream._tcp",
        "_scanner._tcp", "_smb._tcp", "_afpovertcp._tcp", "_adisk._tcp", "_ssh._tcp", "_sftp-ssh._tcp",
        "_rfb._tcp", "_workstation._tcp", "_http._tcp",
    ]

    nonisolated fileprivate static let nameOrder = [
        "_companion-link._tcp", "_airplay._tcp", "_googlecast._tcp", "_raop._tcp", "_amzn-wplay._tcp",
        "_androidtvremote2._tcp", "_spotify-connect._tcp", "_sonos._tcp", "_ipp._tcp", "_printer._tcp",
        "_hap._tcp", "_smb._tcp", "_afpovertcp._tcp", "_workstation._tcp", "_ssh._tcp",
    ]

    private(set) var devices: [String: Info] = [:]
    var onChange: (() -> Void)?

    private var browsers: [NWBrowser] = []
    private var resolved: Set<String> = []
    private var modelsByName: [String: String] = [:]

    func start() {
        guard browsers.isEmpty else { return }
        for type in Self.serviceTypes {
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: "local."), using: NWParameters())
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                Task { @MainActor in self?.handle(results, type: type) }
            }
            browser.start(queue: .main)
            browsers.append(browser)
        }
    }

    func reset() {
        browsers.forEach { $0.cancel() }
        browsers.removeAll()
        resolved.removeAll()
        devices.removeAll()
        modelsByName.removeAll()
        start()
    }

    private func handle(_ results: Set<NWBrowser.Result>, type: String) {
        for result in results {
            guard case let .service(name, _, _, _) = result.endpoint else { continue }
            let txt = Self.txt(result.metadata)

            if type == "_device-info._tcp" {
                if let model = txt["model"] {
                    modelsByName[name] = model
                    for (ip, info) in devices where info.friendlyName == name { devices[ip]?.model = model }
                    onChange?()
                }
                continue
            }

            let key = "\(type)|\(name)"
            guard resolved.insert(key).inserted else { continue }
            let endpoint = result.endpoint
            Task { [weak self] in
                guard let ip = await Self.resolveIPv4(endpoint) else {
                    self?.resolved.remove(key)
                    return
                }
                self?.record(ip: ip, type: type, name: Self.cleanName(name, type: type, txt: txt), txt: txt)
            }
        }
    }

    private func record(ip: String, type: String, name: String, txt: [String: String]) {
        var info = devices[ip] ?? Info()
        info.namesByType[type] = name
        let model = txt["model"] ?? txt["md"] ?? txt["am"] ?? txt["ty"]
        info.model = info.model ?? model ?? info.friendlyName.flatMap { modelsByName[$0] }
        devices[ip] = info
        onChange?()
    }

    private static func cleanName(_ name: String, type: String, txt: [String: String]) -> String {
        if let fn = txt["fn"], !fn.isEmpty { return fn } // Chromecast / Android TV friendly name
        if type == "_raop._tcp", let at = name.firstIndex(of: "@") { return String(name[name.index(after: at)...]) }
        if type == "_workstation._tcp", let bracket = name.range(of: " [") { return String(name[..<bracket.lowerBound]) }
        return name
    }

    private static func txt(_ metadata: NWBrowser.Result.Metadata) -> [String: String] {
        guard case let .bonjour(record) = metadata else { return [:] }
        return record.dictionary
    }

    /// Resolves a Bonjour service endpoint to IPv4 without sending traffic: a UDP "connection"
    /// becomes ready as soon as the name is resolved.
    nonisolated private static func resolveIPv4(_ endpoint: NWEndpoint) async -> String? {
        let params = NWParameters.udp
        (params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let connection = NWConnection(to: endpoint, using: params)
        let queue = DispatchQueue(label: "scanner.bonjour.resolve")
        let ip: String? = await withCheckedContinuation { cont in
            let once = OneShot(cont)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if case let .hostPort(host, _)? = connection.currentPath?.remoteEndpoint,
                       case let .ipv4(address) = host {
                        once.resume(address.rawValue.map(String.init).joined(separator: "."))
                    } else {
                        once.resume(nil)
                    }
                case .failed, .cancelled:
                    once.resume(nil)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 5) { once.resume(nil) }
        }
        connection.stateUpdateHandler = nil
        connection.cancel()
        return ip
    }
}
