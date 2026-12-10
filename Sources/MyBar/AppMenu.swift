import AppKit
import ApplicationServices
import SwiftUI

// The front app's menu bar, read through the Accessibility API. Clicking the app name on the
// bar unfolds it into the app's menu titles; each title opens its menu as a popup, and items are
// run by pressing the real menu item (AXPress), so the app behaves exactly as with its own menu.

/// One menu item (or top-level menu title).
struct MenuNode: Identifiable {
  let id: Int
  let title: String
  let enabled: Bool
  let checked: Bool
  let shortcut: String
  let separator: Bool
  /// The item's own submenu (AXMenu), if it has one.
  let submenu: AXUIElement?
  let element: AXUIElement
}

final class AppMenuStore: ObservableObject {
  static let shared = AppMenuStore()

  /// The bar (BarContext.id) whose app name is unfolded into menu titles, if any.
  @Published private(set) var expandedBar: String?
  /// Top-level menus of the front app, without the Apple menu (MyBar has its own).
  @Published private(set) var titles: [MenuNode] = []
  /// Contents of the top-level menus that have been opened, by title id.
  @Published private(set) var menus: [Int: [MenuNode]] = [:]

  private var pid: pid_t = 0
  private var generation = 0
  private var escMonitor: Any?
  private let queue = DispatchQueue(label: "mybar.appmenu", qos: .userInitiated)

  private init() {
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] n in
      guard let self, let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
            app.bundleIdentifier != Bundle.main.bundleIdentifier, app.processIdentifier != self.pid else { return }
      self.collapse()
    }
  }

  // MARK: Unfold / fold

  func expand(bar: String) {
    let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
    guard AXIsProcessTrustedWithOptions(prompt) else { return } // macOS shows the permission dialog
    guard let app = NSWorkspace.shared.frontmostApplication,
          app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
    pid = app.processIdentifier
    generation += 1
    let gen = generation
    menus = [:]
    withAnimation(Theme.spring) { expandedBar = bar }
    installEsc()
    queue.async { [pid] in
      let titles = Self.readTitles(pid: pid)
      DispatchQueue.main.async {
        guard gen == self.generation else { return }
        withAnimation(Theme.spring) { self.titles = titles }
      }
    }
  }

  func collapse() {
    guard expandedBar != nil else { return }
    generation += 1
    if let id = PopupManager.shared.currentID, id.contains(".appmenu.") { PopupManager.shared.close() }
    withAnimation(Theme.spring) {
      expandedBar = nil
      titles = []
    }
    menus = [:]
    if let escMonitor { NSEvent.removeMonitor(escMonitor) }
    escMonitor = nil
  }

  /// Esc anywhere folds the menu titles back (an open popup consumes the first Esc itself).
  private func installEsc() {
    guard escMonitor == nil else { return }
    escMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
      if e.keyCode == 53 { DispatchQueue.main.async { self?.collapse() } }
    }
  }

  // MARK: Reading menus

  /// (Re)reads a top-level menu; called each time it opens, so enabled/checked states are current.
  func load(_ title: MenuNode) {
    let gen = generation
    queue.async {
      let items = Self.readItems(of: title.element)
      DispatchQueue.main.async {
        guard gen == self.generation else { return }
        self.menus[title.id] = items
      }
    }
  }

  /// Reads a submenu's items in the background.
  func children(of node: MenuNode, done: @escaping ([MenuNode]) -> Void) {
    guard let submenu = node.submenu else { return }
    queue.async {
      let items = Self.readMenu(submenu)
      DispatchQueue.main.async { done(items) }
    }
  }

  /// Runs a menu item: folds everything away first, then presses the real item.
  /// Shown in the open popup when an item could not be run from MyBar.
  @Published var hint: String?

  /// Items some apps only change on a real click (a script must not be able to flip them),
  /// e.g. Chrome's "Allow JavaScript from Apple Events".
  static func isProtected(_ node: MenuNode) -> Bool {
    node.title.localizedCaseInsensitiveContains("JavaScript from Apple Events")
  }

  static let protectedHint = "This app only accepts a real click on this item. Hide MyBar and pick it from the app's own menu; MyBar comes back when that menu closes."

  func press(_ node: MenuNode) {
    if Self.isProtected(node) {
      withAnimation(PopupManager.morph) { hint = Self.protectedHint }
      return
    }
    let element = node.element
    guard node.checked else {
      PopupManager.shared.close()
      collapse()
      queue.async { _ = AXUIElementPerformAction(element, kAXPressAction as CFString) }
      return
    }
    // A checked item must lose its check: if it didn't, the app ignored the press.
    queue.async {
      _ = AXUIElementPerformAction(element, kAXPressAction as CFString)
      Thread.sleep(forTimeInterval: 0.4)
      let mark: String = Self.attr(element, kAXMenuItemMarkCharAttribute) ?? ""
      DispatchQueue.main.async {
        if mark.isEmpty {
          PopupManager.shared.close()
          self.collapse()
        } else {
          withAnimation(PopupManager.morph) { self.hint = Self.protectedHint }
        }
      }
    }
  }

  private var restoreObserver: NSObjectProtocol?
  private var restoreTimer: Timer?

  /// Hides every bar so the app's own menu bar shows (same as `mybar --toggle`), and brings
  /// them back once a menu of that menu bar has been used and closed (or after 30 s).
  func hideBarForNativeMenu() {
    PopupManager.shared.close()
    collapse()
    guard restoreObserver == nil else { return }
    CLI.post("toggle")
    restoreObserver = DistributedNotificationCenter.default().addObserver(
      forName: NSNotification.Name("com.apple.HIToolbox.endMenuTrackingNotification"), object: nil, queue: .main
    ) { [weak self] _ in
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.restoreBar() }
    }
    restoreTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in self?.restoreBar() }
  }

  private func restoreBar() {
    guard let restoreObserver else { return }
    DistributedNotificationCenter.default().removeObserver(restoreObserver)
    self.restoreObserver = nil
    restoreTimer?.invalidate()
    restoreTimer = nil
    CLI.post("toggle")
  }

  // MARK: AX helpers (background queue)

  private static func readTitles(pid: pid_t) -> [MenuNode] {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 1)
    guard let bar: AXUIElement = element(app, kAXMenuBarAttribute) else { return [] }
    let items: [AXUIElement] = attr(bar, kAXChildrenAttribute) ?? []
    return items.enumerated().dropFirst().compactMap { i, el in
      let title: String = attr(el, kAXTitleAttribute) ?? ""
      guard !title.isEmpty else { return nil }
      return MenuNode(id: i, title: title, enabled: attr(el, kAXEnabledAttribute) ?? true, checked: false,
                      shortcut: "", separator: false, submenu: nil, element: el)
    }
  }

  /// A menu bar item's AXMenu child, read as items.
  private static func readItems(of barItem: AXUIElement) -> [MenuNode] {
    let kids: [AXUIElement] = attr(barItem, kAXChildrenAttribute) ?? []
    guard let menu = kids.first else { return [] }
    return readMenu(menu)
  }

  private static func readMenu(_ menu: AXUIElement) -> [MenuNode] {
    let kids: [AXUIElement] = attr(menu, kAXChildrenAttribute) ?? []
    var out: [MenuNode] = []
    for (i, el) in kids.enumerated() {
      let title: String = attr(el, kAXTitleAttribute) ?? ""
      if title.isEmpty {
        // Separator: keep one between groups, never at the ends or twice in a row.
        if let last = out.last, !last.separator {
          out.append(MenuNode(id: i, title: "", enabled: false, checked: false, shortcut: "",
                              separator: true, submenu: nil, element: el))
        }
        continue
      }
      let sub: [AXUIElement] = attr(el, kAXChildrenAttribute) ?? []
      let mark: String = attr(el, kAXMenuItemMarkCharAttribute) ?? ""
      out.append(MenuNode(id: i, title: title, enabled: attr(el, kAXEnabledAttribute) ?? true,
                          checked: !mark.isEmpty, shortcut: shortcut(el), separator: false,
                          submenu: sub.first, element: el))
    }
    if out.last?.separator == true { out.removeLast() }
    return out
  }

  private static func shortcut(_ el: AXUIElement) -> String {
    let char: String = attr(el, kAXMenuItemCmdCharAttribute) ?? ""
    let glyph: Int = attr(el, kAXMenuItemCmdGlyphAttribute) ?? 0
    let key = glyphs[glyph] ?? char.uppercased()
    guard !key.isEmpty, key != "\u{0}" else { return "" }
    let mods: Int = attr(el, kAXMenuItemCmdModifiersAttribute) ?? 0
    var s = ""
    if mods & 4 != 0 { s += "⌃" }
    if mods & 2 != 0 { s += "⌥" }
    if mods & 1 != 0 { s += "⇧" }
    if mods & 8 == 0 { s += "⌘" }
    return s + key
  }

  /// Carbon menu glyph codes for keys that have no printable character.
  private static let glyphs: [Int: String] = [
    0x02: "⇥", 0x03: "⇤", 0x04: "⌤", 0x09: "␣", 0x0A: "⌦", 0x0B: "↩", 0x0D: "↩", 0x17: "⌫",
    0x1B: "⎋", 0x64: "←", 0x65: "→", 0x68: "↑", 0x6A: "↓", 0x62: "⇞", 0x6B: "⇟",
    0x6F: "F1", 0x70: "F2", 0x71: "F3", 0x72: "F4", 0x73: "F5", 0x74: "F6", 0x75: "F7", 0x76: "F8",
    0x77: "F9", 0x78: "F10", 0x79: "F11", 0x7A: "F12",
  ]

  private static func attr<T>(_ el: AXUIElement, _ name: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success else { return nil }
    return value as? T
  }

  private static func element(_ el: AXUIElement, _ name: String) -> AXUIElement? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success, let value,
          CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
  }
}

// MARK: - Popup

/// One menu (or the "»" list of menus that did not fit), drilling into submenus in place.
struct AppMenuPopup: View {
  enum Root { case menu(MenuNode), overflow([MenuNode]) }
  let root: Root

  @ObservedObject private var store = AppMenuStore.shared
  /// Opened submenus (title, items); empty = the root level.
  @State private var stack: [(title: String, items: [MenuNode]?)] = []

  private var maxHeight: CGFloat { (NSScreen.main?.visibleFrame.height ?? 800) - 60 }

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      if let hint = store.hint {
        VStack(alignment: .leading, spacing: 6) {
          Label(hint, systemImage: "lock.fill")
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.peach)
            .fixedSize(horizontal: false, vertical: true)
          PopupRow(symbol: "menubar.rectangle", title: "Hide MyBar (show the app's menu)") {
            store.hideBarForNativeMenu()
          }
        }
        .frame(width: 260, alignment: .leading)
        .padding(.bottom, 4)
        PopupDivider()
      }
      if let level = stack.last {
        PopupRow(symbol: "chevron.left", title: level.title) {
          withAnimation(PopupManager.morph) { _ = stack.popLast() }
        }
        .foregroundStyle(Theme.dim)
        PopupDivider()
        list(level.items)
      } else {
        switch root {
        case .menu(let title): list(store.menus[title.id])
        case .overflow(let titles): list(titles, topLevel: true)
        }
      }
    }
    .frame(minWidth: 200, alignment: .leading)
    .id(stack.count)
    .transition(.opacity)
    .onDisappear { store.hint = nil }
  }

  @ViewBuilder
  private func list(_ items: [MenuNode]?, topLevel: Bool = false) -> some View {
    if let items {
      if items.isEmpty {
        Text("No items").font(.system(size: 12)).foregroundStyle(Theme.dim).padding(8)
      } else {
        let rows = VStack(alignment: .leading, spacing: 1) {
          ForEach(items) { item in row(item, topLevel: topLevel) }
        }
        if estimatedHeight(items) > maxHeight {
          ScrollView(.vertical, showsIndicators: false) { rows }.frame(height: maxHeight)
        } else {
          rows
        }
      }
    } else {
      HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }.frame(height: 56)
    }
  }

  @ViewBuilder
  private func row(_ item: MenuNode, topLevel: Bool) -> some View {
    if item.separator {
      PopupDivider()
    } else {
      PopupRow(symbol: nil, title: item.title, selected: item.checked) {
        guard item.enabled else { return }
        if topLevel { open(title: item) }
        else if item.submenu != nil { drill(item) }
        else { store.press(item) }
      } trailing: {
        if item.submenu != nil || topLevel {
          Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.dim)
        } else if AppMenuStore.isProtected(item) {
          Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(Theme.dim)
        } else if !item.shortcut.isEmpty {
          Text(item.shortcut).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.dim)
        }
      }
      .opacity(item.enabled ? 1 : 0.38)
    }
  }

  /// "»" list: open a whole top-level menu as the next level.
  private func open(title: MenuNode) {
    withAnimation(PopupManager.morph) { stack.append((title.title, nil)) }
    store.load(title)
    waitForMenu(title, depth: stack.count)
  }

  private func waitForMenu(_ title: MenuNode, depth: Int, tries: Int = 0) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
      guard stack.count == depth else { return }
      if let items = store.menus[title.id] {
        withAnimation(PopupManager.morph) { stack[depth - 1].items = items }
      } else if tries < 40 {
        waitForMenu(title, depth: depth, tries: tries + 1)
      }
    }
  }

  private func drill(_ item: MenuNode) {
    withAnimation(PopupManager.morph) { stack.append((item.title, nil)) }
    let depth = stack.count
    store.children(of: item) { items in
      guard stack.count == depth else { return }
      withAnimation(PopupManager.morph) { stack[depth - 1].items = items }
    }
  }

  private func estimatedHeight(_ items: [MenuNode]) -> CGFloat {
    items.reduce(0) { $0 + ($1.separator ? 10 : 29) } + (stack.isEmpty ? 0 : 40)
  }
}
