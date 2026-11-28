# Network Scanner (macOS menu bar app)

A SwiftUI menu bar app that runs in the background, scans your local network/Wi‑Fi and lists every device it finds: name, IP address, MAC address, vendor, model, type, open ports, Bonjour services and latency.

## Features

- Lives only in the menu bar. It has no Dock icon (`LSUIElement`) and uses `MenuBarExtra` with `.window` style, so clicking the icon drops down a small panel.
- Scans automatically in the background (every 30 s, 1, 5 or 15 min, or manual only). It also rescans when the network changes (`NWPathMonitor`).
- Uses several discovery methods:
  - Parallel TCP probes with the Network framework (`NWConnection`).
  - The kernel ARP cache, read through `sysctl`. This finds devices that block every port and supplies their MAC addresses.
  - Multicast Bonjour browsing (`NWBrowser`) for friendly names such as "Yogesh's MacBook Pro" and models such as `Mac14,5`.
  - Unicast mDNS, reverse DNS and NetBIOS name lookups.
  - MAC vendor lookup from the IEEE registry (Wireshark `manuf`). It's downloaded once and cached for 30 days in `~/Library/Application Support/NetworkScanner`.
- Guesses the device type and flags the router, this Mac, offline devices and private (randomised) MAC addresses.
- Includes search, an expandable detail view and copy IP/MAC/hostname actions.
- Settings menu with an auto-scan interval, a show-offline toggle, Launch at Login (`SMAppService`), an About panel and the version number. A **Quit** button sits in the panel footer (⌘Q).
- Custom app icon (radar + device nodes) and a template menu-bar glyph that adapts to light/dark menu bars and shows a sweep while a scan runs.

## Requirements

- macOS 14 or later
- Xcode 16 or later (Swift 6)

## Build and run

```bash
./scripts/build-app.sh             # builds "build/Network Scanner.app" (ad-hoc signed)
open "build/Network Scanner.app"

./scripts/build-app.sh --dmg       # also creates build/NetworkScanner-<version>.dmg
./scripts/build-app.sh --install   # copies to /Applications and launches it
ARCHS=universal ./scripts/build-app.sh
swift scripts/icon/make-icon.swift Resources   # regenerate AppIcon.icns
```

You can also open `Package.swift` in Xcode and run the `NetworkScanner` scheme.

The first scan triggers macOS's **Local Network** permission prompt. Click **Allow**. If you denied it earlier, enable it in *System Settings › Privacy & Security › Local Network*.

### Headless scan (debugging)

```bash
swift run NetworkScanner --scan
```

## Project layout

```
Sources/NetworkScanner/
  App/        NetworkScannerApp (MenuBarExtra, entry point), CLIScan
  Models/     NetworkDevice, DeviceKind, NetworkInfo
  Scanner/    NetworkScanner (orchestration, @Observable), SystemNetwork (getifaddrs/sysctl ARP & routes),
              Prober (NWConnection TCP/UDP), BonjourDiscovery (NWBrowser), NameResolver (DNS/mDNS/NetBIOS),
              VendorDatabase (OUI lookup)
  Views/      MenuContentView, DeviceRowView
Resources/Info.plist
scripts/build-app.sh
```

## Notes

- Subnets larger than /22 are clamped to the /24 that contains this Mac.
- macOS keeps ARP entries for about 20 minutes, so a device that just left can still show as online for a short time.
- The app is **ad-hoc signed only** (no certificate). That's enough to run it on the Mac that built it. On other Macs, Gatekeeper blocks it the first time; right-click the app and choose **Open** (or run `xattr -dr com.apple.quarantine "/Applications/Network Scanner.app"`). Distributing it without that warning would need a Developer ID certificate and notarization.
