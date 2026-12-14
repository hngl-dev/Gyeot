import AppKit
import GyeotCore
import SwiftUI

extension ReportLink {
    fileprivate static let tint = NSColor(srgbRed: 0.65, green: 0.8, blue: 0.95, alpha: 1)

    @MainActor fileprivate func open(using open: OpenURLAction?) {
        if url.isFileURL {
            let file = url.resolvingSymlinksInPath()
            let preview = [
                "md", "txt", "pdf", "png", "jpg", "jpeg", "gif", "heic", "webp", "mov", "mp4", "m4v", "mp3", "wav",
            ]
            if preview.contains(file.pathExtension.lowercased()),
                !FileManager.default.isExecutableFile(atPath: file.path)
            {
                NSWorkspace.shared.open(file)
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([file])
            }
        } else {
            open?(url)
        }
    }
}

struct ReportFooter: View {
    let links: [ReportContent.Item]
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(links) { item in
                    if item.id != links.first?.id { Text("·").foregroundStyle(.secondary) }
                    Button {
                        item.target.open(using: openURL)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: item.target.symbol).font(.system(size: 12))
                            Text(item.title)
                        }
                        .font(.system(size: 14))
                        .foregroundStyle(Color(nsColor: ReportLink.tint))
                        .fixedSize().frame(height: 25).contentShape(.rect)
                    }
                    .buttonStyle(.plain).controlHover()
                    .accessibilityLabel(item.title).accessibilityAddTraits(.isLink)
                    .help(item.id.isFileURL ? item.id.path : item.id.absoluteString)
                }
            }
        }
        .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }
}

struct ReportLine: View {
    let text: AttributedString
    let heading: Bool

    var body: some View {
        if text.runs.contains(where: { $0.link != nil }) {
            LinkedLine(text: text, heading: heading)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(text).font(.system(size: heading ? 17 : 14, weight: heading ? .semibold : .regular))
                .lineSpacing(5).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// 텍스트와 아이콘이 하나의 링크가 되도록 같은 범위에 URL을 지정합니다.
private struct LinkedLine: NSViewRepresentable {
    let text: AttributedString
    let heading: Bool
    @Environment(\.openURL) private var openURL

    final class Coordinator: NSObject, NSTextViewDelegate {
        var source: AttributedString?
        var open: OpenURLAction?
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = link as? URL, let destination = ReportLink(url) else { return true }
            destination.open(using: open)
            return true
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView(frame: .zero)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        view.delegate = context.coordinator
        view.linkTextAttributes = [
            .foregroundColor: ReportLink.tint, .cursor: NSCursor.pointingHand, .underlineStyle: 0,
        ]
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }
    func updateNSView(_ view: NSTextView, context: Context) {
        context.coordinator.open = openURL
        guard context.coordinator.source != text else { return }
        context.coordinator.source = text
        let storage = NSMutableAttributedString()
        let size: CGFloat = heading ? 17 : 14
        for (url, range) in text.runs[\.link] {
            let start = storage.length
            let target = url.flatMap(ReportLink.init)
            if let target,
                let image = NSImage(systemSymbolName: target.symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(
                        .init(pointSize: size - 2, weight: .regular).applying(.init(paletteColors: [ReportLink.tint])))
            {
                let icon = NSTextAttachment()
                icon.image = image
                icon.bounds = NSRect(x: 0, y: -2, width: image.size.width, height: image.size.height)
                storage.append(NSAttributedString(attachment: icon))
                storage.append(
                    NSAttributedString(string: "\u{00a0}", attributes: [.font: NSFont.systemFont(ofSize: size)]))
            }
            for run in text[range].runs {
                let style = run.inlinePresentationIntent
                let weight: NSFont.Weight =
                    heading || style?.contains(.stronglyEmphasized) == true ? .semibold : .regular
                let font =
                    style?.contains(.code) == true
                    ? NSFont.monospacedSystemFont(ofSize: size - 1, weight: weight)
                    : NSFont.systemFont(ofSize: size, weight: weight)
                var title = String(text[run.range].characters)
                if target != nil && title.count < 36 {
                    title = title.map { $0 == " " ? "\u{00a0}" : String($0) }.joined(separator: "\u{2060}")
                }
                storage.append(
                    NSAttributedString(
                        string: title,
                        attributes: [
                            .font: font,
                            .foregroundColor: target == nil ? NSColor(white: 0.90, alpha: 1) : ReportLink.tint,
                        ]))
            }
            if let target {
                storage.addAttributes(
                    [.link: target.url, .toolTip: target.url.isFileURL ? target.url.path : target.url.absoluteString],
                    range: NSRange(location: start, length: storage.length - start))
            }
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        storage.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: storage.length))
        view.textStorage?.setAttributedString(storage)
        view.invalidateIntrinsicContentSize()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        guard let container = nsView.textContainer, let manager = nsView.layoutManager else { return nil }
        let width = max(1, proposal.width ?? 750)
        // SwiftUI는 실제 폭을 정한 뒤에도 이상적인 폭으로 다시 측정할 수 있습니다.
        let displayedSize = container.size
        defer { container.size = displayedSize }
        container.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(manager.usedRect(for: container).height) + 1)
    }
}
