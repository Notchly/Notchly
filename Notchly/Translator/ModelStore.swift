import Combine
import CryptoKit
import Darwin
import Foundation

@MainActor
final class ModelStore: ObservableObject {
    nonisolated enum State: Equatable, Sendable {
        case notInstalled
        case downloading(received: Int64)
        case verifying
        case installed
        case uninstalling
        case failed(String)
    }

    let manifest: ModelManifest
    @Published private(set) var state: State = .notInstalled
    private(set) var hasFiles = false
    private(set) var diskBytes: Int64 = 0
    var installed: Bool { state == .installed }

    private let files: ModelFiles
    private let download: ModelDownload.Transfer
    private let supportsInstall: Bool
    private var activeID: UUID?
    private var operation: Task<Void, Never>?
    private var verified: ModelFiles.Stamp?
    private var installationID = UUID()

    nonisolated static var nativeBuild: Bool {
        #if arch(arm64)
        true
        #else
        false
        #endif
    }

    init(root: URL = URL.applicationSupportDirectory.appending(path: "Notchly/Models", directoryHint: .isDirectory),
         manifest: ModelManifest = .hyMT3, supportsInstall: Bool = ModelStore.nativeBuild,
         download: @escaping ModelDownload.Transfer = { try await ModelDownload.fetch($0, to: $1, progress: $2) },
         capacity: @escaping ModelFiles.Capacity = { try ModelFiles.availableBytes($0) },
         remove: @escaping ModelFiles.Remove = { try FileManager.default.removeItem(at: $0) }) {
        self.manifest = manifest
        self.supportsInstall = supportsInstall
        self.download = download
        files = ModelFiles(root: root, manifest: manifest, capacity: capacity, remove: remove)
        // Inspect only metadata at launch. Never open the GGUF until a request needs it.
        do {
            let interrupted = try files.cleanInterruptedTransfers()
            try refreshInventory()
            if let stamp = try files.currentStamp() {
                state = stamp.size == manifest.bytes ? .installed : .failed(ModelFileError.size.message)
            } else if hasFiles {
                state = .failed(ModelFileError.incompatible.message)
            } else if interrupted {
                state = .failed(ModelFileError.interrupted.message)
            }
        } catch {
            fail(error)
        }
    }

    deinit { operation?.cancel() }

    func install() {
        guard activeID == nil, !installed, state != .uninstalling else { return }
        guard supportsInstall else { state = .failed(ModelFileError.architecture.message); return }
        let id = UUID()
        let previous = operation
        activeID = id
        state = .downloading(received: 0)
        operation = Task { [weak self] in
            // A retry never shares staging files or delegate state with its predecessor.
            await previous?.value
            guard let self, activeID == id, !Task.isCancelled else { return }
            await performInstall(id)
        }
    }

    private func performInstall(_ id: UUID) async {
        defer {
            if activeID == id {
                activeID = nil
                operation = nil
            }
        }
        let stage = files.stage(id)
        defer { try? files.removeStage(id) }
        do {
            try await files.prepare(id)
            try Task.checkCancellation()
            try await download(manifest, stage) { [weak self] count in
                Task { @MainActor [weak self] in
                    guard let self, self.activeID == id, case .downloading(let old) = self.state,
                          count > old, count <= self.manifest.bytes else { return }
                    self.state = .downloading(received: count)
                }
            }
            guard activeID == id, !Task.isCancelled else { return }
            state = .verifying
            let stamp = try await files.verify(stage)
            // Cancellation and activation share the main actor. No suspension between
            // checking the transfer identity and atomically publishing the verified file.
            guard activeID == id, !Task.isCancelled else { return }
            verified = try files.activate(stage, matching: stamp)
            installationID = UUID()
            hasFiles = true
            diskBytes = manifest.bytes
            try? refreshInventory()
            state = .installed
        } catch {
            guard activeID == id, !Task.isCancelled else { return }
            try? files.removeStage(id)
            fail(error)
        }
    }

    func cancel() {
        guard let id = activeID else { return }
        activeID = nil
        operation?.cancel()
        do {
            try files.removeStage(id)
            try refreshInventory()
            state = hasFiles ? .failed(ModelFileError.interrupted.message) : .notInstalled
        } catch { fail(error) }
    }

    func shutdown() { cancel() }

    func uninstall() async {
        guard state != .uninstalling else { return }
        activeID = nil
        installationID = UUID()
        verified = nil
        operation?.cancel()
        state = .uninstalling
        await operation?.value
        operation = nil
        do {
            try await files.erase()
            try refreshInventory()
            guard !hasFiles else { throw ModelFileError.removal }
            state = .notInstalled
        } catch {
            fail(ModelFileError.removal)
        }
    }

    /// The first use after launch checks the full digest. Subsequent requests reuse
    /// that check only while device, inode, length, modification and change time agree.
    func verifiedModelURL() async throws -> URL {
        guard installed else { throw ModelFileError.incompatible }
        let id = installationID
        do {
            try Task.checkCancellation()
            guard let stamp = try files.currentStamp() else { throw ModelFileError.storage }
            if stamp != verified {
                let fresh = try await files.verify(files.model)
                try Task.checkCancellation()
                guard installationID == id, installed else { throw CancellationError() }
                guard try files.currentStamp() == fresh else { throw ModelFileError.changed }
                verified = fresh
            }
            return files.model
        } catch {
            guard id == installationID, !Task.isCancelled, !(error is CancellationError) else {
                throw CancellationError()
            }
            fail(error)
            throw (error as? ModelFileError ?? .storage)
        }
    }

    private func refreshInventory() throws {
        let inventory = try files.inventory()
        diskBytes = inventory.bytes
        hasFiles = inventory.present
    }

    private func fail(_ error: Error) {
        do { try refreshInventory() }
        catch { hasFiles = true }
        state = .failed((error as? ModelFileError ?? .storage).message)
    }
}

/// All paths are derived from the bundled manifest. Each published revision has
/// its own directory, so an unavailable update cannot damage a working revision.
nonisolated struct ModelFiles: Sendable {
    typealias Capacity = @Sendable (URL) throws -> Int64
    typealias Remove = @Sendable (URL) throws -> Void
    let root: URL
    let manifest: ModelManifest
    let capacity: Capacity
    let remove: Remove
    private var folder: URL { root.appending(path: manifest.id, directoryHint: .isDirectory) }
    private var revision: URL { folder.appending(path: manifest.revision, directoryHint: .isDirectory) }
    var model: URL { revision.appending(path: manifest.filename) }

    private func temporaryDirectory(_ id: UUID) -> URL {
        folder.appending(path: ".install-\(id.uuidString)", directoryHint: .isDirectory)
    }

    func stage(_ id: UUID) -> URL { temporaryDirectory(id).appending(path: manifest.filename) }

    static func availableBytes(_ url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let available = values.volumeAvailableCapacityForImportantUsage { return available }
        if let available = values.volumeAvailableCapacity { return Int64(available) }
        throw ModelFileError.storage
    }

    struct Stamp: Equatable, Sendable {
        let size: Int64
        let device: dev_t
        let inode: ino_t
        let modifiedSeconds: Int
        let modifiedNanos: Int
        let changedSeconds: Int
        let changedNanos: Int

        init(_ value: stat) throws {
            guard value.st_mode & S_IFMT == S_IFREG else { throw ModelFileError.storage }
            size = value.st_size
            device = value.st_dev
            inode = value.st_ino
            modifiedSeconds = value.st_mtimespec.tv_sec
            modifiedNanos = value.st_mtimespec.tv_nsec
            changedSeconds = value.st_ctimespec.tv_sec
            changedNanos = value.st_ctimespec.tv_nsec
        }
    }

    private func metadata(_ url: URL) throws -> stat? {
        var value = stat()
        guard lstat(url.path, &value) == 0 else {
            if errno == ENOENT { return nil }
            throw ModelFileError.storage
        }
        return value
    }

    private func directory(_ url: URL) throws -> Bool {
        guard let value = try metadata(url) else { return false }
        guard value.st_mode & S_IFMT == S_IFDIR else { throw ModelFileError.storage }
        return true
    }

    func currentStamp() throws -> Stamp? {
        guard try directory(root), try directory(folder), try directory(revision) else { return nil }
        return try metadata(model).map(Stamp.init)
    }

    private var entries: [URL] {
        get throws {
            guard try directory(root), try directory(folder) else { return [] }
            return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        }
    }

    private func transferID(_ url: URL) -> UUID? {
        let name = url.lastPathComponent
        guard name.hasPrefix(".install-") else { return nil }
        return UUID(uuidString: String(name.dropFirst(".install-".count)))
    }

    func removeStage(_ id: UUID) throws {
        guard try directory(root), try directory(folder) else { return }
        let stage = temporaryDirectory(id)
        if try metadata(stage) != nil { try remove(stage) }
    }

    func cleanInterruptedTransfers() throws -> Bool {
        var interrupted = false
        for url in try entries {
            guard let id = transferID(url) else { continue }
            interrupted = true
            try removeStage(id)
        }
        return interrupted
    }

    func inventory() throws -> (present: Bool, bytes: Int64) {
        var present = false
        var total: Int64 = 0
        for url in try entries {
            guard try metadata(url).map({ $0.st_mode & S_IFMT == S_IFDIR }) == true else { continue }
            if let file = try metadata(url.appending(path: manifest.filename)) {
                present = true
                total += try Stamp(file).size
            }
        }
        return (present, total)
    }

    @concurrent func prepare(_ id: UUID) async throws {
        let fm = FileManager.default
        for path in [root, folder] {
            if try !directory(path) {
                try fm.createDirectory(at: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
        }
        guard fm.isWritableFile(atPath: folder.path) else { throw ModelFileError.storage }
        if try directory(revision), !fm.isWritableFile(atPath: revision.path) { throw ModelFileError.storage }
        var excluded = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        let required = manifest.bytes + 256 * 1_024 * 1_024
        let available = try capacity(folder)
        guard available >= required else { throw ModelFileError.shortfall(required - available) }
        let temp = fm.temporaryDirectory.resolvingSymlinksInPath()
        if try metadata(folder)?.st_dev != metadata(temp)?.st_dev {
            let tempSpace = try capacity(temp)
            guard tempSpace >= required else { throw ModelFileError.shortfall(required - tempSpace) }
        }
        try Task.checkCancellation()
        try fm.createDirectory(at: temporaryDirectory(id), withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
    }

    @concurrent func verify(_ url: URL) async throws -> Stamp {
        try Task.checkCancellation()
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw ModelFileError.storage }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw ModelFileError.storage }
        let original = try Stamp(info)
        guard original.size == manifest.bytes else { throw ModelFileError.size }
        var digest = SHA256()
        var bytes: Int64 = 0
        while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: 1_048_576) }), !chunk.isEmpty {
            try Task.checkCancellation()
            if bytes == 0 {
                // GGUF v3, little endian, with both tensors and metadata.
                guard chunk.count >= 24, chunk.prefix(8).elementsEqual([71, 71, 85, 70, 3, 0, 0, 0]),
                      chunk[8..<16].contains(where: { $0 != 0 }), chunk[16..<24].contains(where: { $0 != 0 }) else {
                    throw ModelFileError.format
                }
            }
            bytes += Int64(chunk.count)
            guard bytes <= manifest.bytes else { throw ModelFileError.size }
            digest.update(data: chunk)
        }
        guard bytes == manifest.bytes else { throw ModelFileError.size }
        let checksum = digest.finalize().map { String(format: "%02x", $0) }.joined()
        guard checksum == manifest.sha256 else { throw ModelFileError.checksum }
        guard try metadata(url).map(Stamp.init) == original else { throw ModelFileError.changed }
        return original
    }

    func activate(_ staging: URL, matching stamp: Stamp) throws -> Stamp {
        guard try directory(root), try directory(folder), try metadata(staging).map(Stamp.init) == stamp else {
            throw ModelFileError.changed
        }
        if try !directory(revision) {
            try FileManager.default.createDirectory(at: revision, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        }
        guard rename(staging.path, model.path) == 0 else { throw ModelFileError.storage }
        guard let current = try currentStamp(), current.inode == stamp.inode, current.device == stamp.device,
              current.size == stamp.size, current.modifiedSeconds == stamp.modifiedSeconds,
              current.modifiedNanos == stamp.modifiedNanos else { throw ModelFileError.changed }
        return current
    }

    @concurrent func erase() async throws {
        guard try directory(root), try metadata(folder) != nil else { return }
        // The entire subdirectory belongs to this one built-in model, never to other extensions.
        try remove(folder)
        guard try metadata(folder) == nil else { throw ModelFileError.removal }
    }
}
