import SillKit
import SwiftUI

/// Web `columnGeometry`: the ideal column count, two while two minimum
/// columns still fit; three or more columns only at their ideal width.
/// @design feed-columns
struct ColumnGeometry: Equatable {
  var appearance = ContentAppearance()
  var paddingScale: CGFloat = 1
  var columns = 1
  var columnWidth: CGFloat = 0
  var gap: CGFloat = AppleMetrics.feedGap
  var inset: CGFloat = 0
  /// Width of the feed area (the window less its side margins).
  var width: CGFloat = 0

  init() {}

  init(width: CGFloat, preferences: Preferences) {
    appearance = preferences.cardAppearance
    paddingScale = preferences.cardPadding.scale
    let (min, ideal, _) = preferences.columns
    let baseGap =
      width < min * 2 + AppleMetrics.feedGap
      ? AppleMetrics.feedGapSmall
      : width < AppleMetrics.feedGapBreak ? AppleMetrics.feedGapMedium : AppleMetrics.feedGap
    let gap = baseGap * preferences.cardSpacing.scale
    let fits = Swift.max(1, Int(((width + gap) / (min + gap)).rounded(.down)))
    let columns = Swift.max(
      1,
      Swift.min(
        fits,
        Swift.max(Swift.min(2, fits), Int(((width + gap) / (ideal + gap)).rounded(.down)))))
    let columnWidth =
      columns == 1 ? width : (width - CGFloat(columns - 1) * gap) / CGFloat(columns)
    self.columns = columns
    self.columnWidth = Swift.max(0, columnWidth)
    self.gap = gap
    self.inset = (width - (CGFloat(columns) * columnWidth + CGFloat(columns - 1) * gap)) / 2
    self.width = width
  }

  /// The window width less the shared design margin on both sides.
  static func feedWidth(window: CGFloat) -> CGFloat {
    Swift.max(0, window - AppleMetrics.feedMargin * 2)
  }
}

/// Extra space a stack keeps below itself for its fanned edges.
struct StackSpacing: LayoutValueKey {
  static let defaultValue: CGFloat = 0
}

struct FeedItemID: LayoutValueKey { static let defaultValue = "" }
struct FeedItemVersion: LayoutValueKey { static let defaultValue = 0 }
struct FeedCardID: LayoutValueKey { static let defaultValue: String? = nil }

/// Shortest-column placement in feed order. Widths are fixed once; moving cards only translate.
struct MasonryLayout: Layout {
  let geometry: ColumnGeometry
  var origin: CGPoint = .zero
  var onFrames: (@MainActor ([String: CGRect]) -> Void)? = nil
  var onHeight: (@MainActor (CGFloat) -> Void)? = nil

  struct Cache {
    struct Measured {
      var version: Int
      var height: CGFloat
    }

    var frames: [CGRect] = []
    var height: CGFloat = 0
    var reportedHeight: CGFloat = -1
    var geometry: ColumnGeometry?
    var reportedOrigin: CGPoint?
    var minimums: [String: CGFloat] = [:]
    var measuredWidth: CGFloat = 0
    var measuredAppearance: ContentAppearance?
    var measuredPadding: CGFloat?
    var measuredByID: [String: Measured] = [:]
    var lastKeys: [(id: String, version: Int, extra: CGFloat)] = []

    mutating func height(_ measured: CGFloat, for id: String, versionChanged: Bool = false)
      -> CGFloat
    {
      if versionChanged, !id.isEmpty { minimums[id] = nil }
      let height = max(measured, minimums[id] ?? 0)
      if !id.isEmpty { minimums[id] = height }
      return height
    }

    mutating func prepare(_ geometry: ColumnGeometry) {
      guard
        measuredWidth != geometry.columnWidth || measuredAppearance != geometry.appearance
          || measuredPadding != geometry.paddingScale
      else { return }
      minimums.removeAll()
      measuredByID.removeAll(keepingCapacity: true)
      lastKeys.removeAll(keepingCapacity: true)
      measuredWidth = geometry.columnWidth
      measuredAppearance = geometry.appearance
      measuredPadding = geometry.paddingScale
    }
  }

  func makeCache(subviews: Subviews) -> Cache { Cache() }

  func updateCache(_ cache: inout Cache, subviews: Subviews) {
    // Keep per-item measured heights across state-only updates (hover, moving, flight hiding,
    // remote image completion). Only subviews whose `FeedItemVersion` changed or whose column
    // geometry changed will re-run `sizeThatFits`.
    guard cache.geometry == geometry, cache.lastKeys.count == subviews.count else {
      cache.geometry = nil
      return
    }
    if cache.reportedHeight != cache.height, let onHeight {
      let height = cache.height
      cache.reportedHeight = height
      MainActor.assumeIsolated { onHeight(height) }
    }
    for (index, subview) in subviews.enumerated() {
      let prev = cache.lastKeys[index]
      if prev.id != subview[FeedItemID.self]
        || prev.version != subview[FeedItemVersion.self]
        || prev.extra != subview[StackSpacing.self]
      {
        cache.geometry = nil
        return
      }
    }
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
    if cache.geometry != geometry || cache.frames.count != subviews.count {
      measure(subviews, &cache)
    }
    return CGSize(width: geometry.width, height: cache.height)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
  ) {
    let needsMeasure = cache.geometry != geometry || cache.frames.count != subviews.count
    if needsMeasure {
      measure(subviews, &cache)
    }
    if needsMeasure || cache.reportedOrigin != origin, let onFrames {
      var mapped: [String: CGRect] = [:]
      mapped.reserveCapacity(subviews.count)
      if cache.reportedHeight != cache.height, let onHeight {
        let height = cache.height
        cache.reportedHeight = height
        MainActor.assumeIsolated { onHeight(height) }
      }
      for (index, subview) in subviews.enumerated() {
        if let cardID = subview[FeedCardID.self] {
          mapped[cardID] = cache.frames[index].offsetBy(dx: origin.x, dy: origin.y)
        }
      }
      cache.reportedOrigin = origin
      MainActor.assumeIsolated { onFrames(mapped) }
    }
    if cache.reportedHeight != cache.height, let onHeight {
      let height = cache.height
      cache.reportedHeight = height
      MainActor.assumeIsolated { onHeight(height) }
    }
    for (index, subview) in subviews.enumerated() {
      let frame = cache.frames[index]
      subview.place(
        at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
        proposal: ProposedViewSize(width: frame.width, height: frame.height))
    }
  }

  private func measure(_ subviews: Subviews, _ cache: inout Cache) {
    cache.prepare(geometry)
    let columns = Swift.max(1, geometry.columns)
    var heights = Array(repeating: CGFloat(0), count: columns)
    var frames: [CGRect] = []
    frames.reserveCapacity(subviews.count)
    var nextKeys: [(id: String, version: Int, extra: CGFloat)] = []
    nextKeys.reserveCapacity(subviews.count)
    var liveIDs: Set<String> = []
    liveIDs.reserveCapacity(subviews.count)
    let proposal = ProposedViewSize(width: geometry.columnWidth, height: nil)

    for subview in subviews {
      var column = 0
      for col in 1..<columns where heights[col] < heights[column] - 1 { column = col }
      let id = subview[FeedItemID.self]
      let version = subview[FeedItemVersion.self]
      let extra = subview[StackSpacing.self]
      nextKeys.append((id: id, version: version, extra: extra))
      if !id.isEmpty { liveIDs.insert(id) }

      let measured: CGFloat
      let versionChanged: Bool
      if !id.isEmpty, let cached = cache.measuredByID[id], cached.version == version {
        measured = cached.height
        versionChanged = false
      } else {
        versionChanged = !id.isEmpty && cache.measuredByID[id] != nil
        measured = subview.sizeThatFits(proposal).height
        if !id.isEmpty {
          cache.measuredByID[id] = Cache.Measured(version: version, height: measured)
        }
      }
      let height = cache.height(measured, for: id, versionChanged: versionChanged)
      frames.append(
        CGRect(
          x: geometry.inset + CGFloat(column) * (geometry.columnWidth + geometry.gap),
          y: heights[column], width: geometry.columnWidth, height: height))
      heights[column] += height + geometry.gap + extra
    }
    if cache.measuredByID.count > liveIDs.count {
      cache.measuredByID = cache.measuredByID.filter { liveIDs.contains($0.key) }
    }
    if cache.minimums.count > liveIDs.count {
      cache.minimums = cache.minimums.filter { liveIDs.contains($0.key) }
    }
    cache.frames = frames
    cache.lastKeys = nextKeys
    cache.geometry = geometry
    cache.height = Swift.max(0, (heights.max() ?? 0) - geometry.gap)
  }
}
