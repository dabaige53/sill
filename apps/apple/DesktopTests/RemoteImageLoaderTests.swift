import AppKit
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers

@testable import Sill

@Suite(.serialized) @MainActor struct RemoteImageLoaderTests {
  private let url = URL(string: "https://images.example.test/cover.png")!

  // @wu-test type=behavior | scope=Image decoding cache | protects=Reuse downsampled pixels while checking current HTTP bytes and discard changed image contents
  @Test func reusesPixelsButDoesNotKeepAnOutdatedURLForever() async throws {
    let responses = ImageResponses(data: try png(width: 800, height: 400))
    let loader = make(responses)
    defer { loader.clear() }
    let first = try await loader.image(url, maxPixelSize: 80)
    let reused = try await loader.image(url, maxPixelSize: 80)
    #expect(first === reused)
    #expect(first.image.width == 80 && first.image.height == 40)
    responses.replace(try png(width: 400, height: 400))
    let changed = try await loader.image(url, maxPixelSize: 80)
    #expect(changed !== first)
    #expect(changed.image.width == 80 && changed.image.height == 80)
    #expect(responses.count == 3, "no-cache responses must still reach the HTTP session")
  }

  // @wu-test type=behavior | scope=Image privacy | protects=Do not retain no-store pixels and clear decoded images on account exit
  @Test func noStoreAndAccountClearDiscardDecodedPixels() async throws {
    let responses = ImageResponses(data: try png(), cacheControl: "no-store")
    let loader = make(responses)
    defer { loader.clear() }
    let first = try await loader.image(url, maxPixelSize: 80)
    let second = try await loader.image(url, maxPixelSize: 80)
    #expect(first !== second)
    responses.setCacheControl("no-cache")
    let cached = try await loader.image(url, maxPixelSize: 80)
    loader.clear()
    #expect(loader.cachedImage(for: url, maxPixelSize: 80) == nil)
    let afterExit = try await loader.image(url, maxPixelSize: 80)
    #expect(cached !== afterExit)
    #expect(loader.cachedImage(for: url, maxPixelSize: 80) != nil)
  }

  // @wu-test type=behavior | scope=RemoteImageLoader synchronous cache | protects=Serve already-decoded cover pixels on frame 0 without retaining no-store images
  @Test func synchronousCacheReturnsCoverFallbackForReadingSizeAndRespectsNoStore() async throws {
    let responses = ImageResponses(data: try png(width: 200, height: 100), cacheControl: "no-store")
    let loader = make(responses)
    defer { loader.clear() }
    _ = try await loader.image(url, maxPixelSize: RemoteImageLoader.coverPixels)
    #expect(loader.cachedImage(for: url, maxPixelSize: RemoteImageLoader.readingPixels) == nil)
    responses.setCacheControl("no-cache")
    _ = try await loader.image(url, maxPixelSize: RemoteImageLoader.coverPixels)
    #expect(loader.cachedImage(for: url, maxPixelSize: RemoteImageLoader.readingPixels) != nil)
  }

  // @wu-test type=behavior | scope=Shared image transfers | protects=Coalesce duplicate URLs and keep a download alive when another visible image still needs it
  @Test func cancellingOneConsumerKeepsTheOtherImageLoading() async throws {
    let responses = ImageResponses(data: try png(), held: true)
    let loader = make(responses)
    defer { loader.clear() }
    let first = Task { try await loader.image(url, maxPixelSize: 80) }
    await until { responses.count == 1 }
    var secondEntered = false
    let second = Task {
      secondEntered = true
      return try await loader.image(url, maxPixelSize: 160)
    }
    // The main actor cannot observe this flag until the second consumer awaits the transfer.
    await until { secondEntered }
    first.cancel()
    responses.finish()
    let remaining = try await second.value
    #expect(remaining.image.width > 0)
    if case .success = await first.result { Issue.record("Cancelled image delivered a result") }
    #expect(responses.count == 1)
  }

  // @wu-test type=behavior | scope=Image transfer bounds | protects=Reject oversized originals before decoding and reject credential-bearing or insecure image URLs
  @Test func rejectsOversizedAndUnsafeImages() async throws {
    let responses = ImageResponses(data: try png())
    responses.length = String(RemoteImageLoader.maximumBytes + 1)
    let loader = make(responses)
    defer { loader.clear() }
    do {
      _ = try await loader.image(url, maxPixelSize: 80)
      Issue.record("Oversized image was accepted")
    } catch {
      #expect((error as? URLError)?.code == .dataLengthExceedsMaximum)
    }
    let unsafe = [
      "http://images.example.test/a.png", "https://user:pass@images.example.test/a.png",
    ]
    for address in unsafe {
      do {
        _ = try await loader.image(URL(string: address)!, maxPixelSize: 80)
        Issue.record("Unsafe image URL was accepted")
      } catch {
        #expect((error as? URLError)?.code == .unsupportedURL)
      }
    }
    #expect(responses.count == 1)
  }

  // @wu-test type=integration | scope=First-screen image geometry | protects=An empty cover still starts loading when visible and distant covers wait outside the viewport
  @Test func emptyCoverLoadsOnlyWhenItsFrameReachesTheViewport() async throws {
    let responses = ImageResponses(data: try png())
    let loader = make(responses)
    defer { loader.clear() }
    _ = NSApplication.shared
    var measured = false
    let view = NSHostingView(
      rootView: CoverProbe(url: url, loader: loader, offset: 2000) { measured = true })
    let frame = NSRect(x: 0, y: 0, width: 400, height: 400)
    let window = NSWindow(
      contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.contentView = view
    view.frame = frame
    view.layoutSubtreeIfNeeded()
    await until { measured }
    #expect(measured)
    #expect(responses.count == 0)
    view.rootView = CoverProbe(url: url, loader: loader, offset: 0) {}
    view.layoutSubtreeIfNeeded()
    await until { responses.count == 1 }
    #expect(responses.count == 1)
  }

  private func make(_ responses: ImageResponses) -> RemoteImageLoader {
    ImageProtocol.lock.withLock { ImageProtocol.responses = responses }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [ImageProtocol.self]
    return RemoteImageLoader(
      configuration: configuration,
      cache: URLCache(memoryCapacity: 1024 * 1024, diskCapacity: 0))
  }

  private func png(width: Int = 80, height: Int = 40) throws -> Data {
    let context = try #require(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(red: 0.3, green: 0.5, blue: 0.8, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
  }
}

private struct CoverProbe: View {
  let url: URL
  let loader: RemoteImageLoader
  let offset: CGFloat
  let measured: () -> Void
  var body: some View {
    ZStack(alignment: .topLeading) {
      CoverImage(name: url.absoluteString, loader: loader)
        .frame(width: 200, height: 100)
        .offset(y: offset)
        .onGeometryChange(for: CGRect.self) {
          $0.frame(in: .named("card-workspace"))
        } action: { _ in
          measured()
        }
    }
    .frame(width: 400, height: 400, alignment: .topLeading)
    .environment(\.imageViewport, CGRect(x: 0, y: 0, width: 400, height: 400))
    .coordinateSpace(name: "card-workspace")
  }
}

private final class ImageResponses: @unchecked Sendable {
  private let lock = NSLock()
  private var data: Data
  private var cacheControl: String
  private var requests: [ImageProtocol] = []
  private let held: Bool
  var length: String?
  var count: Int { lock.withLock { requests.count } }

  init(data: Data, cacheControl: String = "no-cache", held: Bool = false) {
    self.data = data
    self.cacheControl = cacheControl
    self.held = held
  }
  func replace(_ data: Data) { lock.withLock { self.data = data } }
  func setCacheControl(_ value: String) { lock.withLock { cacheControl = value } }
  func start(_ request: ImageProtocol) {
    lock.withLock { requests.append(request) }
    if !held { finish(request) }
  }
  func finish() {
    let requests = lock.withLock { self.requests }
    for request in requests { finish(request) }
  }
  private func finish(_ request: ImageProtocol) {
    let (data, cacheControl) = lock.withLock { (self.data, self.cacheControl) }
    var headers = ["Content-Type": "image/png", "Cache-Control": cacheControl]
    if let length { headers["Content-Length"] = length }
    let response = HTTPURLResponse(
      url: request.request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
    request.client?.urlProtocol(request, didReceive: response, cacheStoragePolicy: .notAllowed)
    request.client?.urlProtocol(request, didLoad: data)
    request.client?.urlProtocolDidFinishLoading(request)
  }
}

private final class ImageProtocol: URLProtocol, @unchecked Sendable {
  static let lock = NSLock()
  nonisolated(unsafe) static var responses: ImageResponses?
  override class func canInit(with request: URLRequest) -> Bool {
    request.url?.host == "images.example.test"
  }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() { Self.lock.withLock { Self.responses }?.start(self) }
  override func stopLoading() {}
}
