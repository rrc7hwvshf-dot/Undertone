import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

public enum StorageError: LocalizedError, Equatable {
    case notFound(String), unreadable(String), writeFailed(String)
    public var errorDescription: String? {
        switch self {
        case .notFound(let s): return "\(s) couldn't be found."
        case .unreadable(let s): return "\(s) couldn't be read, and neither could its backup."
        case .writeFailed(let s): return "Couldn't save \(s). Check that your iPhone has free space."
        }
    }
}

/// Writes that either happen completely or not at all, with the previous copy kept beside the new one.
public enum AtomicFile {
    public static func backupURL(_ url: URL) -> URL { url.appendingPathExtension("bak") }

    public static func write(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString.prefix(8)).tmp")
        guard fm.createFile(atPath: tmp.path, contents: nil) else { throw StorageError.writeFailed(url.lastPathComponent) }
        do {
            let handle = try FileHandle(forWritingTo: tmp)
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
            // Keep the current copy as a backup through a hard link, so the live file never disappears.
            if fm.fileExists(atPath: url.path) {
                let bak = backupURL(url)
                try? fm.removeItem(at: bak)
                if (try? fm.linkItem(at: url, to: bak)) == nil { try? fm.copyItem(at: url, to: bak) }
            }
            guard rename(tmp.path, url.path) == 0 else { throw StorageError.writeFailed(url.lastPathComponent) }
        } catch {
            try? fm.removeItem(at: tmp)
            if let e = error as? StorageError { throw e }
            throw StorageError.writeFailed(url.lastPathComponent)
        }
    }

    /// Reads and validates a file, falling back to its backup. `usedBackup` reports which one it was.
    public static func read<T>(_ url: URL, _ parse: (Data) throws -> T) throws -> (value: T, usedBackup: Bool) {
        if let d = try? Data(contentsOf: url), let v = try? parse(d) { return (v, false) }
        if let d = try? Data(contentsOf: backupURL(url)), let v = try? parse(d) { return (v, true) }
        let exists = FileManager.default.fileExists(atPath: url.path)
        throw exists ? StorageError.unreadable(url.lastPathComponent) : StorageError.notFound(url.lastPathComponent)
    }

    public static func parseText(_ d: Data) throws -> String {
        guard let s = String(data: d, encoding: .utf8) else { throw StorageError.unreadable("text") }
        return s
    }

    /// Removes half-written temporary files left by a crash.
    public static func sweep(_ directory: URL) {
        let items = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for f in items where f.pathExtension == "tmp" { try? FileManager.default.removeItem(at: f) }
    }
}

public enum StableHash {
    /// FNV-1a. Stable between launches, unlike Swift's Hasher.
    public static func of(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }
}
