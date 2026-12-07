import AppKit
import SillKit
import SwiftUI

/// The page chrome wraps the same scroll view in preview and full modes. Resizing never
/// replaces the document, field selection, or the media player's host view.
struct ReaderPage<Content: View>: View {
  let card: CardModel
  let state: CardState
  let layer: Reader.Layer
  @Environment(Reader.self) private var reader
  @Environment(Workspace.self) private var workspace
  @Environment(Panels.self) private var panels
  let scroll: ReaderScroll
  let content: Content
  /// Web hides the outline below 900; the article column then centers alone.
  @State private var roomy = true
  private var full: Bool { layer.full }
  private var expandedWorkspace: Bool { card.kind == .media || card.kind == .article }
  /// Web `--reader-column`: the narrow width when chosen, else the shared column.
  private var column: CGFloat {
    full && card.kind == .article
      ? min(workspace.preferences.readerWidth.width, AppleMetrics.readerColumn) : .infinity
  }
  private var showsOutline: Bool { full && roomy && !headings.isEmpty }
  private var headings: [(index: Int, block: MarkdownBody.Block)] {
    card.kind == .article
      ? card.markdown.headings.map { (index: $0, block: card.markdown.blocks[$0]) } : []
  }

  var body: some View {
    let tools = ReaderTools.actions(
      card: card, state: state, hidden: workspace.preferences.hiddenActions)
    ZStack(alignment: .top) {
      // The article column and its outline center as one group with matching margins.
      HStack(alignment: .top, spacing: showsOutline ? AppleMetrics.space64 : 0) {
        content
          .frame(maxWidth: column)
          .environment(\.readerScroll, scroll)
        if showsOutline {
          ReaderOutline(headings: headings, motion: scroll.motion) { index in
            scroll.scrollToHeading(index)
          }
          .modifier(DetailReveal())
          .frame(width: AppleMetrics.readerOutlineWidth)
          .padding(.top, AppleMetrics.space16)
        }
      }
      .frame(maxWidth: .infinity)
      .padding(
        .horizontal,
        full ? (card.kind == .article ? AppleMetrics.space32 : AppleMetrics.space30) : 0
      )
      .onGeometryChange(for: Bool.self) {
        $0.size.width >= AppleMetrics.readerColumnsBreakpoint
      } action: {
        roomy = $0
      }
      .padding(.top, full ? (expandedWorkspace ? AppleMetrics.space64 : AppleMetrics.space88) : 0)
      .onAppear { scroll.outlineHeadingIndices = headings.map(\.index) }
      .onChange(of: card.id) { scroll.outlineHeadingIndices = headings.map(\.index) }
      if full, card.kind != .media {
        ReaderProgress(motion: scroll.motion)
          .modifier(DetailReveal(tools: true))
      }
      if full {
        HStack(spacing: AppleMetrics.space2) {
          ToolButton(icon: "collapse", label: Copy.text("web.reader.exitFullscreen")) {
            reader.open(card.id, full: false)
          }
          ToolButton(icon: "x", label: Copy.text("web.reader.close")) { reader.close() }
        }
        .padding(AppleMetrics.space4)
        .desktopGlass(Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Copy.text("web.readerTools"))
        .modifier(ReaderToolsTuck(motion: scroll.motion, top: true, enabled: !expandedWorkspace))
        .padding(.top, AppleMetrics.readerToolsTop)
        .padding(.trailing, AppleMetrics.readerToolsRight)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .modifier(DetailReveal(tools: true))
      }
      if full && expandedWorkspace && !tools.isEmpty {
        ReaderToolbar(card: card, state: state, actions: tools, top: true)
          .padding(.leading, AppleMetrics.space16)
          .padding(.top, AppleMetrics.space4)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      if full {
        VStack(spacing: AppleMetrics.space12) {
          Spacer(minLength: 0)
          // The check returns with the surface and its spring instead of fading out ahead of it.
          FinishRing(motion: scroll.motion)
          if !expandedWorkspace && !tools.isEmpty {
            ReaderToolbar(card: card, state: state, actions: tools)
              .modifier(ReaderToolsTuck(motion: scroll.motion))
              .modifier(DetailReveal(tools: true))
          }
        }
        .padding(.bottom, AppleMetrics.readerBarBottom)
      }
    }
    .task(id: full) { if full { await countReadingTime() } }
  }

  /// Web: one second per second while the page is open, the app is in front and there was input
  /// within the last minute. Counted in the recorder only; written when the reader closes.
  private func countReadingTime() async {
    let anyInput = CGEventType(rawValue: ~0)!
    while !Task.isCancelled {
      try? await Task.sleep(for: .seconds(1))
      guard !Task.isCancelled, reader.sessionActive else { return }
      let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
      if NSApp.isActive, idle < 60, reader.top?.id == layer.id, reader.shown, panels.kind == nil {
        workspace.recorder.readingSecond()
      }
    }
  }
}

/// Isolated outline view: only this sidebar observes `motion.activeHeading`, so scrolling never
/// invalidates the article column.
private struct ReaderOutline: View {
  let headings: [(index: Int, block: MarkdownBody.Block)]
  let motion: ReaderMotion
  let select: (Int) -> Void
  @Namespace private var outlineIndicator

  var body: some View {
    let topLevel = headings.map { $0.block.heading }.min() ?? 1
    let active = motion.activeHeading ?? headings.first?.index
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: AppleMetrics.space8) {
          Icon("list", size: AppleMetrics.space16)
          Text(Copy.text("web.reader.outline"))
        }
        .font(.sans(AppleMetrics.font15, .medium))
        .foregroundStyle(AppleColors.primary)
        .padding(.bottom, AppleMetrics.space6)
        // A thin rail runs down the links; the current one is marked on it (Web the same).
        VStack(alignment: .leading, spacing: AppleMetrics.space4) {
          ForEach(headings, id: \.index) { heading in
            let selected = active == heading.index
            OutlineRow(
              text: heading.block.text,
              indent: AppleMetrics.space12
                + CGFloat(min(2, max(0, heading.block.heading - topLevel))) * AppleMetrics.space12,
              selected: selected,
              activeHeading: active,
              namespace: outlineIndicator,
              action: { select(heading.index) }
            )
          }
        }
        .background(alignment: .leading) {
          AppleColors.lineCard.frame(width: AppleMetrics.lineWidth)
        }
      }
    }
    .scrollIndicators(.hidden)
    .accessibilityLabel(Copy.text("web.reader.outline"))
  }
}

private struct OutlineRow: View {
  let text: String
  let indent: CGFloat
  let selected: Bool
  let activeHeading: Int?
  let namespace: Namespace.ID
  let action: () -> Void
  @State private var hovered = false

  var body: some View {
    Button(action: action) {
      OutlineTitle(text: text, selected: selected, hovered: hovered)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, indent)
        .padding(.vertical, AppleMetrics.space4)
        .frame(maxWidth: .infinity, minHeight: AppleMetrics.space32, alignment: .leading)
        .overlay(alignment: .leading) {
          if selected {
            Capsule().fill(AppleColors.accent)
              .frame(width: AppleMetrics.space2)
              .matchedGeometryEffect(id: "outline", in: namespace)
              .animation(
                Motion.keyboardDriven
                  ? nil
                  : .spring(
                    duration: AppleMetrics.outlineTravelDuration,
                    bounce: AppleMetrics.outlineTravelBounce), value: activeHeading)
          }
        }
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hovered = $0 }
    .modifier(HandCursor())
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct OutlineTitle: View {
  let text: String
  let selected: Bool
  var hovered = false
  var body: some View {
    Text(text).foregroundStyle(hovered && !selected ? AppleColors.primary : AppleColors.secondary)
      .overlay(alignment: .leading) {
        Text(text).foregroundStyle(AppleColors.accent)
          .mask {
            Rectangle().scaleEffect(x: selected ? 1 : 0, anchor: .leading)
              .animation(
                Motion.keyboardDriven
                  ? nil
                  : Motion.ease(
                    selected ? AppleMetrics.outlineWipeIn : AppleMetrics.outlineWipeOut),
                value: selected)
          }.accessibilityHidden(true)
      }
      .font(.sans(AppleMetrics.font15))
  }
}

/// The 2px reading line. Only this view observes the per-frame progress.
private struct ReaderProgress: View {
  let motion: ReaderMotion
  var body: some View {
    AppleColors.accentFill
      .frame(height: AppleMetrics.readerProgressHeight)
      .scaleEffect(x: motion.progress, y: 1, anchor: .leading)
      .frame(maxWidth: .infinity, alignment: .leading)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}
