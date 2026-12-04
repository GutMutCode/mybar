import AppKit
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

final class YabaiStore: ObservableObject {
  static let shared = YabaiStore()

  @Published private(set) var spaces: [YSpace] = []
  @Published private(set) var windows: [YWindow] = []
  @Published private(set) var displays: [YDisplay] = []

  private var seq = 0
  private var scheduled = false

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

  private func fetch() {
    seq += 1
    let mine = seq
    let cmd = #"printf '{"s":%s,"w":%s,"d":%s}' "$(yabai -m query --spaces)" "$(yabai -m query --windows)" "$(yabai -m query --displays)""#
    Shell.run(cmd) { out in
      guard mine == self.seq,
            let snap = try? JSONDecoder().decode(YSnapshot.self, from: Data(out.utf8)) else { return }
      if snap.s != self.spaces { self.spaces = snap.s }
      if snap.w != self.windows { self.windows = snap.w }
      if snap.d != self.displays { self.displays = snap.d }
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
    Shell.run("yabai -m space --focus \(space)") { _ in self.refresh() }
  }

  /// "cycle" | "bsp" | "stack" | "float" — same code path as `mybar --layout` (used by skhd).
  func setLayout(_ layout: String, space: Int?) {
    DispatchQueue.global(qos: .userInitiated).async {
      Layout.apply(layout, space: space.map(String.init))
      DispatchQueue.main.async { self.refresh() }
    }
  }

  func run(_ args: String) {
    Shell.run("yabai -m \(args)") { _ in self.refresh() }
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
