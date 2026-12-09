import AppKit
import SillKit
import SwiftUI

/// The desktop window: the card area under a top bar drawn in the content (the title bar is
/// transparent, only the traffic lights remain), the AI box at the bottom, and the reading overlay
/// over everything. Opening a card adds the overlay; nothing under it lays out again.
struct DesktopView: View {
  @Environment(DesktopInteraction.self) private var interaction
  @Environment(Workspace.self) private var workspace
  @Environment(Feed.self) private var feed
  @Environment(Selection.self) private var selection
  @Environment(Reader.self) private var reader
  @Environment(Chrome.self) private var chrome
  @Environment(Shell.self) private var shell
  @Environment(AIContext.self) private var ai
  @Environment(CardDrag.self) private var drag
  @Environment(CardMenu.self) private var menu
  @Environment(Panels.self) private var panels
  @Environment(NewContent.self) private var newContent
  @State private var scroll: FeedScroll?
  @State private var cardIntents = CardIntents()
  @State private var readerIntents = ReaderIntents()
  @State private var selectionIntents = SelectionIntents()
  @State private var escape: Any?
  @State private var keys: Any?
  @State private var pointer: Any?

  var body: some View {
    GeometryReader { proxy in
      ZStack(alignment: .top) {
        Group {
          AppleColors.canvas.ignoresSafeArea()
          if let scroll {
            DesktopFeedHost(
              windowWidth: proxy.size.width, scroll: scroll, scrollToTop: scrollToTop)
          }
          ScopeMenuDismissBackdrop()
          DesktopTopBar(windowWidth: proxy.size.width, scrollToTop: scrollToTop)
          if let scroll {
            FeedRefreshIndicator(refresh: scroll.refresh)
              .padding(
                .top,
                (AppleMetrics.topBarInset / 2) + (AppleMetrics.space64 - AppleMetrics.hitTarget) / 2
              )
          }
          DesktopBottomRail(windowSize: proxy.size, selectionIntents: selectionIntents)
          NewHint { showNew() }
          ScopeMenuOverlay()
          HashListOverlay()
        }
        .modifier(DesktopBackdropGate())
        ReaderOverlayHost()
        PanelOverlay()
        // Over an open detail too (Web moves `#toast` into the dialog).
        ToastOverlay()
      }
      .environment(\.imageViewport, CGRect(origin: .zero, size: proxy.size))
      .onGeometryChange(for: CGSize.self) {
        $0.size
      } action: {
        reader.viewport = CGRect(origin: .zero, size: $0)
      }
      .ignoresSafeArea(edges: .top)
    }
    .coordinateSpace(name: "card-workspace")
    .environment(
      \.openURL,
      OpenURLAction { url in
        _ = ExternalLink.open(url, workspace: workspace)
        return .handled
      }
    )
    .environment(\.cardIntents, cardIntents)
    // The feed, the card's transition face and the detail all list the same related cards.
    .environment(\.relatedCards, { [workspace] id in workspace.model(id) })
    .environment(\.readerIntents, readerIntents)
    .background(DesktopObservers(scroll: scroll))
    .onAppear { connect() }
    .onDisappear {
      if let escape { NSEvent.removeMonitor(escape) }
      if let keys { NSEvent.removeMonitor(keys) }
      if let pointer { NSEvent.removeMonitor(pointer) }
      escape = nil
      keys = nil
      pointer = nil
    }
    .task { await poll() }
    .task { await tick() }
  }

  /// Changes made elsewhere (an external assistant, the CLI) arrive every 5s while the window is
  /// in front and nothing is waiting to be written.
  private func poll() async {
    while !Task.isCancelled {
      try? await Task.sleep(for: .seconds(5))
      if NSApp.isActive, workspace.queue.idle { workspace.refresh(quiet: true) }
    }
  }

  /// Web `tick`: due reminders are checked every second.
  private func tick() async {
    while !Task.isCancelled {
      newContent.check(workspace)
      try? await Task.sleep(for: .seconds(1))
    }
  }

  /// Web `showNew`: back to the top, waiting cards and due reminders return to the desk.
  private func showNew() {
    let ids = newContent.reminders
    let cards = feed.waiting.count
    guard !drag.active, !ids.isEmpty || cards > 0 else { return }
    feed.showWaiting()
    if !ids.isEmpty {
      workspace.showReminders(ids) { [feed, newContent, workspace] in
        feed.refreshMembership()
        newContent.check(workspace)
      }
    }
    AccessibilityNotification.Announcement(
      Copy.text("web.app.fa2c54768fda") + "\(cards)" + Copy.text("web.app.f9c6ab19b7d4")
        + "\(ids.count)" + Copy.text("web.app.904aa82438d8")
    ).post()
  }

  private func scrollToTop() {
    feed.scrollToTop()
  }

  // MARK: Wiring

  /// Esc, nearest first: a carried pile drops back, then an open card menu closes, then the
  /// selection ends. The reader and the search field handle their own Esc.
  private func installEscape() {
    guard escape == nil else { return }
    let menu = menu
    let selection = selection
    let shell = shell
    let workspace = workspace
    let interaction = interaction
    let ai = ai
    escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      guard event.keyCode == 53, event.window === NSApp.mainWindow,
        event.window?.attachedSheet == nil
      else { return event }
      let typing = event.window?.firstResponder is NSText
      let handled = MainActor.assumeIsolated {
        let menuOrigin = menu.id
        if interaction.dismiss() {
          if let menuOrigin { workspace.state(menuOrigin).requestFocus() }
          return true
        }
        guard !shell.searchFocused else { return false }
        if ai.escape() { return true }
        if selection.active, !typing {
          selection.clear()
        } else {
          return false
        }
        return true
      }
      return handled ? nil : event
    }
  }

  /// Web `key` and `paste` on the desk, only when nothing takes typing and no panel or reader is
  /// open. Single-key shortcuts: R refreshes, T returns to the top.
  private func installKeys() {
    guard keys == nil else { return }
    let workspace = workspace
    let feed = feed
    let shell = shell
    let interaction = interaction
    let chrome = chrome
    // Read when T is pressed: the feed's scroll is created in `connect`.
    let view = self
    keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      guard event.window === NSApp.mainWindow, event.window?.attachedSheet == nil else {
        return event
      }
      let typing = event.window?.firstResponder is NSText
      if event.keyCode == 48 { chrome.show() }
      let flags = event.modifierFlags.intersection([.command, .control, .option])
      let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
      let handled = MainActor.assumeIsolated {
        guard !typing, interaction.layer == .home, !shell.searchFocused else {
          return false
        }
        guard flags.isEmpty, workspace.preferences.singleKeyShortcuts else { return false }
        switch key {
        case "r": feed.requestRefresh()
        case "t":
          chrome.show()
          view.scrollToTop()
        default: return false
        }
        return true
      }
      return handled ? nil : event
    }
  }

  /// Web blur: a click anywhere outside the focused search field or AI box ends its focus. The
  /// click still reaches what it landed on; the query, the token and the draft stay.
  private func installPointer() {
    guard pointer == nil else { return }
    let shell = shell
    let ai = ai
    let drag = drag
    pointer = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    ) { event in
      guard let window = event.window, window === NSApp.mainWindow,
        let height = window.contentView?.bounds.height
      else { return event }
      let point = CGPoint(x: event.locationInWindow.x, y: height - event.locationInWindow.y)
      MainActor.assumeIsolated {
        if shell.searchFocused, !shell.searchFrame.contains(point), !shell.hashFrame.contains(point)
        {
          shell.blurSearch()
        }
        // `drag.target` is the AI box's frame, kept by the box itself.
        if ai.focused, !drag.target.contains(point) { ai.blur() }
        // A click on the feed folds the panel back to one line; the full view stays.
        if ai.height == .panel, !drag.active, !drag.target.contains(point) { ai.event(.outside) }
      }
      return event
    }
  }

  private func connect() {
    reader.onShown = { [chrome] shown in chrome.yield(to: shown) }
    if scroll == nil {
      let next = FeedScroll(chrome: chrome)
      next.didScroll = { [weak feed] in feed?.recordScroll($0) }
      next.nearEnd = { [weak feed] in
        guard let feed, feed.scrollRequest == nil else { return }
        feed.loadMore()
      }
      next.refreshAllowed = { [weak interaction] in interaction?.canScrollFeed == true }
      next.refresh.request = { [weak workspace, weak feed] done in
        guard let workspace else {
          done(false)
          return
        }
        workspace.refresh(quiet: true) { success in
          if success { feed?.refreshMembership(reorder: true) }
          done(success)
        }
      }
      scroll = next
      next.moving.onChange = { active in PointerRouter.shared.setScrolling(active) }
      reader.feedOriginProvider = { [weak next] in next?.contentOriginInWindow() }
      feed.requestRefresh = { [weak next] in next?.refresh.refresh() }
      let workspaceRef = workspace
      let readerRef = reader
      let feedRef = feed
      let menuRef = menu
      let dragRef = drag
      PointerRouter.shared.connectFeed(
        hitTest: { [weak next] window, location in
          guard let next else { return nil }
          let kinds = TopBar.showsKinds(feedRef) ? AppleMetrics.space32 + AppleMetrics.space2 : 0
          let topExclusion = (AppleMetrics.topBarInset / 2) + AppleMetrics.space64 + kinds
          guard
            let contentPoint = next.contentPoint(
              fromWindow: location, in: window, topExclusion: topExclusion,
              bottomExclusion: dragRef.target)
          else { return nil }
          for id in feedRef.cardOrder {
            if let frame = readerRef.cardFrames[id], frame.contains(contentPoint) { return id }
          }
          return nil
        },
        setHovered: { id, inside in
          let state = workspaceRef.state(id)
          if state.hovered != inside { state.hovered = inside }
        },
        secondary: { id, point in menuRef.toggle(id, at: point) }
      )
    }
    let workspace = workspace
    let reader = reader
    let selection = selection
    cardIntents.open = { id in
      if selection.active {
        selection.toggle(id)
      } else {
        reader.open(id)
      }
    }
    let ai = ai
    cardIntents.select = { [weak feed] id, range in
      guard ai.height != .full else { return }
      selection.select(id, range: range, order: feed?.cardOrder ?? [])
    }
    let drag = drag
    cardIntents.carry = CardCarry(
      begin: { id, point in
        let hadSelection = selection.active
        selection.select(id, add: true)
        drag.begin(selection.ids, at: point, hadSelection: hadSelection)
      },
      move: { point in drag.move(to: point) },
      end: { point in
        let moved = drag.moved
        let hadSelection = drag.hadSelection
        guard let ids = drag.end(at: point) else {
          // Dropping a single dragged card outside the AI box returns cleanly to browsing.
          if moved && !hadSelection { selection.clear() }
          return
        }
        ai.add(ids, handoff: true)
        selection.clear()
      })
    let menu = menu
    let panels = panels
    cardIntents.edit = { ids in if !ids.isEmpty { panels.open(.editor(ids)) } }
    cardIntents.menu = { id, point in menu.toggle(id, at: point) }
    cardIntents.bookmark = { id in workspace.toggleBookmark(id) }
    cardIntents.later = { id in workspace.toggleLater(id) }
    cardIntents.toggleRead = { id in workspace.toggleRead(id) }
    selectionIntents.bookmark = {
      workspace.mark(selection.ids, .bookmarked, value: !selection.allBookmarked)
    }
    selectionIntents.later = {
      workspace.mark(selection.ids, .later, value: !selection.allLater)
    }
    selectionIntents.tag = {
      cardIntents.edit(selection.ids)
    }
    selectionIntents.toAI = {
      ai.add(selection.ids, handoff: true)
      selection.clear()
      ai.requestFocus()
    }
    selectionIntents.cancel = { selection.clear() }
    installEscape()
    installKeys()
    installPointer()
    cardIntents.toggleTask = { id, task in workspace.toggleTask(id, task: task) }
    let reminder: @MainActor (String, Workspace.ReminderAction) -> Void = { id, action in
      guard workspace.changeReminder(id, action) != nil else { return }
      selection.set(selection.ids.filter { $0 != id })
      if action == .snooze || action == .dismiss { reader.closeAll() }
      if !reader.presented { feed.refreshMembership() }
    }
    cardIntents.reminder = reminder
    cardIntents.join = { id in
      if let url = workspace.model(id)?.meeting?.url {
        ExternalLink.open(url, workspace: workspace)
      }
    }
    cardIntents.openStack = { [weak feed] key in
      withAnimation(Motion.layout) { feed?.openStack(key) }
    }
    cardIntents.closeStack = { [weak feed] key in
      withAnimation(Motion.layout) { feed?.closeStack(key) }
    }
    readerIntents.perform = { kind, id in
      switch kind {
      case .bookmark: workspace.toggleBookmark(id)
      case .later: workspace.toggleLater(id)
      case .snooze: reminder(id, .snooze)
      case .restoreReminder: reminder(id, .restore)
      case .dismiss: reminder(id, .dismiss)
      case .open, .reply:
        guard let card = workspace.model(id), let url = card.url else { return }
        // Web `external`: an opened source counts as read.
        if ExternalLink.open(url, workspace: workspace), card.kind.readable,
          !workspace.state(id).read
        {
          workspace.setRead(id, true)
        }
      case .join:
        if let url = workspace.model(id)?.meeting?.url {
          ExternalLink.open(url, workspace: workspace)
        }
      case .tag: panels.open(.editor([id]))
      }
    }
    reader.onClosed = { origin in
      feed.refreshMembership()
      guard let origin, feed.cardOrder.contains(origin), Keyboard.focusVisible else { return }
      workspace.state(origin).requestFocus()
    }
  }
}

/// Isolates feed & top bar geometry from shell, reader, drag, selection and AI state changes.
private struct DesktopFeedHost: View {
  let windowWidth: CGFloat
  let scroll: FeedScroll
  let scrollToTop: () -> Void
  @Environment(Workspace.self) private var workspace
  @Environment(Feed.self) private var feed

  var body: some View {
    let width = ColumnGeometry.feedWidth(window: windowWidth)
    let geometry = ColumnGeometry(width: width, preferences: workspace.preferences)
    FeedView(
      geometry: geometry, scroll: scroll,
      topInset: feedTopInset,
      horizontalInset: (windowWidth - width) / 2
    )
  }

  private var feedTopInset: CGFloat {
    let gap = AppleMetrics.topBarInset / 2
    let kinds = TopBar.showsKinds(feed) ? AppleMetrics.space32 + AppleMetrics.space2 : 0
    return gap + AppleMetrics.space64 + kinds + gap
  }
}

private struct DesktopTopBar: View {
  let windowWidth: CGFloat
  let scrollToTop: () -> Void
  @Environment(Workspace.self) private var workspace
  @Environment(Shell.self) private var shell

  var body: some View {
    let width = ColumnGeometry.feedWidth(window: windowWidth)
    let geometry = ColumnGeometry(width: width, preferences: workspace.preferences)
    let edge = (windowWidth - width) / 2 + geometry.inset
    TopBar(edge: edge, menu: shell.menu, scrollToTop: scrollToTop)
  }
}

/// Gates GPU compositing (and VoiceOver visibility) of the underlying desktop while an overlay
/// covers the window. Modal backdrops (`ReaderBackdrop` / `PanelOverlay`) already block clicks, so
/// avoiding `.allowsHitTesting` / non-VoiceOver `.accessibilityHidden` flips eliminates 15–40ms
/// synchronous focus/accessibility tree walks across every feed card on open and close.
private struct DesktopBackdropGate: ViewModifier {
  @Environment(Reader.self) private var reader
  @Environment(Panels.self) private var panels

  func body(content: Content) -> some View {
    let blocked = reader.shown || panels.kind != nil
    let hideForVoiceOver = blocked && NSWorkspace.shared.isVoiceOverEnabled
    content
      .accessibilityHidden(hideForVoiceOver)
      .opacity(reader.coversWindow ? 0 : 1)
  }
}

private struct ScopeMenuDismissBackdrop: View {
  @Environment(Shell.self) private var shell
  var body: some View {
    if shell.menu.open && !shell.menu.closing {
      Color.clear.contentShape(Rectangle())
        .onTapGesture { shell.menu.close() }
        .padding(.top, (AppleMetrics.topBarInset / 2) + AppleMetrics.space64)
        .accessibilityHidden(true)
    }
  }
}

private struct ScopeMenuOverlay: View {
  @Environment(Shell.self) private var shell
  var body: some View {
    ScopeMenu(menu: shell.menu)
      .padding(.leading, max(0, shell.menu.anchor - AppleMetrics.space6))
      .padding(
        .top,
        (AppleMetrics.topBarInset / 2) + (AppleMetrics.space64 + AppleMetrics.hitTarget) / 2
          + AppleMetrics.space8
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

private struct HashListOverlay: View {
  @Environment(Shell.self) private var shell
  var body: some View {
    HashList()
      .padding(.leading, shell.searchFrame.minX)
      .padding(.top, shell.searchFrame.maxY + AppleMetrics.space8)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

private struct DesktopBottomRail: View {
  let windowSize: CGSize
  let selectionIntents: SelectionIntents
  @Environment(Workspace.self) private var workspace
  @Environment(AIContext.self) private var ai
  @Environment(CardDrag.self) private var drag
  @Environment(Selection.self) private var selection
  @State private var dockShown = true
  @State private var selectionShown = false

  private var carrying: Bool { drag.active && drag.moved }
  private var barShown: Bool { selection.active && !carrying }
  private var dockVisible: Bool { carrying || dockShown }

  var body: some View {
    ZStack(alignment: .bottom) {
      ZStack(alignment: .bottom) {
        AIDock(window: windowSize)
          .opacity(dockVisible ? 1 : 0)
          .allowsHitTesting(dockVisible)
        if selectionShown {
          SelectionBar(intents: selectionIntents)
            .transition(.opacity.combined(with: .offset(y: AppleMetrics.motionBarTravel)))
        }
      }
      .padding(.horizontal, AppleMetrics.railEdge)
      // An open card owns the desktop: the AI box steps aside with the top bar.
      // The full view stays under an open card; the one line and the panel step aside.
      .modifier(RailTuck(carrying: carrying, held: ai.height == .full))
      .frame(maxHeight: .infinity, alignment: .bottom)
      // The full view sits in the middle: half of `aiFullInset` above and below.
      .padding(.bottom, ai.height == .full ? AppleMetrics.aiFullInset / 2 : AppleMetrics.railEdge)
      // The pile shrinks away when it is let go, onto the AI box or anywhere else.
      ZStack {
        if carrying {
          let width = ColumnGeometry.feedWidth(window: windowSize.width)
          let geometry = ColumnGeometry(width: width, preferences: workspace.preferences)
          DragPile(cardWidth: geometry.columnWidth)
            .transition(.opacity.combined(with: .scale(scale: AppleMetrics.motionMenuScale)))
        }
      }
      .animation(Motion.fast, value: carrying)
    }
    .onChange(of: barShown, initial: true) { _, selecting in
      withAnimation(Motion.fast) {
        dockShown = !selecting
        selectionShown = selecting
      }
    }
  }
}

private struct ReaderOverlayHost: View {
  @Environment(Panels.self) private var panels
  var body: some View {
    ReaderOverlay().disabled(panels.kind != nil)
  }
}

private struct ToastOverlay: View {
  @Environment(CardDrag.self) private var drag
  var body: some View {
    Toast(hidden: drag.active)
  }
}

/// Hosts window-level `.onChange` observers off `DesktopView.body` so state flips never rebuild
/// the feed or masonry layout.
private struct DesktopObservers: View {
  let scroll: FeedScroll?
  @Environment(DesktopInteraction.self) private var interaction
  @Environment(Workspace.self) private var workspace
  @Environment(Feed.self) private var feed
  @Environment(Selection.self) private var selection
  @Environment(Reader.self) private var reader
  @Environment(Chrome.self) private var chrome
  @Environment(Shell.self) private var shell
  @Environment(AIContext.self) private var ai
  @Environment(CardDrag.self) private var drag
  @Environment(CardMenu.self) private var menu
  @Environment(Panels.self) private var panels

  var body: some View {
    Color.clear
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .onChange(of: shell.searchFocused) { _, focused in
        if focused {
          shell.menu.close()
          menu.close()
        }
        pinChrome()
      }
      .onChange(of: interaction.layer) { _, layer in
        PointerRouter.shared.enabled = layer == .home || layer == .drag
        if layer != .home { scroll?.refresh.cancel() }
      }
      .onChange(of: shell.menu.open) { _, open in
        if open { shell.blurSearch() }
        pinChrome()
      }
      .onChange(of: drag.active) { pinChrome() }
      .onChange(of: ai.height) { pinChrome() }
      .onChange(of: ai.focused) { pinChrome() }
      // Selecting folds the AI panel so the bar can take the rail; carrying a card does not.
      .onChange(of: selection.active) { _, active in
        if active, !drag.active { ai.event(.select) }
      }
      .onChange(of: workspace.preferences) { _, value in feed.preferencesChanged(value) }
      .onChange(of: workspace.catalogVersion) {
        selection.prune()
        reader.prune()
        ai.prune { workspace.model($0) != nil }
        #if DEBUG
          if AIPreview.enabled, ai.sessions.isEmpty, !workspace.cards.isEmpty {
            ai.load(AIPreview.sessions(workspace.cards))
          }
        #endif
      }
      .onChange(of: reader.presented) { _, open in
        if open {
          // An open card folds the AI panel to one line; the full view stays under the card.
          ai.event(.detail)
          menu.close()
          shell.menu.close()
        }
      }
      .onChange(of: panels.kind) { _, kind in
        if kind != nil {
          menu.close()
          shell.menu.close()
        }
      }
  }

  private func pinChrome() {
    chrome.pinned =
      shell.searchFocused || shell.menu.open || drag.active || ai.focused || ai.height != .line
  }
}
