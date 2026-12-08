import SwiftUI

// MARK: - Bar layout

/// Measured x-positions of the left group's trailing edge and the right group's leading edge.
private struct EdgeKey: PreferenceKey {
  static var defaultValue: [String: CGFloat] = [:]
  static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
    value.merge(nextValue()) { $1 }
  }
}

private extension View {
  func reportEdge(_ key: String, _ edge: @escaping (CGRect) -> CGFloat) -> some View {
    background(GeometryReader { g in
      Color.clear.preference(key: EdgeKey.self, value: [key: edge(g.frame(in: .named("bar")))])
    })
  }
}

struct BarView: View {
  @EnvironmentObject private var ctx: BarContext
  @State private var appeared = false
  @State private var edges: [String: CGFloat] = [:]
  @State private var statusHover = false
  @State private var hoverWork: DispatchWorkItem?

  /// Widest the centred media island may be without touching either side (gap 10pt each side).
  private var mediaRoom: CGFloat {
    let width = ctx.screen.frame.width
    let center = width / 2
    let left = (edges["left"] ?? 0) + 10
    let right = (edges["right"] ?? width) - 10
    return max(0, 2 * min(center - left, right - center))
  }

  /// Width the front app's menu titles may take: up to the right group, media giving way.
  private var menuRoom: CGFloat {
    max(0, (edges["right"] ?? ctx.screen.frame.width) - (edges["front"] ?? 0) - 18)
  }

  var body: some View {
    ZStack {
      Theme.bar
      HStack(spacing: 6) {
        HStack(spacing: 6) {
          Island { AppleWidget() }.reveal(appeared, 0)
          Island {
            SpacesWidget()
            IslandDivider()
            LayoutWidget()
          }
          .reveal(appeared, 1)
          FrontAppWidget(room: menuRoom)
            .reportEdge("front") { $0.minX }
            .reveal(appeared, 2)
        }
        .reportEdge("left") { $0.maxX }
        Spacer(minLength: 12)
        HStack(spacing: 6) {
          SecureInputWidget()
          Island {
            CPUWidget()
            WiFiWidget()
            BluetoothWidget()
            VolumeWidget()
            BatteryWidget()
          }
          .environment(\.statusHover, statusHover)
          // Unfold only once the pointer *rests* on the island: while it is still moving towards
          // an item nothing shifts under it, so clicks land where they were aimed.
          .onContinuousHover { phase in
            hoverWork?.cancel()
            let inside: Bool, delay: Double
            switch phase {
            case .active: (inside, delay) = (true, 0.5)  // restarts on every move
            case .ended: (inside, delay) = (false, 0.4)
            }
            if inside && statusHover { return }          // already open: keep it steady
            let work = DispatchWorkItem {
              // Not while a popup is open: the card would no longer line up with its item.
              if inside && PopupManager.shared.currentID != nil { return }
              // Nor right after closing one with a click: wait for the pointer to move again.
              if inside && Date().timeIntervalSince(PopupManager.shared.lastCloseDate) < 0.6 { return }
              withAnimation(Theme.spring) { statusHover = inside }
            }
            hoverWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
          }
          .reveal(appeared, 3)
          Island { ClockWidget() }.reveal(appeared, 4)
        }
        .reportEdge("right") { $0.minX }
      }
      .padding(.horizontal, 6)

      MediaWidget(room: mediaRoom).reveal(appeared, 2)
    }
    .coordinateSpace(name: "bar")
    .onPreferenceChange(EdgeKey.self) { e in
      // Same spring as the side groups, so the media island resizes in step with them.
      if e != edges { withAnimation(Theme.spring) { edges = e } }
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
  @AppStorage(PopupStyle.defaultsKey) private var popupStyle = PopupStyle.island.rawValue
  @ObservedObject private var yabai = YabaiStore.shared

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
      PopupSection(title: "yabai")
      PopupRow(symbol: yabai.responsive ? "arrow.triangle.2.circlepath" : "exclamationmark.triangle.fill",
               title: yabai.responsive ? "Restart yabai" : "Restart yabai (not responding)") {
        PopupManager.shared.close()
        yabai.restartYabai()
      }
      PopupDivider()
      PopupSection(title: "MyBar")
      PopupRow(symbol: "rectangle.expand.vertical",
               title: "Popup style: " + (PopupStyle(rawValue: popupStyle) ?? .island).title) {
        popupStyle = PopupStyle.current == .grow ? PopupStyle.island.rawValue : PopupStyle.grow.rawValue
      }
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
    if yabai.responsive { layoutChip } else { stalledChip }
  }

  /// Shown when yabai stopped answering (e.g. after unplugging a display): click to restart it.
  private var stalledChip: some View {
    HStack(spacing: 5) {
      Image(systemName: "exclamationmark.triangle.fill")
      Text(hovering ? "Restart yabai" : "yabai")
    }
    .font(Theme.font)
    .foregroundStyle(hovering ? Theme.crust : Theme.peach)
    .padding(.horizontal, 9)
    .frame(height: 24)
    .background(Capsule(style: .continuous).fill(Theme.peach.opacity(hovering ? 1 : 0.15)))
    .contentShape(Capsule())
    .onHover { h in withAnimation(Theme.spring) { hovering = h } }
    .onTapGesture { yabai.restartYabai() }
    .help("yabai is not responding — click to restart it")
    .transition(.opacity.combined(with: .scale(scale: 0.8)))
  }

  @ViewBuilder private var layoutChip: some View {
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
  /// Width available up to the right group (the media island gives way while menus are open).
  let room: CGFloat
  @EnvironmentObject private var ctx: BarContext
  @ObservedObject private var app = FrontAppStore.shared
  @ObservedObject private var menu = AppMenuStore.shared

  private var expanded: Bool { menu.expandedBar == ctx.id }

  var body: some View {
    ZStack(alignment: .leading) {
      if expanded {
        menuStrip
          .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                  removal: .move(edge: .bottom).combined(with: .opacity)))
      } else {
        nameButton
          .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity),
                                  removal: .move(edge: .top).combined(with: .opacity)))
      }
    }
    .frame(height: 30)
    .clipped()
    .animation(Theme.spring, value: expanded)
  }

  // MARK: Folded: icon + name

  private var nameButton: some View {
    BarButton(action: { menu.expand(bar: ctx.id) }) {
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
      // Hug the name (capped at 200) so the hover capsule fits it.
      .frame(maxWidth: 200, alignment: .leading)
      .fixedSize(horizontal: true, vertical: false)
      .frame(height: 30)
      .clipped()
      .animation(Theme.spring, value: app.name)
    }
  }

  // MARK: Unfolded: ‹  App  File  Edit  …  »

  private var menuStrip: some View {
    let (shown, more) = fit()
    return HStack(spacing: 0) {
      BarButton(action: { menu.collapse() }) {
        Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.dim)
      }
      ForEach(Array(shown.enumerated()), id: \.element.id) { i, title in
        PopupButton(id: "appmenu.\(title.id)", group: "appmenu", onOpen: { menu.load(title) }) {
          if i == 0 {
            HStack(spacing: 6) {
              if let icon = app.icon {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: 16, height: 16)
              }
              Text(title.title).font(.system(size: 12, weight: .bold))
            }
          } else {
            Text(title.title).font(Theme.font).opacity(title.enabled ? 1 : 0.4)
          }
        } popup: {
          AppMenuPopup(root: .menu(title))
        }
        .transition(.opacity.combined(with: .offset(x: -8)))
      }
      if !more.isEmpty {
        PopupButton(id: "appmenu.more", group: "appmenu") {
          Image(systemName: "chevron.right.2").font(.system(size: 10, weight: .bold))
        } popup: {
          AppMenuPopup(root: .overflow(more))
        }
        .transition(.opacity)
      }
    }
    .fixedSize()
  }

  /// Splits the titles into those that fit in `room` and the rest (behind "»").
  private func fit() -> ([MenuNode], [MenuNode]) {
    let titles = menu.titles
    guard !titles.isEmpty else { return ([], []) }
    let regular = NSFont.systemFont(ofSize: 12, weight: .semibold)
    let bold = NSFont.systemFont(ofSize: 12, weight: .bold)
    let widths = titles.enumerated().map { i, t in
      (t.title as NSString).size(withAttributes: [.font: i == 0 ? bold : regular]).width + 16 + (i == 0 ? 22 : 0)
    }
    let budget = room - 28 // "‹"
    if widths.reduce(0, +) <= budget { return (titles, []) }
    var used: CGFloat = 32 // "»"
    var n = 0
    while n < widths.count, used + widths[n] <= budget { used += widths[n]; n += 1 }
    n = max(n, 1)
    return (Array(titles.prefix(n)), Array(titles.dropFirst(n)))
  }
}

// MARK: - Media (centre)

struct MediaWidget: View {
  /// Space available between the left and right groups (the island must fit inside it).
  let room: CGFloat
  @ObservedObject private var media = MediaStore.shared
  /// Natural (untruncated) width of "title  artist".
  @State private var natural: CGFloat = 0

  // island padding (3+3) + button padding (8+8) + stroke
  private var labelWidth: CGFloat { min(320, room - 24) }
  // artwork 18 + equalizer 10.5 + two 8pt gaps
  private var textRoom: CGFloat { max(0, labelWidth - 44.5) }
  private var textWidth: CGFloat { min(natural, textRoom) }
  private var truncated: Bool { natural > textRoom + 0.5 }
  private var visible: Bool { media.hasMedia && labelWidth >= 110 }

  var body: some View {
    ZStack {
      if visible {
        Island {
          PopupButton(id: "media") {
            HStack(spacing: 8) {
              Artwork(image: media.artwork, size: 18, radius: 4)
              // The text keeps its natural layout and is clipped by an animated width with a
              // soft fade, so resizing glides instead of jumping between truncations.
              HStack(spacing: 8) {
                Text(media.title)
                if !media.artist.isEmpty { Text(media.artist).foregroundStyle(Theme.dim) }
              }
              .font(Theme.font)
              .lineLimit(1)
              .fixedSize()
              .background(GeometryReader { g in
                Color.clear
                  .onAppear { natural = g.size.width }
                  .onChange(of: g.size.width) { _, w in natural = w }
              })
              .frame(width: textWidth, alignment: .leading)
              .mask(
                HStack(spacing: 0) {
                  Rectangle()
                  LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: truncated ? 22 : 0)
                }
              )
              EqualizerBars(playing: media.playing)
            }
          } popup: {
            MediaPopup()
          }
        }
        .transition(.scale(scale: 0.85).combined(with: .opacity))
      }
    }
    .animation(Theme.spring, value: visible)
    .animation(Theme.spring, value: truncated)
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
      if media.canSeek { MediaProgress() }
      HStack(spacing: media.canSeek ? 8 : 22) {
        MediaButton(symbol: "backward.fill", size: media.canSeek ? 11 : 15, subtle: media.canSeek) { media.command("previous") }
        if media.canSeek {
          MediaButton(symbol: "gobackward.15", size: 17) { media.skip(-15) }
        }
        MediaButton(symbol: media.playing ? "pause.fill" : "play.fill", size: 22, prominent: true) {
          media.command("togglePlayPause")
        }
        if media.canSeek {
          MediaButton(symbol: "goforward.15", size: 17) { media.skip(15) }
        }
        MediaButton(symbol: "forward.fill", size: media.canSeek ? 11 : 15, subtle: media.canSeek) { media.command("next") }
      }
    }
    .frame(width: 240)
    .padding(.vertical, 4)
    .onAppear { media.fastPolling = true }
    .onDisappear { media.fastPolling = false }
  }
}

/// Elapsed / remaining time with a thin progress bar (extrapolated between reports).
struct MediaProgress: View {
  @ObservedObject private var media = MediaStore.shared

  var body: some View {
    TimelineView(.periodic(from: .now, by: 0.5)) { tl in
      let pos = media.position(at: tl.date)
      let frac = media.duration > 0 ? pos / media.duration : 0
      VStack(spacing: 4) {
        GeometryReader { g in
          Capsule().fill(Color.white.opacity(0.12))
            .overlay(alignment: .leading) {
              Capsule().fill(Theme.accent).frame(width: max(4, g.size.width * frac))
            }
        }
        .frame(height: 4)
        HStack {
          Text(Self.format(pos))
          Spacer()
          Text("-" + Self.format(media.duration - pos))
        }
        .font(.system(size: 10, weight: .medium).monospacedDigit())
        .foregroundStyle(Theme.dim)
      }
      .animation(.linear(duration: 0.5), value: frac)
    }
  }

  static func format(_ t: Double) -> String {
    let s = max(0, Int(t.rounded(.down)))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                     : String(format: "%d:%02d", s / 60, s % 60)
  }
}

struct MediaButton: View {
  let symbol: String
  let size: CGFloat
  var prominent = false
  var subtle = false
  let action: () -> Void
  @State private var hovering = false

  var body: some View {
    Image(systemName: symbol)
      .font(.system(size: size, weight: .bold))
      .contentTransition(.symbolEffect(.replace))
      .foregroundStyle(prominent ? Theme.crust : subtle ? Theme.dim : Theme.text)
      .frame(width: prominent ? 46 : subtle ? 28 : 34, height: prominent ? 46 : subtle ? 28 : 34)
      .background(Circle().fill(prominent ? Theme.accent : Color.white.opacity(hovering ? 0.12 : 0)))
      .scaleEffect(hovering ? 1.08 : 1)
      .contentShape(Circle())
      .onHover { h in withAnimation(Theme.snappy) { hovering = h } }
      .onTapGesture(perform: action)
  }
}
