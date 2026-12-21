import Foundation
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
    @MainActor weak var model: DownloadsModel?
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        #if os(iOS)
        configuration.sessionSendsLaunchEvents = true
        #endif
        configuration.isDiscretionary = false
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    init(store: DownloadStore) {
        self.store = store
        super.init()
        _ = session
    }

    // MARK: FileFetcher

    func start(_ jobs: [DownloadJob], token: String) async {
        for job in jobs {
            var request = URLRequest(url: job.url)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let task = session.downloadTask(with: request)
            task.taskDescription = "\(job.bookID)|\(job.fileName)"
            task.resume()
        }
    }

    func cancel(bookID: String) async {
        for task in await session.allTasks where Self.parse(task.taskDescription)?.bookID == bookID {
            task.cancel()
        }
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let (bookID, fileName) = Self.parse(downloadTask.taskDescription) else { return }
        guard let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, status == 200 else {
            let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
            report { $0.fileFailed(bookID: bookID, reason: Self.reason(for: code)) }
            return
        }
        let destination = store.fileURL(for: bookID, name: fileName)
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            report { $0.fileFinished(bookID: bookID, fileName: fileName) }
        } catch {
            report { $0.fileFailed(bookID: bookID, reason: "Couldn't save the download.") }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0, let (bookID, _) = Self.parse(downloadTask.taskDescription) else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        report { $0.fileProgress(bookID: bookID, fraction: fraction) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let error, let (bookID, _) = Self.parse(task.taskDescription) else { return }
        if (error as? URLError)?.code == .cancelled { return }
        report { $0.fileFailed(bookID: bookID, reason: "The download stopped. Try again with a connection.") }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            Self.finishEvents?()
            Self.finishEvents = nil
        }
    }

    // MARK: Helpers

    private func report(_ change: @escaping @MainActor (DownloadsModel) -> Void) {
        Task { @MainActor [weak self] in
            if let model = self?.model { change(model) }
        }
    }

    static func parse(_ description: String?) -> (bookID: String, fileName: String)? {
        guard let parts = description?.split(separator: "|", maxSplits: 1), parts.count == 2 else { return nil }
        return (String(parts[0]), String(parts[1]))
    }

    static func reason(for status: Int) -> String {
        switch status {
        case 401: "Sign in again to download."
        case 403: "This account isn't allowed to download. An admin can turn on downloads for it."
        default: "The server couldn't send this book."
        }
    }
}
