import AppKit
import SwiftUI

@MainActor
enum AppInfo {
    static let name = "Network Scanner"

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    static var icon: NSImage {
        NSImage(named: "AppIcon") ?? NSApp.applicationIconImage ?? NSImage()
    }

    static func showAbout() {
        let credits = NSAttributedString(
            string: "Discovers devices on your local network using ARP, Bonjour, DNS and NetBIOS.\nVendor data: IEEE OUI registry via Wireshark.",
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: name,
            .applicationIcon: icon,
            .credits: credits,
        ])
    }
}

/// Monochrome radar glyph drawn as a template image so it adapts to light/dark menu bars.
@MainActor
enum MenuBarIcon {
    static let idle = make(scanning: false)
    static let scanning = make(scanning: true)

    private static func make(scanning: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let c = NSPoint(x: rect.midX, y: rect.midY)
            NSColor.black.set()

            for r in [7.5, 4.5] as [CGFloat] {
                let ring = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
                ring.lineWidth = 1.3
                ring.stroke()
            }

            if scanning {
                let wedge = NSBezierPath()
                wedge.move(to: c)
                wedge.appendArc(withCenter: c, radius: 7.5, startAngle: 40, endAngle: 105)
                wedge.close()
                NSColor.black.withAlphaComponent(0.55).setFill()
                wedge.fill()
                NSColor.black.set()
            }

            let hand = NSBezierPath()
            hand.move(to: c)
            hand.line(to: NSPoint(x: c.x + 7.5 * cos(.pi * 105 / 180), y: c.y + 7.5 * sin(.pi * 105 / 180)))
            hand.lineWidth = 1.6
            hand.lineCapStyle = .round
            hand.stroke()

            for (x, y, r) in [(c.x, c.y, 1.9), (c.x + 4.6, c.y + 4.6, 1.5), (c.x - 5.2, c.y - 3.3, 1.5)] as [(CGFloat, CGFloat, CGFloat)] {
                NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = AppInfo.name
        return image
    }
}
