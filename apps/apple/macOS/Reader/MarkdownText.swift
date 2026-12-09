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
  var cardID: String = ""
  var fingerprint: Int = 0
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
        case .text(let segmentID, let items):
          SelectableMarkdownView(
            cardID: cardID,
            fingerprint: fingerprint,
            segmentID: segmentID,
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

/// Process-wide cache of built attributed strings and measured heights for `MarkdownText`,
/// cleared on account sign-out. Eliminates full-article attribution and layout stalls on open/resize.
@MainActor final class MarkdownTextCache {
  static let shared = MarkdownTextCache()

  final class BuiltEntry: NSObject {
    let attributed: NSAttributedString
    let decorations: [MarkdownNSTextView.Decoration]
    let headings: [(index: Int, range: NSRange)]

    init(
      attributed: NSAttributedString,
      decorations: [MarkdownNSTextView.Decoration],
      headings: [(index: Int, range: NSRange)]
    ) {
      self.attributed = attributed
      self.decorations = decorations
      self.headings = headings
    }
  }

  private let attributed = NSCache<NSString, BuiltEntry>()
  private let heights = NSCache<NSString, NSNumber>()

  init() {
    attributed.countLimit = 64
    heights.countLimit = 256
  }

  func built(forKey key: String) -> BuiltEntry? {
    attributed.object(forKey: key as NSString)
  }

  func storeBuilt(_ entry: BuiltEntry, forKey key: String) {
    attributed.setObject(entry, forKey: key as NSString)
  }

  func height(forKey key: String) -> CGFloat? {
    heights.object(forKey: key as NSString).map { CGFloat($0.doubleValue) }
  }

  func storeHeight(_ height: CGFloat, forKey key: String) {
    heights.setObject(NSNumber(value: Double(height)), forKey: key as NSString)
  }

  func clear() {
    attributed.removeAllObjects()
    heights.removeAllObjects()
  }
}

/// Native read-only selectable AppKit text block supporting continuous cross-paragraph selection,
/// ⌘A select-all, link hand cursors, quote bars, code block backgrounds, non-blocking progressive
/// layout for long articles, and O(log N) tile decoration rendering.
private struct SelectableMarkdownView: NSViewRepresentable {
  let cardID: String
  let fingerprint: Int
  let segmentID: Int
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
    let cardID: String
    let fingerprint: Int
    let segmentID: Int
    /// Populated only for anonymous callers without a `cardID`; real cards compare in O(1).
    let fallbackBlocks: [MarkdownBody.Block]
    let fallbackIndices: [Int]
    let size: CGFloat
    let leading: CGFloat
    let spacingScale: CGFloat
    let appearance: ContentAppearance
    let colorScheme: ColorScheme

    var cacheKey: String? {
      guard !cardID.isEmpty else { return nil }
      let dark = colorScheme == .dark ? 1 : 0
      return
        "\(cardID):\(fingerprint):\(segmentID):\(size):\(leading):\(spacingScale):\(appearance.scale):\(appearance.leading):\(appearance.strong ? 1 : 0):\(dark)"
    }
  }

  private var signature: Signature {
    Signature(
      cardID: cardID,
      fingerprint: fingerprint,
      segmentID: segmentID,
      fallbackBlocks: cardID.isEmpty ? items.map(\.block) : [],
      fallbackIndices: cardID.isEmpty ? items.map(\.index) : [],
      size: size,
      leading: leading,
      spacingScale: spacingScale,
      appearance: appearance,
      colorScheme: colorScheme
    )
  }

  func makeCoordinator() -> Coordinator { Coordinator(openLink: openLink) }

  func makeNSView(context: Context) -> MarkdownNSTextView {
    let storage = NSTextStorage()
    let layoutManager = NSLayoutManager()
    layoutManager.allowsNonContiguousLayout = true
    storage.addLayoutManager(layoutManager)
    let container = NSTextContainer(
      containerSize: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    container.widthTracksTextView = false
    container.lineFragmentPadding = 0
    layoutManager.addTextContainer(container)

    let view = MarkdownNSTextView(frame: .zero, textContainer: container)
    view.wantsLayer = true
    view.layerContentsRedrawPolicy = .onSetNeedsDisplay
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
    if scrollChanged {
      view.detachScrollRegistration()
      view.readerScroll = targetScroll
      view.attachScrollRegistration()
      view.invalidateHeadingReport()
    }
    let next = signature
    guard view.renderedSignature != next else {
      if scrollChanged {
        view.reportHeadingOffsets()
        view.ensureHeadingsScheduled()
      }
      return
    }
    view.renderedSignature = next
    view.cacheBaseKey = next.cacheKey
    view.syncBackgroundColor()
    view.invalidateCachedLayout()

    let built: MarkdownTextCache.BuiltEntry
    if let key = next.cacheKey, let cached = MarkdownTextCache.shared.built(forKey: key) {
      built = cached
    } else {
      built = Self.buildAttributed(
        items: items, size: size, leading: leading, spacingScale: spacingScale,
        appearance: appearance)
      if let key = next.cacheKey {
        MarkdownTextCache.shared.storeBuilt(built, forKey: key)
      }
    }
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

  static func dismantleNSView(_ view: MarkdownNSTextView, coordinator: Coordinator) {
    view.cancelProgressiveLayout()
    view.detachScrollRegistration()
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
  ) -> MarkdownTextCache.BuiltEntry {
    let result = NSMutableAttributedString()
    result.beginEditing()
    defer { result.endEditing() }

    var decorations: [MarkdownNSTextView.Decoration] = []
    var headings: [(index: Int, range: NSRange)] = []
    let primaryColor = NSColor(AppleColors.primary)
    let accentColor = NSColor(AppleColors.accent)
    let surfaceColor = NSColor(AppleColors.surface)
    let paragraphGap = AppleMetrics.rhythmItem * spacingScale

    let scaledBody = size * appearance.scale
    let regularWeight = nsWeight(appearance.weight(.regular))
    let semiboldWeight = nsWeight(appearance.weight(.semibold))
    let bodyRegular = NSFont.systemFont(ofSize: scaledBody, weight: regularWeight)
    let bodySemibold = NSFont.systemFont(ofSize: scaledBody, weight: semiboldWeight)
    let bodyItalic = NSFontManager.shared.convert(bodyRegular, toHaveTrait: .italicFontMask)
    let bodyBoldItalic = NSFontManager.shared.convert(bodySemibold, toHaveTrait: .italicFontMask)
    let codeRegular = NSFont.monospacedSystemFont(ofSize: scaledBody, weight: regularWeight)
    let codeSemibold = NSFont.monospacedSystemFont(ofSize: scaledBody, weight: semiboldWeight)
    let codeItalic = NSFontManager.shared.convert(codeRegular, toHaveTrait: .italicFontMask)
    let codeBoldItalic = NSFontManager.shared.convert(codeSemibold, toHaveTrait: .italicFontMask)

    let h12Size = AppleMetrics.space20 * appearance.scale
    let h12Semibold = NSFont.systemFont(ofSize: h12Size, weight: semiboldWeight)
    let h12Italic = NSFontManager.shared.convert(h12Semibold, toHaveTrait: .italicFontMask)
    let h3Size = AppleMetrics.space18 * appearance.scale
    let h3Semibold = NSFont.systemFont(ofSize: h3Size, weight: semiboldWeight)
    let h3Italic = NSFontManager.shared.convert(h3Semibold, toHaveTrait: .italicFontMask)
    let ruleFont = NSFont.systemFont(ofSize: 4)

    let bodyLineSpacing = LineHeight.spacing(size: scaledBody, ratio: leading * appearance.leading)
    let sharedBodyStyle = NSMutableParagraphStyle()
    sharedBodyStyle.lineSpacing = bodyLineSpacing
    sharedBodyStyle.paragraphSpacing = paragraphGap
    let sharedLastBodyStyle = NSMutableParagraphStyle()
    sharedLastBodyStyle.lineSpacing = bodyLineSpacing
    sharedLastBodyStyle.paragraphSpacing = 0
    let bodyNewlineFont = NSFont.systemFont(ofSize: scaledBody)

    func pooledFont(heading: Int, code: Bool, semibold: Bool, italic: Bool) -> NSFont {
      if code {
        if semibold { return italic ? codeBoldItalic : codeSemibold }
        return italic ? codeItalic : codeRegular
      }
      if heading == 0 {
        if semibold { return italic ? bodyBoldItalic : bodySemibold }
        return italic ? bodyItalic : bodyRegular
      }
      if heading <= 2 { return italic ? h12Italic : h12Semibold }
      return italic ? h3Italic : h3Semibold
    }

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
          .font: ruleFont,
          .foregroundColor: NSColor.clear,
          .paragraphStyle: style,
        ]
        result.append(NSAttributedString(string: "\u{200B}", attributes: attrs))
        decorations.append(.rule(NSRange(location: startLocation, length: 1)))
        if !isLast { result.append(NSAttributedString(string: "\n", attributes: attrs)) }
        continue
      }

      if block.code {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = bodyLineSpacing
        style.firstLineHeadIndent = AppleMetrics.space12
        style.headIndent = AppleMetrics.space12
        style.tailIndent = -AppleMetrics.space12
        style.paragraphSpacingBefore = position == 0 ? 0 : AppleMetrics.space4
        style.paragraphSpacing = isLast ? AppleMetrics.space12 : paragraphGap + AppleMetrics.space8
        let codeText = block.runs.map(\.text).joined()
        let attrs: [NSAttributedString.Key: Any] = [
          .font: codeRegular,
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
      let baseIndent =
        CGFloat(block.depth) * AppleMetrics.space16
        + (block.quoteDepth > 0 ? AppleMetrics.space18 : 0)

      let style: NSParagraphStyle
      if block.heading == 0 && block.marker.isEmpty && baseIndent == 0 {
        style = isLast ? sharedLastBodyStyle : sharedBodyStyle
      } else {
        let mutable = NSMutableParagraphStyle()
        mutable.lineSpacing =
          block.heading == 0
          ? bodyLineSpacing
          : LineHeight.spacing(size: blockFontSize, ratio: leading * appearance.leading)
        mutable.paragraphSpacing = isLast ? 0 : paragraphGap
        if !block.marker.isEmpty {
          let markerGap = AppleMetrics.space20
          mutable.firstLineHeadIndent = baseIndent
          mutable.headIndent = baseIndent + markerGap
          mutable.tabStops = [NSTextTab(textAlignment: .left, location: baseIndent + markerGap)]
        } else if baseIndent > 0 {
          mutable.firstLineHeadIndent = baseIndent
          mutable.headIndent = baseIndent
        }
        style = mutable
      }

      if !block.marker.isEmpty {
        result.append(
          NSAttributedString(
            string: "\(block.marker)\t",
            attributes: [
              .font: bodyRegular,
              .foregroundColor: primaryColor,
              .paragraphStyle: style,
            ]))
      }

      for run in block.runs {
        let semibold = run.bold || block.heading > 0
        let font = pooledFont(
          heading: block.heading, code: run.code, semibold: semibold, italic: run.italic)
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
              .font: block.heading == 0
                ? bodyNewlineFont : NSFont.systemFont(ofSize: blockFontSize),
              .paragraphStyle: style,
            ]))
      }
    }

    return MarkdownTextCache.BuiltEntry(
      attributed: result, decorations: decorations, headings: headings)
  }
}

final class MarkdownNSTextView: NSTextView {
  enum Decoration {
    case quoteBar(range: NSRange, x: CGFloat)
    case codeBox(NSRange)
    case rule(NSRange)

    var range: NSRange {
      switch self {
      case .quoteBar(let range, _), .codeBox(let range), .rule(let range): range
      }
    }
  }

  private enum ResolvedDecoration {
    case quoteBar(NSRect)
    case codeBox(NSRect)
    case rule(NSRect)
  }

  /// Documents shorter than this lay out synchronously (<2ms); longer articles lay out their
  /// visible prefix immediately and finish the remainder in 4ms time slices off the frame budget.
  private static let immediateLayoutLimit = 4_000
  private static let initialPrefixLimit = 3_500
  private static let progressiveChunkSize = 4_000
  private static let progressiveTimeBudget: TimeInterval = 0.004

  fileprivate var renderedSignature: SelectableMarkdownView.Signature?
  var cacheBaseKey: String?
  var decorations: [Decoration] = [] {
    didSet {
      resolvedDecorations = Array(repeating: nil, count: decorations.count)
      resolvedDecorationsSize = .zero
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
  private var reportedComplete = false
  private var resolvedDecorations: [ResolvedDecoration?] = []
  private var resolvedDecorationsSize: CGSize = .zero
  private var laidOutLength = 0
  private var fullLayoutComplete = false
  private var progressiveLayoutRunning = false
  private var layoutGeneration = 0

  func attachScrollRegistration() {
    readerScroll?.registerHeadingLayout(owner: self) { [weak self] in
      self?.ensureFullLayoutNow()
    }
  }

  func detachScrollRegistration() {
    readerScroll?.unregisterHeadingLayout(owner: self)
  }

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
    cancelProgressiveLayout()
    contentRevision += 1
    cachedWidth = 0
    cachedHeight = 0
    laidOutLength = 0
    fullLayoutComplete = false
    reportedRevision = -1
    reportedComplete = false
    resolvedDecorations = Array(repeating: nil, count: decorations.count)
    resolvedDecorationsSize = .zero
  }

  func cancelProgressiveLayout() {
    layoutGeneration += 1
    progressiveLayoutRunning = false
  }

  func ensureHeadingsScheduled() {
    guard !headingRanges.isEmpty, readerScroll != nil, !fullLayoutComplete,
      !progressiveLayoutRunning
    else { return }
    let width = max(1, cachedWidth > 0 ? cachedWidth : bounds.width)
    let totalLength = textStorage?.length ?? 0
    guard width > 1, totalLength > 0 else { return }
    scheduleProgressiveLayout(
      width: width, key: heightCacheKey(for: width), totalLength: totalLength,
      generation: layoutGeneration)
  }

  func invalidateHeadingReport() {
    reportedRevision = -1
    reportedComplete = false
  }

  private func heightCacheKey(for width: CGFloat) -> String? {
    guard let base = cacheBaseKey else { return nil }
    return "\(base):w\(Int((width * 2).rounded()))"
  }

  func measureHeight(for width: CGFloat) -> CGFloat {
    if abs(width - cachedWidth) < 0.5, cachedHeight > 0 { return cachedHeight }
    guard let container = textContainer, let manager = layoutManager else { return 1 }
    cancelProgressiveLayout()
    container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
    resolvedDecorationsSize = .zero
    let totalLength = textStorage?.length ?? 0
    let key = heightCacheKey(for: width)

    if let key, let cached = MarkdownTextCache.shared.height(forKey: key), cached > 0 {
      cachedWidth = width
      cachedHeight = cached
      laidOutLength = 0
      fullLayoutComplete = totalLength <= Self.immediateLayoutLimit
      if !fullLayoutComplete,
        !decorations.isEmpty || (!headingRanges.isEmpty && readerScroll != nil)
      {
        scheduleProgressiveLayout(
          width: width, key: key, totalLength: totalLength, generation: layoutGeneration)
      }
      return cached
    }

    if totalLength <= Self.immediateLayoutLimit || readerScroll?.initialProgress != nil {
      manager.ensureLayout(for: container)
      let height = max(1, ceil(manager.usedRect(for: container).height))
      cachedWidth = width
      cachedHeight = height
      laidOutLength = totalLength
      fullLayoutComplete = true
      if let key { MarkdownTextCache.shared.storeHeight(height, forKey: key) }
      return height
    }

    // Long document at top: lay out only the visible prefix (<2ms) so opening/resizing launches at
    // 120fps, then finish the remainder in 4ms main-runloop slices below the fold.
    let prefix = min(totalLength, Self.initialPrefixLimit)
    let prefixRange = NSRange(location: 0, length: prefix)
    manager.ensureLayout(forCharacterRange: prefixRange)
    let glyphRange = manager.glyphRange(forCharacterRange: prefixRange, actualCharacterRange: nil)
    let prefixBottom = max(1, manager.boundingRect(forGlyphRange: glyphRange, in: container).maxY)
    let estimated = max(prefixBottom, ceil(prefixBottom * CGFloat(totalLength) / CGFloat(prefix)))
    cachedWidth = width
    cachedHeight = estimated
    laidOutLength = prefix
    fullLayoutComplete = false
    scheduleProgressiveLayout(
      width: width, key: key, totalLength: totalLength, generation: layoutGeneration)
    return estimated
  }

  private func scheduleProgressiveLayout(
    width: CGFloat, key: String?, totalLength: Int, generation: Int
  ) {
    progressiveLayoutRunning = true
    DispatchQueue.main.async { [weak self] in
      guard let self, self.layoutGeneration == generation,
        let container = self.textContainer, let manager = self.layoutManager
      else { return }
      let deadline = ProcessInfo.processInfo.systemUptime + Self.progressiveTimeBudget
      while self.laidOutLength < totalLength {
        let nextEnd = min(totalLength, self.laidOutLength + Self.progressiveChunkSize)
        let chunk = NSRange(location: self.laidOutLength, length: nextEnd - self.laidOutLength)
        manager.ensureLayout(forCharacterRange: chunk)
        self.laidOutLength = nextEnd
        if ProcessInfo.processInfo.systemUptime >= deadline { break }
      }
      if self.laidOutLength < totalLength {
        self.scheduleProgressiveLayout(
          width: width, key: key, totalLength: totalLength, generation: generation)
        return
      }
      manager.ensureLayout(for: container)
      let exact = max(1, ceil(manager.usedRect(for: container).height))
      self.progressiveLayoutRunning = false
      self.fullLayoutComplete = true
      if let key { MarkdownTextCache.shared.storeHeight(exact, forKey: key) }
      if !self.decorations.isEmpty {
        self.resolvedDecorations = Array(repeating: nil, count: self.decorations.count)
        self.resolvedDecorationsSize = .zero
        self.needsDisplay = true
      }
      if abs(exact - self.cachedHeight) >= 1 {
        self.cachedHeight = exact
        self.invalidateIntrinsicContentSize()
        self.needsLayout = true
      }
      self.reportHeadingOffsets()
    }
  }

  func ensureFullLayoutNow() {
    guard !fullLayoutComplete, let container = textContainer, let manager = layoutManager else {
      reportHeadingOffsets()
      return
    }
    cancelProgressiveLayout()
    let width = max(1, cachedWidth > 0 ? cachedWidth : bounds.width)
    container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
    manager.ensureLayout(for: container)
    let exact = max(1, ceil(manager.usedRect(for: container).height))
    laidOutLength = textStorage?.length ?? 0
    fullLayoutComplete = true
    if let key = heightCacheKey(for: width) {
      MarkdownTextCache.shared.storeHeight(exact, forKey: key)
    }
    if !decorations.isEmpty {
      resolvedDecorations = Array(repeating: nil, count: decorations.count)
      resolvedDecorationsSize = .zero
      needsDisplay = true
    }
    if abs(exact - cachedHeight) >= 1 {
      cachedHeight = exact
      invalidateIntrinsicContentSize()
    }
    reportHeadingOffsets()
  }

  override func layout() {
    super.layout()
    if let container = textContainer, abs(container.containerSize.width - bounds.width) >= 0.5 {
      container.containerSize = NSSize(
        width: max(1, bounds.width), height: CGFloat.greatestFiniteMagnitude)
      resolvedDecorationsSize = .zero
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
    if reportedRevision == contentRevision && reportedComplete == fullLayoutComplete
      && abs(reportedWidth - bounds.width) < 0.5 && abs(reportedDocHeight - docHeight) < 0.5
    {
      return
    }
    let totalLength = textStorage?.length ?? 0
    let readyLimit = fullLayoutComplete ? totalLength : laidOutLength
    var batch: [Int: CGFloat] = [:]
    batch.reserveCapacity(headingRanges.count)
    for item in headingRanges {
      guard item.range.upperBound <= readyLimit else { break }
      let glyphRange = manager.glyphRange(forCharacterRange: item.range, actualCharacterRange: nil)
      let rect = manager.boundingRect(forGlyphRange: glyphRange, in: container)
      let docPoint = convert(NSPoint(x: 0, y: rect.minY), to: document)
      let y = document.isFlipped ? docPoint.y : docHeight - docPoint.y
      batch[item.index] = y
    }
    if !batch.isEmpty {
      readerScroll.setHeadingOffsets(batch)
    }
    reportedRevision = contentRevision
    reportedComplete = fullLayoutComplete
    reportedWidth = bounds.width
    reportedDocHeight = docHeight
  }

  private func resolveDecoration(
    at index: Int, manager: NSLayoutManager, container: NSTextContainer
  ) -> ResolvedDecoration {
    if fullLayoutComplete, let cached = resolvedDecorations[index] { return cached }
    let resolved: ResolvedDecoration
    switch decorations[index] {
    case .quoteBar(let range, let x):
      let glyphRange = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      let box = lineUsedVerticalSpan(for: glyphRange, manager: manager, container: container)
      resolved = .quoteBar(
        NSRect(
          x: x, y: box.minY + 2, width: AppleMetrics.space2, height: max(0, box.height - 4)))
    case .codeBox(let range):
      let glyphRange = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      let box = lineUsedVerticalSpan(for: glyphRange, manager: manager, container: container)
      resolved = .codeBox(
        NSRect(
          x: 0, y: box.minY - AppleMetrics.space8, width: bounds.width,
          height: box.height + AppleMetrics.space16))
    case .rule(let range):
      let glyphRange = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      let box = manager.boundingRect(forGlyphRange: glyphRange, in: container)
      resolved = .rule(
        NSRect(x: 0, y: box.midY, width: bounds.width, height: AppleMetrics.lineWidth))
    }
    // Only cache once full layout has settled; under `allowsNonContiguousLayout`, earlier chunks
    // can shift line Y origins as they finish laying out.
    if fullLayoutComplete { resolvedDecorations[index] = resolved }
    return resolved
  }

  /// Measures the tight vertical span of actual drawn glyph lines, excluding `paragraphSpacingBefore`
  /// and trailing `paragraphSpacing` so code backgrounds never bleed onto adjacent paragraphs.
  func lineUsedVerticalSpan(
    for glyphRange: NSRange, manager: NSLayoutManager, container: NSTextContainer
  ) -> NSRect {
    var minY = CGFloat.infinity
    var maxY = -CGFloat.infinity
    manager.enumerateLineFragments(forGlyphRange: glyphRange) { _, usedRect, _, _, _ in
      minY = min(minY, usedRect.minY)
      maxY = max(maxY, usedRect.maxY)
    }
    guard minY.isFinite, maxY >= minY else {
      return manager.boundingRect(forGlyphRange: glyphRange, in: container)
    }
    return NSRect(x: 0, y: minY, width: bounds.width, height: maxY - minY)
  }

  /// Binary-searches the monotonically ordered decorations for the first index whose range can
  /// overlap `location`.
  private func firstDecorationIndex(atOrAfter location: Int) -> Int {
    var lo = 0
    var hi = decorations.count
    while lo < hi {
      let mid = (lo + hi) >> 1
      if decorations[mid].range.upperBound < location {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    return max(0, lo - 1)
  }

  override func drawBackground(in rect: NSRect) {
    super.drawBackground(in: rect)
    guard !decorations.isEmpty, bounds.width > 1,
      let container = textContainer, let manager = layoutManager
    else { return }
    if abs(resolvedDecorationsSize.width - bounds.width) >= 0.5
      || abs(resolvedDecorationsSize.height - bounds.height) >= 0.5
    {
      resolvedDecorations = Array(repeating: nil, count: decorations.count)
      resolvedDecorationsSize = bounds.size
    }
    let visibleGlyphs = manager.glyphRange(
      forBoundingRectWithoutAdditionalLayout: rect, in: container)
    guard visibleGlyphs.length > 0 else { return }
    let visibleChars = manager.characterRange(forGlyphRange: visibleGlyphs, actualGlyphRange: nil)
    let start = firstDecorationIndex(atOrAfter: visibleChars.location)
    let endChar = visibleChars.upperBound + 1
    let lineColor = NSColor(AppleColors.line)
    let surfaceColor = NSColor(AppleColors.surface)

    var index = start
    while index < decorations.count {
      let range = decorations[index].range
      if range.location > endChar { break }
      let resolved = resolveDecoration(at: index, manager: manager, container: container)
      switch resolved {
      case .quoteBar(let bar):
        if bar.intersects(rect) {
          lineColor.setFill()
          bar.fill()
        }
      case .codeBox(let padded):
        if padded.intersects(rect) {
          surfaceColor.setFill()
          NSBezierPath(
            roundedRect: padded, xRadius: AppleMetrics.space8, yRadius: AppleMetrics.space8
          ).fill()
        }
      case .rule(let line):
        if line.intersects(rect) {
          lineColor.setFill()
          line.fill()
        }
      }
      index += 1
    }
  }
}
