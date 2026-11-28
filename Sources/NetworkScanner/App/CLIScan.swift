import Foundation

/// `NetworkScanner --scan` performs one scan and prints the results to stdout.
enum CLIScan {
    static func run() {
        Task { @MainActor in
            let scanner = NetworkScanner(autoStart: false)
            let clock = ContinuousClock()
            let duration = await clock.measure { await scanner.scanOnce() }
            if let net = scanner.network {
                print("Interface \(net.interfaceName)  IP \(net.ipAddress)  Subnet \(net.cidr)  Gateway \(net.gateway ?? "-")\n")
            }
            for d in scanner.devices {
                let cols = [
                    d.ipAddress.padding(toLength: 16, withPad: " ", startingAt: 0),
                    (d.macAddress ?? "-").padding(toLength: 18, withPad: " ", startingAt: 0),
                    d.kind.label.padding(toLength: 13, withPad: " ", startingAt: 0),
                    d.displayName,
                ]
                var extra: [String] = []
                if let v = d.vendor { extra.append(v) }
                if let m = d.model { extra.append("model=\(m)") }
                if !d.openPorts.isEmpty { extra.append("ports=\(d.openPorts.map(String.init).joined(separator: ","))") }
                if !d.services.isEmpty { extra.append("services=\(d.services.joined(separator: ","))") }
                print(cols.joined(separator: " ") + (extra.isEmpty ? "" : "  [\(extra.joined(separator: "; "))]"))
            }
            print("\n\(scanner.onlineCount) devices online (scan took \(duration.formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1)))))")
            if let error = scanner.errorMessage { print(error) }
            exit(0)
        }
        dispatchMain()
    }
}
