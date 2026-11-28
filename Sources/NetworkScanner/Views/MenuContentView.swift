import ServiceManagement
import SwiftUI

struct MenuContentView: View {
    @Environment(NetworkScanner.self) private var scanner
    @State private var search = ""
    @State private var expandedID: String?

    private var filteredDevices: [NetworkDevice] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return scanner.devices }
        return scanner.devices.filter { d in
            [d.displayName, d.ipAddress, d.macAddress, d.vendor, d.hostname, d.model, d.kind.label]
                .compactMap { $0?.lowercased() }
                .contains { $0.contains(query) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HeaderView()
            ProgressView(value: scanner.isScanning ? scanner.progress : 0)
                .progressViewStyle(.linear)
                .controlSize(.mini)
                .opacity(scanner.isScanning ? 1 : 0)
                .padding(.horizontal, 12)

            TextField("Search name, IP, MAC or vendor", text: $search)
                .textFieldStyle(.roundedBorder)
                .controlSize(.regular)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

            Divider()
            content
            Divider()
            FooterView()
        }
        .frame(width: 420, height: 580)
    }

    @ViewBuilder
    private var content: some View {
        let devices = filteredDevices
        if devices.isEmpty {
            Group {
                if scanner.isScanning {
                    ContentUnavailableView {
                        Label("Scanning…", systemImage: "antenna.radiowaves.left.and.right")
                    } description: {
                        Text(scanner.phase)
                    }
                } else if !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    ContentUnavailableView(
                        "No Devices",
                        systemImage: "wifi.exclamationmark",
                        description: Text(scanner.errorMessage ?? "Press refresh to scan the network.")
                    )
                }
            }
            .frame(maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(devices) { device in
                        DeviceRowView(device: device, isExpanded: expandedID == device.id) {
                            withAnimation(.snappy(duration: 0.2)) {
                                expandedID = expandedID == device.id ? nil : device.id
                            }
                        }
                    }
                }
                .padding(6)
            }
            if let error = scanner.errorMessage, !scanner.isScanning {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.yellow.opacity(0.12))
            }
        }
    }
}

private struct HeaderView: View {
    @Environment(NetworkScanner.self) private var scanner

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: AppInfo.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 38, height: 38)
                .shadow(color: .black.opacity(0.15), radius: 2, y: 1)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(AppInfo.name).font(.headline)
                    StatusPill(isScanning: scanner.isScanning, isConnected: scanner.network != nil)
                }
                if let net = scanner.network {
                    Text("\(net.interfaceName) · \(net.ipAddress) · \(net.cidr)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    if let gw = net.gateway {
                        Text("Gateway \(gw)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                    }
                } else {
                    Text("No network").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if scanner.isScanning {
                ProgressView().controlSize(.small)
                    .help(scanner.phase)
            } else {
                Button {
                    scanner.scanNow()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.body.weight(.medium))
                        .frame(width: 26, height: 26)
                        .background(.quaternary.opacity(0.6), in: .circle)
                }
                .buttonStyle(.plain)
                .help("Scan now (⌘R)")
                .keyboardShortcut("r")
            }
        }
        .padding(12)
        .background(
            LinearGradient(
                colors: [Color(red: 0.16, green: 0.29, blue: 0.79).opacity(0.14), .clear],
                startPoint: .top, endPoint: .bottom
            )
        )
    }
}

private struct StatusPill: View {
    let isScanning: Bool
    let isConnected: Bool

    var body: some View {
        let (text, color): (String, Color) = !isConnected ? ("Offline", .gray)
            : isScanning ? ("Scanning", .blue) : ("Live", .green)
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .opacity(isScanning ? 0.5 : 1)
                .animation(isScanning ? .easeInOut(duration: 0.7).repeatForever() : .default, value: isScanning)
            Text(text)
        }
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(color.opacity(0.13), in: .capsule)
    }
}

private struct FooterView: View {
    @Environment(NetworkScanner.self) private var scanner
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    private let intervals: [(String, TimeInterval)] = [
        ("Manual only", 0), ("Every 30 seconds", 30), ("Every minute", 60),
        ("Every 5 minutes", 300), ("Every 15 minutes", 900),
    ]

    var body: some View {
        @Bindable var scanner = scanner
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(scanner.onlineCount) device\(scanner.onlineCount == 1 ? "" : "s") online")
                    .font(.caption.weight(.medium))
                Group {
                    if scanner.isScanning {
                        Text(scanner.phase)
                    } else if let date = scanner.lastScanDate {
                        Text("Updated \(date, format: .relative(presentation: .named))")
                    } else {
                        Text("Not scanned yet")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer()

            Menu {
                Picker("Auto Scan", selection: $scanner.autoScanInterval) {
                    ForEach(intervals, id: \.1) { Text($0.0).tag($0.1) }
                }
                Toggle("Show Offline Devices", isOn: $scanner.showOffline)
                Divider()
                Toggle("Launch at Login", isOn: $launchAtLogin)
                if let loginError { Text(loginError) }
                Divider()
                Button("About \(AppInfo.name)") { AppInfo.showAbout() }
                Text("Version \(AppInfo.version)")
            } label: {
                Image(systemName: "gearshape")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Settings")

            Button("Quit") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .onChange(of: launchAtLogin) { _, enabled in
            do {
                if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                loginError = nil
            } catch {
                loginError = "Launch at Login unavailable: \(error.localizedDescription)"
                launchAtLogin = SMAppService.mainApp.status == .enabled
            }
        }
    }
}
