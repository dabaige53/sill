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
        // Only the top layer reads the wheel; the cards below it stay still.
        focused = true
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
  /// A read card is gray without a shadow; the flight surface starts and ends the same way.
  private var faded: Bool {
    guard let card = workspace.model(id) else { return false }
    return cardFaded(card, workspace.state(id), CardContext(feed: feed, workspace: workspace))
  }
  func body(content: Content) -> some View {
    let resize = reader.top?.card == id ? reader.resizeSource : nil
    let source = reader.matching && reader.matchedCard == id ? reader.matchedFrame : nil
    let targetRadius = reader.top?.full == true ? 0 : AppleMetrics.sheetRadius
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
    content
      .modifier(
        CardFlightSurface(
          snapshot: transitionSnapshot,
          source: resize?.frame ?? source ?? target, target: target,
          progress: resize != nil
            ? (reader.resizeShown ? 1 : 0) : (source != nil && !reader.shown ? 0 : 1),
          stationaryContent: resize != nil,
          resizeShiftX: resizeShiftX,
          sourceFaded: resize == nil && source != nil && (transitionSnapshot?.faded ?? faded),
          targetRadius: targetRadius,
          sourceRadius: sourceRadius,
          frameChanged: { frame, radius in
            let next = Reader.Surface(frame: frame, radius: radius)
            if reader.surfaces[id] != next { reader.surfaces[id] = next }
          },
          clipChanged: { visibleInContent, radius, opacity in
            scroll?.updateFlightClip(
              ReaderScroll.FlightClip(
                visibleInContent: visibleInContent,
                scrollOriginInContent: scrollOrigin,
                targetSize: target.size,
                radius: radius,
                opacity: opacity))
          })
      )
      .opacity(ready || reader.shown ? 1 : 0)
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

/// Uses the complete live-card appearance rasterized once to a GPU texture during flight.
private struct CardTransitionFace: View, Equatable {
  let snapshot: CardTransitionSnapshot
  var body: some View {
    CardFace(
      card: snapshot.card, state: snapshot.state, context: snapshot.context, faded: snapshot.faded
    )
    .drawingGroup()
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// The card grows into the detail: one moving, rounded frame clips content laid out once at its
/// final size and pinned to the frame's top-left corner. Text, tools and icons never scale; the
/// frame reveals them as it grows, so close, fullscreen and the toolbar arrive with the card.
struct CardFlightSurface: AnimatableModifier {
  let snapshot: CardTransitionSnapshot?
  let source: CGRect
  let target: CGRect
  nonisolated var progress: CGFloat
  var stationaryContent = false
  var resizeShiftX: CGFloat = 0
  var sourceFaded = false
  var targetRadius: CGFloat
  var sourceRadius: CGFloat = AppleMetrics.cardRadius
  var frameChanged: (CGRect, CGFloat) -> Void = { _, _ in }
  var clipChanged: (CGRect, CGFloat, Double) -> Void = { _, _, _ in }
  @Environment(\.colorScheme) private var scheme
  nonisolated var animatableData: CGFloat {
    get { progress }
    set { progress = newValue }
  }

  static func rect(source: CGRect, target: CGRect, progress: CGFloat) -> CGRect {
    CGRect(
      x: source.minX + (target.minX - source.minX) * progress,
      y: source.minY + (target.minY - source.minY) * progress,
      width: max(1, source.width + (target.width - source.width) * progress),
      height: max(1, source.height + (target.height - source.height) * progress))
  }

  /// The detail text stays drawn until the frame is nearly the card's size, so the part of the
  /// frame below the card face never shows an empty sheet while it closes. When closing directly
  /// from fullscreen, fade content earlier before the shrinking frame clips fullscreen side margins.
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

  func body(content: Content) -> some View {
    let rect = Self.rect(source: source, target: target, progress: progress)
    let blend = snapshot == nil ? 1 : Self.detailOpacity(progress)
    let lift = Double(min(1, max(0, progress)))
    let radius = sourceRadius + (targetRadius - sourceRadius) * lift
    let restingFull = lift >= 0.999 && targetRadius == 0 && !stationaryContent
    let restingPreview = lift >= 0.999 && targetRadius > 0 && !stationaryContent
    let contentAlpha =
      snapshot == nil ? 1 : Self.contentOpacity(progress, fullscreen: targetRadius == 0)
    let shiftX =
      stationaryContent
      ? (target.minX - rect.minX) + (1 - progress) * resizeShiftX
      : 0
    let shiftY = stationaryContent ? target.minY - rect.minY : 0
    let visibleInContent = CGRect(
      x: -shiftX, y: -shiftY, width: rect.width, height: rect.height)
    let _ = frameChanged(rect, radius)
    let _ = clipChanged(visibleInContent, radius, contentAlpha)
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    ZStack(alignment: .topLeading) {
      // The card's own fill and shadow turn into the sheet's as it lifts. During flight, one
      // interpolated analytic shadow avoids 4 per-frame Gaussian passes; at rest in preview,
      // sibling analytic shadows keep scroll compositing offscreen-free.
      let sourceFill = sourceFaded ? AppleColors.readCard : AppleColors.card
      if restingPreview {
        AnalyticRoundedSurface(
          shape: shape, fill: AppleColors.card, shadow: .sheet, visible: true
        )
        .frame(width: rect.width, height: rect.height)
      } else if !restingFull {
        let (cardNear, _) = Shadow.layers(for: .card, scheme: scheme)
        let (_, sheetFar) = Shadow.layers(for: .sheet, scheme: scheme)
        let startOpacity = sourceFaded ? 0 : cardNear.opacity
        let startBlur = sourceFaded ? 0 : cardNear.blur / 2
        let startY = sourceFaded ? 0 : cardNear.y
        let shadowOpacity = startOpacity + (sheetFar.opacity - startOpacity) * lift
        let shadowRadius = startBlur + (sheetFar.blur / 2 - startBlur) * lift
        let shadowY = startY + (sheetFar.y - startY) * lift
        shape.fill(lift < 0.001 ? sourceFill : AppleColors.card)
          .frame(width: rect.width, height: rect.height)
          .shadow(
            color: shadowOpacity > 0.001 ? Color.black.opacity(shadowOpacity) : .clear,
            radius: shadowRadius, y: shadowY)
      }
      ZStack(alignment: .topLeading) {
        if !restingFull {
          if lift < 0.999 || sourceFaded {
            sourceFill
          }
          AppleColors.card.opacity(sourceFaded ? lift : 1)
        }
        content
          .frame(width: target.width, height: target.height, alignment: .topLeading)
          .opacity(contentAlpha)
          .offset(x: shiftX, y: shiftY)
        if let snapshot, blend < 0.999 {
          CardTransitionFace(snapshot: snapshot)
            .equatable()
            .frame(width: source.width, height: source.height, alignment: .topLeading)
            .opacity(1 - blend)
        }
      }
      .frame(width: target.width, height: target.height, alignment: .topLeading)
      // The moving frame clips as a sized, rounded container: Core Animation rounds and masks
      // it on the GPU. A custom path mask that changes every frame is rasterized on the main
      // thread and makes rich text (links, inline code) redraw on each frame of the resize.
      .frame(width: rect.width, height: rect.height, alignment: .topLeading)
      .clipShape(shape)
    }
    .frame(width: target.width, height: target.height, alignment: .topLeading)
    .offset(x: rect.minX - target.minX, y: rect.minY - target.minY)
  }
}
