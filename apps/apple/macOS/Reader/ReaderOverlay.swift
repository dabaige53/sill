import AppKit
import QuartzCore
import SillKit
import SwiftUI

/// The reading overlay. The dim covers the whole window, top bar included; no window toolbar is
/// hidden or shown, so nothing in the window lays out again when a card opens.
struct ReaderOverlay: View {
  @Environment(Reader.self) private var reader
  @Environment(Workspace.self) private var workspace
  @Environment(Panels.self) private var panels
  @State private var scrolls = LayerScrolls()

  var body: some View {
    if reader.presented {
      GeometryReader { proxy in
        let count = reader.layers.count
        ZStack {
          // One dim for the whole stack: it stays put while a stacked layer enters or leaves.
          if let top = reader.top {
            ReaderBackdrop(motion: scrolls[top.id].motion, full: top.full) { reader.close() }
              .opacity(reader.shown ? 1 : 0)
              .zIndex(-1)
          }
          // A related card stacks over the open one; the cards below stay drawn, and only the top
          // one takes clicks and the wheel. Leaving it reveals the one below as it was.
          ForEach(Array(reader.layers.enumerated()), id: \.element.id) { index, layer in
            let top = index == count - 1
            LayerView(
              layer: layer, below: index > 0 ? reader.layers[index - 1] : nil, size: proxy.size,
              scroll: scrolls[layer.id]
            )
            .allowsHitTesting(top)
            .disabled(!top || panels.kind != nil)
            .accessibilityHidden(!top)
            .transition(
              .asymmetric(
                insertion: .opacity.combined(with: .offset(y: AppleMetrics.motionDetailEnterY)),
                removal: .opacity.combined(with: .offset(y: AppleMetrics.motionDetailExitY)))
            )
            .zIndex(Double(index))
          }
        }
        .opacity(reader.matching || reader.shown ? 1 : 0)
        .offset(y: reader.matching || reader.shown ? 0 : AppleMetrics.motionDetailEnterY)
        .onChange(of: reader.layers.map(\.id)) { _, mounted in scrolls.keep(mounted) }
      }
      .ignoresSafeArea()
      // A leaving overlay is only a picture: clicks reach the feed at once, so the next card opens
      // without waiting for the return spring to settle.
      .allowsHitTesting(reader.shown)
      // Esc leaves the top layer wherever focus is.
      .background {
        // A panel over the reader takes Esc first.
        Button("") { reader.close() }
          .keyboardShortcut(.cancelAction)
          .disabled(panels.kind != nil)
          .opacity(0)
          .accessibilityHidden(true)
      }
    }
  }
}

/// Each mounted layer's scroll, kept outside the layer so the shared dim can follow the top one.
@MainActor private final class LayerScrolls {
  private var scrolls: [UUID: ReaderScroll] = [:]

  subscript(id: UUID) -> ReaderScroll {
    if let scroll = scrolls[id] { return scroll }
    let scroll = ReaderScroll()
    scrolls[id] = scroll
    return scroll
  }

  func keep(_ ids: [UUID]) { scrolls = scrolls.filter { ids.contains($0.key) } }
}

/// One layer: the preview sheet, or the fullscreen page.
private struct LayerView: View {
  let layer: Reader.Layer
  let below: Reader.Layer?
  let size: CGSize
  let scroll: ReaderScroll
  @State private var playback = MediaPlayback()
  @FocusState private var focused: Bool
  @Environment(Workspace.self) private var workspace
  @Environment(Reader.self) private var reader

  @Environment(DesktopInteraction.self) private var interaction

  var body: some View {
    content
      .focusable()
      .focusEffectDisabled()
      .focused($focused)
      .environment(playback)
      .onAppear {
        // Only focus on keyboard navigation; Esc and wheel monitors already work without forcing a
        // window-wide SwiftUI FocusStore/Accessibility responder walk on every mouse open.
        if Keyboard.focusVisible { focused = true }
        let id = layer.id
        let reader = reader
        scroll.inputAllowed = { [interaction, weak reader] in
          interaction.canScrollReader && reader?.top?.id == id
        }
      }
      .onChange(of: reader.top?.id) { scroll.interruptDwell() }
      .onChange(of: interaction.layer) { _, layer in
        scroll.interruptDwell()
        if layer != .reader { scroll.cancelGesture() }
      }
      .onDisappear {
        scroll.disconnect()
        playback.stop()
      }
  }

  @ViewBuilder private var content: some View {
    if let card = workspace.model(layer.card) {
      let state = workspace.state(layer.card)
      if card.kind == .photo {
        PhotoLightbox(card: card, state: state)
          .transition(.opacity)
      } else {
        PreviewSheet(
          card: card, state: state, layer: layer,
          below: below.flatMap { workspace.model($0.card) }, size: size, scroll: scroll
        )
        .transition(.identity)
      }
    }
  }
}

private struct ReaderBackdrop: View {
  let motion: ReaderMotion
  let full: Bool
  let close: () -> Void
  var body: some View {
    AppleColors.dim.opacity(full ? 0 : motion.dimOpacity)
      .contentShape(Rectangle()).onTapGesture(perform: close)
      .accessibilityHidden(true)
  }
}

// Geometry for standalone feed tiles comes directly from `MasonryLayout` (zero scroll-time
// geometry observers); cards inside an expanded `OpenStack` still measure in `"feed-content"`.
struct CardGeometrySource: ViewModifier {
  let id: String
  let state: CardState
  var measure = true
  @Environment(Reader.self) private var reader
  func body(content: Content) -> some View {
    content
      .background {
        if measure {
          Color.clear.onGeometryChange(for: CGRect.self) {
            $0.frame(in: .named("feed-content"))
          } action: {
            reader.cardFrames[id] = $0
          }
        }
      }
      .opacity(state.hiddenForFlight ? 0 : 1)
      .animation(
        state.hiddenForFlight ? Motion.ease(AppleMetrics.motionDetailFade) : nil,
        value: state.hiddenForFlight
      )
      .onDisappear { reader.cardFrames.removeValue(forKey: id) }
  }
}

/// Only the already-laid-out surface moves. Target geometry does not change while it travels.
/// Driven directly on Core Animation layers (`CASpringAnimation`) so open, close, expand and shrink
/// run off the main thread in WindowServer with zero 120Hz `NSHostingView.layout()` or
/// `AG::Graph` churn and native GPU `masksToBounds` clipping of `NSScrollView` / `MarkdownNSTextView`.
struct CardGeometryDestination: ViewModifier {
  let id: String
  let target: CGRect
  var ready = true
  var scroll: ReaderScroll? = nil
  var scrollOrigin: CGPoint = .zero
  var outlineShift: CGFloat = 0
  @Environment(Reader.self) private var reader
  @Environment(Workspace.self) private var workspace
  @Environment(Feed.self) private var feed
  @Environment(Panels.self) private var panels
  @Environment(MediaPlayback.self) private var playback
  @Environment(DesktopInteraction.self) private var interaction
  @Environment(\.cardIntents) private var cardIntents
  @Environment(\.readerIntents) private var readerIntents
  @Environment(\.relatedCards) private var relatedCards
  @Environment(\.imageViewport) private var imageViewport
  @Environment(\.openURL) private var openURL
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.isEnabled) private var isEnabled

  /// A read card is gray without a shadow; the flight surface starts and ends the same way.
  private var faded: Bool {
    guard let card = workspace.model(id) else { return false }
    return cardFaded(card, workspace.state(id), CardContext(feed: feed, workspace: workspace))
  }

  func body(content: Content) -> some View {
    let resize = reader.top?.card == id ? reader.resizeSource : nil
    let source = reader.matching && reader.matchedCard == id ? reader.matchedFrame : nil
    let isFull = reader.top?.full == true
    let targetRadius: CGFloat = isFull ? 0 : AppleMetrics.sheetRadius
    let sourceRadius = resize?.radius ?? CGFloat(AppleMetrics.cardRadius)
    let resizeShiftX: CGFloat =
      resize == nil
      ? 0
      : (targetRadius == 0 ? outlineShift : sourceRadius == 0 ? -outlineShift : 0)
    let transitionID = resize != nil || source == nil ? nil : id
    let transitionSnapshot: CardTransitionSnapshot? =
      transitionID.flatMap { cardID in
        guard let card = workspace.model(cardID) else { return nil }
        let state = workspace.state(cardID)
        let context = CardContext(feed: feed, workspace: workspace)
        return CardTransitionSnapshot(
          card: card, state: state, context: context, faded: cardFaded(card, state, context))
      }
    let sourceFaded = resize == nil && source != nil && (transitionSnapshot?.faded ?? faded)
    let mode: CardFlightMode = {
      if !ready && !reader.shown { return .hidden }
      if let resize {
        return reader.resizeShown
          ? .resizeTo(
            source: resize.frame, target: target, sourceRadius: sourceRadius,
            targetRadius: targetRadius, shiftX: resizeShiftX, full: isFull)
          : .resizePrepare(
            frame: resize.frame, target: target, radius: sourceRadius, shiftX: resizeShiftX)
      }
      if let source {
        if reader.shown {
          if reader.travelling {
            return .openMatched(
              source: source, target: target, sourceRadius: sourceRadius,
              targetRadius: targetRadius, sourceFaded: sourceFaded, full: isFull)
          }
          return .resting(target: target, radius: targetRadius, full: isFull)
        }
        if reader.returning {
          return .closeMatched(
            source: source, target: target, sourceRadius: sourceRadius,
            targetRadius: targetRadius, sourceFaded: sourceFaded, fromFullscreen: isFull)
        }
        return .openPrepare(frame: source, radius: sourceRadius, sourceFaded: sourceFaded)
      }
      return .resting(target: target, radius: targetRadius, full: isFull)
    }()

    let hostedContent =
      content
      .ignoresSafeArea()
      .environment(reader)
      .environment(workspace)
      .environment(feed)
      .environment(panels)
      .environment(playback)
      .environment(interaction)
      .environment(\.cardIntents, cardIntents)
      .environment(\.readerIntents, readerIntents)
      .environment(\.relatedCards, relatedCards)
      .environment(\.imageViewport, imageViewport)
      .environment(\.openURL, openURL)
      .environment(\.colorScheme, colorScheme)
      .disabled(!isEnabled)

    let faceSize = source?.size ?? target.size
    let hostedFace: AnyView? = transitionSnapshot.map { snap in
      AnyView(
        CardTransitionFace(snapshot: snap)
          .frame(width: faceSize.width, height: faceSize.height, alignment: .topLeading)
          .ignoresSafeArea()
          .environment(workspace)
          .environment(feed)
          .environment(\.cardIntents, cardIntents)
          .environment(\.relatedCards, relatedCards)
          .environment(\.imageViewport, imageViewport)
          .environment(\.colorScheme, colorScheme)
      )
    }

    CardFlightHost(
      id: id,
      mode: mode,
      interactive: reader.shown,
      target: target,
      sourceSize: faceSize,
      colorScheme: colorScheme,
      reader: reader,
      content: hostedContent,
      face: hostedFace
    )
    // Reported in the same update as the measurement: a task would wait at least one more
    // frame, and the resizing surface would sit empty (text hidden) for that frame.
    .onChange(of: ready ? target : .zero, initial: true) {
      if ready { reader.geometryReady(id) }
    }
  }
}

/// Text and tools join the same presentation, without sharing its size transform.
struct DetailReveal: ViewModifier {
  var tools = false
  @Environment(Reader.self) private var reader
  func body(content: Content) -> some View {
    let visible = !reader.matching || (tools ? reader.toolsShown : reader.contentShown)
    // Returning to the card: the tools leave first instead of riding the edge back; the text
    // stays in the surface until the handoff.
    let leaving = tools && reader.returning
    // Expanding or shrinking: keep content visible instead of blanking to white while resizing.
    let settling = !tools && reader.resizeSource != nil && !reader.resizeShown
    let opacity: Double =
      leaving ? 0 : settling ? 0.72 : reader.matching || visible ? 1 : 0
    content.opacity(opacity)
      // The new layout rises into place with the opening frame instead of popping in.
      .offset(y: settling ? AppleMetrics.expandedContentY : 0)
      .allowsHitTesting(visible && !leaving)
      .accessibilityHidden(!visible || leaving)
      .animation(
        settling
          ? nil
          : reader.resizeSource != nil
            // No wait: an empty frame reads as a white flash.
            ? Motion.ease(AppleMetrics.motionExpandedContentFade)
            : reader.matching && !leaving ? nil : Motion.ease(AppleMetrics.motionDetailFade),
        value: opacity)
  }
}

extension CardContext {
  /// The feed tile's context, for drawing a card outside the feed during its flight.
  @MainActor fileprivate init(feed: Feed, workspace: Workspace) {
    self.init(
      now: feed.now, query: feed.query.trimmingCharacters(in: .whitespaces),
      fadeRead: workspace.preferences.fadeRead, appearance: workspace.preferences.cardAppearance,
      paddingScale: workspace.preferences.cardPadding.scale)
  }
}

/// Immutable snapshot passed into the rasterized transition face so 120Hz flight frames never
/// re-evaluate card recipes, text layout, or state lookups.
struct CardTransitionSnapshot: Equatable {
  let card: CardModel
  let state: CardState
  let context: CardContext
  let faded: Bool

  static func == (a: CardTransitionSnapshot, b: CardTransitionSnapshot) -> Bool {
    a.card == b.card && a.state === b.state && a.context == b.context && a.faded == b.faded
  }
}

/// Uses the complete live-card appearance during flight (`CardBody` inside `CardFace` is already
/// Metal-rasterized via `.drawingGroup()`).
private struct CardTransitionFace: View {
  let snapshot: CardTransitionSnapshot
  var body: some View {
    CardFace(
      card: snapshot.card, state: snapshot.state, context: snapshot.context, faded: snapshot.faded
    )
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

private enum CardFlightMode: Equatable {
  case hidden
  case openPrepare(frame: CGRect, radius: CGFloat, sourceFaded: Bool)
  case openMatched(
    source: CGRect, target: CGRect, sourceRadius: CGFloat, targetRadius: CGFloat,
    sourceFaded: Bool, full: Bool)
  case closeMatched(
    source: CGRect, target: CGRect, sourceRadius: CGFloat, targetRadius: CGFloat,
    sourceFaded: Bool, fromFullscreen: Bool)
  case resizePrepare(frame: CGRect, target: CGRect, radius: CGFloat, shiftX: CGFloat)
  case resizeTo(
    source: CGRect, target: CGRect, sourceRadius: CGFloat, targetRadius: CGFloat,
    shiftX: CGFloat, full: Bool)
  case resting(target: CGRect, radius: CGFloat, full: Bool)
}

/// Hardware-composited Core Animation flight container. Runs `CASpringAnimation` directly on
/// `CALayer` bounds, position, cornerRadius, shadow and opacity in WindowServer so open, close,
/// expand and shrink trigger zero 120Hz SwiftUI layout passes and clip `NSScrollView` natively.
private struct CardFlightHost<Content: View>: NSViewRepresentable {
  let id: String
  let mode: CardFlightMode
  let interactive: Bool
  let target: CGRect
  let sourceSize: CGSize
  let colorScheme: ColorScheme
  let reader: Reader
  let content: Content
  let face: AnyView?

  func makeCoordinator() -> Coordinator { Coordinator(id: id, reader: reader) }

  func makeNSView(context: Context) -> HostView {
    let host = HostView()
    host.interactive = interactive
    let contentHosting = NSHostingView(rootView: content)
    contentHosting.sizingOptions = []
    contentHosting.safeAreaRegions = []
    contentHosting.wantsLayer = true
    host.installContent(contentHosting)
    context.coordinator.hostView = host
    context.coordinator.contentHosting = contentHosting
    context.coordinator.register()
    context.coordinator.apply(
      mode: mode, target: target, sourceSize: sourceSize, colorScheme: colorScheme, face: face)
    return host
  }

  func updateNSView(_ host: HostView, context: Context) {
    host.interactive = interactive
    let coordinator = context.coordinator
    coordinator.contentHosting?.rootView = content
    coordinator.apply(
      mode: mode, target: target, sourceSize: sourceSize, colorScheme: colorScheme, face: face)
  }

  static func dismantleNSView(_ host: HostView, coordinator: Coordinator) {
    coordinator.unregister()
  }

  final class FlippedView: NSView {
    override var isFlipped: Bool { true }
  }

  final class HostView: NSView {
    override var isFlipped: Bool { true }
    /// Mirrors `reader.shown` directly at AppKit hit-test level so clicks reach the feed
    /// immediately the moment a close begins, never blocked by the returning NSView.
    var interactive = true
    let shadowLayer = CALayer()
    let clipView = FlippedView()
    var contentView: NSView?
    var faceView: NSHostingView<AnyView>?

    override init(frame frameRect: NSRect) {
      super.init(frame: frameRect)
      wantsLayer = true
      guard let root = layer else { return }
      root.isGeometryFlipped = true
      // Match AppKit NSView backing layers (`anchorPoint = .zero`) so `shadowLayer` and
      // `clipView.layer` share identical `position` math during additive spring animations.
      shadowLayer.anchorPoint = .zero
      shadowLayer.cornerCurve = .continuous
      shadowLayer.masksToBounds = false
      root.addSublayer(shadowLayer)

      clipView.wantsLayer = true
      if let clipLayer = clipView.layer {
        clipLayer.isGeometryFlipped = true
        clipLayer.masksToBounds = true
        clipLayer.cornerCurve = .continuous
      }
      addSubview(clipView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func installContent(_ view: NSView) {
      contentView = view
      clipView.addSubview(view)
    }

    func setFace(_ view: AnyView?, size: CGSize) {
      guard let view else {
        faceView?.isHidden = true
        return
      }
      if let existing = faceView {
        existing.rootView = view
        existing.frame = CGRect(origin: .zero, size: size)
      } else {
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.wantsLayer = true
        hosting.layer?.opacity = 0
        hosting.frame = CGRect(origin: .zero, size: size)
        clipView.addSubview(hosting, positioned: .above, relativeTo: contentView)
        faceView = hosting
      }
    }

    /// Pass clicks outside the sheet surface — or anywhere once closing starts — straight through.
    override func hitTest(_ point: NSPoint) -> NSView? {
      guard interactive else { return nil }
      let local = convert(point, from: superview)
      guard clipView.frame.contains(local) else { return nil }
      return super.hitTest(point)
    }

    func currentPresentationSurface() -> Reader.Surface {
      let pres = clipView.layer?.presentation()
      let frame = pres?.frame ?? clipView.frame
      let radius = pres?.cornerRadius ?? clipView.layer?.cornerRadius ?? 0
      return Reader.Surface(frame: frame, radius: radius)
    }
  }

  @MainActor final class Coordinator {
    let id: String
    weak var reader: Reader?
    weak var hostView: HostView?
    var contentHosting: NSHostingView<Content>?
    private var lastMode: CardFlightMode?
    private var lastScheme: ColorScheme?

    init(id: String, reader: Reader) {
      self.id = id
      self.reader = reader
    }

    func register() {
      reader?.liveSurfaceProviders[id] = { [weak self] in
        self?.hostView?.currentPresentationSurface()
      }
    }

    func unregister() {
      reader?.liveSurfaceProviders.removeValue(forKey: id)
    }

    func apply(
      mode: CardFlightMode, target: CGRect, sourceSize: CGSize, colorScheme: ColorScheme,
      face: AnyView?
    ) {
      guard let host = hostView else { return }
      let modeChanged = lastMode != mode
      let schemeChanged = lastScheme != colorScheme
      lastMode = mode
      lastScheme = colorScheme

      if case .openMatched = mode {
        host.setFace(face, size: sourceSize)
      } else if case .closeMatched = mode {
        host.setFace(face, size: sourceSize)
      } else if case .openPrepare = mode {
        host.setFace(face, size: sourceSize)
      } else {
        host.faceView?.isHidden = true
      }

      if let contentView = host.contentView {
        let contentBounds = CGRect(origin: .zero, size: target.size)
        if contentView.frame != contentBounds {
          CATransaction.begin()
          CATransaction.setDisableActions(true)
          contentView.frame = contentBounds
          CATransaction.commit()
        }
      }

      guard modeChanged || schemeChanged else { return }

      let cardBG = resolvedCGColor(AppleColors.card, scheme: colorScheme)
      let readBG = resolvedCGColor(AppleColors.readCard, scheme: colorScheme)

      switch mode {
      case .hidden:
        host.alphaValue = 0

      case .openPrepare(let frame, let radius, let sourceFaded):
        host.alphaValue = 1
        let fill = sourceFaded ? readBG : cardBG
        setStaticGeometry(
          host: host, frame: frame, radius: radius, fill: fill,
          shadow: shadowSpec(kind: .card, visible: !sourceFaded, scheme: colorScheme))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.contentView?.layer?.opacity = 0
        host.faceView?.isHidden = false
        host.faceView?.layer?.opacity = 1
        CATransaction.commit()

      case .openMatched(
        let source, let target, let sourceRadius, let targetRadius, let sourceFaded, let full):
        host.alphaValue = 1
        let expectedToken = reader?.currentToken ?? 0
        let wasInFlight = !(host.clipView.layer?.animationKeys()?.isEmpty ?? true)
        let fromShadow = shadowSpec(kind: .card, visible: !sourceFaded, scheme: colorScheme)
        let toShadow = shadowSpec(kind: .sheet, visible: !full, scheme: colorScheme)
        let fromFill = sourceFaded ? readBG : cardBG
        animateGeometry(
          host: host,
          initialFrame: source, toFrame: target,
          initialRadius: sourceRadius, toRadius: targetRadius,
          initialFill: fromFill, toFill: cardBG,
          initialShadow: fromShadow, toShadow: toShadow,
          mass: AppleMetrics.cardSpringMass, stiffness: AppleMetrics.cardSpringStiffness,
          damping: AppleMetrics.cardSpringDamping,
          onComplete: { [weak reader] in
            reader?.flightOpenCompleted(token: expectedToken)
          })

        let now = CACurrentMediaTime()
        if let contentLayer = host.contentView?.layer {
          let fromOpacity = contentLayer.presentation()?.opacity ?? contentLayer.opacity
          CATransaction.begin()
          CATransaction.setDisableActions(true)
          contentLayer.opacity = 1
          CATransaction.commit()
          let fade = CABasicAnimation(keyPath: "opacity")
          fade.fromValue = fromOpacity
          fade.toValue = Float(1)
          fade.duration = 0.09
          fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
          contentLayer.add(fade, forKey: "flightContentOpacity")
        }
        if let faceView = host.faceView, let faceLayer = faceView.layer {
          faceView.isHidden = false
          let fromOpacity = faceLayer.presentation()?.opacity ?? faceLayer.opacity
          CATransaction.begin()
          CATransaction.setDisableActions(true)
          faceLayer.opacity = 0
          CATransaction.commit()
          let fade = CABasicAnimation(keyPath: "opacity")
          fade.fromValue = fromOpacity
          fade.toValue = Float(0)
          if !wasInFlight {
            fade.beginTime = now + 0.03
            fade.fillMode = .backwards
          }
          fade.duration = 0.16
          fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
          faceLayer.add(fade, forKey: "flightFaceOpacity")
        }
        reader?.surfaces[id] = Reader.Surface(frame: target, radius: targetRadius)

      case .closeMatched(
        let source, let target, let sourceRadius, let targetRadius, let sourceFaded,
        let fromFullscreen):
        host.alphaValue = 1
        let expectedToken = reader?.currentToken ?? 0
        let wasInFlight = !(host.clipView.layer?.animationKeys()?.isEmpty ?? true)
        let fromShadow = shadowSpec(kind: .sheet, visible: !fromFullscreen, scheme: colorScheme)
        let toShadow = shadowSpec(kind: .card, visible: !sourceFaded, scheme: colorScheme)
        let toFill = sourceFaded ? readBG : cardBG
        animateGeometry(
          host: host,
          initialFrame: target, toFrame: source,
          initialRadius: targetRadius, toRadius: sourceRadius,
          initialFill: cardBG, toFill: toFill,
          initialShadow: fromShadow, toShadow: toShadow,
          mass: AppleMetrics.cardSpringMass, stiffness: AppleMetrics.cardSpringStiffness,
          damping: AppleMetrics.cardSpringDamping,
          onComplete: { [weak reader] in
            reader?.flightCloseCompleted(token: expectedToken)
          })

        let now = CACurrentMediaTime()
        if let contentLayer = host.contentView?.layer {
          let fromOpacity = contentLayer.presentation()?.opacity ?? contentLayer.opacity
          CATransaction.begin()
          CATransaction.setDisableActions(true)
          contentLayer.opacity = 0
          CATransaction.commit()
          let fade = CABasicAnimation(keyPath: "opacity")
          fade.fromValue = fromOpacity
          fade.toValue = Float(0)
          if !wasInFlight && !fromFullscreen {
            fade.beginTime = now + 0.07
            fade.fillMode = .backwards
          }
          fade.duration = fromFullscreen ? 0.11 : 0.14
          fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
          contentLayer.add(fade, forKey: "flightContentOpacity")
        }
        if let faceView = host.faceView, let faceLayer = faceView.layer {
          faceView.isHidden = false
          let fromOpacity = faceLayer.presentation()?.opacity ?? faceLayer.opacity
          CATransaction.begin()
          CATransaction.setDisableActions(true)
          faceLayer.opacity = 1
          CATransaction.commit()
          let fade = CABasicAnimation(keyPath: "opacity")
          fade.fromValue = fromOpacity
          fade.toValue = Float(1)
          if !wasInFlight {
            fade.beginTime = now + 0.04
            fade.fillMode = .backwards
          }
          fade.duration = 0.15
          fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
          faceLayer.add(fade, forKey: "flightFaceOpacity")
        }
        reader?.surfaces[id] = Reader.Surface(frame: source, radius: sourceRadius)

      case .resizePrepare(let frame, let target, let radius, let shiftX):
        host.alphaValue = 1
        let alreadyAnimating = !(host.clipView.layer?.animationKeys()?.isEmpty ?? true)
        if !alreadyAnimating {
          setStaticGeometry(
            host: host, frame: frame, radius: radius, fill: cardBG,
            shadow: shadowSpec(kind: .sheet, visible: radius > 0, scheme: colorScheme))
          if let contentView = host.contentView {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            contentView.frame = CGRect(
              x: (target.minX - frame.minX) + shiftX, y: target.minY - frame.minY,
              width: target.width, height: target.height)
            contentView.layer?.opacity = 1
            CATransaction.commit()
          }
        }

      case .resizeTo(
        let source, let target, let sourceRadius, let targetRadius, let shiftX, let full):
        host.alphaValue = 1
        let expectedToken = reader?.currentToken ?? 0
        let pres = host.currentPresentationSurface()
        let startFrame = host.clipView.frame.width > 1 ? pres.frame : source
        let startRadius = host.clipView.frame.width > 1 ? pres.radius : sourceRadius
        let fromShadow = shadowSpec(kind: .sheet, visible: startRadius > 0, scheme: colorScheme)
        let toShadow = shadowSpec(kind: .sheet, visible: !full, scheme: colorScheme)
        animateGeometry(
          host: host,
          initialFrame: source, toFrame: target,
          initialRadius: sourceRadius, toRadius: targetRadius,
          initialFill: cardBG, toFill: cardBG,
          initialShadow: fromShadow, toShadow: toShadow,
          mass: AppleMetrics.expandedSpringMass, stiffness: AppleMetrics.expandedSpringStiffness,
          damping: AppleMetrics.expandedSpringDamping,
          onComplete: { [weak reader] in
            reader?.flightResizeCompleted(token: expectedToken)
          })
        if let contentView = host.contentView, let contentLayer = contentView.layer {
          let anchor = contentLayer.anchorPoint
          let hasRunningPos = !(contentLayer.animationKeys()?.isEmpty ?? true)
          let startRect = CGRect(
            x: (target.minX - startFrame.minX) + shiftX,
            y: target.minY - startFrame.minY,
            width: target.width, height: target.height)
          let endRect = CGRect(origin: .zero, size: target.size)
          let startPos: CGPoint =
            hasRunningPos
            ? (contentLayer.presentation()?.position ?? contentLayer.position)
            : CardFlightSurface.layerPosition(for: startRect, anchorPoint: anchor)
          let endPos = CardFlightSurface.layerPosition(for: endRect, anchorPoint: anchor)
          CATransaction.begin()
          CATransaction.setDisableActions(true)
          contentView.frame = endRect
          contentLayer.opacity = 1
          CATransaction.commit()
          if hasRunningPos {
            let delta = CGPoint(x: startPos.x - endPos.x, y: startPos.y - endPos.y)
            contentLayer.add(
              makeAdditiveSpring(
                keyPath: "position", delta: NSValue(point: delta), zero: NSValue(point: .zero),
                mass: AppleMetrics.expandedSpringMass,
                stiffness: AppleMetrics.expandedSpringStiffness,
                damping: AppleMetrics.expandedSpringDamping),
              forKey: nil)
          } else {
            let move = makeSpring(
              keyPath: "position", from: NSValue(point: startPos), to: NSValue(point: endPos),
              mass: AppleMetrics.expandedSpringMass,
              stiffness: AppleMetrics.expandedSpringStiffness,
              damping: AppleMetrics.expandedSpringDamping)
            contentLayer.add(move, forKey: "flightContentPosition")
          }
        }
        reader?.surfaces[id] = Reader.Surface(frame: target, radius: targetRadius)

      case .resting(let target, let radius, let full):
        host.alphaValue = 1
        setStaticGeometry(
          host: host, frame: target, radius: radius, fill: cardBG,
          shadow: shadowSpec(kind: .sheet, visible: !full, scheme: colorScheme))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.contentView?.layer?.removeAllAnimations()
        host.contentView?.layer?.opacity = 1
        host.faceView?.isHidden = true
        CATransaction.commit()
        reader?.surfaces[id] = Reader.Surface(frame: target, radius: radius)
      }
    }

    private struct ShadowSpec {
      let opacity: Float
      let radius: CGFloat
      let offsetY: CGFloat
    }

    private func shadowSpec(kind: Shadow.Kind, visible: Bool, scheme: ColorScheme) -> ShadowSpec {
      guard visible else { return ShadowSpec(opacity: 0, radius: 0, offsetY: 0) }
      let (near, far) = Shadow.layers(for: kind, scheme: scheme)
      let primary = kind == .sheet ? far : near
      return ShadowSpec(
        opacity: Float(primary.opacity),
        radius: primary.blur / 2,
        offsetY: primary.y)
    }

    private func setStaticGeometry(
      host: HostView, frame: CGRect, radius: CGFloat, fill: CGColor, shadow: ShadowSpec
    ) {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      host.clipView.layer?.removeAllAnimations()
      host.shadowLayer.removeAllAnimations()
      host.clipView.frame = frame
      host.clipView.layer?.cornerRadius = radius
      host.clipView.layer?.backgroundColor = fill
      host.shadowLayer.frame = frame
      host.shadowLayer.cornerRadius = radius
      host.shadowLayer.backgroundColor = fill
      host.shadowLayer.isHidden = shadow.opacity <= 0.001
      host.shadowLayer.shadowColor = NSColor.black.cgColor
      host.shadowLayer.shadowOpacity = shadow.opacity
      host.shadowLayer.shadowRadius = shadow.radius
      host.shadowLayer.shadowOffset = CGSize(width: 0, height: -shadow.offsetY)
      CATransaction.commit()
    }

    /// Uses additive Core Animation springs (`isAdditive = true`, `forKey: nil`) so reversing
    /// mid-flight preserves live momentum instead of snapping velocity to zero, and reads current
    /// shadow/fill presentation values instead of jumping from target presets.
    private func animateGeometry(
      host: HostView,
      initialFrame: CGRect, toFrame: CGRect,
      initialRadius: CGFloat, toRadius: CGFloat,
      initialFill: CGColor, toFill: CGColor,
      initialShadow: ShadowSpec, toShadow: ShadowSpec,
      mass: Double, stiffness: Double, damping: Double,
      onComplete: (@MainActor () -> Void)? = nil
    ) {
      let clipLayer = host.clipView.layer
      let hasModelFrame = host.clipView.frame.width > 1
      let oldModelFrame = hasModelFrame ? host.clipView.frame : initialFrame
      let oldModelRadius =
        hasModelFrame ? (clipLayer?.cornerRadius ?? initialRadius) : initialRadius
      let liveFill = clipLayer?.presentation()?.backgroundColor ?? initialFill

      let shadowWasHidden = host.shadowLayer.isHidden || host.shadowLayer.frame.width <= 1
      let liveShadow = host.shadowLayer.presentation()
      let fromShadowOpacity: Float =
        shadowWasHidden
        ? initialShadow.opacity : (liveShadow?.shadowOpacity ?? host.shadowLayer.shadowOpacity)
      let fromShadowRadius: CGFloat =
        shadowWasHidden
        ? initialShadow.radius : (liveShadow?.shadowRadius ?? host.shadowLayer.shadowRadius)
      let fromShadowOffset: CGSize =
        shadowWasHidden
        ? CGSize(width: 0, height: -initialShadow.offsetY)
        : (liveShadow?.shadowOffset ?? host.shadowLayer.shadowOffset)
      let toShadowOffset = CGSize(width: 0, height: -toShadow.offsetY)
      let showShadow = fromShadowOpacity > 0.001 || toShadow.opacity > 0.001

      let clipAnchor = clipLayer?.anchorPoint ?? .zero
      let oldClipPos = CardFlightSurface.layerPosition(for: oldModelFrame, anchorPoint: clipAnchor)
      let newClipPos = CardFlightSurface.layerPosition(for: toFrame, anchorPoint: clipAnchor)
      let deltaSize = CGSize(
        width: oldModelFrame.width - toFrame.width,
        height: oldModelFrame.height - toFrame.height)
      let deltaPos = CGPoint(x: oldClipPos.x - newClipPos.x, y: oldClipPos.y - newClipPos.y)
      let deltaRadius = oldModelRadius - toRadius

      // For shadow layer: if it was hidden, align its delta to the clip layer's current drawn frame.
      let shadowOldFrame =
        shadowWasHidden
        ? (clipLayer?.presentation()?.frame ?? oldModelFrame) : host.shadowLayer.frame
      let shadowOldRadius =
        shadowWasHidden
        ? (clipLayer?.presentation()?.cornerRadius ?? oldModelRadius)
        : host.shadowLayer.cornerRadius
      let shadowAnchor = host.shadowLayer.anchorPoint
      let oldShadowPos = CardFlightSurface.layerPosition(
        for: shadowOldFrame, anchorPoint: shadowAnchor)
      let newShadowPos = CardFlightSurface.layerPosition(for: toFrame, anchorPoint: shadowAnchor)
      let shadowDeltaSize = CGSize(
        width: shadowOldFrame.width - toFrame.width,
        height: shadowOldFrame.height - toFrame.height)
      let shadowDeltaPos = CGPoint(
        x: oldShadowPos.x - newShadowPos.x, y: oldShadowPos.y - newShadowPos.y)
      let shadowDeltaRadius = shadowOldRadius - toRadius

      CATransaction.begin()
      CATransaction.setDisableActions(true)
      host.clipView.frame = toFrame
      clipLayer?.cornerRadius = toRadius
      clipLayer?.backgroundColor = toFill
      if shadowWasHidden { host.shadowLayer.removeAllAnimations() }
      host.shadowLayer.frame = toFrame
      host.shadowLayer.cornerRadius = toRadius
      host.shadowLayer.backgroundColor = toFill
      host.shadowLayer.isHidden = !showShadow
      host.shadowLayer.shadowColor = NSColor.black.cgColor
      host.shadowLayer.shadowOpacity = toShadow.opacity
      host.shadowLayer.shadowRadius = toShadow.radius
      host.shadowLayer.shadowOffset = toShadowOffset
      CATransaction.commit()

      CATransaction.begin()
      if let onComplete {
        CATransaction.setCompletionBlock {
          MainActor.assumeIsolated { onComplete() }
        }
      }
      if let clipLayer {
        clipLayer.add(
          makeAdditiveSpring(
            keyPath: "bounds.size", delta: NSValue(size: deltaSize), zero: NSValue(size: .zero),
            mass: mass, stiffness: stiffness, damping: damping),
          forKey: nil)
        clipLayer.add(
          makeAdditiveSpring(
            keyPath: "position", delta: NSValue(point: deltaPos), zero: NSValue(point: .zero),
            mass: mass, stiffness: stiffness, damping: damping),
          forKey: nil)
        clipLayer.add(
          makeAdditiveSpring(
            keyPath: "cornerRadius", delta: deltaRadius, zero: CGFloat(0),
            mass: mass, stiffness: stiffness, damping: damping),
          forKey: nil)
        if liveFill != toFill {
          clipLayer.add(
            makeSpring(
              keyPath: "backgroundColor", from: liveFill, to: toFill,
              mass: mass, stiffness: stiffness, damping: damping),
            forKey: "flightFill")
        }
      }
      if showShadow {
        host.shadowLayer.add(
          makeAdditiveSpring(
            keyPath: "bounds.size", delta: NSValue(size: shadowDeltaSize),
            zero: NSValue(size: .zero),
            mass: mass, stiffness: stiffness, damping: damping),
          forKey: nil)
        host.shadowLayer.add(
          makeAdditiveSpring(
            keyPath: "position", delta: NSValue(point: shadowDeltaPos),
            zero: NSValue(point: .zero),
            mass: mass, stiffness: stiffness, damping: damping),
          forKey: nil)
        host.shadowLayer.add(
          makeAdditiveSpring(
            keyPath: "cornerRadius", delta: shadowDeltaRadius, zero: CGFloat(0),
            mass: mass, stiffness: stiffness, damping: damping),
          forKey: nil)
        host.shadowLayer.add(
          makeSpring(
            keyPath: "shadowOpacity", from: fromShadowOpacity, to: toShadow.opacity,
            mass: mass, stiffness: stiffness, damping: damping),
          forKey: "flightShadowOpacity")
        host.shadowLayer.add(
          makeSpring(
            keyPath: "shadowRadius", from: fromShadowRadius, to: toShadow.radius,
            mass: mass, stiffness: stiffness, damping: damping),
          forKey: "flightShadowRadius")
        host.shadowLayer.add(
          makeSpring(
            keyPath: "shadowOffset",
            from: NSValue(size: fromShadowOffset),
            to: NSValue(size: toShadowOffset),
            mass: mass, stiffness: stiffness, damping: damping),
          forKey: "flightShadowOffset")
        if liveFill != toFill {
          host.shadowLayer.add(
            makeSpring(
              keyPath: "backgroundColor", from: liveFill, to: toFill,
              mass: mass, stiffness: stiffness, damping: damping),
            forKey: "flightFill")
        }
      }
      CATransaction.commit()
    }

    private func makeAdditiveSpring(
      keyPath: String, delta: Any, zero: Any, mass: Double, stiffness: Double, damping: Double
    ) -> CASpringAnimation {
      let anim = makeSpring(
        keyPath: keyPath, from: delta, to: zero,
        mass: mass, stiffness: stiffness, damping: damping)
      anim.isAdditive = true
      return anim
    }

    private func makeSpring(
      keyPath: String, from: Any?, to: Any?, mass: Double, stiffness: Double, damping: Double
    ) -> CASpringAnimation {
      let anim = CASpringAnimation(keyPath: keyPath)
      anim.mass = mass
      anim.stiffness = stiffness
      anim.damping = damping
      anim.fromValue = from
      anim.toValue = to
      // Match SwiftUI's `.logicallyComplete` spring horizon (<0.5px residual) so close handoff
      // never waits for a sub-pixel tail.
      anim.duration = min(anim.settlingDuration, 0.42)
      anim.isRemovedOnCompletion = true
      return anim
    }

    private func resolvedCGColor(_ color: Color, scheme: ColorScheme) -> CGColor {
      let ns = NSColor(color)
      let name: NSAppearance.Name = scheme == .dark ? .darkAqua : .aqua
      let appearance = NSAppearance(named: name) ?? NSApp.effectiveAppearance
      var cg = ns.cgColor
      appearance.performAsCurrentDrawingAppearance {
        cg = ns.cgColor
      }
      return cg
    }
  }
}

/// Geometry and opacity math shared with motion unit tests.
enum CardFlightSurface {
  /// Computes a layer's `position` for `frame` respecting its actual `anchorPoint` (`(0, 0)` on
  /// AppKit layer-backed `NSView`s vs `(0.5, 0.5)` on standalone `CALayer`s).
  static func layerPosition(for frame: CGRect, anchorPoint: CGPoint) -> CGPoint {
    CGPoint(
      x: frame.minX + frame.width * anchorPoint.x,
      y: frame.minY + frame.height * anchorPoint.y)
  }

  static func rect(source: CGRect, target: CGRect, progress: CGFloat) -> CGRect {
    CGRect(
      x: source.minX + (target.minX - source.minX) * progress,
      y: source.minY + (target.minY - source.minY) * progress,
      width: max(1, source.width + (target.width - source.width) * progress),
      height: max(1, source.height + (target.height - source.height) * progress))
  }

  static func contentOpacity(_ progress: CGFloat, fullscreen: Bool = false) -> Double {
    let value: CGFloat =
      fullscreen
      ? min(1, max(0, (progress - 0.5) / 0.35))
      : min(1, max(0, progress / AppleMetrics.cardBlendStart))
    return Double(value * value * (3 - 2 * value))
  }

  static func detailOpacity(_ progress: CGFloat) -> Double {
    let value = min(
      1,
      max(
        0,
        (progress - AppleMetrics.cardBlendStart)
          / (AppleMetrics.cardBlendEnd - AppleMetrics.cardBlendStart)))
    return Double(value * value * (3 - 2 * value))
  }
}
