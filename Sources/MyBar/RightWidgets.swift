import SwiftUI

// MARK: - CPU

struct Sparkline: Shape {
  var values: [Double]
  var closed = false

  func path(in r: CGRect) -> Path {
    var p = Path()
    guard values.count > 1 else { return p }
    let step = r.width / CGFloat(values.count - 1)
    for (i, v) in values.enumerated() {
      let pt = CGPoint(x: CGFloat(i) * step, y: r.maxY - CGFloat(min(1, max(0, v))) * r.height)
      i == 0 ? p.move(to: pt) : p.addLine(to: pt)
    }
    if closed {
      p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
      p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
      p.closeSubpath()
    }
    return p
  }
}

private func loadColor(_ v: Double) -> Color {
  v > 0.8 ? Theme.red : v > 0.5 ? Theme.peach : Theme.text
}

struct CPUWidget: View {
  @ObservedObject private var cpu = CPUStore.shared
  @Environment(\.statusHover) private var hover
  /// Sustained load: on after 3 samples (~6 s) at 70 %+, off once it drops under 50 %.
  @State private var busy = false

  var body: some View {
    PopupButton(id: "cpu", onOpen: { cpu.loadTop() }) {
      HStack(spacing: 5) {
        ZStack {
          Sparkline(values: cpu.history, closed: true).fill(loadColor(cpu.usage).opacity(0.18))
          Sparkline(values: cpu.history).stroke(loadColor(cpu.usage), lineWidth: 1.2)
        }
        .frame(width: 30, height: 14)
        // Updates every 2s on every screen: redraw once, don't animate (keeps idle CPU near zero).
        // Scoped to the data so the graph still moves with the island when it resizes.
        .animation(nil, value: cpu.history)
        if busy || hover {
          Text("\(Int((cpu.usage * 100).rounded()))%")
            .font(Theme.small)
            .monospacedDigit()
            .foregroundStyle(busy ? loadColor(cpu.usage) : Theme.text)
            .frame(width: 26, alignment: .trailing)
            .transition(.unfold)
        }
      }
      .animation(Theme.spring, value: busy || hover)
      .onChange(of: cpu.usage) { _, u in
        let on = busy ? u >= 0.5 : cpu.history.suffix(3).allSatisfy { $0 >= 0.7 }
        if on != busy { withAnimation(Theme.spring) { busy = on } }
      }
    } popup: {
      CPUPopup()
    }
  }
}

struct CPUPopup: View {
  @ObservedObject private var cpu = CPUStore.shared

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      PopupHeader(symbol: "cpu", title: "CPU \(Int((cpu.usage * 100).rounded()))%",
                  subtitle: "\(cpu.cores) cores", tint: loadColor(cpu.usage) == Theme.text ? Theme.accent : loadColor(cpu.usage))
      ZStack {
        Sparkline(values: cpu.history, closed: true)
          .fill(LinearGradient(colors: [Theme.accent.opacity(0.35), Theme.accent.opacity(0.02)],
                               startPoint: .top, endPoint: .bottom))
        Sparkline(values: cpu.history).stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
      }
      .frame(height: 56)
      .padding(.horizontal, 8)
      .padding(.bottom, 4)
      .animation(.easeInOut(duration: 0.4), value: cpu.history)
      PopupSection(title: "Top processes")
      ForEach(Array(cpu.top.enumerated()), id: \.offset) { _, p in
        InfoRow(label: p.0, value: p.1)
      }
      PopupDivider()
      PopupRow(symbol: "waveform.path.ecg", title: "Activity Monitor") {
        PopupManager.shared.close()
        Shell.run("open -a 'Activity Monitor'")
      }
    }
    .frame(width: 250)
  }
}

// MARK: - Wi-Fi

struct WiFiWidget: View {
  @ObservedObject private var wifi = WiFiStore.shared
  @ObservedObject private var reveal = RevealStore.shared
  @Environment(\.statusHover) private var hover

  private var show: Bool { hover || reveal.active.contains(.wifi) }

  var body: some View {
    PopupButton(id: "wifi", onOpen: { wifi.refresh() }) {
      HStack(spacing: 5) {
        Image(systemName: wifi.ssid == nil ? "wifi.slash" : "wifi", variableValue: wifi.strength)
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(wifi.ssid == nil ? Theme.dim : Theme.text)
          .contentTransition(.symbolEffect(.replace))
        if show {
          Text(wifi.ssid ?? "Disconnected").font(Theme.small).lineLimit(1).frame(maxWidth: 110)
            .foregroundStyle(wifi.ssid == nil ? Theme.dim : Theme.text)
            .transition(.unfold)
        }
      }
      .animation(Theme.spring, value: show)
    } popup: {
      WiFiPopup()
    }
  }
}

struct WiFiPopup: View {
  @ObservedObject private var wifi = WiFiStore.shared

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      PopupHeader(symbol: "wifi", title: wifi.ssid ?? "Not connected",
                  subtitle: wifi.powered ? "Wi-Fi on" : "Wi-Fi off")
      InfoRow(label: "IP address", value: wifi.ip ?? "—")
      InfoRow(label: "Router", value: wifi.router ?? "—")
      InfoRow(label: "Signal", value: wifi.rssi == 0 ? "—" : "\(wifi.rssi) dBm")
      PopupDivider()
      PopupRow(symbol: "gearshape", title: "Wi-Fi Settings…") {
        PopupManager.shared.close()
        Shell.run("open 'x-apple.systempreferences:com.apple.wifi-settings-extension'")
      }
    }
    .frame(width: 250)
  }
}

// MARK: - Bluetooth

struct BluetoothWidget: View {
  @ObservedObject private var bt = BluetoothStore.shared
  @ObservedObject private var reveal = RevealStore.shared
  @Environment(\.statusHover) private var hover

  private var low: Bool { (bt.lowestBattery ?? 100) <= 20 }
  private var show: Bool { hover || low || reveal.active.contains(.bluetooth) }

  var body: some View {
    PopupButton(id: "bluetooth", onOpen: { bt.refresh() }) {
      HStack(spacing: 4) {
        Image(systemName: "dot.radiowaves.left.and.right")
          .font(.system(size: 11, weight: .bold))
          .foregroundStyle(!bt.powered || bt.connected.isEmpty ? Theme.dim : Theme.text)
          .symbolEffect(.bounce, value: bt.connected.count)
        if show, let pct = bt.lowestBattery {
          Text("\(pct)%")
            .font(Theme.small)
            .monospacedDigit()
            .foregroundStyle(low ? Theme.red : Theme.text)
            .transition(.unfold)
        }
      }
      .animation(Theme.spring, value: show)
    } popup: {
      BluetoothPopup()
    }
  }
}

struct BluetoothPopup: View {
  @ObservedObject private var bt = BluetoothStore.shared

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      HStack {
        PopupHeader(symbol: "dot.radiowaves.left.and.right", title: "Bluetooth",
                    subtitle: bt.powered ? "\(bt.connected.count) connected" : "Off")
        Toggle("", isOn: Binding(get: { bt.powered }, set: { _ in bt.togglePower() }))
          .toggleStyle(.switch)
          .controlSize(.small)
          .tint(Theme.accent)
          .labelsHidden()
      }
      if bt.powered {
        let connected = bt.devices.filter(\.connected)
        let others = bt.devices.filter { !$0.connected }
        if !connected.isEmpty {
          PopupSection(title: "Connected")
          ForEach(connected) { row($0) }
        }
        if !others.isEmpty {
          PopupSection(title: "Paired")
          ForEach(others) { row($0) }
        }
      }
      PopupDivider()
      PopupRow(symbol: "gearshape", title: "Bluetooth Settings…") {
        PopupManager.shared.close()
        Shell.run("open 'x-apple.systempreferences:com.apple.BluetoothSettings'")
      }
    }
    .frame(width: 280)
    .animation(Theme.spring, value: bt.devices)
  }

  private func row(_ d: BTDevice) -> some View {
    PopupRow(symbol: d.symbol, title: d.name, selected: d.connected, action: { bt.toggle(d) }) {
      if bt.busy.contains(d.address) {
        ProgressView().controlSize(.mini)
      } else if !d.battery.isEmpty {
        Text(d.battery).foregroundStyle((d.lowestBattery ?? 100) <= 20 ? Theme.red : Theme.dim).monospacedDigit()
      }
    }
  }
}

// MARK: - Volume

struct VolumeWidget: View {
  @ObservedObject private var audio = AudioStore.shared
  @ObservedObject private var reveal = RevealStore.shared
  @Environment(\.statusHover) private var hover

  private var show: Bool { hover || reveal.active.contains(.volume) }

  private var symbol: String {
    guard let d = audio.current, !d.isBuiltIn else {
      return audio.muted ? "speaker.slash.fill" : "speaker.wave.3.fill"
    }
    return d.symbol
  }

  var body: some View {
    PopupButton(id: "volume") {
      HStack(spacing: 5) {
        Image(systemName: symbol, variableValue: audio.muted ? 0 : audio.volume)
          .font(.system(size: 12, weight: .semibold))
          .contentTransition(.symbolEffect(.replace))
          .frame(width: 18)
        if show {
          Text(audio.settable ? "\(Int((audio.volume * 100).rounded()))%" : "고정")
            .font(Theme.small)
            .monospacedDigit()
            .contentTransition(.numericText())
            .frame(minWidth: 26, alignment: .trailing)
            .transition(.unfold)
        }
      }
      .foregroundStyle(audio.muted || !audio.settable ? Theme.dim : Theme.text)
      .animation(Theme.snappy, value: audio.volume)
      .animation(Theme.spring, value: audio.current)
      .animation(Theme.spring, value: show)
    } popup: {
      VolumePopup()
    }
    .overlay(ScrollCatcher { delta in audio.nudge(Double(delta) * 0.02) })
  }
}

struct VolumePopup: View {
  @ObservedObject private var audio = AudioStore.shared

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      PopupHeader(symbol: audio.current?.symbol ?? "speaker.wave.2", title: audio.current?.name ?? "No output",
                  subtitle: audio.settable ? (audio.muted ? "Muted" : "\(Int((audio.volume * 100).rounded()))%") : "Fixed volume")
      HStack(spacing: 8) {
        PillSlider(value: audio.muted ? 0 : audio.volume,
                   symbol: audio.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                   enabled: audio.settable) { audio.setVolume($0) }
        Image(systemName: audio.muted ? "speaker.slash.fill" : "speaker.fill")
          .font(.system(size: 11, weight: .bold))
          .foregroundStyle(audio.muted ? Theme.crust : Theme.text)
          .frame(width: 26, height: 24)
          .background(Circle().fill(audio.muted ? Theme.accent : Color.white.opacity(0.1)))
          .contentShape(Circle())
          .onTapGesture { audio.setMuted(!audio.muted) }
      }
      .padding(.horizontal, 8)
      .padding(.bottom, 4)
      PopupSection(title: "Output")
      ForEach(audio.devices) { d in
        PopupRow(symbol: d.symbol, title: d.name, selected: d.id == audio.current?.id) { audio.select(d) }
      }
      PopupDivider()
      PopupRow(symbol: "gearshape", title: "Sound Settings…") {
        PopupManager.shared.close()
        Shell.run("open 'x-apple.systempreferences:com.apple.Sound-Settings.extension'")
      }
    }
    .frame(width: 280)
    .animation(Theme.spring, value: audio.current)
  }
}

// MARK: - Battery

struct BatteryWidget: View {
  @ObservedObject private var battery = BatteryStore.shared
  @ObservedObject private var reveal = RevealStore.shared
  @Environment(\.statusHover) private var hover

  private var low: Bool { battery.percent <= 20 && !battery.onAC }
  private var show: Bool { hover || low || reveal.active.contains(.battery) }

  private var color: Color {
    if battery.charging || battery.onAC { return Theme.text }
    if battery.percent <= 20 { return Theme.red }
    if battery.percent <= 40 { return Theme.mauve }
    return Theme.text
  }

  private var symbol: String {
    if battery.charging { return "battery.100percent.bolt" }
    switch battery.percent {
    case 88...: return "battery.100percent"
    case 63..<88: return "battery.75percent"
    case 38..<63: return "battery.50percent"
    case 13..<38: return "battery.25percent"
    default: return "battery.0percent"
    }
  }

  var body: some View {
    if battery.hasBattery {
      PopupButton(id: "battery", onOpen: { battery.read() }) {
        HStack(spacing: 5) {
          Image(systemName: symbol)
            .font(.system(size: 13, weight: .regular))
            .contentTransition(.symbolEffect(.replace))
          if show {
            Text("\(battery.percent)%")
              .font(Theme.small)
              .monospacedDigit()
              .contentTransition(.numericText())
              .transition(.unfold)
          }
        }
        .foregroundStyle(color)
        .animation(Theme.spring, value: show)
        .animation(Theme.spring, value: battery.percent)
        .animation(Theme.spring, value: battery.charging)
      } popup: {
        BatteryPopup()
      }
    }
  }
}

struct BatteryPopup: View {
  @ObservedObject private var battery = BatteryStore.shared

  private var remaining: String {
    guard let m = battery.minutesLeft else { return battery.onAC ? "Plugged in" : "Calculating…" }
    return "\(m / 60)h \(String(format: "%02d", m % 60))m " + (battery.charging ? "until full" : "remaining")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      PopupHeader(symbol: battery.charging ? "bolt.fill" : "battery.75percent",
                  title: "Battery \(battery.percent)%", subtitle: remaining,
                  tint: battery.percent <= 20 && !battery.onAC ? Theme.red : Theme.green)
      GeometryReader { g in
        ZStack(alignment: .leading) {
          Capsule().fill(Color.white.opacity(0.1))
          Capsule()
            .fill(LinearGradient(colors: [Theme.green.opacity(0.7), Theme.green], startPoint: .leading, endPoint: .trailing))
            .frame(width: g.size.width * Double(battery.percent) / 100)
        }
      }
      .frame(height: 8)
      .padding(.horizontal, 8)
      PopupDivider()
      PopupRow(symbol: "gearshape", title: "Battery Settings…") {
        PopupManager.shared.close()
        Shell.run("open 'x-apple.systempreferences:com.apple.Battery-Settings.extension'")
      }
    }
    .frame(width: 240)
  }
}

// MARK: - Clock & calendar

struct ClockWidget: View {
  private static let date: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "EEE. dd MMM."
    return f
  }()

  private static let time: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    return f
  }()

  var body: some View {
    PopupButton(id: "clock") {
      TimelineView(.everyMinute) { tl in
        HStack(spacing: 8) {
          Text(Self.date.string(from: tl.date)).font(.system(size: 12, weight: .heavy))
          Text(Self.time.string(from: tl.date))
            .font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
            .contentTransition(.numericText())
        }
        .animation(Theme.spring, value: tl.date)
      }
    } popup: {
      CalendarPopup()
    }
  }
}

struct CalendarPopup: View {
  @State private var month = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date()))!
  @State private var forward = true

  private let cal = Calendar.current
  private static let title: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "MMMM yyyy"
    return f
  }()

  private var days: [Date?] {
    let offset = (cal.component(.weekday, from: month) - cal.firstWeekday + 7) % 7
    let count = cal.range(of: .day, in: .month, for: month)?.count ?? 30
    return Array(repeating: nil, count: offset)
      + (0..<count).map { cal.date(byAdding: .day, value: $0, to: month) }
  }

  var body: some View {
    VStack(spacing: 8) {
      HStack {
        Text(Self.title.string(from: month))
          .font(.system(size: 13, weight: .bold))
          .contentTransition(.numericText())
        Spacer()
        navButton("chevron.left", -1)
        navButton("circle.fill", 0).font(.system(size: 5))
        navButton("chevron.right", 1)
      }
      .padding(.horizontal, 4)

      let symbols = cal.veryShortStandaloneWeekdaySymbols
      let ordered = Array(symbols[(cal.firstWeekday - 1)...] + symbols[..<(cal.firstWeekday - 1)])
      LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 2), count: 7), spacing: 4) {
        ForEach(Array(ordered.enumerated()), id: \.offset) { _, s in
          Text(s).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.dim)
        }
        ForEach(Array(days.enumerated()), id: \.offset) { _, day in
          if let day {
            let today = cal.isDateInToday(day)
            Text("\(cal.component(.day, from: day))")
              .font(.system(size: 11.5, weight: today ? .bold : .medium))
              .monospacedDigit()
              .foregroundStyle(today ? Theme.crust : Theme.text)
              .frame(width: 26, height: 26)
              .background(Circle().fill(today ? Theme.accent : .clear))
          } else {
            Color.clear.frame(width: 26, height: 26)
          }
        }
      }
      .id(month)
      .transition(.asymmetric(
        insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
        removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)
      ))
    }
    .frame(width: 222)
    .clipped()
  }

  private func navButton(_ symbol: String, _ delta: Int) -> some View {
    Image(systemName: symbol)
      .font(.system(size: delta == 0 ? 5 : 11, weight: .bold))
      .frame(width: 22, height: 22)
      .background(Circle().fill(Color.white.opacity(0.08)))
      .contentShape(Circle())
      .onTapGesture {
        let target = delta == 0
          ? cal.date(from: cal.dateComponents([.year, .month], from: Date()))!
          : cal.date(byAdding: .month, value: delta, to: month)!
        forward = target >= month
        withAnimation(Theme.spring) { month = target }
      }
  }
}
