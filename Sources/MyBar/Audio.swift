import CoreAudio
import Foundation

struct AudioDevice: Identifiable, Equatable {
  let id: AudioDeviceID
  let name: String
  let transport: UInt32

  var isBuiltIn: Bool { transport == kAudioDeviceTransportTypeBuiltIn }

  var symbol: String {
    let n = name.lowercased()
    if n.contains("airpods max") { return "airpodsmax" }
    if n.contains("airpods pro") { return "airpodspro" }
    if n.contains("airpods") { return "airpods" }
    switch transport {
    case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
    case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "tv"
    case kAudioDeviceTransportTypeBuiltIn: return "laptopcomputer"
    case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
    case kAudioDeviceTransportTypeUSB: return "hifispeaker"
    default: return "speaker.wave.2"
    }
  }
}

/// Default output device, volume and mute — driven by CoreAudio listeners (no polling).
final class AudioStore: ObservableObject {
  static let shared = AudioStore()

  @Published private(set) var devices: [AudioDevice] = []
  @Published private(set) var current: AudioDevice?
  @Published private(set) var volume: Double = 0
  @Published private(set) var muted = false
  @Published private(set) var settable = true

  private let system = AudioObjectID(kAudioObjectSystemObject)
  private var deviceListeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

  private init() {
    reloadDevices()
    bindDefault()
    listen(system, kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in self?.bindDefault() }
    listen(system, kAudioHardwarePropertyDevices) { [weak self] in
      self?.reloadDevices()
      self?.bindDefault()
    }
  }

  // MARK: CoreAudio helpers

  private static func address(_ sel: AudioObjectPropertySelector,
                              _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                              _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: element)
  }

  private static func has(_ id: AudioObjectID, _ a: AudioObjectPropertyAddress) -> Bool {
    var a = a
    return AudioObjectHasProperty(id, &a)
  }

  private static func get<T>(_ id: AudioObjectID, _ a: AudioObjectPropertyAddress, _ initial: T) -> T? {
    var a = a
    var value = initial
    var size = UInt32(MemoryLayout<T>.size)
    return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr ? value : nil
  }

  private static func string(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
    var a = address(sel)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr, let value else { return nil }
    return value.takeRetainedValue() as String
  }

  private func listen(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector, _ f: @escaping () -> Void) {
    var a = Self.address(sel)
    AudioObjectAddPropertyListenerBlock(id, &a, DispatchQueue.main) { _, _ in f() }
  }

  private func volumeElements(_ id: AudioDeviceID) -> [UInt32] {
    if Self.has(id, Self.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, 0)) { return [0] }
    return [1, 2].filter { Self.has(id, Self.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, $0)) }
  }

  // MARK: State

  private func reloadDevices() {
    var a = Self.address(kAudioHardwarePropertyDevices)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return }
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return }

    devices = ids.compactMap { id in
      var sa = Self.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
      var streamSize: UInt32 = 0
      guard AudioObjectGetPropertyDataSize(id, &sa, 0, nil, &streamSize) == noErr, streamSize > 0 else { return nil }
      let name = Self.string(id, kAudioObjectPropertyName) ?? "Unknown"
      if name.hasPrefix("CADefaultDeviceAggregate") { return nil }
      let transport = Self.get(id, Self.address(kAudioDevicePropertyTransportType), UInt32(0)) ?? 0
      return AudioDevice(id: id, name: name, transport: transport)
    }
  }

  private func bindDefault() {
    for (id, a, block) in deviceListeners {
      var a = a
      AudioObjectRemovePropertyListenerBlock(id, &a, DispatchQueue.main, block)
    }
    deviceListeners.removeAll()

    guard let id = Self.get(system, Self.address(kAudioHardwarePropertyDefaultOutputDevice), AudioDeviceID(0)),
          id != 0 else { return }
    if !devices.contains(where: { $0.id == id }) { reloadDevices() }
    current = devices.first { $0.id == id }

    for sel in [kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute] {
      for element: UInt32 in [0, 1, 2] {
        var a = Self.address(sel, kAudioObjectPropertyScopeOutput, element)
        guard AudioObjectHasProperty(id, &a) else { continue }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.readVolume() }
        AudioObjectAddPropertyListenerBlock(id, &a, DispatchQueue.main, block)
        deviceListeners.append((id, a, block))
      }
    }
    readVolume()
  }

  private func readVolume() {
    guard let id = current?.id else { return }
    let elements = volumeElements(id)
    if elements.isEmpty {
      settable = false // e.g. HDMI monitor: fixed volume
      volume = 1
    } else {
      let values = elements.compactMap {
        Self.get(id, Self.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, $0), Float32(0))
      }
      volume = Double(values.reduce(0, +) / Float32(max(values.count, 1)))
      var a = Self.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, elements[0])
      var isSettable: DarwinBoolean = false
      AudioObjectIsPropertySettable(id, &a, &isSettable)
      settable = isSettable.boolValue
    }
    let muteAddress = Self.address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, 0)
    muted = Self.has(id, muteAddress) ? (Self.get(id, muteAddress, UInt32(0)) ?? 0) != 0 : false
  }

  // MARK: Actions

  func setVolume(_ v: Double) {
    guard let id = current?.id, settable else { return }
    var value = Float32(min(1, max(0, v)))
    for element in volumeElements(id) {
      var a = Self.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, element)
      AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
    }
    if muted && value > 0 { setMuted(false) }
    volume = Double(value)
  }

  func nudge(_ delta: Double) { setVolume(volume + delta) }

  func setMuted(_ m: Bool) {
    guard let id = current?.id else { return }
    var a = Self.address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, 0)
    guard AudioObjectHasProperty(id, &a) else { return }
    var value: UInt32 = m ? 1 : 0
    AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
  }

  func select(_ device: AudioDevice) {
    var a = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
    var id = device.id
    AudioObjectSetPropertyData(system, &a, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id)
  }
}
