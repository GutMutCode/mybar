import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
  private var bars: [BarController] = []
  private var hidden = false
  private var signalSources: [DispatchSourceSignal] = []
  private var rebuildScheduled = false

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    NSApp.appearance = NSAppearance(named: .darkAqua)

    // Warm up stores before the first frame.
    _ = YabaiStore.shared
    _ = AudioStore.shared
    _ = BatteryStore.shared
    _ = CPUStore.shared
    _ = WiFiStore.shared
    _ = BluetoothStore.shared
    _ = MediaStore.shared
    _ = RevealStore.shared
    _ = SecureInputStore.shared
    _ = FrontAppStore.shared

    buildBars()
    observe()
    handleSignals()
  }

  // MARK: Bars

  private func buildBars() {
    bars.forEach { $0.close() }
    bars = NSScreen.screens.map(BarController.init)
    if hidden { bars.forEach { $0.close() } }
  }

  private func scheduleRebuild() {
    guard !rebuildScheduled else { return }
    rebuildScheduled = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
      self.rebuildScheduled = false
      PopupManager.shared.close(animated: false)
      self.buildBars()
      YabaiStore.shared.refresh()
    }
  }

  private func toggleVisibility() {
    hidden.toggle()
    PopupManager.shared.close(animated: false)
    if hidden {
      bars.forEach { $0.close() }
    } else {
      bars.forEach { $0.panel.orderFrontRegardless() }
    }
  }

  // MARK: Events

  private func observe() {
    DistributedNotificationCenter.default().addObserver(
      forName: CLI.notification, object: nil, queue: .main
    ) { [weak self] n in
      self?.handle(command: n.object as? String ?? "")
    }

    let ws = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.activeSpaceDidChangeNotification,
                 NSWorkspace.didActivateApplicationNotification,
                 NSWorkspace.didLaunchApplicationNotification,
                 NSWorkspace.didTerminateApplicationNotification,
                 NSWorkspace.didHideApplicationNotification,
                 NSWorkspace.didUnhideApplicationNotification] {
      ws.addObserver(forName: name, object: nil, queue: .main) { _ in YabaiStore.shared.refresh() }
    }
    ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
      self?.refreshAll()
    }

    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in
      self?.scheduleRebuild()
    }
  }

  private func handle(command: String) {
    switch command {
    case "toggle": toggleVisibility()
    case "quit": NSApp.terminate(nil)
    case "reload": Self.relaunch()
    default:
      guard command.hasPrefix("trigger:") else { return }
      let event = command.dropFirst("trigger:".count).lowercased()
      if event.contains("yabai") || event.contains("space") || event.contains("window") || event.contains("layout") {
        YabaiStore.shared.refresh()
      } else if event.contains("media") {
        MediaStore.shared.poll()
      } else if event.contains("bluetooth") {
        BluetoothStore.shared.refresh()
      } else if event.contains("wifi") {
        WiFiStore.shared.refresh()
      } else {
        refreshAll()
      }
    }
  }

  private func refreshAll() {
    YabaiStore.shared.refresh()
    MediaStore.shared.poll()
    BluetoothStore.shared.refresh()
    WiFiStore.shared.refresh()
    BatteryStore.shared.read()
  }

  /// SIGTERM / SIGINT / SIGHUP quit cleanly (exit 0) instead of dying.
  private func handleSignals() {
    for sig in [SIGTERM, SIGINT, SIGHUP] {
      signal(sig, SIG_IGN)
      let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
      src.setEventHandler { NSApp.terminate(nil) }
      src.resume()
      signalSources.append(src)
    }
  }

  static func relaunch() {
    let path = Bundle.main.bundlePath
    Shell.run("sleep 0.8; open \(Shell.quote(path))")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { NSApp.terminate(nil) }
  }
}
