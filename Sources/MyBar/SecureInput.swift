import AppKit
import Carbon
import IOKit
import SwiftUI

// While any app holds Secure Event Input (usually a focused password field), macOS hides key
// events from event taps, so skhd's shortcuts stop working and ⌥-combos type characters like
// "∑ß∂". Browsers sometimes keep it on after leaving the field. The bar shows who holds it.

final class SecureInputStore: ObservableObject {
  static let shared = SecureInputStore()

  struct Holder {
    let pid: pid_t
    let name: String
    /// nil for processes that aren't apps (e.g. a password prompt in a terminal).
    let app: NSRunningApplication?
  }

  /// Who has held secure input for a few seconds, if anyone.
  @Published private(set) var holder: Holder?

  private var since: (pid: pid_t, at: Date)?
  private var timer: Timer?

  private init() {
    timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.poll() }
    poll()
  }

  private func poll() {
    let pid = IsSecureEventInputEnabled() ? Self.holderPID() : nil
    guard let pid else {
      since = nil
      guard holder != nil else { return }
      if PopupManager.shared.currentID?.hasSuffix(".secureinput") == true { PopupManager.shared.close() }
      withAnimation(Theme.spring) { holder = nil }
      return
    }
    if since?.pid != pid { since = (pid, Date()) }
    // Typing a password briefly is normal: warn only once it has lasted a few seconds.
    guard let since, Date().timeIntervalSince(since.at) >= 3, holder?.pid != pid else { return }
    let app = NSRunningApplication(processIdentifier: pid)
    let name = app?.localizedName ?? Self.processName(pid) ?? "pid \(pid)"
    withAnimation(Theme.spring) { holder = Holder(pid: pid, name: name, app: app) }
  }

  /// PID of the process holding secure input, from the console session in the IO registry.
  private static func holderPID() -> pid_t? {
    let root = IORegistryGetRootEntry(kIOMainPortDefault)
    defer { IOObjectRelease(root) }
    guard let users = IORegistryEntryCreateCFProperty(root, "IOConsoleUsers" as CFString, kCFAllocatorDefault, 0)?
      .takeRetainedValue() as? [[String: Any]] else { return nil }
    for user in users {
      if let pid = user["kCGSSessionSecureInputPID"] as? Int, pid > 0 { return pid_t(pid) }
    }
    return nil
  }

  private static func processName(_ pid: pid_t) -> String? {
    var buf = [CChar](repeating: 0, count: 256)
    return proc_name(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : nil
  }

  func quitHolder() {
    PopupManager.shared.close()
    holder?.app?.terminate()
  }

  func showHolder() {
    PopupManager.shared.close()
    holder?.app?.activate()
  }
}

/// Peach lock chip on the bar while secure input blocks shortcuts.
struct SecureInputWidget: View {
  @ObservedObject private var store = SecureInputStore.shared

  var body: some View {
    if let holder = store.holder {
      let name = holder.name
      PopupButton(id: "secureinput") {
        HStack(spacing: 5) {
          Image(systemName: "lock.fill")
          Text(name).lineLimit(1)
        }
        .font(Theme.font)
        .foregroundStyle(Theme.peach)
        .help("\(name) holds secure input — shortcuts are blocked")
      } popup: {
        VStack(alignment: .leading, spacing: 1) {
          PopupHeader(symbol: "lock.fill", title: "Secure input is on", subtitle: "held by \(name)", tint: Theme.peach)
          Text("While it is on, macOS hides key presses from skhd, so shortcuts don't work and ⌥ types special characters. Leave the password field, or quit \(name) if it stays on.")
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.dim)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
          if holder.app != nil {
            PopupDivider()
            PopupRow(symbol: "arrow.up.forward.app", title: "Switch to \(name)") { store.showHolder() }
            PopupRow(symbol: "xmark.circle", title: "Quit \(name)") { store.quitHolder() }
          }
        }
        .frame(width: 280)
      }
      .background(Capsule(style: .continuous).fill(Theme.peach.opacity(0.15)))
      .transition(.opacity.combined(with: .scale(scale: 0.8)))
    }
  }
}
