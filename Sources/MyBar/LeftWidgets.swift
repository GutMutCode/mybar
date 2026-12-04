import SwiftUI

// MARK: - Bar layout

struct BarView: View {
  @EnvironmentObject private var ctx: BarContext
  @State private var appeared = false

  var body: some View {
    ZStack {
      Theme.bar
      HStack(spacing: 6) {
        Island { AppleWidget() }.reveal(appeared, 0)
        Island {
          SpacesWidget()
          IslandDivider()
          LayoutWidget()
        }
        .reveal(appeared, 1)
        FrontAppWidget().reveal(appeared, 2)
        Spacer(minLength: 12)
        Island {
          CPUWidget()
          WiFiWidget()
          BluetoothWidget()
          VolumeWidget()
          BatteryWidget()
        }
        .reveal(appeared, 3)
        Island { ClockWidget() }.reveal(appeared, 4)
      }
      .padding(.horizontal, 6)

      MediaWidget().reveal(appeared, 2)
    }
    .overlay(alignment: .bottom) {
      Rectangle().fill(Color.white.opacity(0.04)).frame(height: 1)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .foregroundStyle(Theme.text)
    .environment(\.colorScheme, .dark)
    .onAppear { DispatchQueue.main.async { appeared = true } }
  }
}

// MARK: - Apple menu

struct AppleWidget: View {
  var body: some View {
    PopupButton(id: "apple") {
      Image(systemName: "apple.logo").font(.system(size: 14, weight: .semibold))
    } popup: {
      ApplePopup()
    }
  }
}

struct ApplePopup: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      PopupHeader(symbol: "apple.logo", title: Host.current().localizedName ?? "Mac",
                  subtitle: "macOS " + ProcessInfo.processInfo.operatingSystemVersionString)
      PopupRow(symbol: "gearshape", title: "System Settings…") { open("open -b com.apple.systempreferences") }
      PopupRow(symbol: "waveform.path.ecg", title: "Activity Monitor") { open("open -a 'Activity Monitor'") }
      PopupDivider()
      PopupRow(symbol: "lock", title: "Lock Screen") { open("pmset displaysleepnow") }
      PopupRow(symbol: "moon", title: "Sleep") { open("pmset sleepnow") }
      PopupDivider()
      PopupSection(title: "MyBar")
      PopupRow(symbol: "arrow.clockwise", title: "Reload MyBar") {
        PopupManager.shared.close()
        AppDelegate.relaunch()
      }
      PopupRow(symbol: "power", title: "Quit MyBar") {
        PopupManager.shared.close()
        NSApp.terminate(nil)
      }
    }
    .frame(width: 240)
  }

  private func open(_ cmd: String) {
    PopupManager.shared.close()
    Shell.run(cmd)
  }
}

// MARK: - Spaces

struct SpacesWidget: View {
  @EnvironmentObject private var ctx: BarContext
  @ObservedObject private var yabai = YabaiStore.shared
  @Namespace private var ns

  var body: some View {
    let spaces = yabai.spaces(onDisplay: ctx.uuid)
    HStack(spacing: 2) {
      ForEach(spaces) { space in
        SpaceChip(space: space, apps: yabai.apps(in: space.index), ns: ns)
      }
    }
    .padding(.leading, 1)
    .animation(Theme.spring, value: spaces)
    .animation(Theme.spring, value: yabai.windows)
  }
}

struct SpaceChip: View {
  let space: YSpace
  let apps: [AppRef]
  let ns: Namespace.ID

  @State private var hovering = false

  private var active: Bool { space.isVisible }
  private var numberColor: Color { active ? Theme.crust : (hovering ? Theme.text : Theme.dim) }

  var body: some View {
    HStack(spacing: 5) {
      Text(verbatim: String(space.index))
        .font(.system(size: 12, weight: .bold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(numberColor)
        .fixedSize()
        .layoutPriority(1)
      ForEach(apps.prefix(6)) { app in
        Image(nsImage: IconCache.shared.icon(for: app))
          .resizable()
          .interpolation(.high)
          .frame(width: 17, height: 17)
          .saturation(active || hovering ? 1 : 0)
          .opacity(active || hovering ? 1 : 0.55)
          .transition(.scale(scale: 0.4).combined(with: .opacity))
      }
    }
    .padding(.horizontal, 9)
    .frame(height: 24)
    .background {
      if active {
        Capsule(style: .continuous)
          .fill(Theme.accent.opacity(space.hasFocus ? 1 : 0.5))
          .matchedGeometryEffect(id: "active-space", in: ns)
      } else if hovering {
        Capsule(style: .continuous).fill(Color.white.opacity(0.08))
      }
    }
    .contentShape(Capsule())
    .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
    .onTapGesture { YabaiStore.shared.focus(space: space.index) }
    .help(space.label.isEmpty ? "Space \(space.index)" : space.label)
    .contextMenu {
      Text(space.label.isEmpty ? "Space \(space.index)" : "\(space.index) · \(space.label)")
      Divider()
      Button("BSP") { YabaiStore.shared.setLayout("bsp", space: space.index) }
      Button("Stack") { YabaiStore.shared.setLayout("stack", space: space.index) }
      Button("Float") { YabaiStore.shared.setLayout("float", space: space.index) }
      Divider()
      Button("Balance") { YabaiStore.shared.run("space \(space.index) --balance") }
      Button("New Space") { YabaiStore.shared.run("space --create") }
      Button("Destroy Space") { YabaiStore.shared.run("space \(space.index) --destroy") }
    }
  }
}

// MARK: - yabai layout

struct LayoutWidget: View {
  @EnvironmentObject private var ctx: BarContext
  @ObservedObject private var yabai = YabaiStore.shared
  @State private var hovering = false

  private static let symbols = ["bsp": "square.split.2x2", "stack": "rectangle.stack", "float": "macwindow.on.rectangle"]
  private static let names = ["bsp": "BSP", "stack": "STACK", "float": "FLOAT"]

  var body: some View {
    let space = yabai.visibleSpace(onDisplay: ctx.uuid)
    let status = space.map { yabai.layout(of: $0) } ?? LayoutStatus(type: "bsp", stack: nil)
    let name = Self.names[status.type] ?? status.type.uppercased()
    let text: String? = hovering ? [name, status.stack].compactMap { $0 }.joined(separator: " ") : status.stack

    HStack(spacing: 5) {
      Image(systemName: Self.symbols[status.type] ?? "square.split.2x2")
        .contentTransition(.symbolEffect(.replace))
      if let text {
        Text(text)
          .contentTransition(.numericText())
          .transition(.opacity.combined(with: .move(edge: .leading)))
      }
    }
    .font(Theme.font)
    .foregroundStyle(hovering ? Theme.crust : Theme.dim)
    .padding(.horizontal, 9)
    .frame(height: 24)
    .background(Capsule(style: .continuous).fill(Theme.accent.opacity(hovering ? 1 : 0)))
    .contentShape(Capsule())
    .onHover { h in withAnimation(Theme.spring) { hovering = h } }
    .onTapGesture { yabai.setLayout("cycle", space: space?.index) }
    .contextMenu {
      Button("BSP") { yabai.setLayout("bsp", space: space?.index) }
      Button("Stack") { yabai.setLayout("stack", space: space?.index) }
      Button("Float") { yabai.setLayout("float", space: space?.index) }
    }
    .help("Layout — click to cycle (⌃⌥⇥)")
    .animation(Theme.spring, value: status)
  }
}

// MARK: - Front app

struct FrontAppWidget: View {
  @ObservedObject private var app = FrontAppStore.shared

  var body: some View {
    ZStack(alignment: .leading) {
      HStack(spacing: 7) {
        if let icon = app.icon {
          Image(nsImage: icon).resizable().interpolation(.high).frame(width: 18, height: 18)
        }
        Text(app.name).font(Theme.font).lineLimit(1)
      }
      .id(app.name)
      .transition(.asymmetric(
        insertion: .move(edge: .bottom).combined(with: .opacity),
        removal: .move(edge: .top).combined(with: .opacity)
      ))
    }
    .frame(maxWidth: 200, alignment: .leading)
    .frame(height: 30)
    .clipped()
    .padding(.leading, 4)
    .animation(Theme.spring, value: app.name)
  }
}

// MARK: - Media (centre)

struct MediaWidget: View {
  @ObservedObject private var media = MediaStore.shared

  var body: some View {
    ZStack {
      if media.hasMedia {
        Island {
          PopupButton(id: "media") {
            HStack(spacing: 8) {
              Artwork(image: media.artwork, size: 18, radius: 4)
              Text(media.title).font(Theme.font).lineLimit(1)
              if !media.artist.isEmpty {
                Text(media.artist).font(Theme.font).foregroundStyle(Theme.dim).lineLimit(1)
              }
              EqualizerBars(playing: media.playing)
            }
            .frame(maxWidth: 320)
          } popup: {
            MediaPopup()
          }
        }
        .transition(.scale(scale: 0.85).combined(with: .opacity))
      }
    }
    .animation(Theme.spring, value: media.hasMedia)
  }
}

struct Artwork: View {
  let image: NSImage?
  let size: CGFloat
  let radius: CGFloat

  var body: some View {
    Group {
      if let image {
        Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
      } else {
        ZStack {
          Theme.accent.opacity(0.2)
          Image(systemName: "music.note").font(.system(size: size * 0.45, weight: .bold)).foregroundStyle(Theme.accent)
        }
      }
    }
    .frame(width: size, height: size)
    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
  }
}

struct EqualizerBars: View {
  let playing: Bool

  var body: some View {
    TimelineView(.animation(minimumInterval: 0.14, paused: !playing)) { tl in
      let t = tl.date.timeIntervalSinceReferenceDate
      HStack(alignment: .center, spacing: 1.5) {
        ForEach(0..<3, id: \.self) { i in
          Capsule()
            .fill(Theme.accent)
            .frame(width: 2.5, height: playing ? 4 + 9 * abs(sin(t * (2.1 + Double(i) * 0.8) + Double(i))) : 3)
        }
      }
      .frame(height: 14)
      .animation(.easeInOut(duration: 0.14), value: t)
    }
  }
}

struct MediaPopup: View {
  @ObservedObject private var media = MediaStore.shared

  var body: some View {
    VStack(spacing: 12) {
      Artwork(image: media.artwork, size: 220, radius: 14)
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        .scaleEffect(media.playing ? 1 : 0.94)
        .animation(Theme.spring, value: media.playing)
      VStack(spacing: 3) {
        Text(media.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
        Text([media.artist, media.album].filter { !$0.isEmpty }.joined(separator: " — "))
          .font(.system(size: 11.5)).foregroundStyle(Theme.dim).lineLimit(1)
      }
      HStack(spacing: 22) {
        MediaButton(symbol: "backward.fill", size: 15) { media.command("previous") }
        MediaButton(symbol: media.playing ? "pause.fill" : "play.fill", size: 22, prominent: true) {
          media.command("togglePlayPause")
        }
        MediaButton(symbol: "forward.fill", size: 15) { media.command("next") }
      }
    }
    .frame(width: 240)
    .padding(.vertical, 4)
  }
}

struct MediaButton: View {
  let symbol: String
  let size: CGFloat
  var prominent = false
  let action: () -> Void
  @State private var hovering = false

  var body: some View {
    Image(systemName: symbol)
      .font(.system(size: size, weight: .bold))
      .contentTransition(.symbolEffect(.replace))
      .foregroundStyle(prominent ? Theme.crust : Theme.text)
      .frame(width: prominent ? 46 : 34, height: prominent ? 46 : 34)
      .background(Circle().fill(prominent ? Theme.accent : Color.white.opacity(hovering ? 0.12 : 0)))
      .scaleEffect(hovering ? 1.08 : 1)
      .contentShape(Circle())
      .onHover { h in withAnimation(Theme.snappy) { hovering = h } }
      .onTapGesture(perform: action)
  }
}
