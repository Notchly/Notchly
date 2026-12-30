import CryptoKit
import Foundation

private nonisolated enum TestWeights {
    // GGUF v3 with a non-empty tensor/metadata table and enough bytes to span two reads.
    static let data = Data([71, 71, 85, 70, 3, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0,
                            1, 0, 0, 0, 0, 0, 0, 0]) + Data(repeating: 42, count: 1_048_576)
    static let manifest = ModelManifest(
        name: "Fixture", id: "fixture", repo: "fixture/model", revision: "001", filename: "fixture.gguf",
        bytes: Int64(data.count), sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
        license: "Fixture"
    )
    static func folder(_ root: URL) -> URL { root.appending(path: manifest.id, directoryHint: .isDirectory) }
    static func destination(_ root: URL) -> URL {
        folder(root).appending(path: manifest.revision, directoryHint: .isDirectory).appending(path: manifest.filename)
    }
    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
}

@MainActor
func makeInstalledTestStore(root: URL) throws -> ModelStore {
    try TestWeights.write(TestWeights.data, to: TestWeights.destination(root))
    return ModelStore(root: root, manifest: TestWeights.manifest, supportsInstall: true,
                      download: { _, url, _ in try TestWeights.data.write(to: url) }, capacity: { _ in .max })
}

private actor ModelTransferGate {
    private var resume: CheckedContinuation<Void, Never>?
    private(set) var count = 0

    func download(to url: URL, progress: ModelDownload.Progress) async throws {
        count += 1
        try TestWeights.data.write(to: url)
        progress(128)
        if count == 1 { await withCheckedContinuation { resume = $0 } }
        // Simulate a callback delivered after cancellation.
        progress(TestWeights.manifest.bytes)
    }

    func finish() {
        resume?.resume()
        resume = nil
    }
}

@MainActor
private func waitForModel(_ store: ModelStore, _ expected: ModelStore.State) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while store.state != expected {
        precondition(ContinuousClock.now < deadline, "Expected \(expected), got \(store.state)")
        try await Task.sleep(for: .milliseconds(5))
    }
}

private func testModelEndpoints() throws {
    let manifest = ModelManifest.hyMT3
    precondition(manifest.downloadURL.absoluteString ==
                 "https://huggingface.co/\(manifest.repo)/resolve/\(manifest.revision)/\(manifest.filename)")
    precondition(ModelDownload.allows(manifest.downloadURL))
    precondition(ModelDownload.allows(URL(string: "https://us.aws.cdn.hf.co/xet-bridge-a?signature=fixture")))
    for bad in ["http://huggingface.co/file", "https://huggingface.co.other.test/file",
                "https://other.example@huggingface.co/", "https://huggingface.co:8443/", "file:///tmp/test"] {
        precondition(!ModelDownload.allows(URL(string: bad)))
    }
    func validate(_ code: Int, length: Int = 42, received: Int64 = 10) throws {
        let response = HTTPURLResponse(url: manifest.downloadURL, statusCode: code, httpVersion: nil,
                                       headerFields: ["Content-Length": String(length)])
        try ModelDownload.validate(response, received: received, expected: 42)
    }
    try validate(200)
    do { try validate(404); preconditionFailure("Accepted 404") } catch ModelFileError.http(404) {}
    do { try validate(200, received: 43); preconditionFailure("Allowed excessive data") } catch ModelFileError.size {}
    do { try validate(200, length: 68); preconditionFailure("Accepted wrong length") } catch ModelFileError.size {}
}

@MainActor
private func testInstallFailures(_ root: URL) async throws {
    let manifest = TestWeights.manifest
    let blocked = ModelStore(root: root, manifest: manifest, supportsInstall: false)
    blocked.install()
    precondition(blocked.state == .failed(ModelFileError.architecture.message))
    let existing = TestWeights.folder(root).appending(path: "000/fixture.gguf")
    try TestWeights.write(TestWeights.data, to: existing)
    let low = ModelStore(root: root, manifest: manifest, supportsInstall: true,
                         download: { _, _, _ in preconditionFailure("Downloaded without space") },
                         capacity: { _ in manifest.bytes })
    precondition(low.state == .failed(ModelFileError.incompatible.message))
    low.install()
    try await waitForModel(low, .failed(ModelFileError.shortfall(256 * 1_024 * 1_024).message))
    precondition(low.hasFiles && low.diskBytes == manifest.bytes)
    for problem in [ModelFileError.network, .http(404), .size, .format, .checksum] {
        let store = ModelStore(root: root, manifest: manifest, supportsInstall: true,
                               download: { _, url, _ in
            var data = TestWeights.data
            switch problem {
            case .size: data.removeLast()
            case .format: data[4] = 9
            case .checksum: data[256] ^= 1
            default: throw problem
            }
            try data.write(to: url)
        }, capacity: { _ in .max })
        store.install()
        try await waitForModel(store, .failed(problem.message))
        let actual = try Data(contentsOf: existing)
        precondition(actual == TestWeights.data && store.hasFiles && store.diskBytes == manifest.bytes)
        let children = try FileManager.default.contentsOfDirectory(atPath: TestWeights.folder(root).path)
        precondition(!children.contains(where: { $0.hasPrefix(".install-") }))
    }
}

@MainActor
private func testTransferCancellation(_ root: URL) async throws {
    let gate = ModelTransferGate()
    let store = ModelStore(root: root, manifest: TestWeights.manifest, supportsInstall: true,
                           download: { _, url, progress in try await gate.download(to: url, progress: progress) },
                           capacity: { _ in .max })
    precondition(store.state == .notInstalled && !store.hasFiles && !FileManager.default.fileExists(atPath: root.path))
    store.install()
    store.install()
    try await waitForModel(store, .downloading(received: 128))
    let starts = await gate.count
    precondition(starts == 1)
    store.shutdown()
    precondition(store.state == .notInstalled && !store.hasFiles)
    store.install()
    await gate.finish()
    try await waitForModel(store, .installed)
    let transfers = await gate.count
    precondition(transfers == 2 && store.hasFiles && store.diskBytes == TestWeights.manifest.bytes)
    let url = try await store.verifiedModelURL()
    precondition(url == TestWeights.destination(root))
    let folder = TestWeights.folder(root)
    let attrs = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
    precondition(attrs.isExcludedFromBackup == true)
    let unknown = folder.appending(path: ".install-incomplete/readme")
    let stale = folder.appending(path: ".install-\(UUID().uuidString)/fixture.gguf")
    try TestWeights.write(Data(), to: stale)
    try TestWeights.write(Data(), to: unknown)
    let reopened = ModelStore(root: root, manifest: TestWeights.manifest)
    precondition(reopened.installed && FileManager.default.fileExists(atPath: unknown.path))
    precondition(!FileManager.default.fileExists(atPath: stale.path))
    _ = try await reopened.verifiedModelURL()
}

@MainActor
private func testModelReadFailure(_ root: URL) async throws {
    let store = try makeInstalledTestStore(root: root)
    let model = TestWeights.destination(root)
    let fm = FileManager.default
    try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: model.path)
    // A privileged test runner may retain read access regardless of file mode.
    if fm.isReadableFile(atPath: model.path) {
        let destination = root.appending(path: "external")
        try fm.moveItem(at: model, to: destination)
        try fm.createSymbolicLink(at: model, withDestinationURL: destination)
    }
    do {
        _ = try await store.verifiedModelURL()
        preconditionFailure("Accepted an inaccessible model")
    } catch ModelFileError.storage {}
    precondition(store.hasFiles && store.state == .failed(ModelFileError.storage.message))
    await store.uninstall()
    precondition(store.state == .notInstalled)
}

@MainActor
private func testChangedModel(_ root: URL) async throws {
    let store = try makeInstalledTestStore(root: root)
    let file = try await store.verifiedModelURL()
    var changed = TestWeights.data
    changed[32] = 0
    let modified = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate!
    try changed.write(to: file)
    try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
    do {
        _ = try await store.verifiedModelURL()
        preconditionFailure("Accepted modified model")
    } catch ModelFileError.checksum {}
    precondition(!store.installed && store.hasFiles && store.state == .failed(ModelFileError.checksum.message))
    store.install()
    try await waitForModel(store, .installed)
    _ = try await store.verifiedModelURL()
    let failed = ModelStore(root: root, manifest: TestWeights.manifest,
                            remove: { _ in throw ModelFileError.removal })
    await failed.uninstall()
    precondition(failed.hasFiles && failed.state == .failed(ModelFileError.removal.message))
    try FileManager.default.removeItem(at: file)
    do {
        _ = try await store.verifiedModelURL()
        preconditionFailure("Reused missing model")
    } catch ModelFileError.storage {}
    precondition(!store.installed && !store.hasFiles)
    let other = root.appending(path: "unrelated/keep.txt")
    try TestWeights.write(Data(), to: other)
    await store.uninstall()
    precondition(!store.hasFiles && store.state == .notInstalled)
    precondition(FileManager.default.fileExists(atPath: other.path))
}

@MainActor
func testModelStore() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    try testModelEndpoints()
    try await testInstallFailures(root.appending(path: "failure"))
    try await testTransferCancellation(root.appending(path: "cancel"))
    try await testModelReadFailure(root.appending(path: "read"))
    try await testChangedModel(root.appending(path: "change"))
    print("Model host checks, staging, cancellation, verification, relaunch and removal passed.")
}
