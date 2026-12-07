import AppKit
import CryptoKit
import ImageIO
import SillKit

/// One HTTP session for covers and reading images. URLSession owns freshness and revalidation;
/// the memory cache reuses decoded pixels only after that session has returned the current bytes.
@MainActor final class RemoteImageLoader {
  static let shared = RemoteImageLoader()
  nonisolated static let coverPixels = 1200
  nonisolated static let readingPixels = 2400
  nonisolated static let maximumBytes = 32 * 1024 * 1024

  private struct Transfer {
    let task: Task<Payload, any Error>
    var consumers: Set<UUID>
  }

  private struct Payload: Sendable {
    let data: Data
    let digest: String
    let retain: Bool
  }

  /// CGImage is immutable after creation and can be drawn from any thread.
  final class Bitmap: NSObject, @unchecked Sendable {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
    var cost: Int { image.bytesPerRow * image.height }
  }

  private let session: URLSession
  private let transport: RemoteImageTransport
  private let decoded = NSCache<NSString, Bitmap>()
  /// Retain-eligible bitmaps indexed by URL for synchronous frame-0 display while HTTP revalidates.
  private let recentByURL = NSCache<NSString, Bitmap>()
  private var transfers: [URL: Transfer] = [:]
  private var decoding: [String: Task<Bitmap, any Error>] = [:]
  private var generation = 0

  init(configuration: URLSessionConfiguration = .default, cache: URLCache? = nil) {
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.urlCredentialStorage = nil
    configuration.requestCachePolicy = .useProtocolCachePolicy
    configuration.timeoutIntervalForRequest = 20
    configuration.timeoutIntervalForResource = 30
    configuration.urlCache =
      cache
      ?? URLCache(
        memoryCapacity: 16 * 1024 * 1024, diskCapacity: 128 * 1024 * 1024,
        diskPath: "sill-images")
    let transport = RemoteImageTransport()
    self.transport = transport
    session = URLSession(configuration: configuration, delegate: transport, delegateQueue: nil)
    decoded.totalCostLimit = 64 * 1024 * 1024
    recentByURL.totalCostLimit = 64 * 1024 * 1024
  }

  /// Synchronous memory lookup for already-decoded retainable images (exact size or cover fallback)
  /// so opening a card or resizing preview/fullscreen never flashes a blank placeholder frame.
  func cachedImage(for url: URL, maxPixelSize: Int) -> CGImage? {
    let pixels = max(1, min(maxPixelSize, Self.readingPixels))
    if let exact = recentByURL.object(forKey: "\(url.absoluteString):\(pixels)" as NSString) {
      return exact.image
    }
    if pixels != Self.coverPixels,
      let fallback = recentByURL.object(
        forKey: "\(url.absoluteString):\(Self.coverPixels)" as NSString)
    {
      return fallback.image
    }
    return nil
  }

  deinit { session.invalidateAndCancel() }

  func image(_ url: URL, maxPixelSize: Int) async throws -> Bitmap {
    guard MarkdownBody.imageURL(url.absoluteString) != nil else {
      throw URLError(.unsupportedURL)
    }
    try Task.checkCancellation()
    let epoch = generation
    let consumer = UUID()
    let task: Task<Payload, any Error>
    if var transfer = transfers[url] {
      transfer.consumers.insert(consumer)
      transfers[url] = transfer
      task = transfer.task
    } else {
      let session = session
      let transport = transport
      task = Task.detached(priority: .userInitiated) {
        try await Self.download(url, session: session, transport: transport)
      }
      transfers[url] = Transfer(task: task, consumers: [consumer])
    }

    let payload = try await withTaskCancellationHandler {
      defer { release(url, consumer: consumer) }
      let result = try await task.value
      try Task.checkCancellation()
      return result
    } onCancel: {
      Task { @MainActor in self.release(url, consumer: consumer) }
    }
    guard epoch == generation else { throw CancellationError() }

    let pixels = max(1, min(maxPixelSize, Self.readingPixels))
    let key = "\(payload.digest):\(pixels)"
    let urlKey = "\(url.absoluteString):\(pixels)" as NSString
    if payload.retain, let bitmap = decoded.object(forKey: key as NSString) {
      recentByURL.setObject(bitmap, forKey: urlKey, cost: bitmap.cost)
      return bitmap
    }
    if let task = decoding[key] {
      let bitmap = try await task.value
      try Task.checkCancellation()
      guard epoch == generation else { throw CancellationError() }
      if payload.retain { recentByURL.setObject(bitmap, forKey: urlKey, cost: bitmap.cost) }
      return bitmap
    }
    let decode = Task.detached(priority: .userInitiated) {
      try Self.decode(payload.data, pixels: pixels)
    }
    decoding[key] = decode
    defer { if epoch == generation { decoding[key] = nil } }
    let bitmap = try await decode.value
    guard epoch == generation else { throw CancellationError() }
    if payload.retain {
      decoded.setObject(bitmap, forKey: key as NSString, cost: bitmap.cost)
      recentByURL.setObject(bitmap, forKey: urlKey, cost: bitmap.cost)
    }
    try Task.checkCancellation()
    return bitmap
  }

  /// Account exit drops private image bytes as well as pixels; old loads cannot refill the cache.
  func clear() {
    generation += 1
    for transfer in transfers.values { transfer.task.cancel() }
    for task in decoding.values { task.cancel() }
    transfers.removeAll()
    decoding.removeAll()
    decoded.removeAllObjects()
    recentByURL.removeAllObjects()
    session.configuration.urlCache?.removeAllCachedResponses()
  }

  private func release(_ url: URL, consumer: UUID) {
    guard var transfer = transfers[url], transfer.consumers.remove(consumer) != nil else { return }
    if transfer.consumers.isEmpty {
      transfer.task.cancel()
      transfers[url] = nil
    } else {
      transfers[url] = transfer
    }
  }

  nonisolated private static func download(
    _ url: URL, session: URLSession, transport: RemoteImageTransport
  ) async throws -> Payload {
    let (data, response) = try await transport.data(url, session: session)
    try Task.checkCancellation()
    let cacheControl = response.value(forHTTPHeaderField: "Cache-Control")?.lowercased() ?? ""
    let noStore = cacheControl.split(separator: ",").contains {
      $0.trimmingCharacters(in: .whitespacesAndNewlines) == "no-store"
    }
    return Payload(
      data: data, digest: SHA256.hash(data: data).description, retain: !noStore)
  }

  nonisolated private static func decode(_ data: Data, pixels: Int) throws -> Bitmap {
    try Task.checkCancellation()
    guard
      let source = CGImageSourceCreateWithData(
        data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceShouldCacheImmediately: true,
          kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary)
    else { throw URLError(.cannotDecodeContentData) }
    return Bitmap(image)
  }
}
