import Combine
import SwiftUI

// Status values (SSID, percentages) stay folded behind their icons and unfold only when
// something happens: a change worth noticing flashes the value for a few seconds, a
// warning state keeps it visible, and hovering the status island unfolds everything.

enum RevealKey: Hashable {
  case wifi, bluetooth, volume, battery
}

/// Which status values are currently "flashed" open after an event (shared by every bar).
final class RevealStore: ObservableObject {
  static let shared = RevealStore()

  @Published private(set) var active: Set<RevealKey> = []
  private var tokens: [RevealKey: UUID] = [:]
  private var bag: Set<AnyCancellable> = []

  private init() {
    let audio = AudioStore.shared, battery = BatteryStore.shared
    let wifi = WiFiStore.shared, bt = BluetoothStore.shared

    // Volume: level, mute or output device changed.
    Publishers.CombineLatest3(audio.$volume.map { ($0 * 100).rounded() }, audio.$muted, audio.$current.map { $0?.id })
      .map { "\($0)|\($1)|\(String(describing: $2))" }
      .removeDuplicates().dropFirst()
      .sink { [weak self] _ in self?.flash(.volume, 2) }
      .store(in: &bag)

    // Battery: charger plugged in / unplugged.
    battery.$onAC.removeDuplicates().dropFirst()
      .sink { [weak self] _ in self?.flash(.battery, 3) }
      .store(in: &bag)

    // Wi-Fi: joined another network or dropped.
    wifi.$ssid.removeDuplicates().dropFirst()
      .sink { [weak self] _ in self?.flash(.wifi, 3) }
      .store(in: &bag)

    // Bluetooth: a device connected or disconnected.
    bt.$devices.map { Set($0.filter(\.connected).map(\.address)) }
      .removeDuplicates().dropFirst()
      .sink { [weak self] _ in self?.flash(.bluetooth, 3) }
      .store(in: &bag)
  }

  func flash(_ key: RevealKey, _ seconds: Double) {
    let token = UUID()
    tokens[key] = token
    if !active.contains(key) { _ = withAnimation(Theme.spring) { active.insert(key) } }
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
      guard let self, self.tokens[key] == token else { return }
      _ = withAnimation(Theme.spring) { self.active.remove(key) }
    }
  }
}

private struct StatusHoverKey: EnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  /// True while the pointer is over the status island: every value is unfolded.
  var statusHover: Bool {
    get { self[StatusHoverKey.self] }
    set { self[StatusHoverKey.self] = newValue }
  }
}

extension AnyTransition {
  /// How a folded value slides out from behind its icon.
  static var unfold: AnyTransition {
    // Removal fades out quickly: the neighbours slide over the space at once, so a slow
    // fade would overlap them.
    .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.6, anchor: .leading)),
                removal: .opacity.combined(with: .scale(scale: 0.6, anchor: .leading))
                  .animation(.easeOut(duration: 0.1)))
  }
}
