import AppKit
import SwiftUI

@main
enum Launcher {
    static func main() {
        if CommandLine.arguments.contains("--scan") {
            NetworkScannerApp.raiseFileDescriptorLimit()
            CLIScan.run()
        } else {
            NetworkScannerApp.main()
        }
    }
}

struct NetworkScannerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var scanner: NetworkScanner

    init() {
        Self.raiseFileDescriptorLimit()
        _scanner = State(initialValue: NetworkScanner())
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContentView()
                .environment(scanner)
        } label: {
            Image(nsImage: scanner.isScanning ? MenuBarIcon.scanning : MenuBarIcon.idle)
                .accessibilityLabel(AppInfo.name)
        }
        .menuBarExtraStyle(.window)
    }

    /// Parallel probing opens hundreds of sockets; the default soft limit is 256.
    static func raiseFileDescriptorLimit() {
        var limit = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &limit) == 0 else { return }
        limit.rlim_cur = min(4096, limit.rlim_max)
        setrlimit(RLIMIT_NOFILE, &limit)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu-bar only: no Dock icon, no main window (also declared via LSUIElement).
        NSApp.setActivationPolicy(.accessory)
    }
}
