import Foundation
import Synchronization
import UnfoldKit

/// Downloads with a background URLSession, so a book keeps coming while the phone is locked or
/// Unfold is closed. Each task's description says which book and file it is for; the file is
/// moved into the book's folder before the system deletes it, then the model is told.
final class BackgroundDownloader: NSObject, FileFetcher, URLSessionDownloadDelegate, @unchecked Sendable {
    static let identifier = "net.tomirish.unfold.downloads"

    /// Set by the app delegate when the system wakes Unfold for finished downloads; called once
    /// every event has been handled.
    @MainActor static var finishEvents: (() -> Void)?

    private let store: DownloadStore
    private let name: String
    @MainActor weak var model: DownloadsModel?
    /// What the model is still working through, so the system isn't told Unfold is done too early.
    private let reports = Mutex<[Task<Void, Never>]>([])
    /// The book whose files go before the others.
    private let first = Mutex<String?>(nil)
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: name)
        #if os(iOS)
        configuration.sessionSendsLaunchEvents = true
        #endif
        configuration.isDiscretionary = false
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    /// The system answers one session for each name: a second in the same app needs its own.
    init(store: DownloadStore, name: String = BackgroundDownloader.identifier) {
        self.store = store
        self.name = name
        super.init()
        _ = session
    }

    // MARK: FileFetcher

    func start(_ jobs: [DownloadJob], token: String) async {
        let coming = await underway()
        for job in jobs where !coming.contains(DownloadFile(bookID: job.bookID, fileName: job.fileName)) {
            var request = URLRequest(url: job.url)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.allowsExpensiveNetworkAccess = job.network != .notMobile
            request.allowsConstrainedNetworkAccess = job.network == .any
            let task = session.downloadTask(with: request)
            task.taskDescription = "\(job.bookID)|\(job.fileName)"
            task.priority = priority(of: job.bookID, job.fileName)
            task.resume()
        }
    }

    func cancel(bookID: String) async {
        for task in await session.allTasks where Self.parse(task.taskDescription)?.bookID == bookID {
            task.cancel()
        }
    }

    func setPaused(_ isPaused: Bool, bookID: String) async {
        for task in await session.allTasks where Self.parse(task.taskDescription)?.bookID == bookID {
            if isPaused { task.suspend() } else if task.state == .suspended { task.resume() }
        }
    }

    func setFirst(_ bookID: String?) async {
        first.withLock { $0 = bookID }
        for task in await session.allTasks {
            if let file = Self.parse(task.taskDescription) { task.priority = priority(of: file.bookID, file.fileName) }
        }
    }

    private func priority(of bookID: String, _ fileName: String) -> Float {
        // The sound goes before its PDF.
        if BookFile.isOne(fileName) { return URLSessionTask.lowPriority }
        return first.withLock { $0 } == bookID ? URLSessionTask.highPriority : URLSessionTask.defaultPriority
    }

    func underway() async -> Set<DownloadFile> {
        Set(await session.allTasks.filter { $0.state == .running || $0.state == .suspended }.compactMap {
            Self.parse($0.taskDescription).map { DownloadFile(bookID: $0.bookID, fileName: $0.fileName) }
        })
    }

    // MARK: URLSessionDownloadDelegate

    /// Only an answer that is the file is kept; any other is reported when the task completes.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let (bookID, fileName) = Self.parse(downloadTask.taskDescription), Self.problem(downloadTask) == nil else { return }
        let destination = store.fileURL(for: bookID, name: fileName)
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            report { $0.fileFinished(bookID: bookID, fileName: fileName) }
        } catch {
            let problem = DownloadProblem(saving: error)
            report { await $0.fileFailed(bookID: bookID, fileName: fileName, problem: problem) }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0, let (bookID, fileName) = Self.parse(downloadTask.taskDescription) else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor in model?.fileProgress(bookID: bookID, fileName: fileName, fraction: fraction) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let (bookID, fileName) = Self.parse(task.taskDescription),
              let problem = error.map({ DownloadProblem($0) }) ?? Self.problem(task) else { return }
        report { await $0.fileFailed(bookID: bookID, fileName: fileName, problem: problem) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let reports = reports.withLock { all in
            defer { all = [] }
            return all
        }
        Task { @MainActor in
            for report in reports { await report.value }
            Self.finishEvents?()
            Self.finishEvents = nil
        }
    }

    // MARK: Helpers

    private func report(_ change: @escaping @MainActor @Sendable (DownloadsModel) async -> Void) {
        let task = Task { @MainActor [weak self] in
            if let model = self?.model { await change(model) }
        }
        reports.withLock { $0.append(task) }
    }

    /// What is wrong with an answer, or nil when it is the file.
    private static func problem(_ task: URLSessionTask) -> DownloadProblem? {
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        if let problem = DownloadProblem(status: status, token: token(of: task.originalRequest)) { return problem }
        guard let asked = task.originalRequest?.url, isSameServer(task.response?.url, as: asked) else { return .otherAddress }
        return nil
    }

    static func token(of request: URLRequest?) -> String? {
        guard let header = request?.value(forHTTPHeaderField: "Authorization"), header.hasPrefix("Bearer ") else { return nil }
        return String(header.dropFirst("Bearer ".count))
    }

    /// The id is the server's and may have anything in it. The name is the app's own, and has no such line.
    static func parse(_ description: String?) -> (bookID: String, fileName: String)? {
        guard let description, let line = description.lastIndex(of: "|") else { return nil }
        let bookID = String(description[..<line]), fileName = String(description[description.index(after: line)...])
        return bookID.isEmpty || fileName.isEmpty ? nil : (bookID, fileName)
    }

    /// A background session follows every redirect without asking, so where a file came from is
    /// checked before it is kept.
    static func isSameServer(_ came: URL?, as asked: URL) -> Bool {
        guard let came, came.scheme?.lowercased() == "https" else { return false }
        return came.host()?.lowercased() == asked.host()?.lowercased() && came.port ?? 443 == asked.port ?? 443
    }
}
