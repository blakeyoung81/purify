import Foundation

/// Fetches one file. A dropped connection picks up where it left off, and being offline only makes it wait.
final class Fetch: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let url: URL, file: String, step: @Sendable (Updates.Step) -> Void, pause: Double
    private let lock = NSLock()
    private var done: CheckedContinuation<Void, Error>?, task: URLSessionDownloadTask?, stopped = false
    private var tries = 0, best: Int64 = 0, told = Date.distantPast, end: Result<Void, Error>?, again = false
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpAdditionalHeaders = ["User-Agent": "Purify"]; c.httpShouldSetCookies = false; c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 60; c.waitsForConnectivity = true
        let q = OperationQueue(); q.maxConcurrentOperationCount = 1
        return URLSession(configuration: c, delegate: self, delegateQueue: q)
    }()
    /// Failures that often pass by themselves.
    private static let passing: Set<URLError.Code> = [.networkConnectionLost, .notConnectedToInternet, .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed, .badServerResponse, .resourceUnavailable, .internationalRoamingOff, .dataNotAllowed]

    init(_ url: URL, to file: String, pause: Double = 2, step: @escaping @Sendable (Updates.Step) -> Void) { self.url = url; self.file = file; self.pause = pause; self.step = step }

    func run() async throws {
        defer { session.invalidateAndCancel() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                lock.lock(); done = c; let no = stopped; lock.unlock()
                if no { finish(.failure(CancellationError())) } else { step(.downloading(0, of: 0)); begin(nil) }
            }
        } onCancel: {
            lock.lock(); stopped = true; let t = task; lock.unlock()
            t?.cancel(); finish(.failure(CancellationError()))
        }
    }
    private func begin(_ rest: Data?) {
        lock.lock(); defer { lock.unlock() }
        guard !stopped, done != nil else { return }
        let t = rest.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
        task = t; t.resume()
    }
    private func finish(_ r: Result<Void, Error>) {
        lock.lock(); let c = done; done = nil; lock.unlock()
        c?.resume(with: r)
    }

    func urlSession(_ s: URLSession, taskIsWaitingForConnectivity t: URLSessionTask) { step(.offline) }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData n: Int64, totalBytesWritten got: Int64, totalBytesExpectedToWrite all: Int64) {
        if got > best + 1_000_000 { best = got; tries = 0 }
        guard Date().timeIntervalSince(told) > 0.2 else { return }
        told = Date()
        // The download, the unpacked app and its copy all need room for a moment.
        if all > 0, let free = try? URL(fileURLWithPath: NSTemporaryDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, free + got < all * 4 {
            end = .failure(Updates.Trouble(why: "There isn't enough free space. This needs about \(ByteCountFormatter.string(fromByteCount: all * 4, countStyle: .file)).")); t.cancel(); return
        }
        step(.downloading(got, of: max(0, all)))
    }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo at: URL) {
        if let code = (t.response as? HTTPURLResponse)?.statusCode, code != 200, code != 206 {
            if code >= 500 || code == 429 || code == 416 { again = true } else { end = .failure(Updates.Trouble(why: "The maker's server no longer has this file. Get it from the website.")) }
            return
        }
        do { try? FileManager.default.removeItem(atPath: file); try FileManager.default.moveItem(at: at, to: URL(fileURLWithPath: file)); end = .success(()) } catch { end = .failure(error) }
    }
    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        if let end { finish(end); return }
        let e = error as? URLError ?? URLError(.badServerResponse)
        guard again || Self.passing.contains(e.code), tries < 6 else { finish(.failure(Updates.Trouble(why: "The download didn't finish. \(e.localizedDescription)"))); return }
        again = false; tries += 1
        step(.offline)
        DispatchQueue.global().asyncAfter(deadline: .now() + min(30, pause * pow(2, Double(tries - 1)))) { self.begin(e.downloadTaskResumeData) }
    }
}
