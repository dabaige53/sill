import AppKit
import SillKit
import SwiftUI

/// Renders parsed Markdown with contiguous native `NSTextView` runs so readers can drag-select
/// across paragraphs, headings, lists, blockquotes and code blocks (or press ⌘A), while avoiding
/// per-paragraph SwiftUI views and per-scroll-frame GeometryReader overhead.
struct MarkdownText: View {
  let document: MarkdownBody
  let size: CGFloat
  let leading: CGFloat
  @Environment(\.contentAppearance) private var appearance
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.readerScroll) private var readerScroll
  var outline = false
  @Environment(Reader.self) private var reader
  @Environment(Workspace.self) private var workspace

  private enum Segment: Identifiable {
    case text(id: Int, items: [(index: Int, block: MarkdownBody.Block)])
    case image(id: Int, url: URL, alt: String, link: URL?)
    case table(id: Int, rows: [(index: Int, block: MarkdownBody.Block)])

    var id: Int {
      switch self {
      case .text(let id, _), .image(let id, _, _, _), .table(let id, _): id
      }
    }
  }

  private var segments: [Segment] {
    var result: [Segment] = []
    var pendingText: [(index: Int, block: MarkdownBody.Block)] = []
    var pendingTable: [(index: Int, block: MarkdownBody.Block)] = []

    func flushText() {
      guard let first = pendingText.first else { return }
      result.append(.text(id: first.index, items: pendingText))
      pendingText.removeAll(keepingCapacity: true)
    }

    func flushTable() {
      guard let first = pendingTable.first else { return }
      result.append(.table(id: first.index, rows: pendingTable))
      pendingTable.removeAll(keepingCapacity: true)
    }

    for (index, block) in document.blocks.enumerated() {
      if block.runs.count == 1, let image = block.runs.first?.image {
        flushText()
        flushTable()
        result.append(.image(id: index, url: image, alt: block.text, link: block.runs.first?.link))
      } else if !block.cells.isEmpty {
        flushText()
        pendingTable.append((index, block))
      } else {
        flushTable()
        pendingText.append((index, block))
      }
    }
    flushText()
    flushTable()
    return result
  }

  var body: some View {
    let spacingScale = workspace.preferences.readerSpacing.scale
    let openLink: (URL) -> Void = { url in
      guard let route = Self.cardRoute(url), workspace.model(route.id) != nil else {
        _ = ExternalLink.open(url, workspace: workspace)
        return
      }
      reader.open(route.id, full: route.full)
    }

    VStack(
      alignment: .leading,
      spacing: AppleMetrics.rhythmItem * spacingScale
    ) {
      ForEach(segments) { segment in
        switch segment {
        case .image(_, let url, let alt, let link):
          MarkdownImage(url: url, alt: alt, link: link)
        case .table(_, let rows):
          VStack(alignment: .leading, spacing: AppleMetrics.space8) {
            ForEach(rows, id: \.index) { row in
              HStack(alignment: .top, spacing: AppleMetrics.space16) {
                ForEach(Array(row.block.cells.enumerated()), id: \.offset) { _, runs in
                  Text(attributed(runs, heading: 0, strong: row.block.heading > 0))
                    .textStyle(size, leading: leading)
                    .foregroundStyle(
                      row.block.heading > 0 ? AppleColors.secondary : AppleColors.primary
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                }
              }
            }
          }
        case .text(_, let items):
          SelectableMarkdownView(
            items: items,
            size: size,
            leading: leading,
            spacingScale: spacingScale,
            appearance: appearance,
            colorScheme: colorScheme,
            outline: outline,
            readerScroll: readerScroll,
            openLink: openLink
          )
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
    .foregroundStyle(AppleColors.primary)
    .tint(AppleColors.accent)
    .environment(
      \.openURL,
      OpenURLAction { url in
        openLink(url)
        return .handled
      })
  }

  static func cardRoute(_ url: URL) -> (id: String, full: Bool)? {
    let local =
      ["127.0.0.1", "localhost", "::1", "[::1]"].contains(url.host ?? "")
      && [4318, 5173].contains(url.port ?? 0)
    let cloud =
      url.scheme == "https"
      && url.host == "sill-web-preview.scs1213-temp-email.workers.dev"
      && (url.port == nil || url.port == 443)
    guard ["http", "https"].contains(url.scheme ?? ""), local || cloud,
      url.path.isEmpty || url.path == "/", let fragment = url.fragment
    else { return nil }
    let parts = fragment.split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 2, ["card", "read"].contains(parts[0]),
      !parts[1].isEmpty,
      parts[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
    else { return nil }
    return (String(parts[1]), parts[0] == "read")
  }

  private func attributed(_ runs: [MarkdownBody.Run], heading: Int, strong: Bool = false)
    -> AttributedString
  {
    runs.reduce(into: AttributedString()) { result, run in
      var text = AttributedString(run.text)
      var font: Font =
        run.code
        ? .system(size: size * appearance.scale, design: .monospaced)
        : .sans(headingSize(heading) * appearance.scale)
      let semibold = run.bold || strong || heading > 0
      font = font.weight(appearance.weight(semibold ? .semibold : .regular))
      if run.italic { font = font.italic() }
      text.font = font
      text.strikethroughStyle = run.strike ? .single : nil
      text.link = run.link
      result.append(text)
    }
  }

  private func headingSize(_ level: Int) -> CGFloat {
    level == 0 ? size : level <= 2 ? AppleMetrics.space20 : AppleMetrics.space18
  }
}

/// Native read-only selectable AppKit text block supporting continuous cross-paragraph selection,
/// ⌘A select-all, link hand cursors, quote bars, code block backgrounds, and zero-scroll-cost
/// heading offset reporting.
private struct SelectableMarkdownView: NSViewRepresentable {
  let items: [(index: Int, block: MarkdownBody.Block)]
  let size: CGFloat
  let leading: CGFloat
  let spacingScale: CGFloat
  let appearance: ContentAppearance
  let colorScheme: ColorScheme
  let outline: Bool
  let readerScroll: ReaderScroll?
  let openLink: (URL) -> Void

  struct Signature: Equatable {
    let blocks: [MarkdownBody.Block]
    let indices: [Int]
    let size: CGFloat
    let leading: CGFloat
    let spacingScale: CGFloat
    let appearance: ContentAppearance
    let colorScheme: ColorScheme
  }

  private var signature: Signature {
    Signature(
      blocks: items.map(\.block), indices: items.map(\.index), size: size, leading: leading,
      spacingScale: spacingScale, appearance: appearance, colorScheme: colorScheme
    )
  }

  func makeCoordinator() -> Coordinator { Coordinator(openLink: openLink) }

  func makeNSView(context: Context) -> MarkdownNSTextView {
    let storage = NSTextStorage()
    let layoutManager = NSLayoutManager()
    storage.addLayoutManager(layoutManager)
    let container = NSTextContainer(
      containerSize: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    container.widthTracksTextView = false
    container.lineFragmentPadding = 0
    layoutManager.addTextContainer(container)

    let view = MarkdownNSTextView(frame: .zero, textContainer: container)
    view.isEditable = false
    view.isSelectable = true
    view.isRichText = true
    view.allowsUndo = false
    view.usesRuler = false
    view.usesFontPanel = false
    view.usesInspectorBar = false
    view.isContinuousSpellCheckingEnabled = false
    view.isGrammarCheckingEnabled = false
    view.isAutomaticTextCompletionEnabled = false
    view.allowsImageEditing = false
    view.drawsBackground = true
    view.syncBackgroundColor()
    view.textContainerInset = .zero
    view.isVerticallyResizable = false
    view.isHorizontallyResizable = false
    view.isAutomaticLinkDetectionEnabled = false
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.delegate = context.coordinator
    return view
  }

  func updateNSView(_ view: MarkdownNSTextView, context: Context) {
    context.coordinator.openLink = openLink
    let targetScroll = outline ? readerScroll : nil
    let scrollChanged = view.readerScroll !== targetScroll
    view.readerScroll = targetScroll
    if scrollChanged {
      view.invalidateHeadingReport()
    }
    let next = signature
    guard view.renderedSignature != next else {
      if scrollChanged { view.reportHeadingOffsets() }
      return
    }
    view.renderedSignature = next
    view.syncBackgroundColor()
    view.invalidateCachedLayout()

    let built = Self.buildAttributed(
      items: items, size: size, leading: leading, spacingScale: spacingScale,
      appearance: appearance)
    view.linkTextAttributes = [
      .foregroundColor: NSColor(AppleColors.accent),
      .cursor: NSCursor.pointingHand,
    ]
    view.decorations = built.decorations
    view.headingRanges = built.headings
    view.textStorage?.setAttributedString(built.attributed)
    view.needsDisplay = true
    if view.bounds.width > 1 { view.reportHeadingOffsets() }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView: MarkdownNSTextView, context: Context)
    -> CGSize?
  {
    let width = max(1, proposal.width ?? nsView.bounds.width)
    let height = nsView.measureHeight(for: width)
    return CGSize(width: width, height: height)
  }

  final class Coordinator: NSObject, NSTextViewDelegate {
    var openLink: (URL) -> Void
    init(openLink: @escaping (URL) -> Void) { self.openLink = openLink }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
      let url: URL? =
        if let direct = link as? URL {
          direct
        } else if let text = link as? String {
          URL(string: text)
        } else {
          nil
        }
      guard let url else { return false }
      openLink(url)
      return true
    }
  }

  private struct BuiltContent {
    let attributed: NSAttributedString
    let decorations: [MarkdownNSTextView.Decoration]
    let headings: [(index: Int, range: NSRange)]
  }

  private static func nsWeight(_ weight: Font.Weight) -> NSFont.Weight {
    switch weight {
    case .medium: .medium
    case .semibold: .semibold
    case .bold: .bold
    default: .regular
    }
  }

  private static func headingSize(_ level: Int, bodySize: CGFloat) -> CGFloat {
    level == 0 ? bodySize : level <= 2 ? AppleMetrics.space20 : AppleMetrics.space18
  }

  private static func buildAttributed(
    items: [(index: Int, block: MarkdownBody.Block)],
    size: CGFloat,
    leading: CGFloat,
    spacingScale: CGFloat,
    appearance: ContentAppearance
  ) -> BuiltContent {
    let result = NSMutableAttributedString()
    var decorations: [MarkdownNSTextView.Decoration] = []
    var headings: [(index: Int, range: NSRange)] = []
    let primaryColor = NSColor(AppleColors.primary)
    let accentColor = NSColor(AppleColors.accent)
    let surfaceColor = NSColor(AppleColors.surface)
    let paragraphGap = AppleMetrics.rhythmItem * spacingScale

    for (position, item) in items.enumerated() {
      let isLast = position == items.count - 1
      let block = item.block
      let startLocation = result.length

      if block.rule {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = AppleMetrics.space16
        style.maximumLineHeight = AppleMetrics.space16
        style.paragraphSpacing = isLast ? 0 : paragraphGap
        let attrs: [NSAttributedString.Key: Any] = [
          .font: NSFont.systemFont(ofSize: 4),
          .foregroundColor: NSColor.clear,
          .paragraphStyle: style,
        ]
        result.append(NSAttributedString(string: "\u{200B}", attributes: attrs))
        decorations.append(.rule(NSRange(location: startLocation, length: 1)))
        if !isLast { result.append(NSAttributedString(string: "\n", attributes: attrs)) }
        continue
      }

      if block.code {
        let scaled = size * appearance.scale
        let weight = nsWeight(appearance.weight(.regular))
        let font = NSFont.monospacedSystemFont(ofSize: scaled, weight: weight)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = LineHeight.spacing(size: scaled, ratio: leading * appearance.leading)
        style.firstLineHeadIndent = AppleMetrics.space12
        style.headIndent = AppleMetrics.space12
        style.tailIndent = -AppleMetrics.space12
        style.paragraphSpacingBefore = position == 0 ? 0 : AppleMetrics.space4
        style.paragraphSpacing = isLast ? AppleMetrics.space12 : paragraphGap + AppleMetrics.space8
        let codeText = block.runs.map(\.text).joined()
        let attrs: [NSAttributedString.Key: Any] = [
          .font: font,
          .foregroundColor: primaryColor,
          .paragraphStyle: style,
        ]
        result.append(NSAttributedString(string: codeText, attributes: attrs))
        let range = NSRange(location: startLocation, length: max(1, result.length - startLocation))
        decorations.append(.codeBox(range))
        if !isLast { result.append(NSAttributedString(string: "\n", attributes: attrs)) }
        continue
      }

      let blockFontSize = headingSize(block.heading, bodySize: size) * appearance.scale
      let style = NSMutableParagraphStyle()
      style.lineSpacing = LineHeight.spacing(
        size: blockFontSize, ratio: leading * appearance.leading)
      style.paragraphSpacing = isLast ? 0 : paragraphGap

      let baseIndent =
        CGFloat(block.depth) * AppleMetrics.space16
        + (block.quoteDepth > 0 ? AppleMetrics.space18 : 0)
      if !block.marker.isEmpty {
        let markerGap = AppleMetrics.space20
        style.firstLineHeadIndent = baseIndent
        style.headIndent = baseIndent + markerGap
        style.tabStops = [NSTextTab(textAlignment: .left, location: baseIndent + markerGap)]
        let markerFont = NSFont.systemFont(
          ofSize: size * appearance.scale, weight: nsWeight(appearance.weight(.regular)))
        result.append(
          NSAttributedString(
            string: "\(block.marker)\t",
            attributes: [
              .font: markerFont,
              .foregroundColor: primaryColor,
              .paragraphStyle: style,
            ]))
      } else if baseIndent > 0 {
        style.firstLineHeadIndent = baseIndent
        style.headIndent = baseIndent
      }

      for run in block.runs {
        let semibold = run.bold || block.heading > 0
        let weight = nsWeight(appearance.weight(semibold ? .semibold : .regular))
        var font: NSFont =
          run.code
          ? NSFont.monospacedSystemFont(ofSize: size * appearance.scale, weight: weight)
          : NSFont.systemFont(ofSize: blockFontSize, weight: weight)
        if run.italic {
          font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }
        var attrs: [NSAttributedString.Key: Any] = [
          .font: font,
          .foregroundColor: run.link != nil ? accentColor : primaryColor,
          .paragraphStyle: style,
        ]
        if run.code { attrs[.backgroundColor] = surfaceColor }
        if run.strike { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let link = run.link { attrs[.link] = link }
        result.append(NSAttributedString(string: run.text, attributes: attrs))
      }

      let range = NSRange(location: startLocation, length: max(1, result.length - startLocation))
      if block.heading > 0 {
        headings.append((index: item.index, range: range))
      }
      if block.quoteDepth > 0 {
        decorations.append(
          .quoteBar(range: range, x: CGFloat(block.depth) * AppleMetrics.space16))
      }
      if !isLast {
        result.append(
          NSAttributedString(
            string: "\n",
            attributes: [
              .font: NSFont.systemFont(ofSize: blockFontSize),
              .paragraphStyle: style,
            ]))
      }
    }

    return BuiltContent(attributed: result, decorations: decorations, headings: headings)
  }
}

private final class MarkdownNSTextView: NSTextView {
  enum Decoration {
    case quoteBar(range: NSRange, x: CGFloat)
    case codeBox(NSRange)
    case rule(NSRange)
  }

  private enum ResolvedDecoration {
    case quoteBar(NSRect)
    case codeBox(NSRect)
    case rule(NSRect)
  }

  var renderedSignature: SelectableMarkdownView.Signature?
  var decorations: [Decoration] = [] {
    didSet {
      resolvedDecorations.removeAll(keepingCapacity: true)
      resolvedDecorationsWidth = 0
    }
  }
  var headingRanges: [(index: Int, range: NSRange)] = []
  weak var readerScroll: ReaderScroll?

  private var cachedWidth: CGFloat = 0
  private var cachedHeight: CGFloat = 0
  private var contentRevision = 0
  private var reportedRevision = -1
  private var reportedWidth: CGFloat = 0
  private var reportedDocHeight: CGFloat = 0
  private var resolvedDecorations: [ResolvedDecoration] = []
  private var resolvedDecorationsWidth: CGFloat = 0

  func syncBackgroundColor() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      backgroundColor = NSColor(AppleColors.card)
    }
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    syncBackgroundColor()
    needsDisplay = true
  }

  func invalidateCachedLayout() {
    contentRevision += 1
    cachedWidth = 0
    cachedHeight = 0
    reportedRevision = -1
    resolvedDecorations.removeAll(keepingCapacity: true)
    resolvedDecorationsWidth = 0
  }

  func invalidateHeadingReport() {
    reportedRevision = -1
  }

  func measureHeight(for width: CGFloat) -> CGFloat {
    if abs(width - cachedWidth) < 0.5, cachedHeight > 0 { return cachedHeight }
    guard let container = textContainer, let manager = layoutManager else { return 1 }
    container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
    manager.ensureLayout(for: container)
    let used = manager.usedRect(for: container)
    let height = max(1, ceil(used.height))
    cachedWidth = width
    cachedHeight = height
    return height
  }

  override func layout() {
    super.layout()
    if let container = textContainer, abs(container.containerSize.width - bounds.width) >= 0.5 {
      container.containerSize = NSSize(
        width: max(1, bounds.width), height: CGFloat.greatestFiniteMagnitude)
      resolvedDecorationsWidth = 0
    }
    reportHeadingOffsets()
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil {
      syncBackgroundColor()
      DispatchQueue.main.async { [weak self] in self?.reportHeadingOffsets() }
    }
  }

  func reportHeadingOffsets() {
    guard !headingRanges.isEmpty, let readerScroll,
      let document = readerScroll.scrollView?.documentView ?? enclosingScrollView?.documentView,
      let container = textContainer, let manager = layoutManager, bounds.width > 1
    else { return }
    let docHeight = document.bounds.height
    if reportedRevision == contentRevision && abs(reportedWidth - bounds.width) < 0.5
      && abs(reportedDocHeight - docHeight) < 0.5
    {
      return
    }
    manager.ensureLayout(for: container)
    for item in headingRanges {
      let glyphRange = manager.glyphRange(forCharacterRange: item.range, actualCharacterRange: nil)
      let rect = manager.boundingRect(forGlyphRange: glyphRange, in: container)
      let docPoint = convert(NSPoint(x: 0, y: rect.minY), to: document)
      let y = document.isFlipped ? docPoint.y : docHeight - docPoint.y
      readerScroll.setHeadingOffset(y, for: item.index)
    }
    reportedRevision = contentRevision
    reportedWidth = bounds.width
    reportedDocHeight = docHeight
  }

  private func resolveDecorationsIfNeeded() {
    guard !decorations.isEmpty, abs(resolvedDecorationsWidth - bounds.width) >= 0.5,
      bounds.width > 1, let container = textContainer, let manager = layoutManager
    else { return }
    var resolved: [ResolvedDecoration] = []
    resolved.reserveCapacity(decorations.count)
    for decoration in decorations {
      switch decoration {
      case .quoteBar(let range, let x):
        let glyphRange = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let box = manager.boundingRect(forGlyphRange: glyphRange, in: container)
        resolved.append(
          .quoteBar(
            NSRect(
              x: x, y: box.minY + 2, width: AppleMetrics.space2, height: max(0, box.height - 4))))
      case .codeBox(let range):
        let glyphRange = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let box = manager.boundingRect(forGlyphRange: glyphRange, in: container)
        resolved.append(
          .codeBox(
            NSRect(
              x: 0, y: box.minY - AppleMetrics.space8, width: bounds.width,
              height: box.height + AppleMetrics.space16)))
      case .rule(let range):
        let glyphRange = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let box = manager.boundingRect(forGlyphRange: glyphRange, in: container)
        resolved.append(
          .rule(
            NSRect(x: 0, y: box.midY, width: bounds.width, height: AppleMetrics.lineWidth)))
      }
    }
    resolvedDecorations = resolved
    resolvedDecorationsWidth = bounds.width
  }

  override func drawBackground(in rect: NSRect) {
    super.drawBackground(in: rect)
    guard !decorations.isEmpty else { return }
    resolveDecorationsIfNeeded()
    guard !resolvedDecorations.isEmpty else { return }
    let lineColor = NSColor(AppleColors.line)
    let surfaceColor = NSColor(AppleColors.surface)

    for decoration in resolvedDecorations {
      switch decoration {
      case .quoteBar(let bar):
        guard bar.intersects(rect) else { continue }
        lineColor.setFill()
        bar.fill()
      case .codeBox(let padded):
        guard padded.intersects(rect) else { continue }
        surfaceColor.setFill()
        NSBezierPath(
          roundedRect: padded, xRadius: AppleMetrics.space8, yRadius: AppleMetrics.space8
        ).fill()
      case .rule(let line):
        guard line.intersects(rect) else { continue }
        lineColor.setFill()
        line.fill()
      }
    }
  }
}
