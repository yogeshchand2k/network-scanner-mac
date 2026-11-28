import Foundation
import Network
import Observation

/// Orchestrates periodic scans of the local subnet and publishes discovered devices to SwiftUI.
@MainActor
@Observable
final class NetworkScanner {
    private(set) var network: NetworkInfo?
    private(set) var isScanning = false
    private(set) var progress: Double = 0
    private(set) var phase = ""
    private(set) var lastScanDate: Date?
    private(set) var errorMessage: String?

    /// Seconds between automatic scans; `0` means manual only.
    var autoScanInterval: TimeInterval {
        didSet {
            UserDefaults.standard.set(autoScanInterval, forKey: Keys.interval)
            restartLoop()
        }
    }

    var showOffline: Bool {
        didSet { UserDefaults.standard.set(showOffline, forKey: Keys.showOffline) }
    }

    private var deviceMap: [String: NetworkDevice] = [:]
    @ObservationIgnored private var namesResolvedAt: [String: Date] = [:]
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private let bonjour = BonjourDiscovery()

    private enum Keys {
        static let interval = "autoScanInterval"
        static let showOffline = "showOffline"
    }

    nonisolated private static let probePorts: [UInt16] = [80, 443, 22, 445, 62078, 7000, 8080, 9100, 554]
    private static let hostConcurrency = 64
    private static let nameConcurrency = 16
    private static let nameRefreshInterval: TimeInterval = 5 * 60
    private static let forgetOfflineAfter: TimeInterval = 60 * 60

    var devices: [NetworkDevice] {
        deviceMap.values
            .filter { showOffline || $0.isOnline }
            .sorted { $0.ipValue < $1.ipValue }
    }

    var onlineCount: Int { deviceMap.values.count { $0.isOnline } }

    init(autoStart: Bool = true) {
        let defaults = UserDefaults.standard
        autoScanInterval = defaults.object(forKey: Keys.interval) as? TimeInterval ?? 60
        showOffline = defaults.object(forKey: Keys.showOffline) as? Bool ?? false
        bonjour.onChange = { [weak self] in self?.mergeBonjour() }
        if autoStart {
            bonjour.start()
            startPathMonitor()
            restartLoop()
        }
    }

    /// Single scan without scheduling (used by the `--scan` command-line mode).
    func scanOnce() async {
        bonjour.start()
        await runScan()
    }

    // MARK: Scheduling

    func scanNow() {
        guard !isScanning else { return }
        restartLoop()
    }

    private func restartLoop() {
        loopTask?.cancel()
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.runScan()
                guard let interval = self?.autoScanInterval, interval > 0 else { return }
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func startPathMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2)) // let DHCP / routes settle
                self?.networkMayHaveChanged()
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "scanner.path"))
    }

    private func networkMayHaveChanged() {
        let current = SystemNetwork.currentNetwork()
        guard current?.interfaceName != network?.interfaceName
            || current?.network != network?.network
            || current?.ip != network?.ip else { return }
        scanTask?.cancel()
        deviceMap.removeAll()
        namesResolvedAt.removeAll()
        network = current
        bonjour.reset()
        restartLoop()
    }

    // MARK: Scanning

    private func runScan() async {
        if let running = scanTask { await running.value }
        let task = Task { await performScan() }
        scanTask = task
        await task.value
    }

    private func performScan() async {
        guard let info = SystemNetwork.currentNetwork() else {
            network = nil
            errorMessage = "Not connected to a local network."
            return
        }
        if info.network != network?.network || info.interfaceName != network?.interfaceName {
            deviceMap.removeAll()
            namesResolvedAt.removeAll()
        }
        network = info
        errorMessage = nil
        isScanning = true
        progress = 0
        defer {
            isScanning = false
            phase = ""
            lastScanDate = Date()
        }
        let scanStart = Date()

        markSeen(info.ipAddress) {
            $0.isCurrentDevice = true
            $0.macAddress = info.macAddress
        }

        // 1. Probe every address: TCP connects reveal hosts directly, and the traffic
        //    forces ARP resolution so silent hosts still appear in the ARP cache.
        phase = "Probing \(info.cidr)…"
        let hosts = info.scanRange.filter { $0 != info.ip }.map(IPv4.string)
        await forEachConcurrently(hosts, limit: Self.hostConcurrency, operation: Self.probeHost) { [weak self] done, ip, result in
            guard let self, !Task.isCancelled else { return }
            progress = Double(done) / Double(max(hosts.count, 1)) * 0.7
            if let result {
                markSeen(ip) {
                    $0.openPorts = result.openPorts
                    $0.latencyMs = result.latencyMs
                }
            }
        }
        guard !Task.isCancelled else { return }

        // 2. Harvest MAC addresses (and ICMP/TCP-silent hosts) from the ARP cache.
        phase = "Reading ARP table…"
        try? await Task.sleep(for: .milliseconds(500))
        let range = info.scanRange
        for (ip, mac) in SystemNetwork.arpTable(interfaceIndex: info.interfaceIndex)
        where range.contains(ip) && ip != info.ip {
            markSeen(IPv4.string(ip)) { $0.macAddress = mac }
        }
        if let gateway = info.gateway { update(gateway) { $0.isGateway = true } }

        // 3. Vendor + names.
        phase = "Identifying devices…"
        for device in deviceMap.values where device.vendor == nil {
            if let mac = device.macAddress, let vendor = await VendorDatabase.shared.vendor(for: mac) {
                update(device.ipAddress) { $0.vendor = vendor }
            }
        }

        let now = Date()
        let toResolve = deviceMap.values
            .filter { $0.isOnline && $0.lastSeen >= scanStart }
            .filter { now.timeIntervalSince(namesResolvedAt[$0.ipAddress] ?? .distantPast) > Self.nameRefreshInterval }
            .map(\.ipAddress)
        await forEachConcurrently(toResolve, limit: Self.nameConcurrency, operation: NameResolver.resolve) { [weak self] done, ip, names in
            guard let self, !Task.isCancelled else { return }
            progress = 0.7 + Double(done) / Double(max(toResolve.count, 1)) * 0.3
            namesResolvedAt[ip] = Date()
            update(ip) {
                $0.hostname = names.hostname ?? $0.hostname
                $0.mdnsName = names.mdnsName ?? $0.mdnsName
                $0.netbiosName = names.netbiosName ?? $0.netbiosName
                $0.friendlyName = names.friendlyName ?? $0.friendlyName
                $0.model = names.model ?? $0.model
                if !names.services.isEmpty { $0.services = names.services }
            }
        }
        guard !Task.isCancelled else { return }

        mergeBonjour()

        // 4. Age out devices that didn't answer this round.
        for (ip, device) in deviceMap where device.lastSeen < scanStart {
            if Date().timeIntervalSince(device.lastSeen) > Self.forgetOfflineAfter {
                deviceMap[ip] = nil
            } else {
                deviceMap[ip]?.isOnline = false
            }
        }
        progress = 1
        if onlineCount <= 1 {
            errorMessage = "No other devices found. Make sure Local Network access is enabled for Network Scanner in System Settings › Privacy & Security › Local Network."
        }
    }

    /// Applies names, models and services learned from multicast Bonjour to scanned devices.
    private func mergeBonjour() {
        for (ip, info) in bonjour.devices where deviceMap[ip] != nil {
            update(ip) { d in
                if let name = info.friendlyName { d.friendlyName = name }
                if let model = info.model { d.model = model }
                d.services = Array(Set(d.services).union(info.services)).sorted()
            }
        }
    }

    private func markSeen(_ ip: String, _ change: (inout NetworkDevice) -> Void = { _ in }) {
        var device = deviceMap[ip] ?? NetworkDevice(ipAddress: ip, ipValue: IPv4.value(ip) ?? 0)
        device.isOnline = true
        device.lastSeen = Date()
        change(&device)
        deviceMap[ip] = device
    }

    private func update(_ ip: String, _ change: (inout NetworkDevice) -> Void) {
        guard var device = deviceMap[ip] else { return }
        change(&device)
        deviceMap[ip] = device
    }

    // MARK: Helpers

    struct ProbeResult: Sendable {
        let openPorts: [UInt16]
        let latencyMs: Double?
    }

    nonisolated private static func probeHost(_ ip: String) async -> ProbeResult? {
        async let nudge: Void = Prober.nudge(ip)
        let results = await withTaskGroup(of: (UInt16, Prober.TCPResult).self) { group in
            for port in probePorts {
                group.addTask { (port, await Prober.tcp(ip, port: port)) }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        await nudge

        var open: [UInt16] = []
        var latency: Double?
        for (port, result) in results {
            switch result {
            case .open(let ms):
                open.append(port)
                latency = min(latency ?? ms, ms)
            case .refused(let ms):
                latency = min(latency ?? ms, ms)
            case .silent:
                break
            }
        }
        guard latency != nil else { return nil }
        return ProbeResult(openPorts: open.sorted(), latencyMs: latency)
    }

    /// Runs `operation` over `items` with bounded parallelism, delivering each result on the main actor.
    private func forEachConcurrently<R: Sendable>(
        _ items: [String],
        limit: Int,
        operation: @escaping @Sendable (String) async -> R,
        onResult: (Int, String, R) -> Void
    ) async {
        await withTaskGroup(of: (String, R).self) { group in
            var next = 0
            func enqueue() {
                guard next < items.count, !Task.isCancelled else { return }
                let item = items[next]
                next += 1
                group.addTask { (item, await operation(item)) }
            }
            for _ in 0..<limit { enqueue() }
            var done = 0
            while let (item, result) = await group.next() {
                done += 1
                onResult(done, item, result)
                enqueue()
            }
        }
    }
}
