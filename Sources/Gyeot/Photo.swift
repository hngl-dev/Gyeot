import AppKit
import ImageIO
import SwiftUI

// 붙여넣은 한 장만 사용하며 원본 파일 경로와 위치 메타데이터는 전송하지 않습니다.
enum PastedPhoto {
    static func jpeg(_ data: Data, limit: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.88])
    }
}

struct PhotoPreview: View {
    let data: Data
    let size: CGFloat
    var body: some View {
        if let image = NSImage(data: data) {
            Image(nsImage: image).resizable().scaledToFill()
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: size * 0.18))
                .accessibilityLabel("첨부 이미지")
        }
    }
}
