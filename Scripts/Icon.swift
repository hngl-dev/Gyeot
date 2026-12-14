import AppKit
import SwiftUI

private struct Icon: View {
    var body: some View {
        let tile = RoundedRectangle(cornerRadius: 192, style: .continuous)
        ZStack {
            tile.fill(
                LinearGradient(
                    colors: [
                        Color(red: 0.22, green: 0.86, blue: 0.95), Color(red: 0.08, green: 0.48, blue: 0.87),
                        Color(red: 0.11, green: 0.17, blue: 0.59),
                    ], startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .shadow(color: .black.opacity(0.26), radius: 18, y: 17)
            ZStack {
                Circle().fill(
                    RadialGradient(
                        colors: [.white.opacity(0.89), .cyan.opacity(0.28), .clear], center: .center, startRadius: 4,
                        endRadius: 462)
                ).frame(width: 980, height: 980).offset(x: -280, y: -390)
                Ellipse().fill(
                    .linearGradient(
                        colors: [.cyan.opacity(0.1), .cyan.opacity(0.84)], startPoint: .top, endPoint: .bottom)
                ).frame(width: 1040, height: 350).rotationEffect(.degrees(-25)).offset(x: 56, y: 325)
                Ellipse().stroke(
                    LinearGradient(
                        colors: [.clear, .white.opacity(0.32), .clear], startPoint: .leading, endPoint: .trailing),
                    lineWidth: 4
                ).frame(width: 1070, height: 360).rotationEffect(.degrees(-25)).offset(x: 46, y: 254)
                GyeotLogo().fill(
                    LinearGradient(
                        colors: [.white, .white, Color(red: 0.77, green: 0.92, blue: 1)], startPoint: .top,
                        endPoint: .bottom)
                )
                .frame(width: 682, height: 682).shadow(color: Color.indigo.opacity(0.45), radius: 19, y: 22)
            }.frame(width: 824, height: 824).clipShape(tile)
            tile.strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.95), .clear, .white.opacity(0.57)], startPoint: .topLeading,
                    endPoint: .bottomTrailing), lineWidth: 8)
        }.frame(width: 824, height: 824).frame(width: 1024, height: 1024).saturation(0)
    }
}

@main enum AppIcon {
    @MainActor static func main() throws {
        let dir = URL(fileURLWithPath: CommandLine.arguments[1])
        let renderer = ImageRenderer(content: Icon())
        for size in [16, 32, 128, 256, 512] {
            for factor in [1, 2] {
                renderer.scale = CGFloat(size * factor) / 1024
                let file = "icon_\(size)x\(size)" + (factor == 1 ? "" : "@2x") + ".png"
                guard let cg = renderer.cgImage,
                    let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
                else { throw CocoaError(.fileWriteUnknown) }
                try png.write(to: dir.appendingPathComponent(file))
            }
        }
    }
}
