import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct YSpace: Decodable, Identifiable, Equatable {
  let id: Int
  let index: Int
  let label: String
  let type: String
  let display: Int
  let windows: [Int]
  let hasFocus: Bool
  let isVisible: Bool

  enum CodingKeys: String, CodingKey {
    case id, index, label, type, display, windows
    case hasFocus = "has-focus"
    case isVisible = "is-visible"
  }
}

struct YWindow: Decodable, Identifiable, Equatable {
  let id: Int
  let pid: Int32
  let app: String
  let space: Int
  let stackIndex: Int
  let hasFocus: Bool
  let isMinimized: Bool
  let isHidden: Bool

  enum CodingKeys: String, CodingKey {
    case id, pid, app, space
    case stackIndex = "stack-index"
    case hasFocus = "has-focus"
    case isMinimized = "is-minimized"
    case isHidden = "is-hidden"
  }
}

struct YDisplay: Decodable, Equatable {
  let id: Int
  let uuid: String
  let index: Int
}

private struct YSnapshot: Decodable {
  let s: [YSpace]
  let w: [YWindow]
  let d: [YDisplay]
}

struct AppRef: Identifiable, Equatable {
  let name: String
  let pid: Int32
  var id: String { name }
}

struct LayoutStatus: Equatable {
  let type: String
  let stack: String? // "2/5" in stack layout
}

/// Direct, time-limited access to the yabai client. A wedged yabai (it can deadlock when a display
/// is unplugged) then costs one short wait instead of an ever-growing pile of blocked clients.
enum Yabai {
  static let path = ["/opt/homebrew/bin/yabai", "/usr/local/bin/yabai"]
    .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/opt/homebrew/bin/yabai"

  /// Blocking; nil if yabai didn't answer within `timeout`.
  static func call(_ args: [String], timeout: TimeInterval = 2) -> String? {
    Shell.exec(path, args, timeout: timeout)
  }
}

extension NSRunningApplication {
  /// PIDs of running yabai processes (yabai isn't an app bundle, so ask the process list).
  static var yabaiPIDs: [pid_t] {
    (Shell.exec("/usr/bin/pgrep", ["-x", "yabai"], timeout: 2) ?? "")
      .split(separator: "\n").compactMap { pid_t($0) }
  }
}

final class YabaiStore: ObservableObject {
  static let shared = YabaiStore()

  @Published private(set) var spaces: [YSpace] = []
  @Published private(set) var windows: [YWindow] = []
  @Published private(set) var displays: [YDisplay] = []

  /// False after repeated unanswered queries: the bar shows a warning and offers a restart.
  @Published private(set) var responsive = true

  private var scheduled = false
  private var inFlight = false
  private var pending = false
  private var failures = 0
  private var retryTimer: Timer?
  private let queue = DispatchQueue(label: "mybar.yabai", qos: .userInitiated)

  private init() { refresh() }

  /// Coalesces bursts of events (focus + create + space change …) into one query.
  func refresh() {
    guard !scheduled else { return }
    scheduled = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
      self.scheduled = false
      self.fetch()
    }
  }

  /// One query at a time: events arriving meanwhile collapse into a single follow-up.
  private func fetch() {
    guard !inFlight else { pending = true; return }
    inFlight = true
    queue.async {
      var snap: YSnapshot?
      if let s = Yabai.call(["-m", "query", "--spaces"]),
         let w = Yabai.call(["-m", "query", "--windows"]),
         let d = Yabai.call(["-m", "query", "--displays"]) {
        snap = try? JSONDecoder().decode(YSnapshot.self, from: Data(#"{"s":\#(s),"w":\#(w),"d":\#(d)}"#.utf8))
      }
      DispatchQueue.main.async { self.finish(snap) }
    }
  }

  private func finish(_ snap: YSnapshot?) {
    inFlight = false
    if let snap {
      failures = 0
      if !responsive { withAnimation(Theme.spring) { responsive = true } }
      retryTimer?.invalidate(); retryTimer = nil
      if snap.s != spaces { spaces = snap.s }
      if snap.w != windows { windows = snap.w }
      if snap.d != displays { displays = snap.d }
    } else {
      failures += 1
      if failures >= 2 && responsive { withAnimation(Theme.spring) { responsive = false } }
      // A wedged yabai sends no more signals: poll gently until it answers again.
      if retryTimer == nil {
        retryTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
      }
    }
    if pending { pending = false; refresh() }
  }

  /// `yabai --restart-service`, then re-query once it's back.
  func restartYabai() {
    queue.async {
      let old = Set(NSRunningApplication.yabaiPIDs)
      _ = Yabai.call(["--restart-service"], timeout: 10)
      // A wedged yabai may never act on the polite SIGTERM and keep holding its socket:
      // if it's still around, kill it and start the service once more.
      Thread.sleep(forTimeInterval: 2)
      let stuck = old.intersection(NSRunningApplication.yabaiPIDs)
      if !stuck.isEmpty {
        stuck.forEach { kill($0, SIGKILL) }
        Thread.sleep(forTimeInterval: 0.5)
        _ = Yabai.call(["--restart-service"], timeout: 10)
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.refresh() }
    }
  }

  // MARK: Queries

  func spaces(onDisplay uuid: String?) -> [YSpace] {
    guard let index = displays.first(where: { $0.uuid == uuid })?.index else {
      return displays.count <= 1 ? spaces : []
    }
    return spaces.filter { $0.display == index }
  }

  func visibleSpace(onDisplay uuid: String?) -> YSpace? {
    spaces(onDisplay: uuid).first { $0.isVisible }
  }

  func apps(in space: Int) -> [AppRef] {
    var seen = Set<String>()
    var out: [AppRef] = []
    for w in windows where w.space == space && !w.isMinimized && !w.isHidden {
      if seen.insert(w.app).inserted { out.append(AppRef(name: w.app, pid: w.pid)) }
    }
    return out
  }

  func layout(of space: YSpace) -> LayoutStatus {
    guard space.type == "stack" else { return LayoutStatus(type: space.type, stack: nil) }
    let stacked = windows.filter { $0.space == space.index && $0.stackIndex > 0 }
    guard !stacked.isEmpty else { return LayoutStatus(type: "stack", stack: nil) }
    let idx = stacked.first(where: \.hasFocus)?.stackIndex ?? 1
    return LayoutStatus(type: "stack", stack: "\(idx)/\(stacked.count)")
  }

  // MARK: Actions

  func focus(space: Int) {
    run(["-m", "space", "--focus", String(space)])
  }

  /// "cycle" | "bsp" | "stack" | "float" — same code path as `mybar --layout` (used by skhd).
  func setLayout(_ layout: String, space: Int?) {
    DispatchQueue.global(qos: .userInitiated).async {
      Layout.apply(layout, space: space.map(String.init))
      DispatchQueue.main.async { self.refresh() }
    }
  }

  func run(_ args: String) {
    run(["-m"] + args.split(separator: " ").map(String.init))
  }

  func run(_ args: [String]) {
    DispatchQueue.global(qos: .userInitiated).async {
      _ = Yabai.call(args)
      DispatchQueue.main.async { self.refresh() }
    }
  }
}

// MARK: - App icons

final class IconCache {
  static let shared = IconCache()
  private var cache: [String: NSImage] = [:]

  func icon(for app: AppRef) -> NSImage {
    if let hit = cache[app.name] { return hit }
    let image = NSRunningApplication(processIdentifier: app.pid)?.icon
      ?? NSWorkspace.shared.icon(for: .application)
    cache[app.name] = image
    return image
  }
}

// MARK: - Front app

final class FrontAppStore: ObservableObject {
  static let shared = FrontAppStore()
  @Published private(set) var name = ""
  @Published private(set) var icon: NSImage?

  private init() {
    update(NSWorkspace.shared.frontmostApplication)
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] n in
      self?.update(n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
    }
  }

  private func update(_ app: NSRunningApplication?) {
    guard let app, app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
    name = app.localizedName ?? ""
    icon = app.icon
  }
}
