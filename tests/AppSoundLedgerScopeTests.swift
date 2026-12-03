// SPDX-License-Identifier: GPL-3.0-only
import Foundation

@main enum AppSoundLedgerScopeTests {
    static let fm = FileManager.default
    static let filename = "notice.wav"
    static let relative = "Library/Sounds/" + filename
    static let cases = ["group-selection", "group-restore", "group-backup-keeps-ledger",
                        "main-fallback", "main-marker", "group-backup-only", "unowned-main"]

    static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw NSError(domain: "AppSoundLedgerScopeTests", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: message]) }
    }

    static func wav(frequency: Double) -> Data {
        let rate = 16_000, frames = 4_000, bytes = frames * 2
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: value.utf8) }
        func u32(_ value: Int) { var n = UInt32(value).littleEndian; withUnsafeBytes(of: &n) { data.append(contentsOf: $0) } }
        func u16(_ value: Int) { var n = UInt16(value).littleEndian; withUnsafeBytes(of: &n) { data.append(contentsOf: $0) } }
        text("RIFF"); u32(bytes + 36); text("WAVEfmt "); u32(16); u16(1); u16(1)
        u32(rate); u32(rate * 2); u16(2); u16(16); text("data"); u32(bytes)
        for frame in 0..<frames {
            var sample = Int16(sin(Double(frame) * frequency * 2 * .pi / Double(rate)) * 15_000).littleEndian
            withUnsafeBytes(of: &sample) { data.append(contentsOf: $0) }
        }
        return data
    }

    static func selection(_ store: AppSoundStore, app: LaunchArtworkApp, group: Bool) async throws -> AppSoundSelection {
        let scan = try await store.scan(app)
        guard let entry = scan.files.first(where: { $0.path == relative && ($0.group != nil) == group }) else {
            throw NSError(domain: "AppSoundLedgerScopeTests", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Missing fixture sound"])
        }
        return try await store.select(entry, app: app)
    }

    static func run(_ name: String, root: URL) async throws {
        let app = LaunchArtworkApp(id: "test.audio.scope", name: "Test Audio")
        let container = root.appendingPathComponent("App")
        let group = root.appendingPathComponent("Group")
        let mainFile = container.appendingPathComponent(relative)
        let groupFile = group.appendingPathComponent(relative)
        try fm.createDirectory(at: mainFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: groupFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = wav(frequency: 440), replacement = wav(frequency: 880)
        try original.write(to: groupFile)
        let store = AppSoundStore(storage: root.appendingPathComponent("Storage"), device: "test-device",
            resolver: { _ in container }, groupResolver: { _, identifier in
                guard identifier == "group.test.audio" else { throw CocoaError(.fileReadNoSuchFile) }
                return group
            }, groupInventory: { _ in ["group.test.audio"] })
        let hasOverride = name != "group-backup-only" && name != "unowned-main"
        if hasOverride { try await store.createNamed(filename, data: replacement, app: app) }

        switch name {
        case "group-selection":
            let selected = try await selection(store, app: app, group: true)
            try require(!selected.canRestore, "The app-data ledger offered restore for an unrelated App Group sound")
        case "group-restore":
            let selected = try await selection(store, app: app, group: true)
            var rejected = false
            do { try await store.restore(selected, app: app) } catch { rejected = true }
            let groupExists = fm.fileExists(atPath: groupFile.path)
            print("group restore rejected=\(rejected), group file exists=\(groupExists)")
            try require(rejected && groupExists, "Restoring an unowned App Group sound removed its original file")
            try require(try Data(contentsOf: groupFile) == original, "App Group original bytes changed")
            try require(try Data(contentsOf: mainFile) == replacement, "App-data override changed")
        case "group-backup-keeps-ledger", "group-backup-only":
            let selected = try await selection(store, app: app, group: true)
            try await store.apply(replacement, selection: selected, app: app)
            let edited = try await selection(store, app: app, group: true)
            try require(edited.canRestore, "A verified App Group backup was not restorable")
            try await store.restore(edited, app: app)
            try require(try Data(contentsOf: groupFile) == original, "Verified App Group original was not restored")
            if hasOverride {
                // App updates can drop the sibling marker; the app-data ledger
                // remains the documented fallback for this named override.
                try fm.removeItem(at: mainFile.appendingPathExtension("bak"))
                let main = try await selection(store, app: app, group: false)
                try require(main.canRestore, "App Group restore cleared the app-data override's ledger")
                try await store.restore(main, app: app)
                try require(!fm.fileExists(atPath: mainFile.path), "App-data fallback failed after App Group restore")
            }
        case "main-fallback", "main-marker":
            if name == "main-fallback" { try fm.removeItem(at: mainFile.appendingPathExtension("bak")) }
            let selected = try await selection(store, app: app, group: false)
            try require(selected.canRestore, "The app-data named override was not restorable")
            try await store.restore(selected, app: app)
            try require(!fm.fileExists(atPath: mainFile.path), "The app-data named override was not removed")
            try require(try Data(contentsOf: groupFile) == original, "App-data restore touched the App Group sound")
        case "unowned-main":
            try original.write(to: mainFile)
            let selected = try await selection(store, app: app, group: false)
            try require(!selected.canRestore, "An unowned app-data sound was made restorable")
            var rejected = false
            do { try await store.restore(selected, app: app) } catch { rejected = true }
            try require(rejected && fm.fileExists(atPath: mainFile.path), "An unowned app-data sound was removed")
            try require(try Data(contentsOf: mainFile) == original, "Unowned app-data original changed")
        default:
            throw NSError(domain: "AppSoundLedgerScopeTests", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "Unknown case: \(name)"])
        }
    }

    static func main() async throws {
        let selected = CommandLine.arguments.count > 1 ? [CommandLine.arguments[1]] : cases
        for name in selected {
            let root = fm.temporaryDirectory.appendingPathComponent("GX-AudioScope-\(UUID().uuidString)")
            defer { try? fm.removeItem(at: root) }
            try await run(name, root: root)
            print("PASS \(name)")
        }
    }
}
