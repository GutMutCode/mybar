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

final class PopupState: ObservableObject {
  @Published var visible = false
}

final class PopupPanel: NSPanel {
  var top: CGFloat = 0
  var midX: CGFloat = 0
  var limit: NSRect = .zero

  init() {
    super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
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

  /// Keeps the panel hanging from the bar: top edge fixed, centred under the item, clamped to the screen.
  func place(size: NSSize) {
    let pad = Theme.popupPad
    var x = midX - size.width / 2
    x = min(max(x, limit.minX + 6 - pad), limit.maxX - 6 + pad - size.width)
    let topEdge = top + pad
    setFrame(NSRect(x: x, y: topEdge - size.height, width: size.width, height: size.height), display: true)
  }
}

final class PopupManager {
  static let shared = PopupManager()

  private var panel: PopupPanel?
  private var state: PopupState?
  private(set) var currentID: String?
  private var monitors: [Any] = []
  private var lastClosed: (id: String, at: Date)?

  func toggle<C: View>(id: String, midX: CGFloat, top: CGFloat, screen: NSScreen, content: () -> C) {
    if currentID == id { close(); return }
    // The mouse-down that closed this popup is followed by the button's own action — don't reopen.
    if let last = lastClosed, last.id == id, Date().timeIntervalSince(last.at) < 0.4 { return }
    close(animated: false)

    let state = PopupState()
    let panel = PopupPanel()
    panel.top = top
    panel.midX = midX
    panel.limit = screen.frame

    let chrome = PopupChrome(state: state, content: content()) { [weak panel] size in
      panel?.place(size: size)
    }
    let host = FirstMouseHostingView(rootView: chrome)
    host.sizingOptions = []
    panel.contentView = host
    let initial = host.fittingSize
    panel.place(size: initial.width > 1 ? initial : NSSize(width: 300, height: 200))
    panel.orderFrontRegardless()
    panel.makeKey()

    self.panel = panel
    self.state = state
    currentID = id
    installMonitors()
  }

  func close(animated: Bool = true) {
    guard let panel, let state else { return }
    if let id = currentID { lastClosed = (id, Date()) }
    removeMonitors()
    currentID = nil
    self.panel = nil
    self.state = nil
    if animated {
      withAnimation(.easeIn(duration: 0.13)) { state.visible = false }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { panel.orderOut(nil) }
    } else {
      panel.orderOut(nil)
    }
  }

  private func installMonitors() {
    removeMonitors()
    if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
      self?.close()
    }) { monitors.append(m) }
    if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] e in
      if let self, e.window !== self.panel { self.close() }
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

/// Frosted, rounded popup container with a spring "drop" animation.
struct PopupChrome<Content: View>: View {
  @ObservedObject var state: PopupState
  let content: Content
  let onResize: (CGSize) -> Void

  private let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

  var body: some View {
    content
      .padding(12)
      .frame(minWidth: 220, alignment: .leading)
      .background(VisualEffect(material: .hudWindow).clipShape(shape))
      .background(shape.fill(Theme.bar.opacity(0.55)))
      .overlay(shape.strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
      .shadow(color: .black.opacity(0.4), radius: 14, y: 8)
      .scaleEffect(state.visible ? 1 : 0.9, anchor: .top)
      .offset(y: state.visible ? 0 : -10)
      .opacity(state.visible ? 1 : 0)
      .padding(Theme.popupPad)
      .fixedSize()
      .background(
        GeometryReader { g in
          Color.clear
            .onAppear { onResize(g.size) }
            .onChange(of: g.size) { _, s in onResize(s) }
        }
      )
      .environment(\.colorScheme, .dark)
      .onAppear {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.74)) { state.visible = true }
      }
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
