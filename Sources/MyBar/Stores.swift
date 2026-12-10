import AppKit
import CoreWLAN
import IOKit.ps

// MARK: - Battery (IOKit power-source notifications)

final class BatteryStore: ObservableObject {
  static let shared = BatteryStore()

  @Published private(set) var percent = 100
  @Published private(set) var charging = false
  @Published private(set) var onAC = false
  @Published private(set) var minutesLeft: Int?
  @Published private(set) var hasBattery = true

  private init() {
    read()
    let ctx = Unmanaged.passUnretained(self).toOpaque()
    if let src = IOPSNotificationCreateRunLoopSource({ ctx in
      guard let ctx else { return }
      let me = Unmanaged<BatteryStore>.fromOpaque(ctx).takeUnretainedValue()
      DispatchQueue.main.async { me.read() }
    }, ctx)?.takeRetainedValue() {
      CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
    }
  }

  func read() {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
      hasBattery = false
      return
    }
    for source in list {
      guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
            (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
      percent = d[kIOPSCurrentCapacityKey] as? Int ?? 0
      charging = d[kIOPSIsChargingKey] as? Bool ?? false
      onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
      let toEmpty = d[kIOPSTimeToEmptyKey] as? Int ?? -1
      let toFull = d[kIOPSTimeToFullChargeKey] as? Int ?? -1
      minutesLeft = charging ? (toFull > 0 ? toFull : nil) : (!onAC && toEmpty > 0 ? toEmpty : nil)
      hasBattery = true
      return
    }
    hasBattery = false
  }
}

// MARK: - CPU (host_processor_info)

final class CPUStore: ObservableObject {
  static let shared = CPUStore()

  @Published private(set) var usage: Double = 0
  @Published private(set) var history: [Double] = Array(repeating: 0, count: 30)
  @Published private(set) var top: [(String, String)] = []
  let cores = ProcessInfo.processInfo.activeProcessorCount

  private var prevBusy: Int64 = 0
  private var prevTotal: Int64 = 0

  private init() {
    sample()
    Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.sample() }
  }

  private func sample() {
    var cpuCount: natural_t = 0
    var info: processor_info_array_t?
    var infoCount: mach_msg_type_number_t = 0
    guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
          let info else { return }
    defer {
      vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                    vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
    }
    var busy: Int64 = 0
    var total: Int64 = 0
    for i in 0..<Int(cpuCount) {
      let base = Int(CPU_STATE_MAX) * i
      let user = Int64(info[base + Int(CPU_STATE_USER)])
      let system = Int64(info[base + Int(CPU_STATE_SYSTEM)])
      let nice = Int64(info[base + Int(CPU_STATE_NICE)])
      let idle = Int64(info[base + Int(CPU_STATE_IDLE)])
      busy += user + system + nice
      total += user + system + nice + idle
    }
    if prevTotal > 0, total > prevTotal {
      usage = Double(busy - prevBusy) / Double(total - prevTotal)
      history = Array((history + [usage]).suffix(30))
    }
    prevBusy = busy
    prevTotal = total
  }

  func loadTop() {
    Shell.run("ps -Aceo pcpu,comm -r | sed -n '2,7p'") { out in
      self.top = out.split(separator: "\n").compactMap { line in
        let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        return (String(parts[1]), String(parts[0]) + "%")
      }
    }
  }
}

// MARK: - Wi-Fi

final class WiFiStore: ObservableObject {
  static let shared = WiFiStore()

  @Published private(set) var ssid: String?
  @Published private(set) var ip: String?
  @Published private(set) var router: String?
  @Published private(set) var rssi: Int = 0
  @Published private(set) var powered = true

  /// 0…1 for the variable-value wifi symbol.
  var strength: Double {
    guard rssi != 0 else { return 0 }
    return min(1, max(0.05, Double(rssi + 90) / 40))
  }

  private init() {
    refresh()
    Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.refresh() }
  }

  func refresh() {
    let iface = CWWiFiClient.shared().interface()
    powered = iface?.powerOn() ?? false
    rssi = iface?.rssiValue() ?? 0
    // CoreWLAN redacts the SSID without location permission; ipconfig (verbose on) does not.
    let cmd = #"ipconfig getsummary en0 | awk -F' : ' '/^ +SSID :/{print "ssid="$2} /^ +Router :/{print "router="$2}'; echo "ip=$(ipconfig getifaddr en0)""#
    Shell.run(cmd) { out in
      var values: [String: String] = [:]
      for line in out.split(separator: "\n") {
        let kv = line.split(separator: "=", maxSplits: 1).map(String.init)
        if kv.count == 2, !kv[1].isEmpty { values[kv[0]] = kv[1] }
      }
      self.ssid = values["ssid"]
      self.router = values["router"]
      self.ip = values["ip"]
    }
  }
}

// MARK: - Bluetooth (blueutil + system_profiler for batteries)

struct BTDevice: Identifiable, Equatable {
  let name: String
  let address: String
  let battery: String
  let type: String
  let connected: Bool
  var id: String { address }

  var symbol: String {
    switch type {
    case "Headphones": return name.localizedCaseInsensitiveContains("airpods") ? "airpods" : "headphones"
    case "Keyboard": return "keyboard"
    case "Mouse": return "computermouse"
    case "Trackpad": return "hand.point.up.left"
    case "Gamepad": return "gamecontroller"
    case "Speaker": return "hifispeaker"
    default: return name.localizedCaseInsensitiveContains("mac") ? "desktopcomputer" : "dot.radiowaves.left.and.right"
    }
  }

  var lowestBattery: Int? {
    battery.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }.min()
  }
}

final class BluetoothStore: ObservableObject {
  static let shared = BluetoothStore()

  @Published private(set) var powered = true
  @Published private(set) var devices: [BTDevice] = []
  @Published private(set) var busy: Set<String> = []

  var connected: [BTDevice] { devices.filter(\.connected) }
  var lowestBattery: Int? { connected.compactMap(\.lowestBattery).min() }

  private let script = Bundle.main.path(forResource: "bluetooth", ofType: "sh") ?? ""

  private init() {
    refresh()
    Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.refresh() }
  }

  func refresh() {
    guard !script.isEmpty else { return }
    Shell.run(Shell.quote(script)) { out in
      var devices: [BTDevice] = []
      var powered = self.powered
      for line in out.split(separator: "\n") {
        let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        if f.first == "STATE", f.count > 1 { powered = f[1] == "attrib_on" }
        if (f.first == "C" || f.first == "N"), f.count >= 5 {
          devices.append(BTDevice(name: f[1], address: f[2], battery: f[3], type: f[4], connected: f[0] == "C"))
        }
      }
      self.powered = powered
      if devices != self.devices { self.devices = devices }
    }
  }

  func toggle(_ device: BTDevice) {
    busy.insert(device.address)
    let verb = device.connected ? "--disconnect" : "--connect"
    Shell.run("blueutil \(verb) \(device.address)") { _ in
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        self.busy.remove(device.address)
        self.refresh()
      }
    }
  }

  func togglePower() {
    Shell.run("blueutil -p toggle") { _ in
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.refresh() }
    }
  }
}

// MARK: - Now playing (nowplaying-cli)

final class MediaStore: ObservableObject {
  static let shared = MediaStore()

  @Published private(set) var title = ""
  @Published private(set) var artist = ""
  @Published private(set) var album = ""
  @Published private(set) var playing = false
  @Published private(set) var artwork: NSImage?
  @Published private(set) var duration: Double = 0

  var hasMedia: Bool { !title.isEmpty }
  var canSeek: Bool { duration > 0 }

  // Position tracking. The player reports its elapsed time only on play / pause / seek events
  // (no timestamp reaches nowplaying-cli), so we anchor that value to the moment we first see it
  // and extrapolate while playing.
  private var anchorPosition: Double = 0
  private var anchorDate = Date()
  private var lastReported: (elapsed: Double, rate: Double)?
  private var rate: Double = 0
  private var timer: Timer?

  /// Polls faster while the popup is open so the position stays accurate.
  var fastPolling = false {
    didSet { if fastPolling != oldValue { schedule(); if fastPolling { poll() } } }
  }

  private init() {
    poll()
    schedule()
  }

  private func schedule() {
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: fastPolling ? 0.5 : 3, repeats: true) { [weak self] _ in self?.poll() }
  }

  /// Current playback position in seconds.
  func position(at date: Date = Date()) -> Double {
    let p = anchorPosition + (playing ? date.timeIntervalSince(anchorDate) * rate : 0)
    return duration > 0 ? min(max(p, 0), duration) : max(p, 0)
  }

  func poll() {
    Shell.run("nowplaying-cli get-raw") { out in
      let json = (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [String: Any] ?? [:]
      func str(_ k: String) -> String { json["kMRMediaRemoteNowPlayingInfo" + k] as? String ?? "" }
      func num(_ k: String) -> Double { (json["kMRMediaRemoteNowPlayingInfo" + k] as? NSNumber)?.doubleValue ?? 0 }

      let title = str("Title")
      let changed = title != self.title
      self.title = title
      self.artist = str("Artist")
      self.album = str("Album")
      self.duration = num("Duration")
      let elapsed = num("ElapsedTime"), rate = num("PlaybackRate")
      let predicted = self.position()

      if changed || self.lastReported == nil {
        self.anchor(elapsed)
      } else if let last = self.lastReported, last.elapsed != elapsed || last.rate != rate {
        // New report from the player: trust it, unless it only echoes a seek we already applied.
        if rate == 0 || abs(elapsed - predicted) > 1.5 || last.rate == 0 { self.anchor(elapsed) }
      }
      self.lastReported = (elapsed, rate)
      self.rate = rate > 0 ? rate : 1
      self.playing = rate > 0
      if changed { self.loadArtwork() }
    }
  }

  private func anchor(_ position: Double) {
    anchorPosition = position
    anchorDate = Date()
  }

  private func loadArtwork() {
    guard hasMedia else { artwork = nil; return }
    Shell.run("nowplaying-cli get artworkData") { out in
      let b64 = out.trimmingCharacters(in: .whitespacesAndNewlines)
      if let data = Data(base64Encoded: b64), let image = NSImage(data: data) {
        self.artwork = image
      } else {
        self.artwork = nil
      }
    }
  }

  func command(_ c: String) {
    Shell.run("nowplaying-cli \(c)") { _ in
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.poll() }
    }
  }

  /// Next / previous track. YouTube in Chrome ignores the system commands on a single video, so
  /// for it press the player's own buttons (needs Chrome's View › Developer › Allow JavaScript
  /// from Apple Events); anything else gets the usual Now Playing command.
  func next() { youTube(Self.nextJS) { ok in if !ok { self.command("next") } } }
  func previous() { youTube(Self.previousJS) { ok in if !ok { self.command("previous") } } }

  /// YouTube's own shortcut (Shift+N). Its next button is hidden on a single video, and a
  /// programmatic click on it does nothing, but the keyboard handler still runs.
  private static let nextJS = """
    document.dispatchEvent(new KeyboardEvent("keydown", { key: "N", code: "KeyN", keyCode: 78,
      which: 78, shiftKey: true, bubbles: true, cancelable: true }));
    return "ok";
    """
  /// In a playlist, YouTube's Shift+P; otherwise go back to the previously watched video.
  private static let previousJS = """
    if (new URLSearchParams(location.search).has("list")) {
      document.dispatchEvent(new KeyboardEvent("keydown", { key: "P", code: "KeyP", keyCode: 80,
        which: 80, shiftKey: true, bubbles: true, cancelable: true }));
      return "ok";
    }
    if (history.length > 1) { history.back(); return "ok"; }
    return "nohistory";
    """

  /// Runs `action` in the Chrome YouTube tab that is playing the current Now Playing title.
  private static let chromeScript = """
    on run argv
      set js to item 1 of argv
      if application "Google Chrome" is not running then return "none"
      try
        tell application "Google Chrome"
          repeat with w in windows
            repeat with t in tabs of w
              if URL of t contains "youtube.com/" then
                set r to execute t javascript js
                if r is "ok" then return "ok"
              end if
            end repeat
          end repeat
        end tell
      on error msg number n
        return "error " & n & ": " & msg
      end try
      return "none"
    end run
    """

  private func youTube(_ action: String, done: @escaping (Bool) -> Void) {
    // A JS string literal in plain ASCII: osascript, started from the login agent without a
    // UTF-8 locale, would garble non-ASCII arguments (e.g. Korean titles never matched).
    let wanted = "\"" + title.utf16.map { c -> String in
      switch c {
      case 0x20...0x7E where c != 0x22 && c != 0x5C: return String(UnicodeScalar(UInt8(c)))
      default: return String(format: "\\u%04x", c)
      }
    }.joined() + "\""
    // Only the tab whose media session shows the current title (other YouTube tabs are skipped).
    let js = """
      (function () {
        var m = navigator.mediaSession && navigator.mediaSession.metadata;
        var t = m ? m.title : document.title.replace(/ - YouTube$/, "");
        if (t !== \(wanted)) return "skip";
        \(action)
      })()
      """
    DispatchQueue.global(qos: .userInitiated).async {
      let out = Shell.exec("/usr/bin/osascript", ["-e", Self.chromeScript, js], timeout: 4)
      let result = out?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "timeout"
      let ok = result == "ok"
      if !ok { NSLog("MyBar YouTube control: %@", result) }
      DispatchQueue.main.async {
        done(ok)
        if ok { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.poll() } }
      }
    }
  }

  /// Jump `delta` seconds from the current position (e.g. ±15).
  func skip(_ delta: Double) {
    guard canSeek else { return }
    let target = min(max(position() + delta, 0), max(duration - 1, 0))
    anchor(target)
    objectWillChange.send()
    command(String(format: "seek %.2f", target))
  }
}

