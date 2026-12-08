import AppKit
import Observation
import SillKit
import SwiftUI

/// What one open layer draws from its scrolling: finish ring, chrome and progress.
/// Only the few small views that move observe it; the article text never redraws per frame.
@MainActor @Observable final class ReaderMotion {
  /// Bottom pull past the end (0…`gesture-finish-distance`).
  var finish: CGFloat = 0
  var confirmed = false
  var scrolled = false
  var toolsHidden = false
  /// Updated directly on the CALayer progress bar so scrolling never triggers 120Hz SwiftUI passes.
  @ObservationIgnored var progress: Double = 0
  /// Active outline section index; observed only by the outline sidebar.
  var activeHeading: Int?

  var contentOffset: CGFloat { -finish * AppleMetrics.gestureFinishTravel }
  var dimOpacity: Double { 1 }
}

/// Connects a layer's NSScrollView: position, end of text, edge pulls and chrome hiding.
@MainActor final class ReaderScroll {
  let motion = ReaderMotion()
  let moving = FeedMoving()
  var inputAllowed: () -> Bool = { true }
  weak var scrollView: NSScrollView?
  /// Direct CALayer callback for the 2px reading progress bar (zero SwiftUI invalidation).
  var onProgressBar: ((Double) -> Void)?
  var finishEnabled = false
  /// Space after the end marker (toolbar room and bottom padding).
  var trailing: CGFloat = 0
  var initialOffset: CGFloat = 0
  var initialProgress: Double?
  var progressChanged: (Double) -> Void = { _ in }
  var reachedEnd: () -> Void = {}
  /// The finish ring reached its distance: write read, then call `done` to confirm or not.
  var finished: (_ done: @escaping (Bool) -> Void) -> Void = { $0(true) }
  var close: () -> Void = {}
  var offsetChanged: (CGFloat) -> Void = { _ in }

  /// Static document-space Y offsets for outline headings (updated on layout, 0 cost during scroll).
  var headingOffsets: [Int: CGFloat] = [:]
  var outlineHeadingIndices: [Int] = [] {
    didSet { rebuildSortedHeadings() }
  }
  /// Registered text segments that can finish progressive layout on demand when an outline heading
  /// is clicked before background chunking completes.
  private var headingLayoutHandlers: [ObjectIdentifier: () -> Void] = [:]
  private var sortedHeadings: [(index: Int, y: CGFloat)] = []
  private var lastReportedProgress: Double = -1
  private var lastSavedOffset: CGFloat = -.greatestFiniteMagnitude

  func registerHeadingLayout(owner: AnyObject, ensure: @escaping () -> Void) {
    headingLayoutHandlers[ObjectIdentifier(owner)] = ensure
  }

  func unregisterHeadingLayout(owner: AnyObject) {
    headingLayoutHandlers.removeValue(forKey: ObjectIdentifier(owner))
  }

  func setHeadingOffset(_ y: CGFloat, for index: Int) {
    if headingOffsets[index] != y {
      headingOffsets[index] = y
      rebuildSortedHeadings()
      updateActiveHeading(force: true)
    }
  }

  func setHeadingOffsets(_ offsets: [Int: CGFloat]) {
    var changed = false
    for (index, y) in offsets where headingOffsets[index] != y {
      headingOffsets[index] = y
      changed = true
    }
    guard changed else { return }
    rebuildSortedHeadings()
    updateActiveHeading(force: true)
  }

  func scrollToHeading(_ index: Int) {
    if headingOffsets[index] == nil {
      for ensure in headingLayoutHandlers.values { ensure() }
    }
    guard let view = scrollView, let y = headingOffsets[index] else { return }
    let target = max(0, y - AppleMetrics.space16)
    view.contentView.scroll(to: NSPoint(x: 0, y: target))
    view.reflectScrolledClipView(view.contentView)
    boundsChanged()
    if motion.activeHeading != index { motion.activeHeading = index }
  }

  private func rebuildSortedHeadings() {
    var items: [(index: Int, y: CGFloat)] = []
    items.reserveCapacity(outlineHeadingIndices.count)
    for idx in outlineHeadingIndices {
      if let y = headingOffsets[idx] { items.append((idx, y)) }
    }
    sortedHeadings = items
  }

  private func updateActiveHeading(force: Bool = false) {
    guard !outlineHeadingIndices.isEmpty, let view = scrollView, let document = view.documentView
    else { return }
    let viewport = view.contentView.bounds
    let documentHeight = document.bounds.height
    let atEnd = documentHeight > viewport.height && viewport.maxY >= documentHeight - 1
    if atEnd {
      let last = outlineHeadingIndices.last
      if motion.activeHeading != last { motion.activeHeading = last }
      return
    }
    guard !sortedHeadings.isEmpty else {
      let first = outlineHeadingIndices.first
      if motion.activeHeading != first { motion.activeHeading = first }
      return
    }
    let threshold = viewport.minY + AppleMetrics.space40
    // Fast O(1) check: on 99% of scroll frames the active heading has not crossed a boundary.
    if !force, let current = motion.activeHeading,
      let pos = sortedHeadings.firstIndex(where: { $0.index == current })
    {
      let lowerOK = pos == 0 || sortedHeadings[pos].y <= threshold
      let upperOK = pos + 1 >= sortedHeadings.count || sortedHeadings[pos + 1].y > threshold
      if lowerOK && upperOK { return }
    }
    // Binary search for the last heading with y <= threshold.
    var lo = 0
    var hi = sortedHeadings.count
    while lo < hi {
      let mid = (lo + hi) >> 1
      if sortedHeadings[mid].y <= threshold {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    let selected = lo > 0 ? sortedHeadings[lo - 1].index : outlineHeadingIndices.first
    if motion.activeHeading != selected { motion.activeHeading = selected }
  }

  private var edgeName: Edge?
  private var samples: [(TimeInterval, CGFloat)] = []
  private var distance: CGFloat = 0
  private var committed = false
  /// The input that reached the finish distance has let go; the layer closes once confirmed.
  private var finishReleased = false
  private var restWork: DispatchWorkItem?
  private var toolsRestWork: DispatchWorkItem?
  private var toolsRestDeadline: Double = 0
  private var last: CGFloat = 0
  private var down: CGFloat = 0
  private var up: CGFloat = 0
  private var reported = false
  private var dwell: Task<Void, Never>?
  private var connected = true
  private var completionGeneration = 0
  private var dwellGeneration = 0
  private var visibilityObservers: [NSObjectProtocol] = []
  private var flightMaskLayer: CALayer?
  private var latestFlightClip: FlightClip?

  struct FlightClip: Equatable {
    /// Visible portion of the sheet in `content`'s own top-left coordinate space (`0...target.size`).
    let visibleInContent: CGRect
    /// Origin of `scrollView` inside `content`'s top-left coordinate space.
    let scrollOriginInContent: CGPoint
    let targetSize: CGSize
    let radius: CGFloat
    let opacity: Double
  }

  /// Clips and fades the enclosing AppKit `NSScrollView` (including `MarkdownNSTextView`) to match
  /// `CardFlightSurface` during open, close and resize animations; clears the mask at rest so
  /// normal scrolling pays zero masking cost.
  func updateFlightClip(_ clip: FlightClip) {
    latestFlightClip = clip
    applyFlightClip(clip)
  }

  private func applyFlightClip(_ clip: FlightClip) {
    guard let scrollView else { return }
    scrollView.wantsLayer = true
    guard let layer = scrollView.layer else { return }
    let resting =
      clip.opacity >= 0.999
      && abs(clip.visibleInContent.minX) < 0.5
      && abs(clip.visibleInContent.minY) < 0.5
      && abs(clip.visibleInContent.width - clip.targetSize.width) < 0.5
      && abs(clip.visibleInContent.height - clip.targetSize.height) < 0.5
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    if resting {
      if layer.mask != nil { layer.mask = nil }
      if abs(scrollView.alphaValue - 1) > 0.001 { scrollView.alphaValue = 1 }
    } else {
      scrollView.alphaValue = CGFloat(max(0, min(1, clip.opacity)))
      let localX = clip.visibleInContent.minX - clip.scrollOriginInContent.x
      let localYTop = clip.visibleInContent.minY - clip.scrollOriginInContent.y
      let maskY =
        layer.isGeometryFlipped
        ? localYTop
        : scrollView.bounds.height - (localYTop + clip.visibleInContent.height)
      let mask =
        flightMaskLayer
        ?? {
          let created = CALayer()
          created.backgroundColor = NSColor.black.cgColor
          created.cornerCurve = .continuous
          flightMaskLayer = created
          return created
        }()
      mask.frame = CGRect(
        x: localX, y: maskY,
        width: clip.visibleInContent.width, height: clip.visibleInContent.height)
      mask.cornerRadius = clip.radius
      if layer.mask !== mask { layer.mask = mask }
    }
    CATransaction.commit()
  }

  func interruptDwell() {
    dwellGeneration += 1
    scheduleDwell()
  }

  private enum Edge { case bottom }

  // MARK: Position

  func connected(_ view: NSScrollView) {
    connected = true
    scrollView = view
    for observer in visibilityObservers { NotificationCenter.default.removeObserver(observer) }
    visibilityObservers = [
      NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification,
      NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification,
    ].map { name in
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
        [weak self] _ in
        MainActor.assumeIsolated { self?.interruptDwell() }
      }
    }
    view.documentView?.layoutSubtreeIfNeeded()
    let offset = initialProgress.map { CGFloat($0) * max(0, available) } ?? initialOffset
    view.contentView.scroll(to: NSPoint(x: 0, y: offset))
    view.reflectScrolledClipView(view.contentView)
    if let latestFlightClip { applyFlightClip(latestFlightClip) }
    boundsChanged()
    // Short text has nothing to scroll: an uninterrupted visible dwell counts as reading it.
    scheduleDwell()
  }

  private func scheduleDwell() {
    dwell?.cancel()
    dwell = nil
    guard connected, !reported, available <= 2 else { return }
    let visible =
      NSApp.isActive && scrollView?.window?.isKeyWindow == true && inputAllowed()
    guard visible else { return }
    let generation = dwellGeneration
    dwell = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(AppleMetrics.readDwell)) } catch { return }
      guard !Task.isCancelled, let self, self.connected, self.dwellGeneration == generation else {
        return
      }
      if NSApp.isActive && self.scrollView?.window?.isKeyWindow == true && self.inputAllowed() {
        self.report()
      }
    }
  }

  func disconnect() {
    connected = false
    completionGeneration += 1
    dwell?.cancel()
    for observer in visibilityObservers { NotificationCenter.default.removeObserver(observer) }
    visibilityObservers = []
    restWork?.cancel()
    restWork = nil
    toolsRestWork?.cancel()
    toolsRestWork = nil
    toolsRestDeadline = 0
    moving.reset()
    scrollView?.layer?.mask = nil
    scrollView?.alphaValue = 1
    flightMaskLayer = nil
    latestFlightClip = nil
    headingLayoutHandlers.removeAll()
    lastReportedProgress = -1
    lastSavedOffset = -.greatestFiniteMagnitude
  }

  private var available: CGFloat {
    guard let view = scrollView, let document = view.documentView else { return 0 }
    return document.bounds.height - view.contentView.bounds.height
  }

  func boundsChanged() {
    guard let view = scrollView, let document = view.documentView else { return }
    let offset = view.contentView.bounds.minY
    let visible = view.contentView.bounds.height
    if abs(offset - lastSavedOffset) >= 1 {
      lastSavedOffset = offset
      offsetChanged(offset)
    }
    let end = document.bounds.height - trailing
    let reached = available <= 2 || offset + visible >= end - AppleMetrics.readEndSlack
    let actual = reached ? 1 : max(0, min(1, offset / max(1, available)))
    if abs(motion.progress - actual) > 0.001 {
      motion.progress = actual
      onProgressBar?(actual)
    }
    if actual >= 0.999 || abs(actual - lastReportedProgress) >= 0.005 {
      lastReportedProgress = actual
      progressChanged(actual)
    }
    if reached, available > 2 { report() }
    let scrolled = offset > AppleMetrics.scrolledThreshold
    if motion.scrolled != scrolled { motion.scrolled = scrolled }
    updateActiveHeading()
    tools(
      offset: offset, atEdge: offset <= AppleMetrics.space24 || reached,
      nearFinish: finishEnabled && !motion.confirmed
        && available - offset <= AppleMetrics.readerFinishZone)
  }

  private func report() {
    guard !reported, inputAllowed() else { return }
    reported = true
    reachedEnd()
  }

  /// Toolbar and head discs: hide after 28 down, return after 14 up, a 650ms rest or an edge.
  private func tools(offset: CGFloat, atEdge: Bool, nearFinish: Bool) {
    let delta = offset - last
    if delta != 0 { moving.moved() }
    last = offset
    if nearFinish && delta > 0 {
      toolsRestWork?.cancel()
      toolsRestWork = nil
      setTools(hidden: true)
      return
    }
    if atEdge {
      toolsRestWork?.cancel()
      toolsRestWork = nil
      down = 0
      up = 0
      setTools(hidden: false)
      return
    }
    if delta > 0 {
      down += delta
      up = 0
      if down >= AppleMetrics.chromeHideTravel { setTools(hidden: true) }
    } else if delta < 0 {
      up -= delta
      down = 0
      if up >= AppleMetrics.chromeShowTravel { setTools(hidden: false) }
    }
    if motion.toolsHidden {
      toolsRestDeadline = ProcessInfo.processInfo.systemUptime + AppleMetrics.chromeRest
      if toolsRestWork == nil { scheduleToolsRest() }
    } else if toolsRestWork != nil {
      toolsRestWork?.cancel()
      toolsRestWork = nil
    }
  }

  private func scheduleToolsRest() {
    let remaining = toolsRestDeadline - ProcessInfo.processInfo.systemUptime
    guard remaining > 0.002 else {
      toolsRestWork = nil
      setTools(hidden: false)
      return
    }
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.toolsRestWork = nil
        guard self.motion.toolsHidden else { return }
        if ProcessInfo.processInfo.systemUptime >= self.toolsRestDeadline - 0.002 {
          self.setTools(hidden: false)
        } else {
          self.scheduleToolsRest()
        }
      }
    }
    toolsRestWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
  }

  func setTools(hidden: Bool) {
    let hidden = hidden && !Keyboard.focusVisible
    guard motion.toolsHidden != hidden else { return }
    motion.toolsHidden = hidden
  }

  // MARK: Edge pulls

  /// Trackpad and wheel input at the bottom edge for read-end completion only.
  /// Horizontal scrolling belongs natively to code blocks and embedded media.
  func receive(_ event: NSEvent) -> Bool {
    guard inputAllowed(), let view = scrollView, let window = view.window, event.window === window,
      window.attachedSheet == nil,
      view.bounds.contains(view.convert(event.locationInWindow, from: nil))
    else { return false }
    let phase = WheelPhase(event)
    if phase != .ended && phase != .cancelled
      && abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) && event.scrollingDeltaY != 0
    {
      moving.moved()
    }
    guard finishEnabled, available > 2 else { return false }
    if committed {
      // The check waits for the hand: lifting off the trackpad (end or momentum) closes the layer;
      // a mouse wheel lets go when its clicks stop.
      switch phase {
      case .ended, .cancelled, .momentum: releaseFinish()
      case .discrete: restThenReleaseFinish()
      default: break
      }
      return true
    }
    if phase == .momentum { return edgeName != nil }
    if phase == .ended || phase == .cancelled {
      let owned = edgeName != nil
      if owned { release(cancelled: phase == .cancelled) }
      return owned
    }
    if phase == .began { reset() }
    let offset = view.contentView.bounds.minY
    let atBottom = offset >= available - 1
    let sideways = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
    let edge: Edge? =
      edgeName ?? (!sideways && atBottom && event.scrollingDeltaY < 0 ? .bottom : nil)
    guard let edge else { return false }
    edgeName = edge
    let delta = -event.scrollingDeltaY
    let travel = min(AppleMetrics.space40, delta) * 0.5
    distance = max(0, distance + travel)
    samples.append((event.timestamp, distance))
    samples.removeAll { event.timestamp - $0.0 > AppleMetrics.gestureVelocityWindow }
    follow(edge)
    restWork?.cancel()
    restWork = nil
    if phase == .discrete {
      let work = DispatchWorkItem { [weak self] in
        MainActor.assumeIsolated {
          guard let self else { return }
          if self.committed { self.releaseFinish() } else { self.release(cancelled: false) }
        }
      }
      restWork = work
      DispatchQueue.main.asyncAfter(deadline: .now() + AppleMetrics.finishWheelRest, execute: work)
    }
    return true
  }

  private func restThenReleaseFinish() {
    restWork?.cancel()
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated { self?.releaseFinish() }
    }
    restWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + AppleMetrics.gestureWheelRest, execute: work)
  }

  /// The hand let go after the finish distance: close now, or as soon as the write confirms.
  func releaseFinish() {
    guard committed, !finishReleased else { return }
    finishReleased = true
    restWork?.cancel()
    restWork = nil
    // Close from the current displaced content; a separate rebound breaks the return path.
    if motion.confirmed { close() }
  }

  private func follow(_ edge: Edge) {
    switch edge {
    case .bottom:
      motion.finish = min(distance, AppleMetrics.gestureFinishDistance)
      // Finishing completes the moment the distance is reached, not on release.
      if distance >= AppleMetrics.gestureFinishDistance { commitFinish() }
    }
  }

  private var velocity: CGFloat {
    guard let first = samples.first, let last = samples.last, last.0 > first.0 else { return 0 }
    return (last.1 - first.1) / CGFloat(last.0 - first.0) / 1000
  }

  private func release(cancelled: Bool) {
    restWork?.cancel()
    restWork = nil
    guard edgeName != nil, !committed else { return }
    let speed = velocity
    reset()
    withAnimation(Motion.spring(velocity: Double(speed))) {
      motion.finish = 0
    }
    setTools(hidden: false)
  }

  func commitFinish() {
    guard !committed else { return }
    committed = true
    finishReleased = false
    completionGeneration += 1
    let generation = completionGeneration
    restWork?.cancel()
    restWork = nil
    MomentumShield.start(window: scrollView?.window)
    finished { [weak self] success in
      guard let self, self.connected, self.inputAllowed(), self.completionGeneration == generation
      else { return }
      guard success else {
        self.committed = false
        self.reset()
        withAnimation(Motion.spring()) { self.motion.finish = 0 }
        return
      }
      // A blue disc with a white check; the layer leaves once the hand lets go.
      self.motion.confirmed = true
      if self.finishReleased { self.close() }
    }
  }

  private func reset() {
    edgeName = nil
    distance = 0
    samples = []
  }

  func cancelGesture() {
    completionGeneration += 1
    committed = false
    release(cancelled: true)
    reset()
    withAnimation(Motion.spring()) {
      motion.finish = 0
      motion.confirmed = false
    }
  }
}

/// Keeps a closing layer's leftover momentum from scrolling the feed.
@MainActor enum MomentumShield {
  private static var monitor: Any?
  private static var idle: Task<Void, Never>?

  static func start(window: NSWindow?) {
    guard let window else { return }
    stop()
    monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
      // Monitors run on the main thread; the event never leaves it.
      nonisolated(unsafe) let event = event
      let consumed = MainActor.assumeIsolated {
        guard event.window === window else { return false }
        if WheelPhase(event) != .momentum {
          stop()
          return false
        }
        armIdle()
        return true
      }
      return consumed ? nil : event
    }
    armIdle()
  }

  private static func armIdle() {
    idle?.cancel()
    idle = Task {
      try? await Task.sleep(for: .seconds(AppleMetrics.gestureWheelRest))
      guard !Task.isCancelled else { return }
      stop()
    }
  }

  private static func stop() {
    idle?.cancel()
    idle = nil
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
  }
}

/// Finds the layer's NSScrollView and forwards its bounds and scroll-wheel events.
struct ReaderScrollProbe: NSViewRepresentable {
  let scroll: ReaderScroll

  func makeNSView(context: Context) -> Probe {
    let probe = Probe()
    probe.scroll = scroll
    return probe
  }
  func updateNSView(_ view: Probe, context: Context) {}
  static func dismantleNSView(_ view: Probe, coordinator: ()) { view.disconnect() }

  final class Probe: NSView {
    var scroll: ReaderScroll?
    private var observer: NSObjectProtocol?
    private var monitor: Any?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard window != nil else {
        disconnect()
        return
      }
      if enclosingScrollView != nil {
        connect()
      } else {
        DispatchQueue.main.async { [weak self] in self?.connect() }
      }
    }

    private func connect() {
      guard observer == nil, let view = enclosingScrollView, let scroll else { return }
      view.contentView.postsBoundsChangedNotifications = true
      scroll.connected(view)
      observer = NotificationCenter.default.addObserver(
        forName: NSView.boundsDidChangeNotification, object: view.contentView, queue: nil
      ) { [weak self] _ in MainActor.assumeIsolated { self?.scroll?.boundsChanged() } }
      monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
        nonisolated(unsafe) let event = event
        let consumed = MainActor.assumeIsolated { self?.scroll?.receive(event) == true }
        return consumed ? nil : event
      }
    }

    func disconnect() {
      scroll?.disconnect()
      if let observer { NotificationCenter.default.removeObserver(observer) }
      if let monitor { NSEvent.removeMonitor(monitor) }
      observer = nil
      monitor = nil
    }
  }
}

/// The finish ring: a 40px disc with a progress arc; a blue disc with a white check once done.
/// Unmounted at rest so scrolling pays zero floating-shadow compositing cost.
struct FinishRing: View {
  let motion: ReaderMotion
  var body: some View {
    if motion.finish > 0 || motion.confirmed {
      let reveal = min(1, motion.finish / AppleMetrics.gestureFinishReveal)
      ZStack {
        Circle().fill(motion.confirmed ? AppleColors.accentFill : AppleColors.card)
          .shadow(.floating)
        if motion.confirmed {
          Icon("check", size: AppleMetrics.space24).foregroundStyle(AppleColors.fixedWhite)
        } else {
          Circle().trim(from: 0, to: min(1, motion.finish / AppleMetrics.gestureFinishDistance))
            .stroke(
              AppleColors.accent,
              style: StrokeStyle(lineWidth: AppleMetrics.selectionLineWidth, lineCap: .round)
            )
            .rotationEffect(.degrees(-90))
            .padding(AppleMetrics.space10)
        }
      }
      .frame(width: AppleMetrics.space40, height: AppleMetrics.space40)
      .opacity(motion.confirmed ? 1 : reveal)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }
  }
}

/// Moves a layer's content with its pulls. Only this modifier observes the per-frame values.
struct ReaderPullOffset: ViewModifier {
  let motion: ReaderMotion
  func body(content: Content) -> some View {
    content.offset(y: motion.contentOffset)
  }
}

/// Hides a layer's floating tools while reading on.
struct ReaderToolsTuck: ViewModifier {
  @Environment(Reader.self) private var reader
  let motion: ReaderMotion
  var top = false
  var enabled = true
  func body(content: Content) -> some View {
    // Web `bindPush`: while the finish ring is pulled, the bottom toolbar fades and drops 16px
    // so the ring has the place to itself.
    let pushing = enabled && !top && (motion.finish > 0 || motion.confirmed)
    let tucked = enabled && motion.toolsHidden && !reader.travelling
    let hidden = tucked || pushing
    content
      .opacity(hidden ? 0 : 1)
      .offset(
        y: pushing
          ? AppleMetrics.space16
          : tucked && !top ? AppleMetrics.motionRailTravel : 0
      )
      .animation(
        Motion.keyboardDriven
          ? nil
          : hidden
            ? Motion.ease(AppleMetrics.motionRailHide) : top ? Motion.topReveal : Motion.reveal,
        value: hidden
      )
      .allowsHitTesting(!hidden)
      .accessibilityHidden(hidden)
  }
}

private struct ReaderScrollKey: EnvironmentKey {
  static let defaultValue: ReaderScroll? = nil
}

extension EnvironmentValues {
  var readerScroll: ReaderScroll? {
    get { self[ReaderScrollKey.self] }
    set { self[ReaderScrollKey.self] = newValue }
  }
}
