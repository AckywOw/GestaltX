// SPDX-License-Identifier: GPL-3.0-only
import Foundation

@main enum EmptyCustomizationFileTests {
    static let fm = FileManager.default
    static let cases = ["empty-read", "nonempty-read", "empty-tree", "empty-original",
                        "empty-replacement", "empty-added", "empty-rollback", "missing",
                        "directory", "symlink", "oversize"]

    static func require(_ condition: @autoclosure () throws -> Bool, _ reason: String) throws {
        if try !condition() { throw NSError(domain: "EmptyCustomizationFileTests", code: 1,
                                           userInfo: [NSLocalizedDescriptionKey: reason]) }
    }

    static func rejects(_ body: () throws -> Void) throws {
        do { try body() } catch { return }
        throw NSError(domain: "EmptyCustomizationFileTests", code: 2,
                      userInfo: [NSLocalizedDescriptionKey: "Invalid file was accepted"])
    }

    static func run(_ name: String, root: URL) throws {
        let files = root.appendingPathComponent("files")
        try fm.createDirectory(at: files, withIntermediateDirectories: true)
        let target = files.appendingPathComponent("resource.bin")
        let original = Data("original resource".utf8)
        let replacement = Data("replacement resource".utf8)
        let transaction = CustomizationFileTransaction(root: files,
            storage: root.appendingPathComponent("journal"), device: "test-device")

        switch name {
        case "empty-read":
            try Data().write(to: target)
            try require(try CustomizationFiles.read(target).isEmpty, "An existing empty file must be readable")
        case "nonempty-read":
            try original.write(to: target)
            try require(try CustomizationFiles.read(target) == original, "Nonempty bytes changed")
        case "empty-tree":
            try Data().write(to: target)
            try original.write(to: files.appendingPathComponent("other.bin"))
            let tree = try CustomizationFiles.tree(files)
            try require(tree == ["resource.bin": CustomizationFiles.digest(Data()),
                                 "other.bin": CustomizationFiles.digest(original)],
                        "An empty resource must remain part of the verified tree")
        case "empty-original":
            try Data().write(to: target)
            try transaction.replace(["resource.bin": replacement, "added.bin": replacement])
            try require(try Data(contentsOf: target) == replacement, "Replacement did not reach the file")
            let reopened = CustomizationFileTransaction(root: files,
                storage: root.appendingPathComponent("journal"), device: "test-device")
            try reopened.restore()
            try require(fm.fileExists(atPath: target.path), "An originally empty file was deleted")
            try require(try Data(contentsOf: target).isEmpty, "An empty original was not restored")
            try require(!fm.fileExists(atPath: files.appendingPathComponent("added.bin").path),
                        "An originally absent file was retained")
            try require(!reopened.hasChanges, "A restored empty original is still marked as changed")
        case "empty-replacement":
            try original.write(to: target)
            try transaction.replace(["resource.bin": Data()])
            try require(try Data(contentsOf: target).isEmpty, "An empty replacement was not written")
            try require(transaction.hasChanges, "An empty replacement was not marked as changed")
            try transaction.restore()
            try require(try Data(contentsOf: target) == original, "Nonempty original was not restored")
        case "empty-added":
            try transaction.replace(["resource.bin": Data()])
            try require(fm.fileExists(atPath: target.path), "An empty added file was not created")
            try require(try Data(contentsOf: target).isEmpty, "An empty added file contains bytes")
            try transaction.restore()
            try require(!fm.fileExists(atPath: target.path), "An originally absent empty file was not removed")
        case "empty-rollback":
            try Data().write(to: target)
            var writes = 0
            let interrupted = CustomizationFileTransaction(root: files,
                storage: root.appendingPathComponent("interrupted"), device: "test-device", beforeWrite: {
                    writes += 1
                    if writes == 2 { throw CocoaError(.fileWriteUnknown) }
                })
            try rejects { try interrupted.replace(["resource.bin": replacement, "second.bin": replacement]) }
            try require(writes == 2, "The fixture must interrupt the second write")
            try require(fm.fileExists(atPath: target.path), "Rollback removed an originally empty file")
            try require(try Data(contentsOf: target).isEmpty, "Rollback did not restore the empty original")
            try require(!fm.fileExists(atPath: files.appendingPathComponent("second.bin").path),
                        "Rollback left the originally absent file")
        case "missing":
            try rejects { _ = try CustomizationFiles.read(target) }
        case "directory":
            try rejects { _ = try CustomizationFiles.read(files) }
        case "symlink":
            let outside = root.appendingPathComponent("outside.bin")
            try Data().write(to: outside)
            try fm.createSymbolicLink(at: target, withDestinationURL: outside)
            try rejects { _ = try CustomizationFiles.read(target) }
            try require(try Data(contentsOf: outside).isEmpty, "A symbolic link target changed")
        case "oversize":
            try Data().write(to: target)
            let handle = try FileHandle(forWritingTo: target)
            defer { try? handle.close() }
            try handle.truncate(atOffset: UInt64(CustomizationFiles.maximumFile + 1))
            try rejects { _ = try CustomizationFiles.read(target) }
        default:
            throw NSError(domain: "EmptyCustomizationFileTests", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "Unknown case: \(name)"])
        }
    }

    static func main() throws {
        let selected = CommandLine.arguments.count > 1 ? [CommandLine.arguments[1]] : cases
        for name in selected {
            let root = fm.temporaryDirectory.appendingPathComponent("GX-EmptyFile-\(UUID().uuidString)")
            defer { try? fm.removeItem(at: root) }
            try run(name, root: root)
            print("PASS \(name)")
        }
    }
}
