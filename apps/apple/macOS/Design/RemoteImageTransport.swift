import Foundation
import SillKit

/// URLSession delivers native Data chunks. Enforce the bound while downloading, including
/// chunked responses without Content-Length, instead of buffering an unbounded original image.
final class RemoteImageTransport: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private final class Pending {
    let continuation: CheckedContinuation<(Data, HTTPURLResponse), any Error>
    var response: HTTPURLResponse?
    var data = Data()
    var error: (any Error)?
    init(_ continuation: CheckedContinuation<(Data, HTTPURLResponse), any Error>) {
      self.continuation = continuation
    }
  }

  private final class Handle: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var cancelled = false
    func bind(_ task: URLSessionDataTask) {
      let cancel = lock.withLock {
        self.task = task
        return cancelled
      }
      if cancel { task.cancel() }
    }
    func cancel() {
      let task = lock.withLock {
        cancelled = true
        return self.task
      }
      task?.cancel()
    }
  }

  private let lock = NSLock()
  private var pending: [Int: Pending] = [:]

  func data(_ url: URL, session: URLSession) async throws -> (Data, HTTPURLResponse) {
    let handle = Handle()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let task = session.dataTask(with: URLRequest(url: url))
        lock.withLock { pending[task.taskIdentifier] = Pending(continuation) }
        handle.bind(task)
        task.resume()
      }
    } onCancel: {
      handle.cancel()
    }
  }

  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
  ) {
    let allowed = lock.withLock {
      guard let request = pending[dataTask.taskIdentifier] else { return false }
      guard let response = response as? HTTPURLResponse,
        (200..<300).contains(response.statusCode),
        response.url.flatMap({ MarkdownBody.imageURL($0.absoluteString) }) != nil
      else {
        request.error = URLError(.badServerResponse)
        return false
      }
      guard response.expectedContentLength <= RemoteImageLoader.maximumBytes else {
        request.error = URLError(.dataLengthExceedsMaximum)
        return false
      }
      request.response = response
      if response.expectedContentLength > 0 {
        request.data.reserveCapacity(Int(response.expectedContentLength))
      }
      return true
    }
    completionHandler(allowed ? .allow : .cancel)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    let cancel = lock.withLock {
      guard let request = pending[dataTask.taskIdentifier], request.error == nil else {
        return true
      }
      guard data.count <= RemoteImageLoader.maximumBytes - request.data.count else {
        request.error = URLError(.dataLengthExceedsMaximum)
        request.data = Data()
        return true
      }
      request.data.append(data)
      return false
    }
    if cancel { dataTask.cancel() }
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?
  ) {
    guard let request = lock.withLock({ pending.removeValue(forKey: task.taskIdentifier) }) else {
      return
    }
    if let error = request.error ?? error {
      request.continuation.resume(throwing: error)
    } else if let response = request.response {
      request.continuation.resume(returning: (request.data, response))
    } else {
      request.continuation.resume(throwing: URLError(.badServerResponse))
    }
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    let allowed = request.url.flatMap { MarkdownBody.imageURL($0.absoluteString) } != nil
    completionHandler(allowed ? request : nil)
  }
}
