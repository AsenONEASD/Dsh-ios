import Foundation

struct HostStore: Sendable {
    let fileURL: URL

    init(fileURL: URL = HostStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base
            .appendingPathComponent("dsh", isDirectory: true)
            .appendingPathComponent("hosts.json")
    }

    func load() throws -> [HostProfile] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode([HostProfile].self, from: data)
    }

    func save(_ hosts: [HostProfile]) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(hosts)
        try data.write(to: fileURL, options: .atomic)
    }
}
