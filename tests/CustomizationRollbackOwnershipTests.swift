// SPDX-License-Identifier: GPL-3.0-only
import Foundation

@main enum CustomizationRollbackOwnershipTests {
    static let fm = FileManager.default
    static let cases = ["changed-existing", "changed-added", "deleted-existing",
                        "rollback-existing", "rollback-added", "successful-roundtrip"]

    static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw NSError(domain: "CustomizationRollbackOwnershipTests", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: message]) }
    }

    static func run(_ name: String, root: URL) throws {
        let files = root.appendingPathComponent("files")
        let first = files.appendingPathComponent("a/resource.bin")
        let second = files.appendingPathComponent("b/resource.bin")
        let secondDirectory = second.deletingLastPathComponent()
        let storage = root.appendingPathComponent("originals")
        try fm.createDirectory(at: first.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: secondDirectory, withIntermediateDirectories: true)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: secondDirectory.path) }
        let original = Data("original".utf8), replacement = Data("transaction output".utf8)
        let external = Data("newer external edit".utf8)
        let originallyAbsent = name == "changed-added" || name == "rollback-added"
        if !originallyAbsent { try original.write(to: first) }
        try original.write(to: second)
        var writes = 0
        let transaction = CustomizationFileTransaction(root: files, storage: storage, device: "test-device", beforeWrite: {
            writes += 1
            guard writes == 2, name != "successful-roundtrip" else { return }
            if name == "changed-existing" || name == "changed-added" {
                try external.write(to: first, options: .atomic)
            } else if name == "deleted-existing" {
                try fm.removeItem(at: first)
            }
            // Fail the real second atomic write, after the first write and the
            // independent edit. No writer function or I/O result is mocked.
            try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: secondDirectory.path)
        })
        var failure: Error?
        do { try transaction.replace(["a/resource.bin": replacement, "b/resource.bin": replacement]) }
        catch { failure = error }
        try require(writes == 2, "Both writes must be attempted before observing rollback")
        if name == "successful-roundtrip" {
            try require(failure == nil, "A normal transaction failed")
            try require(try Data(contentsOf: first) == replacement && Data(contentsOf: second) == replacement,
                        "Normal transaction output changed")
            try transaction.restore()
            try require(try Data(contentsOf: first) == original && Data(contentsOf: second) == original,
                        "Normal restoration changed")
            return
        }
        try require(failure != nil, "The read-only directory must reject the real atomic write")
        try require(try Data(contentsOf: second) == original, "The failed second write changed its original")
        try require(fm.fileExists(atPath: storage.appendingPathComponent("Originals.plist").path),
                    "Originals were lost after rollback")
        switch name {
        case "changed-existing", "changed-added":
            let exists = fm.fileExists(atPath: first.path)
            let retained = exists ? try Data(contentsOf: first) : nil
            FileHandle.standardError.write(Data("external bytes retained=\(retained == external), exists=\(exists)\n".utf8))
            try require(retained == external, "Rollback overwrote or deleted a newer external edit")
        case "deleted-existing":
            try require(!fm.fileExists(atPath: first.path), "Rollback recreated a file removed by another writer")
        case "rollback-existing":
            try require(try Data(contentsOf: first) == original, "An owned transaction output was not rolled back")
        case "rollback-added":
            try require(!fm.fileExists(atPath: first.path), "Rollback retained an added transaction output")
        default:
            throw NSError(domain: "CustomizationRollbackOwnershipTests", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Unknown case: \(name)"])
        }
    }

    static func main() throws {
        let selected = CommandLine.arguments.count > 1 ? [CommandLine.arguments[1]] : cases
        for name in selected {
            let root = fm.temporaryDirectory.appendingPathComponent("GX-RollbackOwner-\(UUID().uuidString)")
            defer { try? fm.removeItem(at: root) }
            try run(name, root: root)
            print("PASS \(name)")
        }
    }
}
