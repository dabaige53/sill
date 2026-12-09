import AppKit
import Observation
import SillKit
import SwiftUI

/// Whether the tools are tucked away. The top bar owns its sliding reveal; the other tools keep their own motion.
/// Changes only when the answer flips, never per scroll frame. Only the bars read these values, so
/// a flip redraws the bars and not the workspace around them.
@MainActor @Observable final class Chrome {
  private(set) var tucked = false
  /// The bars step aside for an open card.
  private(set) var yielding = false
  /// The feed rests at its top; an open card leaves the bars in place there. Not observed: it
  /// changes while scrolling and only matters when a card opens.
  @ObservationIgnored private(set) var atTop = true
  /// Search focus, an open menu or a drag keep the chrome visible.
  @ObservationIgnored var pinned = false {
    didSet { if pinned { show() } }
  }

  /// Bars coming back on their own use the slower reveal. Keyboard-driven changes are instant.
  func show() {
    guard tucked else { return }
    withAnimation(Motion.keyboardDriven ? nil : Motion.reveal) { tucked = false }
  }
  func rest(atTop value: Bool) { atTop = value }
  /// A card opening below the feed top takes the desktop; as it starts to close the bars come back
  /// with it on the card spring, even if reading the feed had tucked them. The bars animate this
  /// change themselves.
  func yield(to card: Bool) {
    if card {
      if !atTop, !yielding { yielding = true }
    } else if yielding {
      yielding = false
      tucked = false
    } else if tucked {
      // Nothing keyed changes for the bars, so this transaction carries the closing pace.
      withAnimation(Motion.keyboardDriven ? nil : Motion.card) {
        tucked = false
      }
    }
  }
  func hide() {
    guard !pinned, !tucked, !Keyboard.focusVisible else { return }
    withAnimation(Motion.keyboardDriven ? nil : Motion.ease(AppleMetrics.motionRailHide)) {
      tucked = true
    }
  }
}

/// Whether the feed is moving. Only the card layer reads it, so a flip redraws that layer alone.
/// Changes at the start of a scroll and once it rests, never per frame.
@MainActor @Observable final class FeedMoving {
  private(set) var active = false {
    didSet { if active != oldValue { onChange?(active) } }
  }
  @ObservationIgnored var onChange: ((Bool) -> Void)?
  @ObservationIgnored private var restWork: DispatchWorkItem?
  @ObservationIgnored private var restDeadline: Double = 0

  func moved() {
    if !active { active = true }
    let target = ProcessInfo.processInfo.systemUptime + AppleMetrics.gestureWheelRest
    restDeadline = max(restDeadline, target)
    guard restWork == nil else { return }
    scheduleRest()
  }

  private func scheduleRest() {
    let remaining = restDeadline - ProcessInfo.processInfo.systemUptime
    guard remaining > 0.002 else {
      restWork = nil
      active = false
      return
    }
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.restWork = nil
        if ProcessInfo.processInfo.systemUptime >= self.restDeadline - 0.002 {
          self.active = false
        } else {
          self.scheduleRest()
        }
      }
    }
    restWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
  }

  func reset() {
    restWork?.cancel()
    restWork = nil
    restDeadline = 0
    if active { active = false }
  }
}

/// Reads the feed's scroll position from AppKit: tucks the chrome (down 28, up 14, rest 450ms,
/// edges), loads the next page near the end, and keeps each scope's position.
@MainActor final class FeedScroll {
  weak var scrollView: NSScrollView?
  let chrome: Chrome
  let moving = FeedMoving()
  var nearEnd: () -> Void = {}
  var didScroll: (CGFloat) -> Void = { _ in }
  let refresh = FeedRefresh()
  var refreshAllowed: () -> Bool = { true }
  private var last: CGFloat = 0
  private var down: CGFloat = 0
  private var up: CGFloat = 0
  private var restWork: DispatchWorkItem?
  private var restDeadline: Double = 0
  weak var contentProbe: NSView?

  /// Computes the feed content origin in the window's top-left coordinate space on demand
  /// (called only when opening or closing a card, never during scrolling).
  func contentOriginInWindow() -> CGPoint? {
    guard let probe = contentProbe, let root = probe.window?.contentView else { return nil }
    let topLeft = probe.isFlipped ? NSPoint.zero : NSPoint(x: 0, y: probe.bounds.height)
    let point = probe.convert(topLeft, to: root)
    let y = root.isFlipped ? point.y : root.bounds.height - point.y
    return CGPoint(x: point.x, y: y)
  }

  /// Converts a window location into static `"feed-content"` top-left coordinates if the pointer
  /// is inside the visible feed viewport (and not over the top bar or bottom rail).
  func contentPoint(
    fromWindow location: NSPoint, in window: NSWindow, topExclusion: CGFloat,
    bottomExclusion: CGRect
  ) -> CGPoint? {
    guard let view = scrollView, view.window === window, let root = window.contentView else {
      return nil
    }
    let localInScroll = view.convert(location, from: nil)
    guard view.bounds.contains(localInScroll) else { return nil }
    let windowTopY = root.isFlipped ? location.y : root.bounds.height - location.y
    if !chrome.tucked, windowTopY < topExclusion { return nil }
    let windowTopPoint = CGPoint(x: location.x, y: windowTopY)
    if !bottomExclusion.isEmpty, bottomExclusion.contains(windowTopPoint) { return nil }
    guard let origin = contentOriginInWindow() else { return nil }
    return CGPoint(x: windowTopPoint.x - origin.x, y: windowTopPoint.y - origin.y)
  }

  init(chrome: Chrome) { self.chrome = chrome }

  /// Distance scrolled from the top, 0 at rest. On macOS 26 the top bar is a safe-area bar, so
  /// the clip view rests at minus the bar height; reading the raw origin would call cards still
  /// tucked under the bar "at the top" and let a pull to refresh take the scroll back.
  var offset: CGFloat {
    guard let clip = scrollView?.contentView else { return 0 }
    return clip.bounds.minY + clip.contentInsets.top
  }

  func scrolled(offset raw: CGFloat, top: CGFloat = 0, visible: CGFloat, content: CGFloat) {
    let offset = raw + top
    didScroll(offset)
    let delta = offset - last
    if delta != 0 { moving.moved() }
    last = offset
    chrome.rest(atTop: offset <= 0)
    let atEdge = offset <= AppleMetrics.space24 || raw + visible >= content - AppleMetrics.space24
    if delta >= 0, content - (raw + visible) < visible * 2 { nearEnd() }
    if atEdge {
      restWork?.cancel()
      restWork = nil
      down = 0
      up = 0
      chrome.show()
      return
    }
    if delta > 0 {
      down += delta
      up = 0
      if down >= AppleMetrics.chromeHideTravel { chrome.hide() }
    } else if delta < 0 {
      up -= delta
      down = 0
      if up >= AppleMetrics.chromeShowTravel { chrome.show() }
    }
    if chrome.tucked {
      restDeadline = ProcessInfo.processInfo.systemUptime + AppleMetrics.chromeRest
      if restWork == nil { scheduleChromeRest() }
    } else if restWork != nil {
      restWork?.cancel()
      restWork = nil
    }
  }

  private func scheduleChromeRest() {
    let remaining = restDeadline - ProcessInfo.processInfo.systemUptime
    guard remaining > 0.002 else {
      restWork = nil
      chrome.show()
      return
    }
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.restWork = nil
        guard self.chrome.tucked else { return }
        if ProcessInfo.processInfo.systemUptime >= self.restDeadline - 0.002 {
          self.chrome.show()
        } else {
          self.scheduleChromeRest()
        }
      }
    }
    restWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
  }

  func receive(_ event: NSEvent) -> Bool {
    guard NSEvent.pressedMouseButtons & 1 == 0 else { return false }
    guard refreshAllowed(), let view = scrollView, event.window === view.window,
      view.window?.attachedSheet == nil,
      view.bounds.contains(view.convert(event.locationInWindow, from: nil))
    else { return false }
    let phase = WheelPhase(event)
    let terminal = phase == .ended || phase == .cancelled || phase == .momentum
    let ownsPull = refresh.phase == .pulling || refresh.absorbingMomentum
    guard ownsPull || terminal || abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else {
      return false
    }
    // Pause card hover hit-testing before AppKit shifts clipView bounds, closing the frame-0 hitch.
    if phase != .ended && phase != .cancelled && event.scrollingDeltaY != 0 {
      moving.moved()
    }
    let consumed = refresh.receive(delta: event.scrollingDeltaY, input: phase, atTop: offset <= 0)
    if event.momentumPhase.contains(.ended) || event.momentumPhase.contains(.cancelled) {
      refresh.endMomentum()
    }
    if consumed { chrome.show() }
    return consumed
  }

  func scroll(to y: CGFloat) {
    guard let scrollView else { return }
    restWork?.cancel()
    restWork = nil
    down = 0
    up = 0
    last = max(0, y)
    let top = scrollView.contentView.contentInsets.top
    let point = NSPoint(x: 0, y: max(0, y) - top)
    scrollView.contentView.scroll(to: point)
    scrollView.reflectScrolledClipView(scrollView.contentView)
    last = offset
    chrome.rest(atTop: offset <= 0)
    chrome.show()
  }
}

/// Finds the enclosing NSScrollView and forwards bounds changes to `FeedScroll`.
struct ScrollProbe: NSViewRepresentable {
  let scroll: FeedScroll
  let request: Feed.ScrollRequest?
  let restored: (Feed.ScrollRequest, CGFloat) -> Void

  func makeNSView(context: Context) -> Probe {
    let probe = Probe()
    probe.scroll = scroll
    return probe
  }
  func updateNSView(_ view: Probe, context: Context) {
    view.scroll = scroll
    view.restored = restored
    view.restore(request)
  }
  static func dismantleNSView(_ view: Probe, coordinator: ()) { view.disconnect() }

  final class Probe: NSView {
    var scroll: FeedScroll?
    var restored: (Feed.ScrollRequest, CGFloat) -> Void = { _, _ in }
    private var request: Feed.ScrollRequest?
    private var observer: NSObjectProtocol?
    private var monitor: Any?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      disconnect()
      guard window != nil else { return }
      DispatchQueue.main.async { [weak self] in self?.connect() }
    }

    private func connect() {
      guard observer == nil, let view = enclosingScrollView else { return }
      scroll?.scrollView = view
      scroll?.contentProbe = self
      monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
        nonisolated(unsafe) let event = event
        return MainActor.assumeIsolated { self?.scroll?.receive(event) == true } ? nil : event
      }
      view.contentView.postsBoundsChangedNotifications = true
      observer = NotificationCenter.default.addObserver(
        forName: NSView.boundsDidChangeNotification, object: view.contentView, queue: nil
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          guard let self, let view = self.scroll?.scrollView, let document = view.documentView
          else {
            return
          }
          self.scroll?.scrolled(
            offset: view.contentView.bounds.minY, top: view.contentView.contentInsets.top,
            visible: view.contentView.bounds.height, content: document.bounds.height)
        }
      }
      applyScroll()
    }

    func restore(_ next: Feed.ScrollRequest?) {
      guard request != next else { return }
      request = next
      // SwiftUI first updates the entries and their document size; AppKit then restores the clip.
      DispatchQueue.main.async { [weak self] in self?.applyScroll() }
    }

    private func applyScroll() {
      guard let request, let scroll, let view = scroll.scrollView,
        let document = view.documentView
      else { return }
      document.layoutSubtreeIfNeeded()
      scroll.scroll(to: request.offset)
      self.request = nil
      restored(request, scroll.offset)
    }

    func disconnect() {
      scroll?.refresh.cancel()
      scroll?.moving.reset()
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
      if let observer { NotificationCenter.default.removeObserver(observer) }
      observer = nil
      scroll?.scrollView = nil
      scroll?.contentProbe = nil
    }
  }
}

/// The AI box and selection bar follow the chrome: scrolling animates through `Chrome`, an open
/// card through this modifier. A carried pile keeps them in view.
struct RailTuck: ViewModifier {
  let carrying: Bool
  /// The AI full view stays put while a card opens over it.
  var held = false
  @Environment(Chrome.self) private var chrome
  func body(content: Content) -> some View {
    content
      .modifier(
        Tuck(
          tucked: (chrome.tucked || chrome.yielding) && !carrying && !held,
          travel: AppleMetrics.motionRailTravel)
      )
      .animation(
        Motion.keyboardDriven
          ? nil
          : chrome.yielding ? Motion.ease(AppleMetrics.motionRailHide) : Motion.card,
        value: chrome.yielding
      )
  }
}

/// Tucks a chrome element with a fade; hidden elements stop taking input at once.
/// The AI box moves down; TopBarReveal owns the desktop header motion.
struct Tuck: ViewModifier {
  let tucked: Bool
  let travel: CGFloat
  func body(content: Content) -> some View {
    content
      .offset(y: tucked ? travel : 0)
      .opacity(tucked ? 0 : 1)
      .allowsHitTesting(!tucked)
      .accessibilityHidden(tucked)
  }
}
