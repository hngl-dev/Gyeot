import AppKit
import GyeotCore
import SwiftUI

extension Provider {
    private static let logos: [Provider: NSImage] = {
        let bundle: Bundle = Bundle.main.bundleURL.pathExtension == "app" ? .main : .module
        let files: [Provider: String] = [
            .codex: "openai", .claude: "claude-color", .agy: "antigravity-color", .grok: "grok", .cursor: "cursor",
        ]
        return files.compactMapValues { name in
            guard let url = bundle.url(forResource: name, withExtension: "png", subdirectory: "ProviderLogos"),
                let image = NSImage(contentsOf: url)
            else { return nil }
            image.size = NSSize(width: 16, height: 16)
            image.isTemplate = ["openai", "grok", "cursor"].contains(name)
            return image
        }
    }()

    var logo: NSImage? { Self.logos[self] }
}

struct ProviderLogo: View {
    let provider: Provider
    var size: CGFloat = 16

    var body: some View {
        if let logo = provider.logo {
            Image(nsImage: logo)
                .renderingMode(logo.isTemplate ? .template : .original)
                .resizable().interpolation(.high).scaledToFit()
                .frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}
