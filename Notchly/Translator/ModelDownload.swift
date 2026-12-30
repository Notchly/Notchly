import Foundation
import os

/// Part of the signed app. No remote catalog, text, preferences or credentials participate in the request.
nonisolated struct ModelManifest: Sendable {
    let name: String
    let id: String
    let repo: String
    let revision: String
    let filename: String
    let bytes: Int64
    let sha256: String
    let license: String

    static let hyMT3 = ModelManifest(
        name: "Tencent Hy-MT3 1.8B · Q4_K_M",
        id: "hy-mt3-1.8b-q4-k-m",
        repo: "tencent/Hy-MT3-1.8B-GGUF",
        revision: "02969629feae5b30a9c084179517a5de188f8862",
        filename: "Hy-MT3-1.8B-Q4_K_M.gguf",
        bytes: 1_348_432_160,
        sha256: "bae6e591103654ff43ef0de7d1492f6e6df1f955505f6bb2cc52e86fc399a942",
        license: "Apache-2.0"
    )

    var repositoryURL: URL { URL(string: "https://huggingface.co/\(repo)")! }
    var licenseURL: URL { repositoryURL.appending(path: "blob/\(revision)/LICENSE.txt") }
    var downloadURL: URL { repositoryURL.appending(path: "resolve/\(revision)/\(filename)") }
}

nonisolated enum ModelFileError: Error, Equatable, Sendable {
    case architecture, network, redirect, size, format, checksum, storage, changed, removal, incompatible, interrupted
    case http(Int)
    case shortfall(Int64)

    var message: String {
        switch self {
        case .architecture: "Install the native Apple Silicon version of Notchly to use this model."
        case .network: "The download stopped. Check your connection and retry from the beginning."
        case .redirect: "The download was redirected to an unrecognized server. Update Notchly or retry later."
        case .http(let code): "The model server returned HTTP \(code). Retry later or update Notchly."
        case .size: "The model file is the wrong size. Download it again."
        case .format: "Unsupported GGUF model format. Update Notchly or reinstall the model."
        case .checksum: "The model checksum does not match. Download it again."
        case .storage: "Cannot access the model file. Check Application Support permissions and retry."
        case .changed: "The model changed during verification. Check the file and retry."
        case .removal: "Some model files could not be removed. Check permissions and retry removal."
        case .incompatible: "The installed model is incompatible with this version of Notchly. Reinstall it."
        case .interrupted: "Installation was interrupted. Retry to restart the download."
        case .shortfall(let bytes):
            "Free at least \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) more disk space and retry."
        }
    }
}

/// A fresh ephemeral session per transfer. URLSession serializes the delegate callbacks.
/// The calling task can cancel concurrently, including before the download has started.
nonisolated final class ModelDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    typealias Progress = @Sendable (Int64) -> Void
    typealias Transfer = @Sendable (ModelManifest, URL, @escaping Progress) async throws -> Void

    private let manifest: ModelManifest
    private let staging: URL
    private let progress: Progress
    private let active = OSAllocatedUnfairLock<URLSessionDownloadTask?>(initialState: nil)
    private var completion: CheckedContinuation<Void, Error>?
    private var failure: ModelFileError?
    private var staged = false
    private var nextProgress = ContinuousClock.now

    private init(manifest: ModelManifest, staging: URL, progress: @escaping Progress) {
        self.manifest = manifest
        self.staging = staging
        self.progress = progress
    }

    static func fetch(_ manifest: ModelManifest, to staging: URL, progress: @escaping Progress) async throws {
        let delegate = ModelDownload(manifest: manifest, staging: staging, progress: progress)
        try await delegate.start()
    }

    static func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", url.port == nil || url.port == 443,
              url.user == nil, url.password == nil, url.fragment == nil, let host = url.host?.lowercased() else {
            return false
        }
        switch host {
        case "huggingface.co", "us.aws.cdn.hf.co", "eu.aws.cdn.hf.co", "cas-bridge.xethub.hf.co",
             "cdn-lfs.huggingface.co", "cdn-lfs.hf.co", "cdn-lfs-us-1.hf.co", "cdn-lfs-eu-1.hf.co":
            return true
        default:
            return false
        }
    }

    static func validate(_ response: URLResponse?, received: Int64, expected: Int64) throws {
        guard let http = response as? HTTPURLResponse else { throw ModelFileError.network }
        guard allows(http.url) else { throw ModelFileError.redirect }
        guard http.statusCode == 200 else { throw ModelFileError.http(http.statusCode) }
        guard received <= expected, http.expectedContentLength < 0 || http.expectedContentLength == expected else {
            throw ModelFileError.size
        }
    }

    private func start() async throws {
        guard Self.allows(manifest.downloadURL) else { throw ModelFileError.redirect }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 6 * 3600
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: manifest.downloadURL)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let task = session.downloadTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                completion = continuation
                active.withLock { $0 = task }
                if Task.isCancelled { task.cancel() } else { task.resume() }
            }
        } onCancel: {
            self.active.withLock { $0 }?.cancel()
        }
        try Task.checkCancellation()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard Self.allows(request.url), request.httpMethod == "GET" else {
            failure = .redirect
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard failure == nil else { return }
        do {
            try Self.validate(downloadTask.response, received: totalBytesWritten, expected: manifest.bytes)
            // Bound view invalidations even on very fast links and still report slow transfers.
            if totalBytesWritten == manifest.bytes || ContinuousClock.now >= nextProgress {
                progress(totalBytesWritten)
                nextProgress = .now + .milliseconds(125)
            }
        } catch {
            failure = error as? ModelFileError ?? .network
            downloadTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard failure == nil else { return }
        do {
            try Self.validate(downloadTask.response, received: downloadTask.countOfBytesReceived, expected: manifest.bytes)
            // URLSession releases location when this callback returns.
            try FileManager.default.moveItem(at: location, to: staging)
            staged = true
        } catch {
            failure = error as? ModelFileError ?? .storage
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        active.withLock { $0 = nil }
        if let failure { completion?.resume(throwing: failure) }
        else if error != nil || !staged { completion?.resume(throwing: ModelFileError.network) }
        else { completion?.resume() }
        completion = nil
    }
}
