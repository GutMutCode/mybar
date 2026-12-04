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

  var hasMedia: Bool { !title.isEmpty }

  private init() {
    poll()
    Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.poll() }
  }

  func poll() {
    Shell.run("nowplaying-cli get title artist album playbackRate") { out in
      let lines = out.split(separator: "\n", omittingEmptySubsequences: false).map {
        $0 == "null" ? "" : String($0)
      }
      guard lines.count >= 4 else { return }
      let changed = lines[0] != self.title
      self.title = lines[0]
      self.artist = lines[1]
      self.album = lines[2]
      self.playing = (Double(lines[3]) ?? 0) > 0
      if changed { self.loadArtwork() }
    }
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
}
