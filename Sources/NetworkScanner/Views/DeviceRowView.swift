import AppKit
import SwiftUI

struct DeviceRowView: View {
    let device: NetworkDevice
    let isExpanded: Bool
    let onTap: () -> Void

    @State private var isHovering = false

    private var tint: Color {
        guard device.isOnline else { return .gray }
        return switch device.kind {
        case .router: .orange
        case .thisMac: .blue
        case .mac, .iPhone, .iPad, .watch: .indigo
        case .tv, .speaker: .purple
        case .printer, .nas: .teal
        case .iot, .camera: .green
        case .computer, .phone: .cyan
        case .unknown: .gray
        }
    }

    private var subtitle: String {
        var parts = [device.kind.label]
        if let vendor = device.vendor { parts.append(vendor) } else if device.hasPrivateMAC { parts.append("Private MAC") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: device.kind.symbol)
                    .font(.system(size: 15))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(tint.opacity(0.15), in: .circle)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(device.displayName)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if device.isCurrentDevice { Badge(text: "This Mac", color: .blue) }
                        if device.isGateway { Badge(text: "Router", color: .orange) }
                        if !device.isOnline { Badge(text: "Offline", color: .gray) }
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(device.ipAddress)
                        .font(.callout.monospacedDigit())
                        .textSelection(.enabled)
                    if let ms = device.latencyMs {
                        Text("\(ms, format: .number.precision(.fractionLength(0))) ms")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(.rect)
            .onTapGesture(perform: onTap)

            if isExpanded {
                DeviceDetailView(device: device)
                    .padding(.leading, 48)
                    .padding([.trailing, .bottom], 10)
                    .transition(.opacity)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isExpanded ? Color.primary.opacity(0.07) : isHovering ? Color.primary.opacity(0.04) : .clear)
        )
        .opacity(device.isOnline ? 1 : 0.6)
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Copy IP Address") { copy(device.ipAddress) }
            if let mac = device.macAddress { Button("Copy MAC Address") { copy(mac) } }
            if let host = device.mdnsName ?? device.hostname { Button("Copy Hostname") { copy(host) } }
        }
    }
}

private struct DeviceDetailView: View {
    let device: NetworkDevice

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 4) {
            row("IP Address", device.ipAddress)
            row("MAC Address", device.macAddress.map { device.hasPrivateMAC ? "\($0) (private)" : $0 })
            row("Vendor", device.vendor)
            row("Model", device.model)
            row("Bonjour Name", device.mdnsName.map { "\($0).local" })
            row("DNS Name", device.hostname)
            row("NetBIOS Name", device.netbiosName)
            row("Open Ports", device.openPorts.isEmpty ? nil : device.openPorts.map(portLabel).joined(separator: ", "))
            row("Services", device.services.isEmpty ? nil : device.services.map(serviceLabel).joined(separator: ", "))
            row("Latency", device.latencyMs.map { String(format: "%.1f ms", $0) })
            row("First Seen", device.firstSeen.formatted(date: .omitted, time: .shortened))
            row("Last Seen", device.lastSeen.formatted(.relative(presentation: .named)))
        }
        .font(.caption)
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            GridRow {
                Text(label)
                    .foregroundStyle(.secondary)
                    .gridColumnAlignment(.trailing)
                Text(value)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func portLabel(_ port: UInt16) -> String {
        let names: [UInt16: String] = [
            22: "SSH", 80: "HTTP", 443: "HTTPS", 445: "SMB", 554: "RTSP",
            7000: "AirPlay", 8080: "HTTP-alt", 9100: "Printer", 62078: "iOS sync",
        ]
        return names[port].map { "\(port) (\($0))" } ?? "\(port)"
    }

    private func serviceLabel(_ type: String) -> String {
        type.split(separator: ".").first.map { String($0.dropFirst()) } ?? type
    }
}

private struct Badge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: .capsule)
    }
}

private func copy(_ string: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(string, forType: .string)
}
