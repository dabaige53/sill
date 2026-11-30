import SillKit
import SwiftUI

/// Values every card in the feed shares. A plain value: changing one redraws the cards that use it.
/// @design card-summary
struct CardContext: Equatable {
  var now: Double
  var query = ""
  var fadeRead = true
  /// Shown in an open stack: summary hidden, tighter padding.
  var compact = false
  var appearance = ContentAppearance()
  var paddingScale: CGFloat = 1
  var columnWidth: CGFloat = 0
}

/// Intents a card can raise. Not observable: holding it never redraws anything.
/// Set once on the main actor before any view reads it.
final class CardIntents: @unchecked Sendable {
  var open: @MainActor (String) -> Void = { _ in }
  var toggleTask: @MainActor (String, String) -> Void = { _, _ in }
  var reminder: @MainActor (String, Workspace.ReminderAction) -> Void = { _, _ in }
  var join: @MainActor (String) -> Void = { _ in }
  var openStack: @MainActor (String) -> Void = { _ in }
  var closeStack: @MainActor (String) -> Void = { _ in }
  /// The card, and the pointer in window coordinates (nil from VoiceOver).
  var menu: @MainActor (String, CGPoint?) -> Void = { _, _ in }
  /// The card, and whether the selection extends as a range.
  var select: @MainActor (String, Bool) -> Void = { _, _ in }
  var carry = CardCarry()
  var bookmark: @MainActor (String) -> Void = { _ in }
  var later: @MainActor (String) -> Void = { _ in }
  var toggleRead: @MainActor (String) -> Void = { _ in }
  /// Tags and note for these cards.
  var edit: @MainActor ([String]) -> Void = { _ in }
}

private struct CardIntentsKey: EnvironmentKey {
  static let defaultValue = CardIntents()
}

extension EnvironmentValues {
  var cardIntents: CardIntents {
    get { self[CardIntentsKey.self] }
    set { self[CardIntentsKey.self] = newValue }
  }
}

extension CardModel {
  /// A source line as text. The time the card entered Sill carries no label; a dotted underline
  /// tells it from a content date (Web `cardTime`).
  func metaText(_ line: String) -> Text {
    guard displayDateIsAdded else { return Text(line) }
    var value = AttributedString(line)
    if let range = value.range(of: displayDate) {
      value[range].underlineStyle = Text.LineStyle(pattern: .dot)
    }
    return Text(value)
  }
}

/// head: source icon · source · meta, with one timely value on the right.
struct CardHead<Right: View>: View {
  let icon: AnyView
  let text: Text
  var detail: Text?
  @ViewBuilder var right: Right

  init(
    card: CardModel, text: String, detail: Text? = nil,
    @ViewBuilder right: () -> Right = { EmptyView() }
  ) {
    self.icon = AnyView(SourceIcon(card: card))
    self.text = card.metaText(text)
    self.detail = detail
    self.right = right()
  }

  var body: some View {
    HStack(spacing: AppleMetrics.space6) {
      icon.foregroundStyle(AppleColors.iconSecondary)
      (text + (detail ?? Text(""))).lineLimit(1).truncationMode(.tail)
        .foregroundStyle(AppleColors.secondary)
      Spacer(minLength: 0)
      right
    }
    .textStyle(AppleMetrics.font12)
    .frame(minHeight: AppleMetrics.cardHeadHeight)
  }
}

struct SourceIcon: View {
  let card: CardModel
  var size: CGFloat = AppleMetrics.space16
  var body: some View {
    if card.sources.isEmpty || card.isCapture {
      Icon(card.kind.icon, size: size)
    } else {
      HStack(spacing: card.sources.count > 1 ? -AppleMetrics.space6 : 0) {
        ForEach(Array(card.sources.prefix(3).enumerated()), id: \.offset) { _, source in
          SourceMark(
            name: source.name, kind: source.kind,
            typeIcon: card.kind.headIconByType ? card.kind.icon : nil, size: size)
        }
      }.accessibilityHidden(true)
    }
  }
}

struct CardTitle: View {
  let text: String
  var faded = false
  var query = ""
  // @design card-type
  var body: some View {
    Highlighted(text: text, query: query)
      .textStyle(
        AppleMetrics.font16, .semibold, leading: AppleMetrics.cardTitleLeading,
        tracking: AppleMetrics.cardTitleTracking
      )
      .foregroundStyle(faded ? AppleColors.secondary : AppleColors.primary)
      .lineLimit(nil)
      .frame(maxWidth: .infinity, alignment: .leading)
      .fixedSize(horizontal: false, vertical: true)
  }
}

struct CardSummary: View {
  let text: String
  var query = ""
  var indent: CGFloat = 0
  var body: some View {
    Highlighted(text: CardRecipes.faceSummary(text), query: query)
      .textStyle(
        AppleMetrics.font14, leading: AppleMetrics.cardSummaryLineHeight / AppleMetrics.font14
      )
      .foregroundStyle(AppleColors.secondary)
      .lineLimit(nil)
      .frame(maxWidth: .infinity, alignment: .leading)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.leading, indent)
  }
}

/// Plain card-face text; body lists belong in the detail.
struct SummaryBlock: View {
  let summary: String
  var query = ""
  var body: some View {
    if !summary.isEmpty { CardSummary(text: summary, query: query) }
  }
}

private struct SummaryLabel: View {
  var body: some View {
    Text(Copy.text("web.card.summary")).textStyle(AppleMetrics.font13, .semibold)
      .foregroundStyle(AppleColors.secondary)
  }
}

/// Web `DetailSummary`: short by default; when the card has a long summary, the Sill mark at
/// the top left switches between the two after a brief writing pause, and the chevron folds it.
/// While the other length is written, the bar in the mark writes and the placeholders breathe;
/// the written length settles in once. Opening the detail shows the summary as it is.
struct SummaryOverview: View {
  let card: CardModel
  @State private var long = false
  @State private var loading: Bool?
  @State private var open = true
  @State private var pending: Task<Void, Never>?
  /// Counts written switches; each one plays the settle-in once.
  @State private var written = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    if !card.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      let target = loading ?? long
      VStack(alignment: .leading, spacing: AppleMetrics.rhythmTight) {
        HStack(spacing: AppleMetrics.space6) {
          if !card.longSummary.isEmpty {
            Button(action: toggle) {
              // The mark and the label switch together.
              HStack(spacing: AppleMetrics.space6) {
                Group {
                  if loading != nil {
                    PhaseAnimator([1, AppleMetrics.summaryWritingScale]) { scale in
                      Icon("sill-ai", size: AppleMetrics.space20, parts: ["sill-ai-bar": scale])
                    } animation: { _ in
                      .easeInOut(duration: AppleMetrics.summaryWriting / 2)
                    }
                  } else {
                    Icon("sill-ai", size: AppleMetrics.space20)
                  }
                }
                .foregroundStyle(target ? AppleColors.accent : AppleColors.secondary)
                SummaryLabel()
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Copy.text(target ? "web.card.summaryShowShort" : "web.card.summaryShowLong"))
            .accessibilityLabel(
              Copy.text(target ? "web.card.summaryShowShort" : "web.card.summaryShowLong")
            )
            .accessibilityAddTraits(target ? .isSelected : [])
          } else {
            Icon("sill-ai", size: AppleMetrics.space20)
              .foregroundStyle(AppleColors.secondary)
              .accessibilityHidden(true)
            SummaryLabel()
          }
          Button {
            open.toggle()
          } label: {
            // The body folds below the stationary heading.
            HStack {
              Spacer(minLength: 0)
              Icon("chevron", size: AppleMetrics.font14)
                .rotationEffect(.degrees(open ? -90 : 90))
                .animation(
                  reduceMotion || Motion.keyboardDriven
                    ? nil : Motion.sheet(AppleMetrics.summaryReveal), value: open
                )
                .foregroundStyle(AppleColors.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: AppleMetrics.space20)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Copy.text(open ? "web.card.summaryFold" : "web.card.summaryUnfold"))
        }
        if open {
          VStack(alignment: .leading, spacing: 0) {
            if let loading {
              PhaseAnimator([1, AppleMetrics.loadingBreatheOpacity]) { opacity in
                SummarySkeleton(points: loading ? card.longSummary : nil).opacity(opacity)
              } animation: { _ in
                .easeInOut(duration: AppleMetrics.loadingBreathe / 2)
              }
            } else if long {
              VStack(alignment: .leading, spacing: AppleMetrics.space8) {
                ForEach(Array(card.longSummary.enumerated()), id: \.offset) { _, point in
                  HStack(alignment: .firstTextBaseline, spacing: AppleMetrics.space8) {
                    Text("•")
                    Text(point).fixedSize(horizontal: false, vertical: true)
                  }
                  .textStyle(AppleMetrics.font15)
                }
              }
              .textSelection(.enabled)
            } else {
              Text(card.summary).textStyle(AppleMetrics.font15)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            }
          }
          .foregroundStyle(AppleColors.secondary)
          .keyframeAnimator(initialValue: SummaryReveal(), trigger: written) { content, reveal in
            content.opacity(reveal.opacity).offset(y: reveal.y)
          } keyframes: { _ in
            KeyframeTrack(\.opacity) {
              MoveKeyframe(0)
              CubicKeyframe(1, duration: AppleMetrics.summaryReveal)
            }
            KeyframeTrack(\.y) {
              MoveKeyframe(AppleMetrics.summaryRevealY)
              CubicKeyframe(0, duration: AppleMetrics.summaryReveal)
            }
          }
          .transition(.opacity)
        }
      }
      .animation(
        reduceMotion || Motion.keyboardDriven ? nil : Motion.sheet(AppleMetrics.summaryReveal),
        value: open
      )
      .animation(
        reduceMotion || Motion.keyboardDriven ? nil : Motion.sheet(AppleMetrics.summaryReveal),
        value: loading
      )
      .clipped()
      .padding(.horizontal, AppleMetrics.space16)
      .padding(.vertical, AppleMetrics.space8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(RoundedRectangle(cornerRadius: AppleMetrics.space12).fill(AppleColors.surface))
      .onDisappear { pending?.cancel() }
    }
  }

  private func toggle() {
    pending?.cancel()
    let next = !(loading ?? long)
    open = true
    if next == long || reduceMotion || Motion.keyboardDriven {
      loading = nil
      long = next
      return
    }
    loading = next
    pending = Task { @MainActor in
      try? await Task.sleep(for: .seconds(AppleMetrics.summaryLoading))
      guard !Task.isCancelled else { return }
      long = next
      loading = nil
      written += 1
    }
  }
}

private struct SummaryReveal {
  var opacity: Double = 1
  var y: CGFloat = 0
}

/// Web `.summary-skeleton`: the short summary as two bars; the long one as a bar per point,
/// indented like the points and sized by their length.
private struct SummarySkeleton: View {
  let points: [String]?

  var body: some View {
    // Each bar keeps half the row gap above and below it, as the Web grid does.
    let row = AppleMetrics.space10 + AppleMetrics.space14
    GeometryReader { proxy in
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(widths.enumerated()), id: \.offset) { _, share in
          Capsule().fill(AppleColors.primary.opacity(AppleMetrics.summarySkeletonOpacity))
            .frame(width: proxy.size.width * share, height: AppleMetrics.space10)
            .frame(height: row)
            .padding(.leading, points == nil ? 0 : AppleMetrics.space20)
        }
      }
    }
    .frame(height: CGFloat(widths.count) * row)
  }

  private var widths: [CGFloat] {
    guard let points else { return [1, 0.58] }
    return points.map { min(0.96, (30 + CGFloat($0.count)) / 100) }
  }
}

struct CardScheduleLine: View {
  let card: CardModel
  let state: CardState
  var now = Format.milliseconds()
  var body: some View {
    VStack(alignment: .leading, spacing: AppleMetrics.space4) {
      if card.kind == .task, let due = card.due {
        Text(Copy.text("web.card.due") + " · " + Format.dateLabel(due))
      }
      if card.kind == .reminder || state.snoozedUntil > 0,
        let when = FeedPolicy.reminderTime(card, state: state, now: now)
      {
        Text(Copy.text("web.reminder") + " · " + Format.dateLabel(when.at))
      } else if card.due == nil {
        card.metaText(card.displayDate)
      }
    }
    .textStyle(AppleMetrics.font13).foregroundStyle(AppleColors.secondary)
    .fixedSize(horizontal: false, vertical: true)
  }
}

/// Search hits in bold, without a background (interaction.md).
struct Highlighted: View {
  let text: String
  let query: String
  var body: some View {
    if query.isEmpty {
      Text(text)
    } else {
      Text(Self.attributed(text, query))
    }
  }
  static func attributed(_ text: String, _ query: String) -> AttributedString {
    var value = AttributedString(text)
    guard let range = text.range(of: query, options: [.caseInsensitive]) else { return value }
    let lower = text.distance(from: text.startIndex, to: range.lowerBound)
    let length = text.distance(from: range.lowerBound, to: range.upperBound)
    let start = value.index(value.startIndex, offsetByCharacters: lower)
    let end = value.index(start, offsetByCharacters: length)
    value[start..<end].inlinePresentationIntent = .stronglyEmphasized
    return value
  }
}

/// Task and reminder state: grey outline, green fill with a white check when done.
struct CheckDot: View {
  @Environment(\.checkPressed) private var pressed
  var done: Bool
  var size: CGFloat = AppleMetrics.taskDotSize
  var line: CGFloat = AppleMetrics.taskDotLine
  var highlighted = false
  var body: some View {
    ZStack {
      Circle().fill(
        done
          ? AppleColors.success
          : highlighted ? AppleColors.accentSoft : Color.clear)
      Circle().strokeBorder(
        done ? AppleColors.success : AppleColors.checkBorder,
        lineWidth: line)
      if done {
        Icon("check", size: AppleMetrics.font12).foregroundStyle(AppleColors.fixedWhite)
      }
    }
    .frame(width: size, height: size)
    .animation(Motion.state, value: done)
    .scaleEffect(pressed ? AppleMetrics.motionPressScale : 1)
    .animation(Motion.press, value: pressed)
  }
}

/// Progress ring with percentage, for unfinished reading.
struct ProgressRing: View {
  let progress: Double
  var size: CGFloat = AppleMetrics.space14
  // The Web ring: a 20-unit box, radius 8, stroke 2.4, track at 14% of the color.
  private static let box: CGFloat = 20
  private static let stroke: CGFloat = 2.4
  private static let track = 0.14
  var body: some View {
    let width = size * Self.stroke / Self.box
    ZStack {
      Circle().stroke(lineWidth: width).opacity(Self.track)
      Circle().trim(from: 0, to: max(0, min(1, progress)))
        .stroke(style: StrokeStyle(lineWidth: width, lineCap: .round))
        .rotationEffect(.degrees(-90))
    }
    .padding(size * (Self.box / 2 - 8) / Self.box)
    .frame(width: size, height: size)
    .accessibilityElement()
    .accessibilityLabel(Copy.text("web.primitives.8bf1d0b76278"))
    .accessibilityValue("\(Int((progress * 100).rounded()))%")
  }
}

struct CoverImage: View {
  let name: String?
  var faded = false
  var fit = false
  var maxPixelSize = RemoteImageLoader.coverPixels
  var loader = RemoteImageLoader.shared
  var body: some View {
    ZStack {
      Cover.tone(name)
      if let name, name.hasPrefix("https://"), let url = URL(string: name), url.host != nil {
        RemoteImage(url: url, maxPixelSize: maxPixelSize, loader: loader) { phase in
          if let image = phase.image {
            image.resizable().aspectRatio(contentMode: fit ? .fit : .fill)
              .saturation(faded ? 0.6 : 1)
          } else {
            // Keep the visibility probe at the cover's actual size before the image arrives.
            Color.clear
          }
        }
      } else if let name, let image = Cover.image(name) {
        Image(nsImage: image).resizable().aspectRatio(contentMode: fit ? .fit : .fill)
          .saturation(faded ? 0.6 : 1)
          .animation(Motion.read, value: faded)
      }
    }
    .clipped()
    .accessibilityHidden(true)
  }
}

struct FileRow: View {
  let name: String
  var image = false
  var pill = false
  var body: some View {
    HStack(spacing: AppleMetrics.space6) {
      Icon(image ? "image" : "file", size: AppleMetrics.font15)
        .foregroundStyle(AppleColors.iconSecondary)
      Text(name).lineLimit(1).truncationMode(.tail)
    }
    .textStyle(AppleMetrics.font13)
    .foregroundStyle(AppleColors.primary)
    .padding(.vertical, pill ? AppleMetrics.space6 : 0)
    .padding(.horizontal, pill ? AppleMetrics.space10 : 0)
    .background(
      RoundedRectangle(cornerRadius: AppleMetrics.space10).fill(pill ? AppleColors.surface : .clear)
    )
  }
}

/// 另有 N 项 / 另有 N 个
struct MoreItems: View {
  let count: Int
  let suffix: String
  var indent: CGFloat = 0
  var body: some View {
    Text("\(Copy.text("web.templates.dff74742a6f0"))\(count)\(suffix)")
      .textStyle(AppleMetrics.font13)
      .foregroundStyle(AppleColors.secondary)
      .padding(.leading, indent)
  }
}

struct Avatars: View {
  let names: [String]
  var body: some View {
    HStack(spacing: -AppleMetrics.space6) {
      ForEach(Array(names.enumerated()), id: \.offset) { _, name in
        Avatar(name: name, size: AppleMetrics.avatarStackSize)
          .overlay(Circle().stroke(AppleColors.card, lineWidth: AppleMetrics.avatarBorder))
      }
    }
    .accessibilityElement()
    .accessibilityLabel("\(names.count)\(Copy.text("web.primitives.0b27068f8071"))")
  }
}
