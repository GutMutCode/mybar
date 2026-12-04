import AppKit
import SwiftUI

// MARK: - Bar window (one per screen)

final class BarContext: ObservableObject {
  let screen: NSScreen
  let uuid: String?
  let id: String
  weak var window: NSWindow?

  init(screen: NSScreen) {
    self.screen = screen
    self.uuid = screen.displayUUID
    self.id = uuid ?? "\(screen.displayID)"
  }
}

extension NSScreen {
  var displayID: CGDirectDisplayID {
    (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
  }

  /// Same format as yabai's display "uuid".
  var displayUUID: String? {
    guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return nil }
    return CFUUIDCreateString(nil, uuid) as String?
  }
}

final class BarPanel: NSPanel {
  init(screen: NSScreen) {
    let f = screen.frame
    let rect = NSRect(x: f.minX, y: f.maxY - Theme.barHeight, width: f.width, height: Theme.barHeight)
    super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    isFloatingPanel = true
    level = .statusBar // above the native menu bar
    collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    backgroundColor = .clear
    isOpaque = false
    hasShadow = false
    hidesOnDeactivate = false
    isMovable = false
    acceptsMouseMovedEvents = true
    isReleasedWhenClosed = false
    animationBehavior = .none
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

final class BarController {
  let ctx: BarContext
  let panel: BarPanel

  init(screen: NSScreen) {
    ctx = BarContext(screen: screen)
    panel = BarPanel(screen: screen)
    let host = FirstMouseHostingView(rootView: BarView().environmentObject(ctx))
    host.sizingOptions = []
    panel.contentView = host
    ctx.window = panel
    panel.orderFrontRegardless()
  }

  func close() { panel.orderOut(nil) }
}

// MARK: - Popups

/// How a popup opens and closes. Switchable from the Apple menu (stored in user defaults).
enum PopupStyle: String, CaseIterable {
  /// Grows out of the clicked item, just under the bar.
  case grow
  /// Starts as the clicked item's capsule and stretches into the card ("dynamic island").
  case island

  static let defaultsKey = "popupStyle"
  static var current: PopupStyle {
    PopupStyle(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .island
  }

  var title: String { self == .grow ? "Grow" : "Island" }
}

struct PopupEntry {
  let id: String
  /// The clicked bar item, in canvas coordinates (top-left origin).
  let item: CGRect
  let content: AnyView
  var anchorX: CGFloat { item.midX }
}

final class PopupState: ObservableObject {
  @Published var entry: PopupEntry?
  /// Drives geometry (spring).
  @Published var visible = false
  /// Drives the island card's opacity, animated separately from its geometry.
  @Published var shown = false
  /// Size of the visible card; animated when the content changes.
  @Published var size: CGSize = .zero
  var canvasWidth: CGFloat = 0
  /// Distance from the canvas top to the card's top edge (just under the bar).
  var cardTop: CGFloat = 0
  var style: PopupStyle = .grow
}

/// One transparent canvas hanging under the bar. The popup card is drawn and moved inside it by
/// SwiftUI, so switching between popups can glide instead of closing and reopening a window.
/// Fully transparent areas let clicks through to the windows below.
final class PopupPanel: NSPanel {
  let screenFrame: NSRect

  init(screen: NSScreen) {
    screenFrame = screen.frame
    let rect = screen.frame
    super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    isFloatingPanel = true
    level = .popUpMenu
    collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
    backgroundColor = .clear
    isOpaque = false
    hasShadow = false
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    animationBehavior = .none
  }

  override var canBecomeKey: Bool { true }
}

final class PopupManager {
  static let shared = PopupManager()

  private var panel: PopupPanel?
  private var state: PopupState?
  private(set) var currentID: String?
  private var monitors: [Any] = []
  private var lastClosed: (id: String, at: Date)?
  /// When the last popup closed (used to avoid unfolding the status island right after a click).
  var lastCloseDate: Date { lastClosed?.at ?? .distantPast }
  private var pendingClose: DispatchWorkItem?

  static let morph = Animation.spring(response: 0.36, dampingFraction: 0.84)

  /// - item: the clicked bar item's frame in screen coordinates.
  /// - top: screen y of the card's top edge.
  func toggle<C: View>(id: String, item: NSRect, top: CGFloat, screen: NSScreen, content: () -> C) {
    let f = screen.frame
    let itemRect = CGRect(x: item.minX - f.minX, y: f.maxY - item.maxY, width: item.width, height: item.height)
    pendingClose?.cancel()
    pendingClose = nil
    if currentID == id { close(); return }
    // The mouse-down that closed this popup is followed by the button's own action — don't reopen.
    if let last = lastClosed, last.id == id, Date().timeIntervalSince(last.at) < 0.4 { return }

    // Another popup is open on the same screen: morph it into the new one.
    if let panel, let state, panel.screenFrame == screen.frame {
      let entry = PopupEntry(id: id, item: itemRect, content: AnyView(content()))
      withAnimation(Self.morph) { state.entry = entry }
      currentID = id
      return
    }

    close(animated: false)
    let state = PopupState()
    state.canvasWidth = f.width
    state.cardTop = f.maxY - top
    state.style = .current
    state.entry = PopupEntry(id: id, item: itemRect, content: AnyView(content()))
    let panel = PopupPanel(screen: screen)
    let host = FirstMouseHostingView(rootView: PopupCanvas(state: state))
    host.sizingOptions = []
    panel.contentView = host
    panel.orderFrontRegardless()
    panel.makeKey()

    self.panel = panel
    self.state = state
    currentID = id
    installMonitors()
  }

  func close(animated: Bool = true) {
    pendingClose?.cancel()
    pendingClose = nil
    guard let panel, let state else { return }
    if let id = currentID { lastClosed = (id, Date()) }
    removeMonitors()
    currentID = nil
    self.panel = nil
    self.state = nil
    if animated {
      let island = state.style == .island
      withAnimation(island ? .spring(response: 0.3, dampingFraction: 0.92) : .easeIn(duration: 0.13)) {
        state.visible = false
      }
      // Fade out as the card arrives at its item, so it melts into the button instead of popping.
      withAnimation(.easeIn(duration: 0.15).delay(0.04)) { state.shown = false }
      DispatchQueue.main.asyncAfter(deadline: .now() + (island ? 0.32 : 0.15)) { panel.orderOut(nil) }
    } else {
      panel.orderOut(nil)
    }
  }

  /// The open popup's item moved (e.g. the status island folded): keep the card attached to it.
  func itemMoved(id: String, item: NSRect, screen: NSScreen) {
    guard id == currentID, let state, var entry = state.entry, entry.id == id else { return }
    let f = screen.frame
    let rect = CGRect(x: item.minX - f.minX, y: f.maxY - item.maxY, width: item.width, height: item.height)
    guard rect != entry.item else { return }
    entry = PopupEntry(id: entry.id, item: rect, content: entry.content)
    withAnimation(Theme.spring) { state.entry = entry }
  }

  private func installMonitors() {
    removeMonitors()
    // Clicks in other apps close at once.
    if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
      self?.close()
    }) { monitors.append(m) }
    // Clicks in our own bars: wait for the button action, which may switch to another popup
    // instead (toggle cancels this pending close).
    if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp], handler: { [weak self] e in
      guard let self, e.window !== self.panel else { return e }
      let work = DispatchWorkItem { [weak self] in self?.close() }
      self.pendingClose?.cancel()
      self.pendingClose = work
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
      return e
    }) { monitors.append(m) }
    if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
      if e.keyCode == 53 { self?.close(); return nil } // Esc
      return e
    }) { monitors.append(m) }
  }

  private func removeMonitors() {
    monitors.forEach(NSEvent.removeMonitor)
    monitors.removeAll()
  }
}

private struct PopupSizeKey: PreferenceKey {
  static var defaultValue: [String: CGSize] = [:]
  static func reduce(value: inout [String: CGSize], nextValue: () -> [String: CGSize]) {
    value.merge(nextValue()) { $1 }
  }
}

/// Draws the frosted popup card inside the canvas.
/// - Opens by growing out of the clicked item (scale anchor follows the item, even when the card
///   is pushed sideways by the screen edge).
/// - Switching items slides and resizes the same card while the contents cross-fade.
struct PopupCanvas: View {
  @ObservedObject var state: PopupState
  private let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

  var body: some View {
    ZStack(alignment: .topLeading) {
      Color.clear
      if let entry = state.entry {
        card(entry)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .environment(\.colorScheme, .dark)
    .onPreferenceChange(PopupSizeKey.self) { sizes in
      guard let id = state.entry?.id, let size = sizes[id], size != state.size else { return }
      if state.size == .zero || !state.visible {
        // First measurement: place without animating, then play the opening spring.
        state.size = size
        DispatchQueue.main.async {
          withAnimation(.spring(response: 0.34, dampingFraction: 0.74)) { state.visible = true }
          withAnimation(.easeOut(duration: 0.14)) { state.shown = true }
        }
      } else {
        withAnimation(PopupManager.morph) { state.size = size }
      }
    }
  }

  private func card(_ entry: PopupEntry) -> some View {
    let size = state.size
    let x = min(max(entry.anchorX - size.width / 2, 6), state.canvasWidth - 6 - size.width)
    let island = state.style == .island
    let open = state.visible
    // Where the item sits along the card's top edge (0…1): the card grows out of that point.
    let anchor = UnitPoint(x: size.width > 0 ? min(max((entry.anchorX - x) / size.width, 0), 1) : 0.5, y: 0)

    // Island style: closed = exactly the clicked item's capsule; open = the card.
    let frame = island && !open
      ? entry.item
      : CGRect(x: x, y: state.cardTop, width: size.width, height: size.height)
    let shape = RoundedRectangle(cornerRadius: island && !open ? entry.item.height / 2 : 16, style: .continuous)

    return ZStack(alignment: .topLeading) {
      entry.content
        .padding(12)
        .frame(minWidth: 220, alignment: .leading)
        .fixedSize()
        .background(GeometryReader { g in
          Color.clear.preference(key: PopupSizeKey.self, value: [entry.id: g.size])
        })
        .id(entry.id)
        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.06)),
                                removal: .opacity.animation(.easeIn(duration: 0.1))))
        // In island style the contents appear once the capsule has mostly stretched open.
        .opacity(island ? (open ? 1 : 0) : 1)
        .animation(island ? (open ? .easeOut(duration: 0.18).delay(0.12) : .easeIn(duration: 0.08)) : nil, value: open)
    }
    .frame(width: frame.width, height: frame.height, alignment: .topLeading)
    .clipShape(shape)
    .background(VisualEffect(material: .hudWindow).clipShape(shape))
    .background(shape.fill(Theme.bar.opacity(0.55)))
    .overlay(shape.strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
    .shadow(color: .black.opacity(open ? 0.4 : 0), radius: 14, y: 8)
    .scaleEffect(island || open ? 1 : 0.6, anchor: anchor)
    .opacity(island ? (state.shown ? 1 : 0) : (open ? 1 : 0))
    .offset(x: frame.minX, y: frame.minY + (island || open ? 0 : -6))
  }
}

// MARK: - Popup content helpers

struct PopupHeader: View {
  let symbol: String
  let title: String
  var subtitle: String? = nil
  var tint: Color = Theme.accent

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: symbol)
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(tint)
        .frame(width: 32, height: 32)
        .background(Circle().fill(tint.opacity(0.16)))
      VStack(alignment: .leading, spacing: 1) {
        Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
        if let subtitle {
          Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.dim)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.bottom, 4)
  }
}

struct PopupSection: View {
  let title: String
  var body: some View {
    Text(title.uppercased())
      .font(.system(size: 9.5, weight: .bold))
      .tracking(0.6)
      .foregroundStyle(Theme.dim)
      .padding(.horizontal, 8)
      .padding(.top, 6)
  }
}

struct PopupRow<Trailing: View>: View {
  let symbol: String?
  let title: String
  var selected = false
  let action: () -> Void
  @ViewBuilder var trailing: Trailing

  @State private var hovering = false

  var body: some View {
    HStack(spacing: 8) {
      if let symbol {
        Image(systemName: symbol)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(selected ? Theme.accent : Theme.text)
          .frame(width: 18)
      }
      Text(title).lineLimit(1)
      Spacer(minLength: 14)
      trailing
      if selected {
        Image(systemName: "checkmark")
          .font(.system(size: 10, weight: .bold))
          .foregroundStyle(Theme.accent)
          .transition(.scale.combined(with: .opacity))
      }
    }
    .font(.system(size: 12, weight: .medium))
    .foregroundStyle(Theme.text)
    .padding(.horizontal, 8)
    .frame(height: 28)
    .background(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(Color.white.opacity(hovering ? 0.09 : 0))
    )
    .contentShape(Rectangle())
    .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
    .onTapGesture(perform: action)
  }
}

extension PopupRow where Trailing == EmptyView {
  init(symbol: String?, title: String, selected: Bool = false, action: @escaping () -> Void) {
    self.init(symbol: symbol, title: title, selected: selected, action: action) { EmptyView() }
  }
}

struct PopupDivider: View {
  var body: some View {
    Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.vertical, 4)
  }
}

/// Labelled value row (non-interactive).
struct InfoRow: View {
  let label: String
  let value: String
  var body: some View {
    HStack {
      Text(label).foregroundStyle(Theme.dim)
      Spacer(minLength: 20)
      Text(value).foregroundStyle(Theme.text).monospacedDigit()
    }
    .font(.system(size: 12, weight: .medium))
    .padding(.horizontal, 8)
    .frame(height: 24)
  }
}

/// Capsule slider with an icon inside the fill.
struct PillSlider: View {
  let value: Double
  let symbol: String
  var enabled = true
  let onChange: (Double) -> Void

  var body: some View {
    GeometryReader { g in
      ZStack(alignment: .leading) {
        Capsule().fill(Color.white.opacity(0.12))
        Capsule()
          .fill(enabled ? Theme.accent : Theme.dim)
          .frame(width: max(26, g.size.width * value))
        Image(systemName: symbol)
          .font(.system(size: 11, weight: .bold))
          .foregroundStyle(Theme.crust)
          .padding(.leading, 8)
      }
      .contentShape(Capsule())
      .gesture(
        DragGesture(minimumDistance: 0).onChanged { v in
          guard enabled else { return }
          onChange(min(1, max(0, v.location.x / g.size.width)))
        }
      )
    }
    .frame(height: 24)
    .animation(.interactiveSpring(response: 0.2, dampingFraction: 0.9), value: value)
  }
}
