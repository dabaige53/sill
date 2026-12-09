import AppKit
import Foundation
import SwiftUI
import Testing

@testable import Sill
@testable import SillKit

@MainActor struct MotionFlowTests {
  // @wu-test type=behavior | scope=Reader finish gesture | protects=Close once on release after reading is confirmed
  @Test func completedReadingShowsTheCheckAndClosesOnReleaseWithoutARebound() {
    let scroll = ReaderScroll()
    var closed = 0
    scroll.close = { closed += 1 }
    scroll.motion.finish = AppleMetrics.gestureFinishDistance
    scroll.commitFinish()
    #expect(closed == 0, "the check waits for the hand to let go")
    scroll.releaseFinish()
    #expect(closed == 1)
    scroll.releaseFinish()
    #expect(closed == 1, "a second release does not close again")
    scroll.disconnect()
  }

  // @wu-test type=behavior | scope=Reader finish gesture | protects=Close after a pending completion is confirmed
  @Test func releaseBeforeTheWriteConfirmsClosesOnConfirmation() {
    let scroll = ReaderScroll()
    var callback: ((Bool) -> Void)?
    var closed = false
    scroll.finished = { callback = $0 }
    scroll.close = { closed = true }
    scroll.commitFinish()
    scroll.releaseFinish()
    #expect(!closed)
    callback?(true)
    #expect(closed)
    scroll.disconnect()
  }

  // @wu-test type=behavior | scope=Reader finish gesture | protects=Prevent an old completion from closing a later layer
  @Test func disconnectedReadingCannotCloseTheNextLayer() throws {
    let scroll = ReaderScroll()
    var callback: ((Bool) -> Void)?
    var closed = false
    scroll.finished = { callback = $0 }
    scroll.close = { closed = true }
    scroll.commitFinish()
    scroll.releaseFinish()
    let complete = try #require(callback)
    #expect(!closed)
    scroll.disconnect()
    complete(true)
    #expect(!closed)
  }

  // @wu-test type=behavior | scope=Reader finish gesture | protects=Keep the reader open when completion fails
  @Test func failedReadingReturnsWithoutClosing() {
    let scroll = ReaderScroll()
    var closed = false
    scroll.close = { closed = true }
    scroll.finished = { $0(false) }
    scroll.motion.finish = AppleMetrics.gestureFinishDistance
    scroll.commitFinish()
    scroll.releaseFinish()
    #expect(!closed)
    scroll.disconnect()
  }

  // @wu-test type=behavior | scope=Reader surface motion | protects=Keep the reader backdrop stable and move content only for bottom finish pull
  @Test func readerMotionKeepsBackdropStableAndOffsetsOnlyForFinish() {
    let motion = ReaderMotion()
    #expect(motion.dimOpacity == 1)
    #expect(motion.contentOffset == 0)
    motion.finish = AppleMetrics.gestureFinishDistance
    #expect(motion.contentOffset < 0)
    #expect(motion.dimOpacity == 1)
    motion.finish = 0
    #expect(motion.contentOffset == 0)
  }

  // @wu-test type=behavior | scope=Feed refresh gesture | protects=Continue a new pull from the visible position and show failure | debt=impl-detail
  @Test func refreshRegrabsTheVisibleReboundAndFailureIsImmediate() async throws {
    let refresh = FeedRefresh()
    refresh.drawn.value = 30
    refresh.drag(4)
    #expect(abs(refresh.distance - 30) < 0.001)
    refresh.drag(24)
    #expect(refresh.distance > 30)
    refresh.release(cancelled: true)
    refresh.request = { $0(false) }
    refresh.refresh()
    await until { refresh.phase != .loading }
    #expect(refresh.phase == .error)
    refresh.cancel()
  }

  // @wu-test type=behavior | scope=Reader scroll restoration | protects=Restore reading progress at the corresponding document position
  @Test func savedReaderProgressRestoresAgainstDocumentHeight() {
    let view = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 600))
    view.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 2000))
    let scroll = ReaderScroll()
    scroll.initialProgress = 0.5
    scroll.connected(view)
    #expect(abs(view.contentView.bounds.minY - 700) < 1)
    scroll.disconnect()
  }

  // @wu-test type=behavior | scope=Feed refresh retry | protects=Prevent duplicate refreshes and allow retry after failure | debt=impl-detail
  @Test func buttonRefreshAndRetryKeepCardsInPlace() async throws {
    let refresh = FeedRefresh()
    defer { refresh.cancel() }
    var calls = 0
    var reply: ((Bool) -> Void)?
    refresh.request = {
      calls += 1
      reply = $0
    }
    refresh.refresh()
    #expect(refresh.distance == 0)
    refresh.refresh()
    #expect(calls == 1)
    let complete = try #require(reply)
    complete(false)
    await until { refresh.phase == .error }
    try #require(refresh.phase == .error)
    refresh.refresh()
    #expect(calls == 2)
    #expect(refresh.distance == 0)
  }

  // @wu-test type=behavior | scope=Feed refresh cancellation | protects=Ignore a stale refresh result after cancellation | debt=flaky,impl-detail
  @Test func refreshThresholdCancellationAndStaleResult() async throws {
    let refresh = FeedRefresh()
    var calls = 0
    var reply: ((Bool) -> Void)?
    refresh.request = {
      calls += 1
      reply = $0
    }
    refresh.pull(AppleMetrics.gestureRefreshDistance - 1)
    refresh.release()
    #expect(refresh.phase == .idle)
    #expect(calls == 0)
    refresh.pull(300)
    refresh.release()
    #expect(refresh.phase == .loading)
    #expect(refresh.distance == 0, "content returns immediately while the request is in flight")
    #expect(calls == 1)
    refresh.refresh()
    #expect(calls == 1)
    refresh.cancel()
    reply?(true)
    try await Task.sleep(for: .seconds(AppleMetrics.loadingDelay + 0.05))
    #expect(refresh.phase == .idle)
    #expect(refresh.distance == 0)
  }

  // @wu-test type=behavior | scope=Mouse pull to refresh | protects=Refresh only after a qualifying mouse pull is released | debt=flaky,impl-detail
  @Test func mouseRefreshWaitsForReleaseAndCanBeReversed() async throws {
    let refresh = FeedRefresh()
    var calls = 0
    refresh.request = { _ in calls += 1 }
    refresh.drag(4)
    refresh.drag(84)
    #expect(abs(refresh.distance - 35.8974358974) < 0.001)
    #expect(refresh.offset == refresh.distance)
    try await Task.sleep(for: .seconds(AppleMetrics.gestureWheelRest + 0.1))
    #expect(refresh.phase == .pulling)
    #expect(calls == 0)
    refresh.drag(20)
    refresh.release()
    #expect(refresh.phase == .idle)
    #expect(calls == 0)
    refresh.drag(4)
    refresh.drag(104)
    refresh.release(cancelled: true)
    #expect(calls == 0)
    refresh.drag(4)
    refresh.drag(304)
    refresh.release()
    refresh.release()
    #expect(calls == 1)
    refresh.cancel()
  }

  // @wu-test type=behavior | scope=Feed refresh feedback | protects=Show failure and then success after retry | debt=impl-detail
  @Test func refreshFailureRetryAndSuccess() async throws {
    let refresh = FeedRefresh()
    defer { refresh.cancel() }
    refresh.request = { $0(false) }
    refresh.refresh()
    await until { refresh.phase == .error }
    try #require(refresh.phase == .error)
    #expect(refresh.distance == 0)
    refresh.request = { $0(true) }
    refresh.refresh()
    await until { refresh.phase == .success }
    try #require(refresh.phase == .success)
    await until { refresh.phase == .idle }
    #expect(refresh.phase == .idle)
    #expect(refresh.distance == 0)
  }
  /// macOS 26 lays the top bar out as a safe-area bar: the clip view rests at minus its height.
  // @wu-test type=behavior | scope=Feed scroll top | protects=Treat the inset below the top bar as the feed top
  @Test func feedTopIsMeasuredBelowTheTopBar() {
    let view = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 600))
    view.automaticallyAdjustsContentInsets = false
    view.contentInsets = NSEdgeInsets(top: 100, left: 0, bottom: 0, right: 0)
    view.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 2000))
    let scroll = FeedScroll(chrome: Chrome())
    scroll.scrollView = view
    scroll.scroll(to: 0)
    #expect(view.contentView.bounds.minY == -100)
    #expect(scroll.offset == 0)
    // Cards still partly under the bar are not at the top, so a pull scrolls instead of refreshing.
    view.contentView.scroll(to: NSPoint(x: 0, y: -60))
    #expect(scroll.offset == 40)
  }

  /// Cards stop taking the pointer while the feed moves and take it back once it rests.
  // @wu-test type=behavior | scope=Feed hover during scrolling | protects=Restore card hover after scrolling stops | debt=flaky,impl-detail
  @Test func feedPausesCardHoverOnlyWhileMoving() async throws {
    let scroll = FeedScroll(chrome: Chrome())
    scroll.scrolled(offset: 0, visible: 600, content: 4000)
    #expect(!scroll.moving.active, "a bounds change without movement is not a scroll")
    for offset in stride(from: CGFloat(40), through: 400, by: 40) {
      scroll.scrolled(offset: offset, visible: 600, content: 4000)
    }
    #expect(scroll.moving.active)
    // Poll past the rest instead of one fixed sleep, so a busy runner cannot miss the release.
    let deadline = ContinuousClock.now + .seconds(AppleMetrics.gestureWheelRest + 2)
    while scroll.moving.active, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(!scroll.moving.active)
  }

  // @wu-test type=integration | scope=Feed scroll restoration | protects=Apply only the latest requested scroll position after layout
  @Test func feedRestorationAppliesOnlyTheLatestRequestAfterLayout() async {
    let view = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 600))
    view.automaticallyAdjustsContentInsets = false
    view.contentInsets = NSEdgeInsets(top: 100, left: 0, bottom: 0, right: 0)
    view.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 2400))
    let chrome = Chrome()
    let scroll = FeedScroll(chrome: chrome)
    scroll.scrollView = view
    let probe = ScrollProbe.Probe()
    probe.scroll = scroll
    chrome.hide()
    let latest = Feed.ScrollRequest(id: 2, offset: 640)
    await withCheckedContinuation { done in
      probe.restored = { request, offset in
        #expect(request == latest)
        #expect(offset == 640)
        #expect(view.contentView.bounds.minY == 540)
        #expect(!chrome.tucked)
        done.resume()
      }
      probe.restore(Feed.ScrollRequest(id: 1, offset: 0))
      probe.restore(latest)
    }
    probe.disconnect()
  }

  // @wu-test type=behavior | scope=Reader and feed bars | protects=Restore bars after closing a card opened below the feed top | debt=impl-detail
  @Test func openCardTucksTheBarsOnlyBelowTheFeedTop() {
    let chrome = Chrome()
    let scroll = FeedScroll(chrome: chrome)
    scroll.scrolled(offset: 0, visible: 600, content: 2000)
    chrome.yield(to: true)
    #expect(!chrome.yielding, "at the top the bars stay")
    chrome.yield(to: false)
    scroll.scrolled(offset: 300, visible: 600, content: 2000)
    chrome.hide()
    chrome.yield(to: true)
    #expect(chrome.yielding)
    chrome.yield(to: false)
    #expect(!chrome.yielding)
    #expect(!chrome.tucked, "closing brings back bars that reading had tucked")
  }

  // @wu-test type=behavior | scope=ReaderScroll progress callback & hover pause | protects=Push reading progress directly to the layer callback and pause hover while scrolling
  @Test func readerScrollPushesProgressToLayerCallbackAndPausesHover() async throws {
    let view = NSScrollView(frame: NSRect(x: 0, y: 0, width: 640, height: 600))
    view.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 2400))
    let scroll = ReaderScroll()
    var reported: [Double] = []
    scroll.onProgressBar = { reported.append($0) }
    scroll.connected(view)
    view.contentView.scroll(to: NSPoint(x: 0, y: 450))
    scroll.boundsChanged()
    #expect(scroll.moving.active)
    #expect(reported.last.map { abs($0 - 0.25) < 0.01 } == true)
    scroll.disconnect()
    #expect(!scroll.moving.active)
  }

  // @wu-test type=behavior | scope=Reader.cardFrame on-demand origin | protects=Translate static masonry card frames directly into window top-left overlay coordinates without double-adding titlebar height
  @Test func readerCardFrameUsesOnDemandFeedOriginProvider() {
    let workspace = Workspace(autoload: false)
    let reader = Reader(workspace: workspace)
    reader.cardFrames["c1"] = CGRect(x: 40, y: 200, width: 300, height: 180)
    reader.feedOriginProvider = { CGPoint(x: 0, y: -120) }
    #expect(reader.cardFrame(for: "c1") == CGRect(x: 40, y: 80, width: 300, height: 180))
  }

  // @wu-test type=behavior | scope=FeedScroll.contentOriginInWindow | protects=Report feed content origin in window top-left coordinates across hidden-titlebar windows and scroll offsets
  @Test func feedScrollContentOriginMatchesWindowTopLeftCoordinates() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1000, height: 800),
      styleMask: [.titled, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 800))
    window.contentView = root

    let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 1000, height: 800))
    let document = FlippedTestView(frame: NSRect(x: 0, y: 0, width: 1000, height: 2000))
    let probe = NSView(frame: NSRect(x: 0, y: 64, width: 1000, height: 1900))
    document.addSubview(probe)
    scrollView.documentView = document
    root.addSubview(scrollView)
    root.layoutSubtreeIfNeeded()

    let feedScroll = FeedScroll(chrome: Chrome())
    feedScroll.scrollView = scrollView
    feedScroll.contentProbe = probe

    let topInset = scrollView.contentView.contentInsets.top
    #expect(feedScroll.contentOriginInWindow() == CGPoint(x: 0, y: 64 + topInset))

    feedScroll.scroll(to: 150)
    #expect(feedScroll.contentOriginInWindow() == CGPoint(x: 0, y: 64 + topInset - 150))
  }

  // @wu-test type=behavior | scope=ReaderScroll AppKit flight clip | protects=Keep AppKit scrollView and MarkdownNSTextView clipped and faded during flight and remove mask at rest
  @Test func readerScrollClipsAppKitLayerOnlyDuringFlight() {
    let view = NSScrollView(frame: NSRect(x: 0, y: 0, width: 700, height: 800))
    view.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 2000))
    let scroll = ReaderScroll()
    scroll.connected(view)
    scroll.updateFlightClip(
      ReaderScroll.FlightClip(
        visibleInContent: CGRect(x: 0, y: 0, width: 300, height: 220),
        scrollOriginInContent: .zero,
        targetSize: CGSize(width: 700, height: 800),
        radius: 16,
        opacity: 0.4))
    #expect(view.layer?.mask != nil)
    #expect(view.layer?.mask?.frame.size == CGSize(width: 300, height: 220))
    #expect(abs(view.alphaValue - 0.4) < 0.01)
    scroll.updateFlightClip(
      ReaderScroll.FlightClip(
        visibleInContent: CGRect(x: 0, y: 0, width: 700, height: 800),
        scrollOriginInContent: .zero,
        targetSize: CGSize(width: 700, height: 800),
        radius: 16,
        opacity: 1))
    #expect(view.layer?.mask == nil)
    #expect(abs(view.alphaValue - 1) < 0.01)
    scroll.disconnect()
  }

  // @wu-test type=behavior | scope=Reader.coversWindow fullscreen occlusion | protects=Hide underlying feed only when fullscreen is settled and reveal synchronously before shrink or close
  @Test func readerCoversWindowOnlyWhenFullscreenIsSettled() async throws {
    let backend = FakeBackend(ids: ["art-1"])
    let workspace = Workspace(autoload: false)
    workspace.connect(backend, initial: try await backend.snapshot())
    await until { workspace.phase == .ready }
    let reader = Reader(workspace: workspace)

    #expect(!reader.coversWindow)
    reader.open("art-1", full: false)
    await until { reader.shown }
    #expect(!reader.coversWindow, "preview sheet never covers the whole window")

    reader.open("art-1", full: true)
    // Expand without a prior surface settles immediately on the next geometry pass.
    reader.geometryReady("art-1")
    #expect(reader.coversWindow, "settled fullscreen layer covers the window")

    // Closing or shrinking must reveal the underlying feed synchronously on frame 0.
    reader.closeAll()
    #expect(!reader.coversWindow)
  }

  // @wu-test type=behavior | scope=ReaderScroll batched headings & on-demand layout | protects=Ensure outline click finishes progressive layout before scrolling and binary search tracks active heading
  @Test func readerScrollEnsuresLayoutOnOutlineClickAndTracksActiveHeading() {
    let view = NSScrollView(frame: NSRect(x: 0, y: 0, width: 640, height: 600))
    view.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 3000))
    let scroll = ReaderScroll()
    scroll.outlineHeadingIndices = [0, 5, 12]
    scroll.connected(view)

    let owner = NSObject()
    var ensured = 0
    scroll.registerHeadingLayout(owner: owner) {
      ensured += 1
      scroll.setHeadingOffsets([0: 40, 5: 800, 12: 1800])
    }

    scroll.scrollToHeading(12)
    #expect(ensured == 1)
    #expect(scroll.motion.activeHeading == 12)
    #expect(abs(view.contentView.bounds.minY - (1800 - AppleMetrics.space16)) < 1)

    view.contentView.scroll(to: NSPoint(x: 0, y: 900))
    scroll.boundsChanged()
    #expect(scroll.motion.activeHeading == 5)

    view.contentView.scroll(to: NSPoint(x: 0, y: 20))
    scroll.boundsChanged()
    #expect(scroll.motion.activeHeading == 0)

    scroll.unregisterHeadingLayout(owner: owner)
    scroll.disconnect()
  }

  // @wu-test type=behavior | scope=MarkdownNSTextView progressive layout & height cache | protects=Measure long documents incrementally without blocking and clear cached heights on sign-out
  @Test func markdownTextViewMeasuresLongDocumentProgressivelyAndCachesExactHeight() {
    MarkdownTextCache.shared.clear()
    let storage = NSTextStorage()
    let manager = NSLayoutManager()
    manager.allowsNonContiguousLayout = true
    storage.addLayoutManager(manager)
    let container = NSTextContainer(
      containerSize: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
    container.widthTracksTextView = false
    container.lineFragmentPadding = 0
    manager.addTextContainer(container)

    let view = MarkdownNSTextView(frame: .zero, textContainer: container)
    view.cacheBaseKey = "test-long-article:1"
    let longText = String(
      repeating: "This is a long article paragraph used to verify non-blocking layout.\n\n",
      count: 250)
    storage.setAttributedString(
      NSAttributedString(string: longText, attributes: [.font: NSFont.systemFont(ofSize: 15)]))

    let initialHeight = view.measureHeight(for: 600)
    #expect(initialHeight > 1000)

    view.ensureFullLayoutNow()
    let exactHeight = view.measureHeight(for: 600)
    #expect(exactHeight > 1000)
    #expect(MarkdownTextCache.shared.height(forKey: "test-long-article:1:w1200") == exactHeight)

    MarkdownTextCache.shared.clear()
    #expect(MarkdownTextCache.shared.height(forKey: "test-long-article:1:w1200") == nil)
  }

  // @wu-test type=behavior | scope=Reader hardware flight completions & liveSurface(for:) | protects=Prevents premature fullscreen unmount and stale CA completion callbacks from closing a newly opened card
  @Test func readerLiveSurfaceProviderAndFlightCompletionsRespectTokens() async throws {
    let backend = FakeBackend(ids: ["art-1"])
    let workspace = Workspace(autoload: false)
    workspace.connect(backend, initial: try await backend.snapshot())
    await until { workspace.phase == .ready }
    let reader = Reader(workspace: workspace)
    reader.viewport = CGRect(x: 0, y: 0, width: 1200, height: 800)
    reader.cardFrames["art-1"] = CGRect(x: 40, y: 80, width: 320, height: 220)
    let live = Reader.Surface(frame: CGRect(x: 200, y: 120, width: 540, height: 520), radius: 14)
    reader.surfaces["art-1"] = Reader.Surface(
      frame: CGRect(x: 100, y: 100, width: 400, height: 400), radius: 12)
    reader.liveSurfaceProviders["art-1"] = { live }
    #expect(reader.liveSurface(for: "art-1") == live)

    reader.open("art-1")
    reader.geometryReady("art-1")
    let openToken = reader.currentToken
    #expect(reader.travelling)

    // Stale token must not end travelling.
    reader.flightOpenCompleted(token: openToken - 1)
    #expect(reader.travelling)
    reader.flightOpenCompleted(token: openToken)
    #expect(!reader.travelling)

    // Expanding reads live Core Animation surface and clears resizeSource only on matching token.
    reader.open("art-1", full: true)
    #expect(reader.resizeSource == live)
    reader.geometryReady("art-1")
    let resizeToken = reader.currentToken
    reader.flightResizeCompleted(token: resizeToken - 1)
    #expect(reader.resizeSource == live)
    reader.flightResizeCompleted(token: resizeToken)
    #expect(reader.resizeSource == nil)

    // Closing waits for hardware flight completion matching the current token.
    reader.closeAll()
    let closeToken = reader.currentToken
    #expect(reader.presented)
    #expect(reader.returning)
    reader.flightCloseCompleted(token: closeToken - 1)
    #expect(reader.presented)
    reader.flightCloseCompleted(token: closeToken)
    #expect(!reader.presented)
    #expect(!reader.returning)
  }

  // @wu-test type=behavior | scope=FeedMoving.onChange | protects=Ensures PointerRouter pauses card hover synchronously at scroll start and restores hover once scroll rests
  @Test func feedMovingNotifiesScrollCallbackForPointerRouter() async throws {
    let moving = FeedMoving()
    var states: [Bool] = []
    moving.onChange = { states.append($0) }

    moving.moved()
    moving.moved()
    #expect(states == [true])

    await until { !moving.active }
    #expect(states == [true, false])
  }

  // @wu-test type=behavior | scope=ScopeMenuState.toggle() mid-close interruption | protects=Ensures clicking the scope toggle while the menu is fading out reopens immediately instead of swallowing the click
  @Test func scopeMenuToggleDuringCloseReopensImmediately() async throws {
    let backend = FakeBackend(ids: ["art-1"])
    let workspace = Workspace(autoload: false)
    workspace.connect(backend, initial: try await backend.snapshot())
    await until { workspace.phase == .ready }
    let feed = Feed(workspace: workspace)
    let menu = ScopeMenuState()
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = NSHostingView(rootView: ScopeMenu(menu: menu).environment(feed))
    window.layoutIfNeeded()

    menu.present()
    await until { menu.shown }
    window.layoutIfNeeded()

    menu.close()
    // Even if headless Core Animation finishes immediately or stays mid-fade, toggling right
    // after close must always leave the menu open and not closing.
    menu.toggle()
    await until { menu.shown }
    #expect(menu.open)
    #expect(!menu.closing)
    #expect(menu.shown)
  }

  // @wu-test type=behavior | scope=Panels.open(_:) mid-exit interruption | protects=Reuses sheet identity when reopening the same panel during its exit fade while still bumping generation for different panels
  @Test func panelsReopeningSameKindDuringExitReusesGeneration() {
    let panels = Panels()
    panels.open(.settings)
    let first = panels.generation
    panels.close()
    #expect(panels.kind == nil)

    panels.open(.settings)
    #expect(panels.kind == .settings)
    #expect(panels.generation == first)

    panels.close()
    panels.open(.archive)
    #expect(panels.kind == .archive)
    #expect(panels.generation == first + 1)
  }

  // @wu-test type=behavior | scope=CardMenu.close() token guard | protects=Prevents a stale close timer from tearing down a rapidly reopened card menu
  @Test func cardMenuRapidCloseReopenIgnoresStaleCloseTimer() async throws {
    let backend = FakeBackend(ids: ["art-1"])
    let workspace = Workspace(autoload: false)
    workspace.connect(backend, initial: try await backend.snapshot())
    await until { workspace.phase == .ready }
    let menu = CardMenu(workspace: workspace)
    let state = workspace.state("art-1")

    menu.toggle("art-1", at: CGPoint(x: 100, y: 100))
    #expect(state.menuOpen)
    menu.close()
    try await Task.sleep(for: .milliseconds(50))
    menu.toggle("art-1", at: CGPoint(x: 100, y: 100))
    try await Task.sleep(for: .milliseconds(130))
    #expect(state.menuOpen, "stale timer from the first close must not tear down the reopened menu")

    menu.close()
    await until { !state.menuOpen }
    #expect(!state.menuOpen)
  }

  // @wu-test type=behavior | scope=CardFlightSurface.layerPosition(for:anchorPoint:) | protects=Prevents NSView (0,0) and CALayer (0.5,0.5) anchorPoint mismatch from splitting clipView and shadowLayer during open/close flight
  @Test func cardFlightLayerPositionMatchesAnchorPoint() {
    let source = CGRect(x: 900, y: 180, width: 300, height: 220)
    let target = CGRect(x: 340, y: 60, width: 640, height: 700)

    // For AppKit NSView backing layers (anchorPoint 0,0), position delta must equal origin delta.
    let oldOrigin = CardFlightSurface.layerPosition(for: source, anchorPoint: .zero)
    let newOrigin = CardFlightSurface.layerPosition(for: target, anchorPoint: .zero)
    let deltaOrigin = CGPoint(x: oldOrigin.x - newOrigin.x, y: oldOrigin.y - newOrigin.y)
    #expect(newOrigin.x + deltaOrigin.x == source.minX)
    #expect(newOrigin.y + deltaOrigin.y == source.minY)

    // For centered layers (anchorPoint 0.5,0.5), position delta must equal center delta.
    let oldCenter = CardFlightSurface.layerPosition(
      for: source, anchorPoint: CGPoint(x: 0.5, y: 0.5))
    let newCenter = CardFlightSurface.layerPosition(
      for: target, anchorPoint: CGPoint(x: 0.5, y: 0.5))
    #expect(oldCenter == CGPoint(x: source.midX, y: source.midY))
    #expect(newCenter == CGPoint(x: target.midX, y: target.midY))
  }

  // @wu-test type=behavior | scope=NativeFeedScrollView.makeScrollView() | protects=Keeps AppKit vertical scroller infrastructure and elasticity enabled for trackpad momentum while hiding the overlay scroller with zero gutter width
  @Test func nativeFeedScrollViewPreservesVerticalMomentumWithInvisibleOverlayScroller() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: [.titled], backing: .buffered, defer: false)
    let scrollView = NativeFeedScrollView<EmptyView>.makeScrollView()
    scrollView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
    let document = FlippedTestView(frame: NSRect(x: 0, y: 0, width: 800, height: 3000))
    scrollView.documentView = document
    window.contentView = scrollView
    window.layoutIfNeeded()
    scrollView.flashScrollers()

    #expect(scrollView.hasVerticalScroller)
    #expect(scrollView.scrollerStyle == .overlay)
    #expect(scrollView.verticalScrollElasticity == .allowed)
    #expect(scrollView.horizontalScrollElasticity == .none)
    #expect(scrollView.verticalScroller?.alphaValue == 0)
    #expect(scrollView.contentView.bounds.width == scrollView.bounds.width)
  }

  // @wu-test type=behavior | scope=Nested NSHostingView safe-area isolation under fullSizeContentView | protects=Prevents 32pt hidden-titlebar safeAreaInsets from offsetting card frames and causing a close landing jump
  @Test func nestedHostingViewWithClearedSafeAreaRegionsHasZeroTitlebarOffset() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
      styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden

    let scrollView = NativeFeedScrollView<EmptyView>.makeScrollView()
    scrollView.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
    let document = FlippedTestView(frame: NSRect(x: 0, y: 0, width: 900, height: 2000))
    var measuredTop: CGFloat = -1
    let content = VStack(spacing: 0) {
      Color.clear.frame(height: 80)
        .onGeometryChange(for: CGFloat.self) {
          $0.frame(in: .global).minY
        } action: {
          measuredTop = $0
        }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .ignoresSafeArea()
    let hosting = NSHostingView(rootView: content)
    hosting.sizingOptions = []
    hosting.safeAreaRegions = []
    hosting.wantsLayer = true
    hosting.frame = document.bounds
    document.addSubview(hosting)
    scrollView.documentView = document
    window.contentView = scrollView
    window.layoutIfNeeded()
    window.displayIfNeeded()

    #expect(abs(measuredTop) < 0.5)
  }

  // @wu-test type=behavior | scope=FeedScrollPacing and FeedClipView | protects=Keeps slow trackpad drags 1:1, smoothly caps violent flicks with card-desk momentum decay, and clamps top edge at y>=0 so FeedRefresh stays the sole top controller
  @Test func feedScrollPacingAndTopClampWorkTogether() {
    let dt = 1.0 / 120.0
    // Slow and brisk finger tracking (<= 2800 pt/s) stays exact 1:1.
    let slow = FeedScrollPacing.trackStep(deltaY: -5, dt: dt)
    #expect(abs(slow - 5) < 0.001)
    let brisk = FeedScrollPacing.trackStep(deltaY: -20, dt: dt)
    #expect(abs(brisk - 20) < 0.001)

    // Violent finger swipe (9600 pt/s) compresses smoothly below the track ceiling.
    let violentTrack = FeedScrollPacing.trackStep(deltaY: -80, dt: dt)
    #expect(violentTrack > brisk)
    #expect(
      violentTrack < (FeedScrollPacing.trackKneeSpeed + FeedScrollPacing.trackHeadroomSpeed)
        * CGFloat(dt))

    // Violent momentum (9600 pt/s) stays below momentumMaxSpeed and decays smoothly over elapsed time.
    let earlyMomentum = FeedScrollPacing.momentumStep(deltaY: -80, dt: dt, elapsed: 0)
    let laterMomentum = FeedScrollPacing.momentumStep(deltaY: -80, dt: dt, elapsed: 0.4)
    #expect(earlyMomentum <= FeedScrollPacing.momentumMaxSpeed * CGFloat(dt) + 0.01)
    #expect(laterMomentum < earlyMomentum * 0.85)

    // Discrete wheel reverses immediately without fighting opposite leftover velocity.
    let down = FeedScrollPacing.discreteVelocity(current: 1500, deltaY: -3, lineHeight: 16)
    #expect(down <= FeedScrollPacing.discreteMaxSpeed)
    let reversed = FeedScrollPacing.discreteVelocity(current: down, deltaY: 2, lineHeight: 16)
    #expect(reversed < 0)

    // FeedClipView clamps top origin to y >= 0 so AppKit top overscroll never stacks on FeedRefresh.
    let scrollView = NativeFeedScrollView<EmptyView>.makeScrollView()
    scrollView.frame = NSRect(x: 0, y: 0, width: 600, height: 500)
    scrollView.documentView = FlippedTestView(frame: NSRect(x: 0, y: 0, width: 600, height: 2000))
    scrollView.contentView.setBoundsOrigin(NSPoint(x: 0, y: -120))
    #expect(scrollView.contentView.bounds.minY == 0)
  }

  // @wu-test type=behavior | scope=FeedRefresh post-pull momentum absorption | protects=Prevents leftover trackpad momentum after a hard pull-to-refresh release from leaking into the scroll view and causing sudden downward acceleration
  @Test func feedRefreshAbsorbsPostPullMomentumUntilEndedOrNextGesture() {
    let refresh = FeedRefresh()
    var requests = 0
    refresh.request = { _ in requests += 1 }

    // Idle momentum is not absorbed.
    #expect(!refresh.receive(delta: 40, input: .momentum, atTop: true))

    // Hard pull to refresh then release -> subsequent momentum must be absorbed.
    #expect(refresh.receive(delta: 80, input: .began, atTop: true))
    #expect(refresh.receive(delta: 300, input: .changed, atTop: true))
    #expect(refresh.receive(delta: 0, input: .ended, atTop: true))
    #expect(requests == 1)
    #expect(refresh.absorbingMomentum)
    #expect(refresh.receive(delta: 60, input: .momentum, atTop: true))
    #expect(refresh.receive(delta: 40, input: .momentum, atTop: true))

    // Ending momentum clears absorption so subsequent idle momentum is untouched.
    refresh.endMomentum()
    #expect(!refresh.absorbingMomentum)
    #expect(!refresh.receive(delta: 40, input: .momentum, atTop: true))
    refresh.cancel()
  }

  // @wu-test type=behavior | scope=MarkdownNSTextView.lineUsedVerticalSpan | protects=Measures tight code-block vertical bounds excluding trailing paragraphSpacing so code backgrounds never bleed onto following paragraphs
  @Test func markdownCodeBoxSpanExcludesTrailingParagraphSpacing() {
    let storage = NSTextStorage()
    let manager = NSLayoutManager()
    manager.allowsNonContiguousLayout = true
    storage.addLayoutManager(manager)
    let container = NSTextContainer(
      containerSize: NSSize(width: 520, height: CGFloat.greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    manager.addTextContainer(container)

    let view = MarkdownNSTextView(
      frame: NSRect(x: 0, y: 0, width: 520, height: 400), textContainer: container)
    let codeStyle = NSMutableParagraphStyle()
    codeStyle.lineSpacing = 8
    codeStyle.paragraphSpacingBefore = 4
    codeStyle.paragraphSpacing = 24
    let bodyStyle = NSMutableParagraphStyle()
    bodyStyle.lineSpacing = 8

    let attr = NSMutableAttributedString()
    attr.append(
      NSAttributedString(
        string: "Header\n",
        attributes: [.font: NSFont.systemFont(ofSize: 15), .paragraphStyle: bodyStyle]))
    let codeStart = attr.length
    attr.append(
      NSAttributedString(
        string: "First code line\nSecond code line",
        attributes: [
          .font: NSFont.monospacedSystemFont(ofSize: 15, weight: .regular),
          .paragraphStyle: codeStyle,
        ]))
    let codeRange = NSRange(location: codeStart, length: attr.length - codeStart)
    attr.append(
      NSAttributedString(
        string: "\n",
        attributes: [
          .font: NSFont.monospacedSystemFont(ofSize: 15, weight: .regular),
          .paragraphStyle: codeStyle,
        ]))
    let nextStart = attr.length
    attr.append(
      NSAttributedString(
        string: "Next normal paragraph",
        attributes: [.font: NSFont.systemFont(ofSize: 15), .paragraphStyle: bodyStyle]))
    let nextRange = NSRange(location: nextStart, length: attr.length - nextStart)

    storage.setAttributedString(attr)
    manager.ensureLayout(for: container)

    let codeGlyphs = manager.glyphRange(forCharacterRange: codeRange, actualCharacterRange: nil)
    let nextGlyphs = manager.glyphRange(forCharacterRange: nextRange, actualCharacterRange: nil)
    let span = view.lineUsedVerticalSpan(for: codeGlyphs, manager: manager, container: container)
    let nextRect = manager.boundingRect(forGlyphRange: nextGlyphs, in: container)
    let paddedBottom = span.maxY + AppleMetrics.space8

    #expect(paddedBottom < nextRect.minY)
  }
}

private final class FlippedTestView: NSView {
  override var isFlipped: Bool { true }
}
