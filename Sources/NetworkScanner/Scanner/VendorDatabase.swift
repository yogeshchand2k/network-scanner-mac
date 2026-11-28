import Foundation

/// MAC prefix → manufacturer lookup backed by the Wireshark `manuf` file (IEEE registry),
/// downloaded on demand and cached in Application Support for 30 days.
actor VendorDatabase {
    static let shared = VendorDatabase()

    private static let sourceURL = URL(string: "https://www.wireshark.org/download/automated/data/manuf")!
    private static let maxAge: TimeInterval = 30 * 24 * 3600
    private static let maxDownloadBytes = 20 * 1024 * 1024

    private var table: [String: String] = [:]
    private var loadTask: Task<Void, Never>?

    private var cacheURL: URL {
        let dir = URL.applicationSupportDirectory.appending(path: "NetworkScanner", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "manuf.txt")
    }

    func vendor(for mac: String) async -> String? {
        await ensureLoaded()
        let hex = mac.replacingOccurrences(of: ":", with: "").uppercased()
        for length in [9, 7, 6] where hex.count >= length {
            if let v = table[String(hex.prefix(length))] { return v }
        }
        return nil
    }

    private func ensureLoaded() async {
        if loadTask == nil {
            loadTask = Task { await self.load() }
        }
        await loadTask?.value
    }

    private func load() async {
        let url = cacheURL
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let age = (attrs?[.modificationDate] as? Date).map { Date().timeIntervalSince($0) } ?? .infinity

        if age > Self.maxAge, let fresh = await download() {
            try? fresh.write(to: url, options: .atomic)
            table = Self.parse(fresh)
            return
        }
        if let cached = try? Data(contentsOf: url) {
            table = Self.parse(cached)
        }
    }

    private func download() async -> Data? {
        var request = URLRequest(url: Self.sourceURL, timeoutInterval: 30)
        request.setValue("NetworkScanner/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              data.count < Self.maxDownloadBytes else { return nil }
        return data
    }

    /// Lines look like `00:03:93<TAB>Apple<TAB>Apple, Inc.` or `00:1B:C5:00:00/36<TAB>Short<TAB>Long`.
    private static func parse(_ data: Data) -> [String: String] {
        var result: [String: String] = [:]
        let text = String(decoding: data, as: UTF8.self)
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: true)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard cols.count >= 2 else { continue }
            let parts = cols[0].split(separator: "/")
            let hex = parts[0].replacingOccurrences(of: ":", with: "").uppercased()
            let bits = parts.count > 1 ? Int(parts[1]) ?? 24 : 24
            let key = String(hex.prefix(bits / 4))
            guard key.count >= 6 else { continue }
            result[key] = cols.count >= 3 ? cols[2] : cols[1]
        }
        return result
    }
}
