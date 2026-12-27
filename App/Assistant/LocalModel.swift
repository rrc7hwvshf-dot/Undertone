import CryptoKit
import Foundation
import SwiftUI
import UndertoneCore

/// An open-weight model that can be downloaded to the phone.
struct LocalModelInfo: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    let license: String
    let context: Int

    static let all = [
        LocalModelInfo(id: "mlx-community/Qwen3.5-2B-4bit", name: "Qwen 3.5 2B", detail: "Lighter and faster. The safe choice on iPhone 16 Pro.", license: "Apache 2.0", context: 8192),
        LocalModelInfo(id: "mlx-community/Qwen3.5-4B-MLX-4bit", name: "Qwen 3.5 4B", detail: "Better prose, but uses about 3 GB of memory. iOS may close Undertone if other apps are busy.", license: "Apache 2.0", context: 8192),
    ]
}

/// Downloads, checks, loads and removes optional models. The only part of Undertone that uses the network,
/// and it only ever downloads: nothing you write is sent anywhere.
@Observable @MainActor
final class LocalModelStore {
    enum State: Equatable { case absent, downloading(Double), installed(bytes: Int), failed(String) }

    /// False in the standard build, which leaves the model runtime out.
    #if canImport(MLXLLM)
    static let isSupported = true
    #else
    static let isSupported = false
    #endif

    private(set) var states: [String: State] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?
    private let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Models")

    init() { for m in LocalModelInfo.all { states[m.id] = check(m) } }

    var active: LocalModelInfo? {
        LocalModelInfo.all.first { if case .installed = states[$0.id] { return true } else { return false } }
    }
    var isReady: Bool { Self.isSupported && active != nil }
    var activeName: String { active?.name ?? "" }

    private func directory(_ m: LocalModelInfo) -> URL { folder.appendingPathComponent(m.id.replacingOccurrences(of: "/", with: "--")) }

    private func check(_ m: LocalModelInfo) -> State {
        let marker = directory(m).appendingPathComponent(".complete")
        guard let s = try? String(contentsOf: marker, encoding: .utf8), let n = Int(s) else { return .absent }
        return .installed(bytes: n)
    }

    private struct RepoInfo: Decodable { let sha: String }
    private struct RepoFile: Decodable {
        struct LFS: Decodable { let oid: String }
        let type: String; let path: String; let size: Int; let lfs: LFS?
    }

    /// The download size, asked from the server so the number shown is the real one.
    func size(of m: LocalModelInfo) async -> Int? { try? await files(m).files.reduce(0) { $0 + $1.size } }

    private func files(_ m: LocalModelInfo) async throws -> (revision: String, files: [RepoFile]) {
        func get<T: Decodable>(_ path: String) async throws -> T {
            let (data, response) = try await URLSession.shared.data(from: URL(string: "https://huggingface.co/api/models/\(m.id)\(path)")!)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ModelError.failed("The model couldn’t be found on Hugging Face.") }
            return try JSONDecoder().decode(T.self, from: data)
        }
        let info: RepoInfo = try await get("")
        let all: [RepoFile] = try await get("/tree/\(info.sha)?recursive=true")
        let wanted = all.filter { f in
            f.type == "file" && !f.path.contains("/") && ["json", "safetensors", "txt", "jinja", "model"].contains((f.path as NSString).pathExtension)
        }
        return (info.sha, wanted)
    }

    func download(_ m: LocalModelInfo) {
        guard Self.isSupported, task == nil else { return }
        states[m.id] = .downloading(0)
        let directory = directory(m)
        task = Task { [weak self] in
            do {
                guard let self else { return }
                let (revision, list) = try await self.files(m)
                let total = list.reduce(0) { $0 + $1.size }
                let free = try FileManager.default.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? 0
                guard free > Int64(total) + 1_000_000_000 else { throw ModelError.failed("This needs \(Format.bytes(total)), plus 1 GB to spare. Free some space first.") }
                var dir = directory
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                // Models can be downloaded again, so they stay out of the iPhone's backup.
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try dir.setResourceValues(values)
                var done = 0
                for f in list {
                    try Task.checkCancellation()
                    let target = dir.appendingPathComponent(f.path)
                    let have = (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
                    if have != f.size {
                        let base = done
                        let url = URL(string: "https://huggingface.co/\(m.id)/resolve/\(revision)/\(f.path)")!
                        let tmp = try await FileDownload.run(url) { bytes in
                            Task { @MainActor in
                                if case .downloading = self.states[m.id] { self.states[m.id] = .downloading(Double(base + Int(bytes)) / Double(max(1, total))) }
                            }
                        }
                        defer { try? FileManager.default.removeItem(at: tmp) }
                        if let expected = f.lfs?.oid {
                            let actual = try await Task.detached { try Self.sha256(tmp) }.value
                            guard actual == expected else { throw ModelError.failed("The download was damaged. Try again.") }
                        }
                        try? FileManager.default.removeItem(at: target)
                        try FileManager.default.moveItem(at: tmp, to: target)
                    }
                    done += f.size
                }
                try Data("\(total)".utf8).write(to: dir.appendingPathComponent(".complete"))
                self.states[m.id] = .installed(bytes: total)
                Haptic.success()
            } catch {
                let cancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
                self?.states[m.id] = cancelled ? .absent : .failed(error.localizedDescription)
            }
            self?.task = nil
        }
    }

    func cancelDownload() { task?.cancel() }

    func remove(_ m: LocalModelInfo) {
        unload()
        try? FileManager.default.removeItem(at: directory(m))
        states[m.id] = .absent
    }

    nonisolated private static func sha256(_ url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hash = SHA256()
        while let d = try h.read(upToCount: 4 << 20), !d.isEmpty { hash.update(data: d) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    #if canImport(MLXLLM)
    func model() -> (any TextModel)? { active.map { MLXModel(info: $0, directory: directory($0)) } }
    func unload() { Task { await MLXRuntime.shared.unload() } }
    #else
    func model() -> (any TextModel)? { nil }
    func unload() {}
    #endif
}

/// One file download with progress, as an async call.
private final class FileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<URL, Error>?
    private let progress: @Sendable (Int64) -> Void
    private init(_ progress: @escaping @Sendable (Int64) -> Void) { self.progress = progress }

    static func run(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let delegate = FileDownload(progress)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                delegate.continuation = c
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) { progress(totalBytesWritten) }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // iOS deletes `location` when this returns, so move it first.
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            if let code = (downloadTask.response as? HTTPURLResponse)?.statusCode, code != 200 { throw ModelError.failed("The server answered with error \(code).") }
            try FileManager.default.moveItem(at: location, to: keep)
            continuation?.resume(returning: keep)
        } catch { continuation?.resume(throwing: error) }
        continuation = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { continuation?.resume(throwing: error); continuation = nil }
    }
}
