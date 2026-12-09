import AppKit
import QuartzCore
import SillKit
import SwiftUI

/// The card area. It observes the feed's entries and the preferences that change every card;
/// each tile observes only its own state. Hosted in a native AppKit `NSScrollView` so vertical
/// scrolling moves `NSClipView` directly with zero SwiftUI `ScrollViewCommitMutation` graph churn.
struct FeedView: View {
  let geometry: ColumnGeometry
  let scroll: FeedScroll
  let topInset: CGFloat
  var horizontalInset: CGFloat = 0
  @Environment(Workspace.self) private var workspace
  @Environment(Feed.self) private var feed
  @Environment(Selection.self) private var selection
  @Environment(Reader.self) private var reader
  @Environment(CardMenu.self) private var menu
  @Environment(CardDrag.self) private var drag
  @Environment(\.cardIntents) private var cardIntents
  @Environment(\.relatedCards) private var relatedCards
  @Environment(\.imageViewport) private var imageViewport
  @Environment(\.openURL) private var openURL
  @Environment(\.colorScheme) private var colorScheme
  @State private var heightBox = FeedHeightBox()

  var body: some View {
    let preferences = workspace.preferences
    let context = CardContext(
      now: feed.now, query: feed.query.trimmingCharacters(in: .whitespaces),
      fadeRead: preferences.fadeRead, appearance: preferences.cardAppearance,
      paddingScale: preferences.cardPadding.scale, columnWidth: geometry.columnWidth)
    let isEmpty = feed.empty != .none
    let content = FeedHostedContent(
      geometry: geometry,
      scroll: scroll,
      topInset: topInset,
      horizontalInset: horizontalInset,
      context: context,
      preferences: preferences,
      shelf: shelf,
      onHeight: { [heightBox] masonryHeight in
        heightBox.update(topInset + masonryHeight + AppleMetrics.feedBottom)
      }
    )
    .environment(workspace)
    .environment(feed)
    .environment(selection)
    .environment(reader)
    .environment(menu)
    .environment(drag)
    .environment(\.cardIntents, cardIntents)
    .environment(\.relatedCards, relatedCards)
    .environment(\.imageViewport, imageViewport)
    .environment(\.openURL, openURL)
    .environment(\.colorScheme, colorScheme)

    NativeFeedScrollView(
      content: content,
      scroll: scroll,
      request: feed.scrollRequest,
      restored: { feed.restoredScroll($0, at: $1) },
      heightBox: heightBox,
      isEmpty: isEmpty
    )
    .onChange(of: feed.entries) { PointerRouter.shared.clearHover() }
  }

  /// Browsing only, after the last page, and only with something on the shelf.
  private var shelf: Bool { !feed.filtering && !feed.hasMore && feed.shelfCount > 0 }
}

@MainActor final class FeedHeightBox {
  var value: CGFloat = 0
  var onChange: ((CGFloat) -> Void)?

  func update(_ next: CGFloat) {
    guard abs(next - value) > 0.5 else { return }
    value = next
    onChange?(next)
  }
}

private struct FeedHostedContent: View {
  let geometry: ColumnGeometry
  let scroll: FeedScroll
  let topInset: CGFloat
  let horizontalInset: CGFloat
  let context: CardContext
  let preferences: Preferences
  let shelf: Bool
  let onHeight: @MainActor (CGFloat) -> Void
  @Environment(Workspace.self) private var workspace
  @Environment(Feed.self) private var feed
  @Environment(Reader.self) private var reader

  var body: some View {
    VStack(spacing: 0) {
      Color.clear.frame(height: topInset)
      if feed.empty != .none {
        EmptyFeed(empty: feed.empty)
        if shelf {
          ShelfEntry(count: feed.shelfCount).frame(width: geometry.columnWidth)
        }
      } else {
        MasonryLayout(
          geometry: geometry,
          origin: CGPoint(x: horizontalInset, y: topInset),
          onFrames: { [reader] frames in
            for (id, frame) in frames { reader.cardFrames[id] = frame }
          },
          onHeight: onHeight
        ) {
          ForEach(feed.entries) { entry in
            FeedEntryView(entry: entry, context: context)
              .transition(feed.animateChanges ? FeedMotion.arrival : .identity)
              .layoutValue(key: FeedItemID.self, value: entry.measurementID)
              .layoutValue(
                key: FeedItemVersion.self, value: entryVersion(entry, query: context.query)
              )
              .layoutValue(key: FeedCardID.self, value: entry.standaloneCardID)
              .layoutValue(
                key: StackSpacing.self, value: entry.isStack ? AppleMetrics.stackLayoutExtra : 0)
          }
          // Web `ShelfView`: one more item after the last page of the desk.
          if shelf { ShelfEntry(count: feed.shelfCount).transition(.opacity) }
        }
        .frame(width: geometry.width)
        .animation(
          feed.animateChanges && !Motion.keyboardDriven ? Motion.layout : nil, value: feed.entries
        )
        // Window geometry follows AppKit immediately; only explicit preference changes animate.
        .animation(Motion.keyboardDriven ? nil : Motion.layout, value: preferences)
        .onAppear { feed.entered = true }
      }
      Color.clear.frame(height: AppleMetrics.feedBottom)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .ignoresSafeArea()
    .coordinateSpace(name: "feed-content")
    .modifier(FeedPullOffset(refresh: scroll.refresh))
  }

  /// Cheap hash of inputs that can change an entry's rendered height; hover, selection, read fade
  /// and flight visibility never change card height and reuse cached measurements in O(1).
  private func entryVersion(_ entry: FeedEntry, query: String) -> Int {
    var hasher = Hasher()
    hasher.combine(query)
    switch entry {
    case .card(let id):
      hasher.combine(0)
      if let card = workspace.model(id) { hasher.combine(card.fingerprint) }
      let state = workspace.state(id)
      hasher.combine(state.snoozedUntil > 0)
      hasher.combine(state.reminderDone)
    case .stack(let key, let ids):
      hasher.combine(1)
      hasher.combine(ids)
      hasher.combine(feed.stackPosition(key).index)
    case .openStack(_, let ids):
      hasher.combine(2)
      hasher.combine(ids.count)
      for id in ids {
        hasher.combine(id)
        if let card = workspace.model(id) { hasher.combine(card.fingerprint) }
      }
    }
    return hasher.finalize()
  }
}

/// Native AppKit `NSScrollView` hosting the feed's `NSHostingView`. Scrolling mutates only
/// `NSClipView.bounds` in AppKit/Core Animation — never firing SwiftUI `ScrollViewCommitMutation`
/// or `AG::Graph::propagate_dirty` per frame.
struct NativeFeedScrollView<Content: View>: NSViewRepresentable {
  let content: Content
  let scroll: FeedScroll
  let request: Feed.ScrollRequest?
  let restored: (Feed.ScrollRequest, CGFloat) -> Void
  let heightBox: FeedHeightBox
  let isEmpty: Bool

  func makeCoordinator() -> Coordinator { Coordinator(scroll: scroll) }

  func makeNSView(context: Context) -> ContainerScrollView {
    let scrollView = Self.makeScrollView()

    let document = FlippedDocumentView()
    document.wantsLayer = true
    let hosting = NSHostingView(rootView: content)
    hosting.sizingOptions = []
    hosting.safeAreaRegions = []
    hosting.wantsLayer = true
    document.addSubview(hosting)
    scrollView.documentView = document

    let coordinator = context.coordinator
    coordinator.scrollView = scrollView
    coordinator.documentView = document
    coordinator.hostingView = hosting
    coordinator.restored = restored
    scrollView.onLayout = { [weak coordinator] in coordinator?.syncDocumentSize() }
    heightBox.onChange = { [weak coordinator] _ in coordinator?.syncDocumentSize() }
    coordinator.heightBox = heightBox
    coordinator.isEmpty = isEmpty
    coordinator.connect()
    coordinator.restore(request)
    return scrollView
  }

  static func makeScrollView() -> ContainerScrollView {
    let scrollView = ContainerScrollView()
    let clipView = FeedClipView()
    clipView.drawsBackground = false
    clipView.wantsLayer = true
    clipView.onProgrammaticScroll = { [weak scrollView] in scrollView?.stopAnimations() }
    scrollView.contentView = clipView
    scrollView.wantsLayer = true
    scrollView.drawsBackground = false
    scrollView.borderType = .noBorder
    // Keep AppKit's vertical scroller infrastructure and elasticity enabled so trackpad/mouse
    // momentum scrolling glides natively; `HiddenScroller` + `.overlay` hides the indicator with
    // zero horizontal layout footprint.
    scrollView.scrollerStyle = .overlay
    scrollView.hasVerticalScroller = true
    scrollView.verticalScroller = HiddenScroller()
    scrollView.hasHorizontalScroller = false
    scrollView.autohidesScrollers = true
    scrollView.verticalScrollElasticity = .allowed
    scrollView.horizontalScrollElasticity = .none
    scrollView.usesPredominantAxisScrolling = true
    scrollView.scrollsDynamically = true
    scrollView.automaticallyAdjustsContentInsets = false
    scrollView.contentInsets = NSEdgeInsetsZero
    return scrollView
  }

  func updateNSView(_ scrollView: ContainerScrollView, context: Context) {
    let coordinator = context.coordinator
    coordinator.scroll = scroll
    coordinator.restored = restored
    coordinator.heightBox = heightBox
    coordinator.isEmpty = isEmpty
    heightBox.onChange = { [weak coordinator] _ in coordinator?.syncDocumentSize() }
    coordinator.hostingView?.rootView = content
    coordinator.syncDocumentSize()
    coordinator.restore(request)
  }

  static func dismantleNSView(_ scrollView: ContainerScrollView, coordinator: Coordinator) {
    coordinator.disconnect()
  }

  /// Keeps the top edge clamped at `y >= 0` so `FeedRefresh` is the sole top-pull controller
  /// (never stacking AppKit elastic overscroll on top of pull-to-refresh).
  final class FeedClipView: NSClipView {
    var onProgrammaticScroll: (() -> Void)?

    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
      var rect = super.constrainBoundsRect(proposedBounds)
      if rect.origin.y < 0 { rect.origin.y = 0 }
      return rect
    }

    override func setBoundsOrigin(_ newOrigin: NSPoint) {
      super.setBoundsOrigin(NSPoint(x: newOrigin.x, y: max(0, newOrigin.y)))
    }

    override func scroll(to newOrigin: NSPoint) {
      onProgrammaticScroll?()
      super.scroll(to: NSPoint(x: newOrigin.x, y: max(0, newOrigin.y)))
    }
  }

  final class ContainerScrollView: NSScrollView {
    var onLayout: (() -> Void)?
    private var lastTrackTime: TimeInterval?
    private var lastMomentumTime: TimeInterval?
    private var momentumStartTime: TimeInterval?
    private var bottomOvershootRaw: CGFloat = 0
    private var discreteVelocity: CGFloat = 0
    private var reboundPosition: CGFloat = 0
    private var reboundVelocity: CGFloat = 0
    private var rebounding = false
    private var displayLink: CADisplayLink?
    private var lastLinkTimestamp: CFTimeInterval = 0

    override func layout() {
      if scrollerStyle != .overlay { scrollerStyle = .overlay }
      super.layout()
      onLayout?()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
      if newWindow == nil { stopAnimations() }
      super.viewWillMove(toWindow: newWindow)
    }

    func stopAnimations() {
      displayLink?.invalidate()
      displayLink = nil
      lastLinkTimestamp = 0
      discreteVelocity = 0
      rebounding = false
      reboundPosition = 0
      reboundVelocity = 0
      bottomOvershootRaw = 0
      lastTrackTime = nil
      lastMomentumTime = nil
      momentumStartTime = nil
    }

    private var maxVerticalOffset: CGFloat {
      guard let doc = documentView else { return 0 }
      return max(0, doc.bounds.height - contentView.bounds.height)
    }

    private func applyOffset(_ y: CGFloat) {
      contentView.setBoundsOrigin(NSPoint(x: 0, y: max(0, y)))
      reflectScrolledClipView(contentView)
    }

    override func scrollWheel(with event: NSEvent) {
      let dx = event.scrollingDeltaX
      let dy = event.scrollingDeltaY
      let isHorizontal = abs(dx) > abs(dy) && event.momentumPhase.isEmpty
      if isHorizontal {
        super.scrollWheel(with: event)
        return
      }

      let now = event.timestamp
      let maxY = maxVerticalOffset

      // Discrete mouse wheel: feed bounded velocity into a 120Hz exponential-decay glide.
      if !event.hasPreciseScrollingDeltas && event.phase.isEmpty && event.momentumPhase.isEmpty {
        guard dy != 0 else { return }
        rebounding = false
        bottomOvershootRaw = 0
        discreteVelocity = FeedScrollPacing.discreteVelocity(
          current: discreteVelocity, deltaY: dy, lineHeight: AppleMetrics.wheelLineHeight)
        ensureDisplayLink()
        return
      }

      // Two fingers touching the trackpad immediately brake any running glide or rebound.
      if event.phase.contains(.mayBegin) || event.phase.contains(.began) {
        let liveOvershoot = max(0, contentView.bounds.minY - maxY)
        stopAnimations()
        if liveOvershoot > 0 {
          bottomOvershootRaw = FeedScrollPacing.inverseRubberBand(displaced: liveOvershoot)
        }
        lastTrackTime = now
      }

      // Momentum phase (fingers lifted): apply card-desk velocity cap and crisp friction.
      if !event.momentumPhase.isEmpty {
        if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
          momentumStartTime = nil
          lastMomentumTime = nil
          if contentView.bounds.minY > maxY {
            startBottomRebound(from: contentView.bounds.minY - maxY)
          }
          return
        }
        guard dy != 0 else { return }
        let start = momentumStartTime ?? now
        momentumStartTime = start
        let dt = lastMomentumTime.map { now - $0 } ?? (1.0 / 120.0)
        lastMomentumTime = now
        let step = FeedScrollPacing.momentumStep(deltaY: dy, dt: dt, elapsed: now - start)
        let currentY = contentView.bounds.minY
        let nextY = currentY + step
        if nextY <= 0 {
          applyOffset(0)
        } else if nextY >= maxY {
          if currentY < maxY {
            applyOffset(maxY)
          } else {
            // Soft bottom bounce on momentum arrival, then settle back cleanly.
            let carry = step * 0.25
            let displaced = min(FeedScrollPacing.rubberDimension * 0.35, (currentY - maxY) + carry)
            applyOffset(maxY + max(0, displaced))
            if displaced > 0.5 { startBottomRebound(from: displaced) }
          }
        } else {
          applyOffset(nextY)
        }
        return
      }

      // Track phase ended / cancelled: settle bottom rubber-band if stretched past maxY.
      if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
        lastTrackTime = nil
        let overshoot = max(0, contentView.bounds.minY - maxY)
        if overshoot > 0.5 { startBottomRebound(from: overshoot) }
        return
      }

      // Active track phase (fingers down): 1:1 below knee speed, soft ceiling on violent swipes.
      guard dy != 0 else { return }
      let dt = lastTrackTime.map { now - $0 } ?? (1.0 / 120.0)
      lastTrackTime = now
      let step = FeedScrollPacing.trackStep(deltaY: dy, dt: dt)
      let currentY = contentView.bounds.minY
      if bottomOvershootRaw > 0 || (currentY >= maxY && step > 0) {
        bottomOvershootRaw = max(0, bottomOvershootRaw + step)
        if bottomOvershootRaw > 0 {
          applyOffset(maxY + FeedScrollPacing.rubberBand(overshoot: bottomOvershootRaw))
        } else {
          applyOffset(maxY)
        }
        return
      }
      applyOffset(min(maxY, max(0, currentY + step)))
    }

    private func startBottomRebound(from overshoot: CGFloat) {
      bottomOvershootRaw = 0
      discreteVelocity = 0
      reboundPosition = overshoot
      reboundVelocity = 0
      rebounding = true
      ensureDisplayLink()
    }

    private func ensureDisplayLink() {
      guard displayLink == nil else { return }
      let link = self.displayLink(target: self, selector: #selector(stepDisplayLink(_:)))
      link.add(to: .main, forMode: .common)
      displayLink = link
      lastLinkTimestamp = 0
    }

    @objc private func stepDisplayLink(_ link: CADisplayLink) {
      let dt: Double =
        lastLinkTimestamp > 0
        ? min(1.0 / 20.0, max(1.0 / 240.0, link.timestamp - lastLinkTimestamp))
        : (1.0 / 120.0)
      lastLinkTimestamp = link.timestamp
      let maxY = maxVerticalOffset

      if rebounding {
        // Critically damped spring back to maxY (stiffness 280, damping 33.5).
        let accel = -280 * reboundPosition - 33.5 * reboundVelocity
        reboundVelocity += accel * CGFloat(dt)
        reboundPosition += reboundVelocity * CGFloat(dt)
        if abs(reboundPosition) < 0.3 && abs(reboundVelocity) < 4 {
          rebounding = false
          reboundPosition = 0
          reboundVelocity = 0
          applyOffset(maxY)
          stopAnimations()
        } else {
          applyOffset(maxY + max(0, reboundPosition))
        }
        return
      }

      if abs(discreteVelocity) > 8 {
        let currentY = contentView.bounds.minY
        let nextY = currentY + discreteVelocity * CGFloat(dt)
        if nextY <= 0 {
          applyOffset(0)
          stopAnimations()
          return
        }
        if nextY >= maxY {
          applyOffset(maxY)
          stopAnimations()
          return
        }
        applyOffset(nextY)
        discreteVelocity *= CGFloat(pow(FeedScrollPacing.discreteDecelerationPerMs, dt * 1000))
        return
      }

      stopAnimations()
    }
  }

  /// Visually invisible overlay scroller that keeps AppKit's native vertical momentum and
  /// responsive scrolling active while matching `.scrollIndicators(.hidden)`.
  final class HiddenScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }
    override init(frame frameRect: NSRect) {
      super.init(frame: frameRect)
      super.alphaValue = 0
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var alphaValue: CGFloat {
      get { 0 }
      set { super.alphaValue = 0 }
    }
    override func draw(_ dirtyRect: NSRect) {}
    override func drawKnob() {}
    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }

  final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
  }

  @MainActor final class Coordinator {
    var scroll: FeedScroll
    weak var scrollView: ContainerScrollView?
    weak var documentView: FlippedDocumentView?
    var hostingView: NSHostingView<Content>?
    var heightBox: FeedHeightBox?
    var isEmpty = false
    var restored: (Feed.ScrollRequest, CGFloat) -> Void = { _, _ in }
    private var request: Feed.ScrollRequest?
    private var boundsObserver: NSObjectProtocol?
    private var wheelMonitor: Any?
    private var syncingSize = false

    init(scroll: FeedScroll) { self.scroll = scroll }

    func connect() {
      guard boundsObserver == nil, let view = scrollView, let document = documentView else {
        return
      }
      scroll.scrollView = view
      scroll.contentProbe = document
      view.contentView.postsBoundsChangedNotifications = true
      boundsObserver = NotificationCenter.default.addObserver(
        forName: NSView.boundsDidChangeNotification, object: view.contentView, queue: nil
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          guard let self, let view = self.scrollView, let doc = view.documentView else { return }
          self.scroll.scrolled(
            offset: view.contentView.bounds.minY, top: view.contentView.contentInsets.top,
            visible: view.contentView.bounds.height, content: doc.bounds.height)
        }
      }
      wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
        nonisolated(unsafe) let event = event
        return MainActor.assumeIsolated { self?.scroll.receive(event) == true } ? nil : event
      }
      syncDocumentSize()
    }

    func syncDocumentSize() {
      if syncingSize {
        DispatchQueue.main.async { [weak self] in self?.syncDocumentSize() }
        return
      }
      syncingSize = true
      defer { syncingSize = false }
      guard let view = scrollView, let doc = documentView, let hosting = hostingView else { return }
      let viewport = view.contentView.bounds.size
      guard viewport.width > 0 else { return }
      let desiredHeight: CGFloat
      if isEmpty || (heightBox?.value ?? 0) <= 0 {
        let fit = hosting.fittingSize.height
        desiredHeight = max(viewport.height, fit.isFinite ? fit : 0)
      } else {
        desiredHeight = max(viewport.height, heightBox?.value ?? 0)
      }
      let targetSize = CGSize(width: viewport.width, height: desiredHeight)
      if abs(doc.frame.width - targetSize.width) > 0.5
        || abs(doc.frame.height - targetSize.height) > 0.5
      {
        doc.frame = CGRect(origin: .zero, size: targetSize)
      }
      if hosting.frame != doc.bounds {
        hosting.frame = doc.bounds
      }
    }

    func restore(_ next: Feed.ScrollRequest?) {
      guard request != next else { return }
      request = next
      DispatchQueue.main.async { [weak self] in self?.applyScroll() }
    }

    private func applyScroll() {
      guard let request, let view = scrollView, let doc = view.documentView else { return }
      syncDocumentSize()
      doc.layoutSubtreeIfNeeded()
      scroll.scroll(to: request.offset)
      self.request = nil
      restored(request, scroll.offset)
    }

    func disconnect() {
      scrollView?.stopAnimations()
      heightBox?.onChange = nil
      scroll.refresh.cancel()
      scroll.moving.reset()
      if let wheelMonitor { NSEvent.removeMonitor(wheelMonitor) }
      wheelMonitor = nil
      if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
      boundsObserver = nil
      if scroll.scrollView === scrollView { scroll.scrollView = nil }
      if scroll.contentProbe === documentView { scroll.contentProbe = nil }
    }
  }
}

/// Card-desk scroll velocity & deceleration pacing (`FeedView` vertical scrolling).
/// Keeps finger-down tracking 1:1 at reading speeds, softly caps violent trackpad flicks so cards
/// remain scannable, applies crisp card-desk momentum friction, and integrates discrete mouse wheel
/// clicks into a smooth 120Hz exponential glide.
enum FeedScrollPacing {
  static let trackKneeSpeed: CGFloat = 2_800
  static let trackHeadroomSpeed: CGFloat = 1_800
  static let momentumMaxSpeed: CGFloat = 3_600
  static let momentumExtraFriction: Double = 0.55
  static let discreteImpulsePerPoint: CGFloat = 14
  static let discreteMaxSpeed: CGFloat = 2_800
  static let discreteDecelerationPerMs: Double = 0.994
  static let rubberDimension: CGFloat = 140
  static let rubberConstant: CGFloat = 0.55

  /// Track phase (fingers down): exact 1:1 up to `trackKneeSpeed`, smooth hyperbolic ceiling above.
  static func trackStep(deltaY: CGFloat, dt: TimeInterval) -> CGFloat {
    let raw = -deltaY
    guard raw != 0 else { return 0 }
    let clampedDt = CGFloat(max(1.0 / 240.0, min(1.0 / 20.0, dt)))
    let speed = abs(raw) / clampedDt
    guard speed > trackKneeSpeed else { return raw }
    let excess = speed - trackKneeSpeed
    let shaped =
      trackKneeSpeed + trackHeadroomSpeed * CGFloat(tanh(Double(excess / trackHeadroomSpeed)))
    return copysign(shaped * clampedDt, raw)
  }

  /// Momentum phase (fingers lifted): smooth velocity ceiling + card-desk exponential friction.
  static func momentumStep(deltaY: CGFloat, dt: TimeInterval, elapsed: TimeInterval) -> CGFloat {
    let raw = -deltaY
    guard raw != 0 else { return 0 }
    let clampedDt = CGFloat(max(1.0 / 240.0, min(1.0 / 20.0, dt)))
    let speed = abs(raw) / clampedDt
    let capped = momentumMaxSpeed * CGFloat(tanh(Double(speed / momentumMaxSpeed)))
    let damped = capped * CGFloat(exp(-max(0, elapsed) * momentumExtraFriction))
    return copysign(damped * clampedDt, raw)
  }

  /// Discrete mouse wheel: bounded impulse velocity with instant reversal on opposite scroll.
  static func discreteVelocity(current: CGFloat, deltaY: CGFloat, lineHeight: CGFloat) -> CGFloat {
    let raw = -deltaY * lineHeight
    guard raw != 0 else { return current }
    let base: CGFloat = current * raw < 0 ? 0 : current
    let next = base + raw * discreteImpulsePerPoint
    return max(-discreteMaxSpeed, min(discreteMaxSpeed, next))
  }

  /// Apple WWDC rubber-band curve (`dimension = 140`, `c = 0.55`) for bottom edge overscroll.
  static func rubberBand(overshoot: CGFloat) -> CGFloat {
    let clamped = max(0, overshoot)
    return (clamped * rubberDimension * rubberConstant)
      / (rubberDimension + rubberConstant * clamped)
  }

  static func inverseRubberBand(displaced: CGFloat) -> CGFloat {
    let limit = rubberDimension - 0.5
    let clamped = max(0, min(limit, displaced))
    return (clamped * rubberDimension) / (rubberConstant * (rubberDimension - clamped))
  }
}

/// Feed motion (motion.md): cards that stay move to their new place in `layout` 220ms; new cards
/// drop 10px from above in 220ms; leaving cards stop taking input and fade out where they were
/// in `fast` 140ms while the others close the gap.
@MainActor enum FeedMotion {
  static let arrival = AnyTransition.asymmetric(
    insertion: .opacity.combined(with: .offset(y: -AppleMetrics.motionDetailEnterY)),
    removal: .opacity.animation(Motion.fast))
}

/// Cards take the pointer only while the scroll area rests. Under a still pointer a moving list
/// would re-test every child's hover on every frame; items under the pointer lift once it rests.
struct RestingHover: ViewModifier {
  let moving: FeedMoving
  func body(content: Content) -> some View { content.allowsHitTesting(!moving.active) }
}

extension FeedEntry {
  var isStack: Bool {
    if case .stack = self { return true }
    return false
  }

  var standaloneCardID: String? {
    if case .card(let id) = self { return id }
    return nil
  }
}

private struct FeedEntryView: View {
  let entry: FeedEntry
  let context: CardContext
  @Environment(Workspace.self) private var workspace
  @Environment(Feed.self) private var feed
  @Environment(Selection.self) private var selection
  @Environment(Reader.self) private var reader

  var body: some View {
    switch entry {
    case .card(let id):
      if let card = workspace.model(id) {
        let state = workspace.state(id)
        CardTile(card: card, state: state, context: context, selecting: selection.active)
          .zIndex(state.menuOpen ? 10 : 0)
      }
    case .stack(let key, let ids):
      StackTile(
        key: key, cards: ids.compactMap(workspace.model), position: feed.stackPosition(key),
        width: max(1, context.columnWidth))
    case .openStack(let key, let ids):
      OpenStack(key: key, cards: ids.compactMap(workspace.model), context: context)
        .zIndex(ids.contains { workspace.state($0).menuOpen } ? 10 : 0)
    }
  }
}

/// No cards here: the existing empty state, top bar unchanged.
struct EmptyFeed: View {
  let empty: Feed.Empty
  @Environment(Feed.self) private var feed
  var body: some View {
    VStack(spacing: AppleMetrics.space8) {
      Text(title).font(.sans(AppleMetrics.font15)).foregroundStyle(AppleColors.secondary)
      if empty != .clean {
        Button(Copy.text("web.app.657d9cbf45ec")) { feed.clearFilter() }
          .buttonStyle(TextLinkStyle())
      }
    }
    .multilineTextAlignment(.center)
    .padding(.vertical, AppleMetrics.space32)
    .padding(.horizontal, AppleMetrics.space28)
    .frame(maxWidth: AppleMetrics.emptyMaxWidth)
    .padding(.top, AppleMetrics.space64)
  }
  private var title: String {
    switch empty {
    case .noMatch(let query): "\(Copy.text("web.search.noResultsPrefix"))\(query)」"
    case .filtered: Copy.text("web.app.4a684ec67af5")
    default: Copy.text("web.app.a510cac879f0")
    }
  }
}

/// Five or more unread cards from one source within an hour, as one deck. The top card follows
/// the hand; past a third of the width or a quick flick it flies out and the next one shows.
struct StackTile: View {
  let key: String
  let cards: [CardModel]
  let position: StackPosition
  let width: CGFloat
  @Environment(\.cardIntents) private var intents
  @State private var dragX: CGFloat = 0
  @State private var hovered = false
  @State private var pressed = false
  @State private var settling = false
  @State private var settlement = 0
  @State private var axis: Bool?
  @State private var dragOrigin: CGFloat = 0
  @State private var drawn = DrawnValue()
  @State private var wheelIdle: Task<Void, Never>?
  @FocusState private var focused: Bool

  var body: some View {
    let index = min(position.index, cards.count - 1)
    let shape = RoundedRectangle(cornerRadius: AppleMetrics.cardRadius, style: .continuous)
    ZStack {
      ForEach(Array(cards.enumerated()), id: \.element.id) { offset, card in
        if offset == index - 1 && dragX > 0 {
          deckCard(card, offset: offset, shape: shape, lifted: false)
            .offset(x: -width - AppleMetrics.space24 + dragX)
            .zIndex(4)
        } else if offset == index {
          deckCard(card, offset: offset, shape: shape, lifted: hovered || focused)
            .offset(x: dragX < 0 && index + 1 < cards.count ? dragX : 0)
            .zIndex(3)
        } else if offset == index + 1 {
          let reveal = dragX < 0 ? min(1, -dragX / max(1, width)) : 0
          deckCard(card, offset: offset, shape: shape, lifted: false, shadow: false)
            .offset(y: AppleMetrics.motionDeckInset * (1 - reveal))
            .zIndex(2)
        }
      }
    }
    .background(alignment: .bottom) { edges }
    .modifier(TrackDrawnValue(value: dragX, drawn: drawn))
    .scaleEffect(pressed ? AppleMetrics.motionPressScale : 1)
    .animation(Motion.press, value: pressed)
    .zIndex(dragX != 0 || settling ? 20 : 0)
    .contentShape(shape)
    .onHover { inside in
      hovered = inside
      StackWheel.shared.hover(key, inside: inside, scroll: wheel)
    }
    .gesture(deckGesture)
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification))
    { _ in
      guard axis != nil || settling || dragX != 0 else { return }
      interrupt()
      axis = nil
      pressed = false
      dragOrigin = 0
      withAnimation(Motion.deck) { dragX = 0 }
    }
    .focusable()
    .focusEffectDisabled()
    .focused($focused)
    .onKeyPress(.return) {
      intents.openStack(key)
      return .handled
    }
    .onKeyPress(.space) {
      intents.openStack(key)
      return .handled
    }
    .onKeyPress(.leftArrow) {
      settle(-1, keyboard: true)
      return .handled
    }
    .onKeyPress(.rightArrow) {
      settle(1, keyboard: true)
      return .handled
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      "\(cards.first?.sourceName ?? "")：\(cards.count)\(Copy.text("web.templates.50091bfc40b5"))"
    )
    .accessibilityAddTraits(.isButton)
    .accessibilityAction { intents.openStack(key) }
  }

  private func deckCard(
    _ card: CardModel, offset: Int, shape: RoundedRectangle, lifted: Bool, shadow: Bool = true
  ) -> some View {
    BodyStack {
      CardHead(card: card, text: card.sourceName) {
        HStack(spacing: 0) {
          Text("\(offset + 1)").foregroundStyle(AppleColors.primary).fontWeight(.semibold)
          Text("/\(cards.count)").foregroundStyle(AppleColors.secondary)
        }
        .font(.number(AppleMetrics.font13, .medium))
      }
      CardTitle(text: card.title)
      if !card.summary.isEmpty { CardSummary(text: card.summary) }
    }
    .clipShape(shape)
    .background(
      AnalyticRoundedSurface(
        shape: shape, fill: AppleColors.card, shadow: lifted ? .hover : .card, visible: shadow)
    )
    .overlay(
      shape.strokeBorder(
        lifted ? AppleColors.lineHover : AppleColors.lineCard, lineWidth: AppleMetrics.lineWidth)
    )
  }

  private var edges: some View {
    let radius = AppleMetrics.deckEdgeRadius
    let shape = UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius)
    return ZStack(alignment: .bottom) {
      shape.fill(AppleColors.card)
        .overlay(shape.stroke(AppleColors.lineCard, lineWidth: AppleMetrics.lineWidth))
        .shadow(.card)
        .opacity(AppleMetrics.deckEdgeDeepOpacity)
        .frame(height: AppleMetrics.deckEdgeHeight)
        .padding(.horizontal, AppleMetrics.deckEdgeDeepInset)
        .offset(y: AppleMetrics.deckEdgeDeepDrop)
      shape.fill(AppleColors.card)
        .overlay(shape.stroke(AppleColors.lineCard, lineWidth: AppleMetrics.lineWidth))
        .shadow(.card)
        .frame(height: AppleMetrics.deckEdgeHeight)
        .padding(.horizontal, AppleMetrics.deckEdgeInset)
        .offset(y: AppleMetrics.deckEdgeDrop)
    }
    .accessibilityHidden(true)
  }

  private var deckGesture: some Gesture {
    DragGesture(minimumDistance: 0)
      .onChanged { value in
        let dx = value.translation.width
        let dy = value.translation.height
        if axis == nil {
          guard max(abs(dx), abs(dy)) >= AppleMetrics.space6 else {
            pressed = true
            return
          }
          axis = abs(dx) > abs(dy)
          guard axis == true else {
            pressed = false
            return
          }
          interrupt()
          dragOrigin = dragX - dx
        }
        guard axis == true else { return }
        pressed = false
        // Horizontal only: the hand follows directly, one draw per frame.
        let index = position.index
        let travel = dragOrigin + dx
        dragX = travel < 0 ? (index + 1 < cards.count ? travel : 0) : (index > 0 ? travel : 0)
      }
      .onEnded { value in
        defer {
          pressed = false
          axis = nil
          dragOrigin = 0
        }
        guard axis != false else { return }
        if dragX == 0 {
          if max(abs(value.translation.width), abs(value.translation.height)) < AppleMetrics.space6
          {
            intents.openStack(key)
          }
          return
        }
        let speed = abs(value.velocity.width) / 1000
        let go =
          abs(dragX) > width * AppleMetrics.motionDeckTravel
          || (speed > AppleMetrics.motionDeckSpeed && abs(dragX) > AppleMetrics.motionDeckMinFlick)
        settle(go ? (dragX < 0 ? 1 : -1) : 0)
      }
  }

  /// Web trackpad deck: a sideways swipe drags the top card; past 35% of the width it goes to
  /// the next card, and a hand that stops for 140ms short of that lets the card settle back.
  /// Coasting after the hand lifts does nothing.
  private func wheel(_ delta: CGFloat) {
    if settling { interrupt() }
    wheelIdle?.cancel()
    let index = position.index
    let next = max(-width, min(width, dragX + delta))
    dragX = next < 0 ? (index + 1 < cards.count ? next : 0) : (index > 0 ? next : 0)
    if abs(dragX) > width * AppleMetrics.motionDeckWheelTravel {
      settle(dragX < 0 ? 1 : -1)
      return
    }
    wheelIdle = Task {
      try? await Task.sleep(for: .seconds(AppleMetrics.motionDeckWheelIdle))
      guard !Task.isCancelled, !settling, dragX != 0 else { return }
      settle(0)
    }
  }

  /// 260ms settle without bounce; at either end the card stays.
  private func interrupt() {
    settlement += 1
    wheelIdle?.cancel()
    Motion.instantly { dragX = drawn.value }
    settling = false
  }

  private func settle(_ direction: Int, keyboard: Bool = false) {
    settlement += 1
    let generation = settlement
    wheelIdle?.cancel()
    let target = position.index + direction
    guard direction == 0 || cards.indices.contains(target) else {
      withAnimation(Motion.deck) { dragX = 0 }
      return
    }
    if keyboard {
      Motion.instantly {
        position.index = target
        dragX = 0
      }
      settling = false
      return
    }
    settling = true
    let exit: CGFloat =
      direction == 1
      ? -width * AppleMetrics.motionDeckExitTravel
      : direction == -1 ? width + AppleMetrics.space24 : 0
    withAnimation(Motion.deck, completionCriteria: .logicallyComplete) {
      dragX = exit
    } completion: {
      guard generation == settlement else { return }
      Motion.instantly {
        if direction != 0 { position.index = target }
        dragX = 0
      }
      settling = false
    }
  }
}

/// An opened stack: a head with the source and a close link, then each card compact.
struct OpenStack: View {
  let key: String
  let cards: [CardModel]
  let context: CardContext
  @Environment(Workspace.self) private var workspace
  @Environment(Selection.self) private var selection
  @Environment(\.cardIntents) private var intents
  var body: some View {
    var compact = context
    compact.compact = true
    return VStack(spacing: AppleMetrics.space10) {
      HStack(spacing: AppleMetrics.space6) {
        if let first = cards.first {
          Icon(SourceKind.icon(first.sourceKind) ?? "rss", size: AppleMetrics.font15)
            .foregroundStyle(AppleColors.iconSecondary)
          Text("\(first.sourceName) · ") + Text("\(cards.count)").font(.number(AppleMetrics.font13))
        }
        Spacer(minLength: 0)
        Button(Copy.text("web.templates.afd4b783536b")) { intents.closeStack(key) }
          .buttonStyle(TextLinkStyle())
      }
      .font(.sans(AppleMetrics.font13))
      .foregroundStyle(AppleColors.secondary)
      .frame(minHeight: AppleMetrics.stackOpenHeadHeight)
      .padding(.horizontal, AppleMetrics.space4)
      ForEach(cards) { card in
        let state = workspace.state(card.id)
        CardTile(
          card: card, state: state, context: compact, selecting: selection.active,
          trackGeometry: true
        )
        .zIndex(state.menuOpen ? 10 : 0)
      }
    }
  }
}

/// Sideways scrolling goes to the stack under the pointer. One window-level monitor for every
/// stack; vertical scrolling and momentum pass through to the feed.
@MainActor final class StackWheel {
  static let shared = StackWheel()
  private var hovered: (key: String, scroll: (CGFloat) -> Void)?
  private var monitor: Any?

  func hover(_ key: String, inside: Bool, scroll: @escaping (CGFloat) -> Void) {
    if inside {
      hovered = (key, scroll)
    } else if hovered?.key == key {
      hovered = nil
    }
    install()
  }

  private func install() {
    guard monitor == nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
      let dx = event.scrollingDeltaX
      let dy = event.scrollingDeltaY
      let coasting = !event.momentumPhase.isEmpty
      let precise = event.hasPreciseScrollingDeltas
      guard abs(dx) > abs(dy) else { return event }
      let handled = MainActor.assumeIsolated {
        guard let stack = StackWheel.shared.hovered, PointerRouter.shared.enabled else {
          return false
        }
        if !coasting { stack.scroll(precise ? dx : dx * AppleMetrics.wheelLineHeight) }
        return true
      }
      return handled ? nil : event
    }
  }
}
