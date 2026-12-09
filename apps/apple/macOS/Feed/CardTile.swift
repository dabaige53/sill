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
  @State private var pressed = false
  @FocusState private var focused: Bool

  var body: some View {
    let faded = cardFaded(card, state, context)
    // Web `.tools-open`: a card with its menu open neither lifts nor presses.
    let lifted = (state.hovered || focused) && !state.menuOpen
    surface(faded: faded, lifted: lifted)
      .contentShape(Self.shape)
      .scaleEffect(pressed && !state.menuOpen ? AppleMetrics.motionPressScale : 1)
      .animation(Motion.press, value: pressed)
      .animation(Motion.hover, value: lifted)
      .animation(Motion.read, value: faded)
      .modifier(
        CardPointer(
          id: card.id, pressed: $pressed,
          click: { modifiers in
            activate(shift: modifiers.contains(.shift), command: modifiers.contains(.command))
          },
          carry: intents.carry)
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
      // Render card text, icons, and covers via Metal RenderBox (`RBLayer`) rather than per-Text
      // CPU `CGDrawingLayer` bitmaps, eliminating 100–200ms scroll-time glyph rasterization stalls.
      // Kept inside the border and sibling analytic shadow so hover transitions never re-rasterize.
      .drawingGroup()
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
  let click: (_ modifiers: NSEvent.ModifierFlags) -> Void
  let carry: CardCarry
  @State private var phase = Phase.idle
  @State private var hold: Task<Void, Never>?
  private enum Phase { case idle, pressing, carrying }

  func body(content: Content) -> some View {
    content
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

/// Single window-level pointer router for the entire feed: handles card hover, hand cursor,
/// right-click menus, and press cancellation with zero per-card `.onHover` or `.pointerStyle`
/// tracking regions.
@MainActor final class PointerRouter {
  static let shared = PointerRouter()
  private var hoveredID: String?
  private var cursorPushed = false
  private var scrolling = false
  private var activePress: (id: String, cancel: () -> Void)?
  private var rightClickMonitor: Any?
  private var moveMonitor: Any?
  private var resignObserver: NSObjectProtocol?
  private var resignKeyObserver: NSObjectProtocol?

  private var hitTestCard: ((NSWindow, NSPoint) -> String?)?
  private var setCardHovered: ((String, Bool) -> Void)?
  private var openSecondaryMenu: ((String, CGPoint) -> Void)?

  var enabled = true {
    didSet {
      if !enabled {
        clearHover()
      } else if oldValue != enabled {
        refreshHoverFromCurrentMouse()
      }
    }
  }

  /// Connects the active feed's spatial hit-tester (O(N) rect checks on cached `MasonryLayout`
  /// frames) so hover and hand cursor require zero SwiftUI `HoverResponder`s.
  func connectFeed(
    hitTest: @escaping (NSWindow, NSPoint) -> String?,
    setHovered: @escaping (String, Bool) -> Void,
    secondary: @escaping (String, CGPoint) -> Void
  ) {
    clearHover()
    hitTestCard = hitTest
    setCardHovered = setHovered
    openSecondaryMenu = secondary
    installMonitors()
  }

  func setScrolling(_ active: Bool) {
    guard scrolling != active else { return }
    scrolling = active
    if active {
      clearHover()
    } else {
      refreshHoverFromCurrentMouse()
    }
  }

  func clearHover() {
    if let id = hoveredID {
      hoveredID = nil
      setCardHovered?(id, false)
    }
    setHandCursor(false)
  }

  func refreshHoverFromCurrentMouse() {
    guard enabled, !scrolling, let window = NSApp?.keyWindow, window.attachedSheet == nil else {
      clearHover()
      return
    }
    let point = window.convertPoint(fromScreen: NSEvent.mouseLocation)
    updateHover(in: window, at: point)
  }

  private func updateHover(in window: NSWindow, at locationInWindow: NSPoint) {
    guard enabled, !scrolling, window.attachedSheet == nil else {
      clearHover()
      return
    }
    let next = hitTestCard?(window, locationInWindow)
    if next != hoveredID {
      if let old = hoveredID { setCardHovered?(old, false) }
      hoveredID = next
      if let next { setCardHovered?(next, true) }
    }
    setHandCursor(next != nil)
  }

  private func setHandCursor(_ active: Bool) {
    guard cursorPushed != active else { return }
    if active {
      NSCursor.pointingHand.push()
    } else {
      NSCursor.pop()
    }
    cursorPushed = active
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
        PointerRouter.shared.clearHover()
      }
    }
    resignKeyObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didResignKeyNotification, object: nil, queue: nil
    ) { _ in
      MainActor.assumeIsolated {
        PointerRouter.shared.clearHover()
      }
    }
  }

  private func installMonitors() {
    installResignObserver()
    if rightClickMonitor == nil {
      rightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { event in
        let location = event.locationInWindow
        let window = event.window
        let height = window?.contentView?.bounds.height ?? 0
        let point = CGPoint(x: location.x, y: height - location.y)
        let handled = MainActor.assumeIsolated {
          let router = PointerRouter.shared
          guard router.enabled else { return false }
          let id = router.hoveredID ?? window.flatMap { router.hitTestCard?($0, location) }
          guard let id, let open = router.openSecondaryMenu else { return false }
          open(id, point)
          return true
        }
        return handled ? nil : event
      }
    }
    if moveMonitor == nil {
      moveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseExited]) {
        event in
        let type = event.type
        let location = event.locationInWindow
        let window = event.window
        MainActor.assumeIsolated {
          let router = PointerRouter.shared
          if type == .mouseExited {
            router.clearHover()
          } else if let window, window === NSApp?.keyWindow {
            router.updateHover(in: window, at: location)
          }
        }
        return event
      }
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
