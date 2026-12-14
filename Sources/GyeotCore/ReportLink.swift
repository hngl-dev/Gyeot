import Foundation

public struct ReportLink: Equatable {
    public let url: URL
    public let symbol: String

    public init?(_ destination: URL) {
        switch destination.scheme?.lowercased() {
        case "http", "https":
            guard let host = destination.host, !host.isEmpty else { return nil }
            url = destination
            symbol = host == "mail.google.com" ? "envelope" : "globe"
        case "mailto":
            url = destination
            symbol = "envelope"
        case nil, "file":
            guard (destination.host ?? "").isEmpty, destination.path.hasPrefix("/"),
                !destination.path.hasPrefix("//"), !destination.path.contains("\0")
            else { return nil }
            url = URL(fileURLWithPath: destination.path, isDirectory: destination.hasDirectoryPath)
            let archive = ["zip", "tar", "gz", "7z", "rar"].contains(url.pathExtension.lowercased())
            symbol = archive || destination.hasDirectoryPath ? "folder" : "doc"
        default: return nil
        }
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    public static func parse(_ source: String) -> AttributedString {
        // 모델이 로컬 파일 경로의 공백을 인코딩하지 않은 경우도 처리합니다.
        let escaped =
            source.contains("](/")
            ? source.replacingOccurrences(
                of: #"\]\((/[^()\n]* [^()\n]*)\)"#, with: "](<$1>)", options: .regularExpression) : source
        var result =
            (try? AttributedString(
                markdown: escaped, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(source)
        if source.contains("://"), let detector {
            let text = String(result.characters)
            for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                    let range = Range(match.range, in: result),
                    result[range].runs.allSatisfy({
                        $0.link == nil && $0.inlinePresentationIntent?.contains(.code) != true
                    })
                else { continue }
                result[range].link = url
            }
        }
        return result
    }
}

public struct ReportContent {
    public struct Line {
        public let text: AttributedString
        public let heading, bullet, paragraph: Bool
    }
    public struct Item: Identifiable {
        public let title: String
        public let target: ReportLink
        public var id: URL { target.url }
    }

    public private(set) var lines = [Line]()
    public private(set) var links = [Item]()

    public init(_ source: String, collectLinks: Bool = true) {
        var seen = Set<URL>()
        var paragraph = false
        var fence: String?
        for raw in source.components(separatedBy: "\n") {
            let clean = raw.trimmingCharacters(in: .whitespaces)
            if clean.isEmpty {
                paragraph = true
                continue
            }
            if clean.hasPrefix("```") || clean.hasPrefix("~~~") {
                let marker = String(clean.prefix(3))
                if fence == nil || fence == marker { fence = fence == nil ? marker : nil }
                lines.append(Line(text: AttributedString(raw), heading: false, bullet: false, paragraph: paragraph))
                paragraph = false
                continue
            }
            let heading = fence == nil && raw.hasPrefix("#")
            let bullet = fence == nil && (raw.hasPrefix("- ") || raw.hasPrefix("* "))
            let content =
                heading
                ? String(raw.drop(while: { $0 == "#" || $0 == " " })) : (bullet ? String(raw.dropFirst(2)) : raw)
            var text = fence == nil ? ReportLink.parse(content) : AttributedString(raw)
            if collectLinks && fence == nil {
                var lastText = text.startIndex
                var hasLink = false
                for (url, range) in text.runs[\.link] {
                    let title = String(text[range].characters).trimmingCharacters(in: .whitespaces)
                    if let target = url.flatMap(ReportLink.init) {
                        hasLink = true
                        if seen.insert(target.url).inserted {
                            links.append(Item(title: title.isEmpty ? target.url.absoluteString : title, target: target))
                        }
                    } else if !title.allSatisfy({ Self.separator($0) || ".!?".contains($0) }) {
                        lastText = range.upperBound
                    }
                }
                // 문장 중간의 링크 이름은 일반 텍스트로 남기고 끝에 붙은 링크와 구분자만 떼어 냅니다.
                if hasLink && lastText != text.endIndex {
                    while lastText > text.startIndex {
                        let i = text.characters.index(before: lastText)
                        guard Self.separator(text.characters[i]) else { break }
                        lastText = i
                    }
                    text = AttributedString(text[..<lastText])
                }
                text.link = nil
            }
            guard !text.characters.isEmpty else { continue }
            lines.append(
                Line(text: text, heading: heading, bullet: bullet, paragraph: !lines.isEmpty && (paragraph || heading)))
            paragraph = false
        }
    }
    private static func separator(_ c: Character) -> Bool {
        c.isWhitespace || "·,|•:：–—-".contains(c)
    }
}
