import AppKit
import SillKit
import SwiftUI

/// One card in the feed. It observes only its own `CardState`; the content arrives as a value.
/// Hover, press and focus are local view state, so they redraw only this card.
struct CardTile: View {
  let card: CardModel
  let state: CardState
  let context: CardContext
  var selecting = false
  /// Standalone feed cards get their frame directly from `MasonryLayout` (zero geometry observers
  /// during scrolling); cards inside an expanded `OpenStack` still measure via `CardGeometrySource`.
  var trackGeometry = false
  @Environment(\.cardIntents) private var intents
  @State private var hovered = false
  @State private var pressed = false
  @FocusState private var focused: Bool

  var body: some View {
    let faded = cardFaded(card, state, context)
    // Web `.tools-open`: a card with its menu open neither lifts nor presses.
    let lifted = (hovered || focused) && !state.menuOpen
    surface(faded: faded, lifted: lifted)
      .contentShape(Self.shape)
      .scaleEffect(pressed && !state.menuOpen ? AppleMetrics.motionPressScale : 1)
      .animation(Motion.press, value: pressed)
      .animation(Motion.hover, value: lifted)
      .animation(Motion.read, value: faded)
      .modifier(
        CardPointer(
          id: card.id, pressed: $pressed, hovered: $hovered,
          click: { modifiers in
            activate(shift: modifiers.contains(.shift), command: modifiers.contains(.command))
          },
          carry: intents.carry, secondary: { point in intents.menu(card.id, point) })
      )
      .overlay {
        if state.menuOpen { CardMenuLayer(card: card, state: state) }
      }
      .focusable()
      .focusEffectDisabled()
      .focused($focused)
      .onChange(of: state.focusRequest) { focused = true }
      .onKeyPress(keys: [.return, .space]) { press in
        activate(
          shift: press.modifiers.contains(.shift), command: press.modifiers.contains(.command))
        return .handled
      }
      .modifier(CardAccessibility(card: card, state: state))
      .modifier(CardGeometrySource(id: card.id, state: state, measure: trackGeometry))
      // Web `.feed-card`: the whole card opens, so the pointer says so.
      .modifier(HandCursor())
  }

  private func activate(shift: Bool, command: Bool) {
    if shift {
      intents.select(card.id, true)
    } else if command {
      intents.select(card.id, false)
    } else {
      intents.open(card.id)
    }
  }

  private static let shape = RoundedRectangle(
    cornerRadius: AppleMetrics.cardRadius, style: .continuous)

  private func surface(faded: Bool, lifted: Bool) -> some View {
    CardFace(
      card: card, state: state, context: context, faded: faded,
      lifted: lifted, selecting: selecting
    )
    .allowsHitTesting(!selecting)
    .modifier(ContentFade(value: card.fingerprint))
    .overlay { focusRing }
  }

  @ViewBuilder private var focusRing: some View {
    if focused, Keyboard.focusVisible {
      Self.shape.inset(by: -AppleMetrics.focusOutset)
        .stroke(AppleColors.accent, lineWidth: AppleMetrics.selectionLineWidth)
        .allowsHitTesting(false)
    }
  }
}

/// Shared appearance for the live tile and its noninteractive transition face.
struct CardFace: View {
  let card: CardModel
  let state: CardState
  let context: CardContext
  let faded: Bool
  var lifted = false
  var selecting = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: AppleMetrics.cardRadius, style: .continuous)
    let border =
      lifted ? AppleColors.lineHover : faded ? AppleColors.lineRead : AppleColors.lineCard
    let selection: Color =
      state.selected ? AppleColors.accent : selecting ? AppleColors.lineHover : .clear
    CardBody(card: card, state: state, context: context)
      .environment(\.cardFaded, faded)
      .environment(\.contentAppearance, context.appearance)
      .environment(\.cardPaddingScale, context.paddingScale)
      .clipShape(shape)
      // Sibling analytic shadows on the rounded-rect background avoid offscreen shadow-of-shadow
      // rasterization on every card while scrolling.
      .background(
        AnalyticRoundedSurface(
          shape: shape, fill: faded ? AppleColors.readCard : AppleColors.card,
          shadow: lifted ? .hover : .card, visible: !faded)
      )
      .overlay(shape.strokeBorder(border, lineWidth: AppleMetrics.lineWidth))
      .overlay {
        if selection != .clear {
          shape.strokeBorder(selection, lineWidth: AppleMetrics.selectionLineWidth)
        }
      }
  }
}

/// VoiceOver: type and title, read state, open as the default action, the menu as a named one.
private struct CardAccessibility: ViewModifier {
  let card: CardModel
  let state: CardState
  @Environment(\.cardIntents) private var intents
  func body(content: Content) -> some View {
    let label =
      card.kind.label + "：" + card.title
      + (state.read ? Copy.text("web.templates.732aa8f1efe5") : "")
    let traits: AccessibilityTraits = state.selected ? [.isButton, .isSelected] : .isButton
    content
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("card-\(card.id)")
      .accessibilityLabel(label)
      .accessibilityAddTraits(traits)
      .accessibilityAction { intents.open(card.id) }
      .accessibilityAction(
        named: Copy.text(state.selected ? "web.app.74966e20df2e" : "web.app.c11330b85234")
      ) {
        intents.select(card.id, false)
      }
      .accessibilityAction(named: Copy.text("web.templates.ee9430845e26")) {
        intents.menu(card.id, nil)
      }
  }
}

/// The card's single pointer decision (Web `click` and `DragManager`). A press shows the press
/// scale. Releasing without moving is a click: ⌘ toggles the selection, ⇧ extends it as a range.
/// Moving 8px, or holding still for 380ms, picks the card up: it joins the selection and follows
/// the pointer until released. Right-click opens the card menu. Buttons inside the card take
/// their own clicks first.
struct CardPointer: ViewModifier {
  let id: String
  @Binding var pressed: Bool
  @Binding var hovered: Bool
  let click: (_ modifiers: NSEvent.ModifierFlags) -> Void
  let carry: CardCarry
  let secondary: (CGPoint) -> Void
  @State private var phase = Phase.idle
  @State private var hold: Task<Void, Never>?
  private enum Phase { case idle, pressing, carrying }

  func body(content: Content) -> some View {
    content
      .onHover { inside in
        hovered = inside
        PointerRouter.shared.hover(id, inside: inside, secondary: secondary)
      }
      .gesture(
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
          .onChanged { value in
            switch phase {
            case .idle:
              phase = .pressing
              pressed = true
              PointerRouter.shared.setActivePress(id) {
                hold?.cancel()
                phase = .idle
                pressed = false
              }
              let start = value.startLocation
              hold = Task {
                try? await Task.sleep(for: .seconds(AppleMetrics.holdToSelect))
                guard !Task.isCancelled, phase == .pressing else { return }
                pickUp(at: start)
              }
            case .pressing:
              let moved = hypot(value.translation.width, value.translation.height)
              if moved > AppleMetrics.dragStartDistance {
                pickUp(at: value.startLocation)
                carry.move(value.location)
              }
            case .carrying:
              carry.move(value.location)
            }
          }
          .onEnded { value in
            hold?.cancel()
            PointerRouter.shared.clearActivePress(id)
            let ended = phase
            phase = .idle
            pressed = false
            switch ended {
            case .pressing: click(NSEvent.modifierFlags)
            case .carrying: carry.end(value.location)
            case .idle: break
            }
          }
      )
      .onDisappear {
        hold?.cancel()
        PointerRouter.shared.clearActivePress(id)
      }
  }

  private func pickUp(at point: CGPoint) {
    hold?.cancel()
    phase = .carrying
    pressed = false
    carry.begin(id, point)
  }
}

/// What picking a card up does. Not observable.
struct CardCarry {
  var begin: @MainActor (String, CGPoint) -> Void = { _, _ in }
  var move: @MainActor (CGPoint) -> Void = { _ in }
  var end: @MainActor (CGPoint) -> Void = { _ in }
}

/// Right-click goes to the card under the pointer. One window-level monitor for every card, plus
/// one shared resign-active handler for whichever card is currently pressed (0 per-card observers).
@MainActor final class PointerRouter {
  static let shared = PointerRouter()
  private var hovered: (id: String, secondary: (CGPoint) -> Void)?
  private var activePress: (id: String, cancel: () -> Void)?
  private var monitor: Any?
  private var resignObserver: NSObjectProtocol?
  var enabled = true

  /// `secondary` gets the pointer in window coordinates, top-left origin.
  func hover(_ id: String, inside: Bool, secondary: @escaping (CGPoint) -> Void) {
    if inside {
      hovered = (id, secondary)
    } else if hovered?.id == id {
      hovered = nil
    }
    install()
  }

  func setActivePress(_ id: String, cancel: @escaping () -> Void) {
    activePress = (id, cancel)
    installResignObserver()
  }

  func clearActivePress(_ id: String) {
    if activePress?.id == id { activePress = nil }
  }

  private func installResignObserver() {
    guard resignObserver == nil else { return }
    resignObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didResignActiveNotification, object: nil, queue: nil
    ) { _ in
      MainActor.assumeIsolated {
        let cancel = PointerRouter.shared.activePress?.cancel
        PointerRouter.shared.activePress = nil
        cancel?()
      }
    }
  }

  private func install() {
    guard monitor == nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { event in
      let location = event.locationInWindow
      let height = event.window?.contentView?.bounds.height ?? 0
      let point = CGPoint(x: location.x, y: height - location.y)
      let handled = MainActor.assumeIsolated {
        guard let router = PointerRouter.shared.hovered, PointerRouter.shared.enabled else {
          return false
        }
        router.secondary(point)
        return true
      }
      return handled ? nil : event
    }
  }
}

/// Keyboard focus rings show only after keyboard input (Web `data-input-modality`).
@MainActor enum Keyboard {
  private(set) static var focusVisible = false
  private static var monitor: Any?
  static func install() {
    guard monitor == nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: [
      .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .mouseMoved, .scrollWheel,
    ]) { event in
      let key = event.type == .keyDown
      MainActor.assumeIsolated {
        if focusVisible != key { focusVisible = key }
      }
      return event
    }
  }
}
