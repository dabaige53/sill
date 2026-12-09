import SillKit
import SwiftUI

/// The ⌄ tab menu: collapsed by default, opened under the toggle (180ms in, 100ms out; keyboard instant).
@MainActor @Observable final class ScopeMenuState {
  private(set) var open = false
  private(set) var shown = false
  private(set) var closing = false
  var highlighted: Scope?
  /// x of the toggle inside the brand row.
  var anchor: CGFloat = 0
  @ObservationIgnored private var token = 0

  func toggle() { (open && !closing) ? close() : present() }

  func present() {
    PerformanceTrace.shared.event(.menuOpened)
    token += 1
    let current = token
    let alreadyMounted = open
    open = true
    closing = false
    highlighted = nil
    if Motion.keyboardDriven {
      Motion.instantly { shown = true }
    } else if alreadyMounted {
      // Interrupting a close: reverse immediately from the current drawn scale and opacity.
      withAnimation(Motion.menuOpen) { shown = true }
    } else {
      Task { @MainActor [weak self] in
        guard let self, self.open, self.token == current else { return }
        withAnimation(Motion.menuOpen) { self.shown = true }
      }
    }
  }

  /// Fades out from where it is drawn; an older close never hides a newer menu.
  func close() {
    guard open, !closing else { return }
    PerformanceTrace.shared.event(.menuClosed)
    token += 1
    let current = token
    closing = true
    if Motion.keyboardDriven {
      Motion.instantly { shown = false }
      open = false
      closing = false
      return
    }
    withAnimation(Motion.menuClose, completionCriteria: .logicallyComplete) {
      shown = false
    } completion: { [weak self] in
      guard let self, self.token == current else { return }
      self.open = false
      self.closing = false
    }
  }

  func move(_ step: Int, from scope: Scope) {
    let all = Scope.allCases
    let current = all.firstIndex(of: highlighted ?? scope) ?? 0
    highlighted = all[(current + step + all.count) % all.count]
  }
}

struct ScopeToggle: View {
  @Environment(Feed.self) private var feed
  let menu: ScopeMenuState
  @State private var hovered = false
  var body: some View {
    Button {
      menu.toggle()
    } label: {
      Icon("chevron", size: AppleMetrics.font20)
        .rotationEffect(.degrees(90))
        .foregroundStyle(menu.open || hovered ? AppleColors.primary : AppleColors.secondary)
        .frame(width: AppleMetrics.space36, height: AppleMetrics.space36)
        .background(
          RoundedRectangle(cornerRadius: AppleMetrics.scopeToggleRadius)
            .fill(menu.open ? AppleColors.faint : hovered ? AppleColors.surface : .clear)
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .modifier(HandCursor())
    .onHover { hovered = $0 }
    .animation(Motion.hover, value: hovered)
    .background {
      Color.clear.onGeometryChange(for: CGFloat.self) {
        $0.frame(in: .named(TopBarSpace.name)).minX
      } action: { x in
        if abs(menu.anchor - x) >= 0.5 { menu.anchor = x }
      }
    }
    .onKeyPress(.downArrow) {
      if !menu.open { menu.present() }
      menu.move(1, from: feed.scope)
      return .handled
    }
    .onKeyPress(.upArrow) {
      if !menu.open { menu.present() }
      menu.move(-1, from: feed.scope)
      return .handled
    }
    .onKeyPress(.return) {
      guard menu.open else { return .ignored }
      feed.select(menu.highlighted ?? feed.scope)
      menu.close()
      return .handled
    }
    .onKeyPress(.escape) {
      guard menu.open else { return .ignored }
      menu.close()
      return .handled
    }
    .accessibilityIdentifier("scope-toggle")
    .accessibilityLabel(Copy.text("web.home.filterMenu"))
    .accessibilityValue(menu.open ? Copy.text("web.templates.afd4b783536b") : "")
  }
}

enum TopBarSpace { static let name = "topbar" }

struct ScopeMenu: View {
  let menu: ScopeMenuState
  @Environment(Feed.self) private var feed

  var body: some View {
    if menu.open {
      VStack(spacing: 0) {
        ForEach(Scope.allCases, id: \.self) { scope in
          ScopeMenuRow(
            scope: scope, checked: feed.scope == scope, highlighted: menu.highlighted == scope
          ) {
            PerformanceTrace.shared.event(
              .menuSelected, values: ["index": Double(Scope.allCases.firstIndex(of: scope) ?? 0)])
            feed.select(scope)
            menu.close()
          }
        }
      }
      .padding(AppleMetrics.space6)
      .frame(width: AppleMetrics.scopeMenuWidth)
      .background(
        RoundedRectangle(cornerRadius: AppleMetrics.scopeMenuRadius, style: .continuous)
          .fill(AppleColors.card)
          .overlay(
            RoundedRectangle(cornerRadius: AppleMetrics.scopeMenuRadius, style: .continuous)
              .stroke(AppleColors.lineHover, lineWidth: AppleMetrics.lineWidth / 2)
          )
          .shadow(.floating)
      )
      .opacity(menu.shown ? 1 : 0)
      .scaleEffect(
        menu.shown
          ? 1 : menu.closing ? AppleMetrics.motionMenuExitScale : AppleMetrics.motionMenuScale,
        anchor: .topLeading
      )
      .allowsHitTesting(menu.shown)
      .accessibilityElement(children: .contain)
      .accessibilityLabel(Copy.text("web.home.tabs"))
    }
  }
}

private struct ScopeMenuRow: View {
  let scope: Scope
  let checked: Bool
  let highlighted: Bool
  let action: () -> Void
  @State private var hovered = false
  var body: some View {
    Button(action: action) {
      HStack(spacing: AppleMetrics.space6) {
        Icon("check", size: AppleMetrics.space16)
          .frame(width: AppleMetrics.scopeMenuCheck, height: AppleMetrics.scopeMenuCheck)
          .opacity(checked ? 1 : 0)
        Text(scope.label).font(.sans(AppleMetrics.font15, checked ? .semibold : .regular))
          .frame(maxWidth: .infinity, alignment: .leading)
        Text("⌘\(String(scope.shortcut))").font(.sans(AppleMetrics.font13))
          .foregroundStyle(AppleColors.secondary)
      }
      .foregroundStyle(AppleColors.primary)
      .padding(.leading, AppleMetrics.space6)
      .padding(.trailing, AppleMetrics.space12)
      .frame(height: AppleMetrics.scopeMenuRow)
      .background(
        RoundedRectangle(cornerRadius: AppleMetrics.scopeMenuRowRadius)
          .fill(checked || hovered || highlighted ? AppleColors.faint : .clear)
          .padding(.vertical, AppleMetrics.lineWidth)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .modifier(HandCursor())
    .onHover { hovered = $0 }
    .accessibilityIdentifier("scope-\(scope.rawValue)")
    .accessibilityAddTraits(checked ? [.isButton, .isSelected] : .isButton)
  }
}
