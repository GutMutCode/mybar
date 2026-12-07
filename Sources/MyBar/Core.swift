import AppKit
import SwiftUI

// MARK: - CLI (IPC via distributed notifications)

enum CLI {
  static let notification = Notification.Name("com.gutmutcode.mybar.command")

  static func run(_ args: [String]) -> Int32 {
    switch args[0] {
    case "--trigger":
      guard args.count > 1 else { usage(); return 1 }
      post("trigger:" + args[1])
    case "--layout":
      return Layout.apply(args.count > 1 ? args[1] : "cycle", space: args.count > 2 ? args[2] : nil)
    case "--toggle": post("toggle")
    case "--quit": post("quit")
    case "--reload": post("reload")
    default:
      usage()
      return args[0] == "--help" || args[0] == "-h" ? 0 : 1
    }
    return 0
  }

  static func post(_ command: String) {
    DistributedNotificationCenter.default().postNotificationName(
      notification, object: command, userInfo: nil, deliverImmediately: true)
  }

  static func usage() {
    print("""
    usage: mybar --layout [cycle|bsp|stack|float] [space]   change a yabai space layout
           mybar --trigger <event>   refresh widgets (yabai, media, volume, bluetooth, wifi, all)
           mybar --toggle            show / hide MyBar
           mybar --reload            restart MyBar
           mybar --quit              quit MyBar (launchd restarts it only after a crash)
    """)
  }
}

// MARK: - yabai layout switching (no external helper)

enum Layout {
  static let modes = ["bsp", "stack", "float"]

  static func next(after current: String) -> String {
    switch current {
    case "bsp": return "stack"
    case "stack": return "float"
    default: return "bsp"
    }
  }

  /// mode: cycle | bsp | stack | float; space: yabai space index (nil = focused space).
  @discardableResult
  static func apply(_ mode: String, space: String?) -> Int32 {
    guard mode == "cycle" || modes.contains(mode) else { CLI.usage(); return 1 }
    if let space, Int(space) == nil { CLI.usage(); return 1 }

    var target = mode
    if mode == "cycle" {
      let json = Yabai.call(["-m", "query", "--spaces", "--space"] + (space.map { [$0] } ?? [])) ?? ""
      let info = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
      guard let current = info?["type"] as? String else { return 1 } // yabai not running
      target = next(after: current)
    }
    _ = Yabai.call(["-m", "space"] + (space.map { [$0] } ?? []) + ["--layout", target])

    CLI.post("trigger:yabai_layout_change")
    return 0
  }
}

// MARK: - Shell

enum Shell {
  private static let queue = DispatchQueue(label: "mybar.shell", qos: .userInitiated, attributes: .concurrent)
  private static let path = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

  /// Runs `command` with /bin/sh off the main thread; completion is called on the main thread.
  static func run(_ command: String, completion: ((String) -> Void)? = nil) {
    queue.async {
      let output = runSync(command)
      if let completion { DispatchQueue.main.async { completion(output) } }
    }
  }

  @discardableResult
  static func runSync(_ command: String) -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", command]
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = path + ":" + (env["PATH"] ?? "")
    process.environment = env
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return "" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
  }

  /// Runs an executable directly (no shell) and kills it if it hasn't finished within `timeout`.
  /// Returns nil on timeout or launch failure. Blocking — call off the main thread.
  static func exec(_ path: String, _ args: [String], timeout: TimeInterval) -> String? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    let done = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in done.signal() }
    do { try process.run() } catch { return nil }

    // Drain the pipe concurrently so a large reply can't block the child on a full buffer.
    var data = Data()
    let reader = DispatchGroup()
    reader.enter()
    DispatchQueue.global(qos: .utility).async {
      data = pipe.fileHandleForReading.readDataToEndOfFile()
      reader.leave()
    }

    if done.wait(timeout: .now() + timeout) == .timedOut {
      process.terminate()
      if done.wait(timeout: .now() + 0.3) == .timedOut { kill(process.processIdentifier, SIGKILL) }
      _ = reader.wait(timeout: .now() + 0.5)
      return nil
    }
    reader.wait()
    return String(decoding: data, as: UTF8.self)
  }

  static func quote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }
}

// MARK: - Theme (Catppuccin Mocha, same palette as the old bar)

extension Color {
  init(hex: UInt32, opacity: Double = 1) {
    self.init(.sRGB,
              red: Double((hex >> 16) & 0xff) / 255,
              green: Double((hex >> 8) & 0xff) / 255,
              blue: Double(hex & 0xff) / 255,
              opacity: opacity)
  }
}

enum Theme {
  static let barHeight: CGFloat = 40
  static let popupPad: CGFloat = 20 // transparent margin around popups for the shadow

  static let bar = Color(hex: 0x1e1e2e)
  static let crust = Color(hex: 0x11111b)
  static let text = Color(hex: 0xcdd6f4)
  static let dim = Color(hex: 0xcdd6f4, opacity: 0.45)
  static let accent = Color(hex: 0xf5c2e7) // pink
  static let red = Color(hex: 0xf38ba8)
  static let green = Color(hex: 0xa6e3a1)
  static let yellow = Color(hex: 0xf9e2af)
  static let peach = Color(hex: 0xfab387)
  static let mauve = Color(hex: 0xcba6f7)
  static let blue = Color(hex: 0x89b4fa)

  static let islandFill = Color.white.opacity(0.055)
  static let islandStroke = Color.white.opacity(0.07)

  static let spring = Animation.spring(response: 0.38, dampingFraction: 0.8)
  static let snappy = Animation.spring(response: 0.26, dampingFraction: 0.86)

  static let font = Font.system(size: 12, weight: .semibold)
  static let small = Font.system(size: 10, weight: .semibold)
}

// MARK: - Building blocks

/// A capsule group on the bar.
struct Island<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    HStack(spacing: 1) { content }
      .padding(.horizontal, 3)
      .frame(height: 30)
      .background(Capsule(style: .continuous).fill(Theme.islandFill))
      .overlay(Capsule(style: .continuous).strokeBorder(Theme.islandStroke, lineWidth: 1))
  }
}

/// Hover highlight + press bounce, used by every clickable bar item.
struct BarButton<Label: View>: View {
  var action: () -> Void
  @ViewBuilder var label: Label

  @State private var hovering = false

  var body: some View {
    Button(action: action) { label }
      .buttonStyle(BarButtonStyle(hovering: hovering))
      .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
  }
}

struct BarButtonStyle: ButtonStyle {
  let hovering: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .padding(.horizontal, 8)
      .frame(height: 24)
      .background(Capsule(style: .continuous).fill(Color.white.opacity(hovering ? 0.10 : 0)))
      .scaleEffect(configuration.isPressed ? 0.93 : 1)
      .animation(Theme.snappy, value: configuration.isPressed)
      .contentShape(Capsule())
  }
}

/// A bar item that opens a popup panel anchored under itself.
struct PopupButton<Label: View, Popup: View>: View {
  let id: String
  /// Popups of the same group switch on hover once one of them is open (like a menu bar).
  let group: String?
  let onOpen: (() -> Void)?
  let label: () -> Label
  let popup: () -> Popup

  @EnvironmentObject private var ctx: BarContext
  @State private var frame: CGRect = .zero

  init(id: String,
       group: String? = nil,
       onOpen: (() -> Void)? = nil,
       @ViewBuilder label: @escaping () -> Label,
       @ViewBuilder popup: @escaping () -> Popup) {
    self.id = id
    self.group = group
    self.onOpen = onOpen
    self.label = label
    self.popup = popup
  }

  var body: some View {
    BarButton(action: open) { label() }
      .background(
        GeometryReader { g in
          Color.clear
            .onAppear { frame = g.frame(in: .global) }
            .onChange(of: g.frame(in: .global)) { _, f in
              frame = f
              if let rect = screenRect() {
                PopupManager.shared.itemMoved(id: "\(ctx.id).\(id)", item: rect, screen: ctx.screen)
              }
            }
        }
      )
      .onHover { inside in
        guard inside, let group, let current = PopupManager.shared.currentID,
              current.hasPrefix("\(ctx.id).\(group)"), current != "\(ctx.id).\(id)" else { return }
        open()
      }
  }

  /// This item's frame in screen coordinates.
  private func screenRect() -> NSRect? {
    guard let window = ctx.window else { return nil }
    let height = window.contentView?.bounds.height ?? window.frame.height
    let local = NSRect(x: frame.minX, y: height - frame.maxY, width: frame.width, height: frame.height)
    return window.convertToScreen(local)
  }

  private func open() {
    guard let window = ctx.window, let onScreen = screenRect() else { return }
    onOpen?()
    PopupManager.shared.toggle(
      id: "\(ctx.id).\(id)",
      item: onScreen,
      top: window.frame.minY - 4,
      screen: ctx.screen,
      content: popup
    )
  }
}

/// Catches scroll-wheel events over a view without stealing clicks.
struct ScrollCatcher: NSViewRepresentable {
  var onScroll: (CGFloat) -> Void

  func makeNSView(context: Context) -> CatcherView {
    let v = CatcherView()
    v.onScroll = onScroll
    return v
  }

  func updateNSView(_ v: CatcherView, context: Context) { v.onScroll = onScroll }

  final class CatcherView: NSView {
    var onScroll: ((CGFloat) -> Void)?
    override func hitTest(_ point: NSPoint) -> NSView? {
      NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil
    }
    override func scrollWheel(with e: NSEvent) {
      let delta = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 12 : e.scrollingDeltaY
      if delta != 0 { onScroll?(delta) }
    }
  }
}

struct VisualEffect: NSViewRepresentable {
  var material: NSVisualEffectView.Material = .hudWindow

  func makeNSView(context: Context) -> NSVisualEffectView {
    let v = NSVisualEffectView()
    v.material = material
    v.blendingMode = .behindWindow
    v.state = .active
    return v
  }

  func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

extension View {
  /// Staggered slide-down when the bar first appears.
  func reveal(_ on: Bool, _ index: Int) -> some View {
    self
      .opacity(on ? 1 : 0)
      .offset(y: on ? 0 : -16)
      .animation(Theme.spring.delay(Double(index) * 0.06), value: on)
  }
}

/// Thin vertical separator inside an island.
struct IslandDivider: View {
  var body: some View {
    Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 14).padding(.horizontal, 3)
  }
}
