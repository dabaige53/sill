import AppKit
import SwiftUI

private struct ImageViewportKey: EnvironmentKey {
  static let defaultValue: CGRect? = nil
}

extension EnvironmentValues {
  var imageViewport: CGRect? {
    get { self[ImageViewportKey.self] }
    set { self[ImageViewportKey.self] = newValue }
  }
}

/// Fixed decoding sizes keep a live window resize from cancelling and restarting image loads.
/// Images just beyond the viewport load ahead; distant cards do not compete with the first row.
struct RemoteImage<Content: View>: View {
  let url: URL
  var maxPixelSize = RemoteImageLoader.coverPixels
  var loader = RemoteImageLoader.shared
  @ViewBuilder var content: (AsyncImagePhase) -> Content
  @Environment(\.imageViewport) private var viewport
  @State private var nearViewport = false
  @State private var phase = AsyncImagePhase.empty
  @State private var loaded: Request?

  private struct Request: Hashable {
    let url: URL
    let pixels: Int
  }

  var body: some View {
    let request = Request(url: url, pixels: maxPixelSize)
    let visibleArea = viewport
    let alreadyLoaded = loaded == request && phase.image != nil
    let displayPhase: AsyncImagePhase =
      if alreadyLoaded {
        phase
      } else if let cached = loader.cachedImage(for: url, maxPixelSize: maxPixelSize) {
        .success(Image(nsImage: NSImage(cgImage: cached, size: .zero)))
      } else {
        loaded == request ? phase : .empty
      }
    content(displayPhase)
      .background {
        // Once this image enters the near-viewport zone (or finishes loading), unmount the
        // geometry observer completely so scrolling incurs zero geometry checks per card.
        if !nearViewport && !alreadyLoaded {
          Color.clear.onGeometryChange(for: Bool.self) { geometry in
            guard let viewport = visibleArea else { return true }
            let nearby = viewport.insetBy(dx: 0, dy: -viewport.height / 2)
            return nearby.intersects(geometry.frame(in: .named("card-workspace")))
          } action: {
            if $0 { nearViewport = true }
          }
        }
      }
      .task(id: nearViewport ? request : nil) {
        guard nearViewport else { return }
        if loaded == request, phase.image != nil { return }
        if loaded != request {
          loaded = request
          phase = .empty
        }
        do {
          let bitmap = try await loader.image(url, maxPixelSize: maxPixelSize)
          try Task.checkCancellation()
          phase = .success(Image(nsImage: NSImage(cgImage: bitmap.image, size: .zero)))
        } catch is CancellationError {
        } catch {
          guard !Task.isCancelled else { return }
          phase = .failure(error)
        }
      }
  }
}
