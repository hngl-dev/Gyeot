import Foundation

/// 그리기와 마우스 입력에 동일한 눈금 좌표를 씁니다.
public struct EffortAxis {
    public let points: [CGFloat]

    public init(stops: [String], width: CGFloat) {
        let inset: CGFloat = 13
        let span = max(0, width - 2 * inset)
        let last = stops.count - 1
        let maxIndex = stops.firstIndex(of: "max")
        points = stops.indices.map { i in
            // Max 뒤에 추가 단계가 있는 모델은 트랙의 마지막 1/4을 그 단계들에 둡니다.
            let fraction: CGFloat
            if let m = maxIndex, m > 0 && m < last {
                if i < m, m > 1, stops[m - 1] == "xhigh" {
                    fraction = 0.5 * CGFloat(i) / CGFloat(m - 1)
                } else if i <= m {
                    fraction = 0.75 * CGFloat(i) / CGFloat(m)
                } else {
                    fraction = 0.75 + 0.25 * CGFloat(i - m) / CGFloat(last - m)
                }
            } else {
                fraction = CGFloat(i) / CGFloat(max(last, 1))
            }
            return inset + span * fraction
        }
    }

    public func index(at x: CGFloat) -> Int? {
        points.indices.min { abs(points[$0] - x) < abs(points[$1] - x) }
    }
}
