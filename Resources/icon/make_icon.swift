// Renders MyBar's app icon (1024×1024 PNG) with SwiftUI.
//   swift Resources/icon/make_icon.swift Resources/icon/icon_1024.png
// Theme matches the bar: Catppuccin Mocha with the pink accent.
import AppKit
import SwiftUI

extension Color {
  init(hex: UInt32, opacity: Double = 1) {
    self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
              blue: Double(hex & 0xff) / 255, opacity: opacity)
  }
}

let pink = Color(hex: 0xf5c2e7)
let mauve = Color(hex: 0xcba6f7)
let blue = Color(hex: 0x89b4fa)
let text = Color(hex: 0xcdd6f4)

/// One tiled window: faint glass pane with a title-bar row of dots.
struct Pane: View {
  var active = false
  var body: some View {
    RoundedRectangle(cornerRadius: 30, style: .continuous)
      .fill(LinearGradient(colors: [Color.white.opacity(active ? 0.10 : 0.06), Color.white.opacity(0.025)],
                           startPoint: .top, endPoint: .bottom))
      .overlay(alignment: .topLeading) {
        HStack(spacing: 10) {
          ForEach(0..<3, id: \.self) { _ in Circle().fill(Color.white.opacity(active ? 0.35 : 0.18)).frame(width: 14, height: 14) }
        }
        .padding(22)
      }
      .overlay(
        RoundedRectangle(cornerRadius: 30, style: .continuous)
          .strokeBorder(active ? pink : Color.white.opacity(0.10), lineWidth: active ? 7 : 2)
      )
      .shadow(color: active ? pink.opacity(0.35) : .clear, radius: 18)
  }
}

struct Icon: View {
  private let tile = RoundedRectangle(cornerRadius: 185, style: .continuous)

  var body: some View {
    ZStack {
      // Squircle body
      tile
        .fill(LinearGradient(colors: [Color(hex: 0x2b2c40), Color(hex: 0x1e1e2e), Color(hex: 0x11111b)],
                             startPoint: .top, endPoint: .bottom))
        .overlay(
          // soft accent glow from the top-left
          tile.fill(RadialGradient(colors: [mauve.opacity(0.22), .clear], center: UnitPoint(x: 0.2, y: 0.05),
                                   startRadius: 0, endRadius: 620))
        )
        .overlay(tile.strokeBorder(Color.white.opacity(0.09), lineWidth: 3))
        .frame(width: 824, height: 824)
        .shadow(color: .black.opacity(0.45), radius: 24, y: 14)

      VStack(spacing: 34) {
        // The bar
        HStack(spacing: 0) {
          // spaces island
          HStack(spacing: 16) {
            Circle().fill(text.opacity(0.35)).frame(width: 22, height: 22)
            Capsule().fill(pink).frame(width: 104, height: 46)
              .shadow(color: pink.opacity(0.6), radius: 14)
            Circle().fill(text.opacity(0.35)).frame(width: 22, height: 22)
          }
          .padding(.horizontal, 22)
          .frame(height: 70)
          .background(Capsule().fill(Color.white.opacity(0.07)))
          Spacer()
          // status island
          HStack(spacing: 14) {
            ForEach(0..<3, id: \.self) { _ in Circle().fill(text.opacity(0.55)).frame(width: 16, height: 16) }
            Capsule().fill(text.opacity(0.75)).frame(width: 58, height: 16)
          }
          .padding(.horizontal, 24)
          .frame(height: 70)
          .background(Capsule().fill(Color.white.opacity(0.07)))
        }
        .padding(.horizontal, 13)
        .frame(width: 664, height: 96)
        .background(Capsule().fill(Color(hex: 0x181825)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 2))
        .shadow(color: .black.opacity(0.4), radius: 16, y: 8)

        // yabai BSP tiling below the bar
        HStack(spacing: 22) {
          Pane(active: true).frame(width: 320)
          VStack(spacing: 22) {
            Pane()
            Pane()
          }
          .frame(width: 322)
        }
        .frame(width: 664, height: 400)
      }
      .offset(y: 6)
    }
    .frame(width: 1024, height: 1024)
  }
}

@MainActor
func render(to path: String) {
  let renderer = ImageRenderer(content: Icon())
  renderer.scale = 1
  guard let cg = renderer.cgImage else { fatalError("render failed") }
  let rep = NSBitmapImageRep(cgImage: cg)
  guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("png encode failed") }
  try! png.write(to: URL(fileURLWithPath: path))
  print("wrote \(path) (\(cg.width)×\(cg.height))")
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
MainActor.assumeIsolated { render(to: out) }
