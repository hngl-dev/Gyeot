import CoreGraphics
import Foundation

/// 다른 해상도에서도 화면의 같은 쪽에 남도록 이동할 수 있는 범위 안에서 비율을 저장합니다.
public struct PanelPosition: Codable, Equatable {
    private let x, y: CGFloat

    public init(origin: CGPoint, size: CGSize, screen: CGRect) {
        func ratio(_ offset: CGFloat, span: CGFloat) -> CGFloat {
            span > 0 ? min(1, max(0, offset / span)) : 0.5
        }
        x = ratio(origin.x - screen.minX, span: screen.width - size.width)
        y = ratio(origin.y - screen.minY, span: screen.height - size.height)
    }

    public func origin(size: CGSize, screen: CGRect) -> CGPoint {
        CGPoint(
            x: round(screen.minX + (screen.width - size.width) * x),
            y: round(screen.minY + (screen.height - size.height) * y))
    }
}

/// 저장하는 좌표는 항상 접힌 입력창 기준입니다. 위쪽 공간이 모자란 만큼만 아래로 내립니다.
public enum QuickPanelLayout {
    public static let compact = CGSize(width: 590, height: 340)
    public static let header: CGFloat = 48
    public static let maxTranscript: CGFloat = 370

    public static func frame(anchor: CGPoint, transcript: CGFloat?, screen: CGRect) -> CGRect {
        let extra = transcript.map { header + min(maxTranscript, max(150, ceil($0))) } ?? 0
        let height = max(compact.height, min(screen.height, compact.height + extra))
        return CGRect(x: anchor.x, y: min(anchor.y, screen.maxY - height), width: compact.width, height: height)
    }
}
