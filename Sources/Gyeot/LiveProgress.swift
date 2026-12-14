import GyeotCore
import SwiftUI

struct LiveProgress: View {
    let turn: Exchange
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let sections = turn.liveSections
        VStack(alignment: .leading, spacing: 16) {
            ForEach(sections) { section in
                Group {
                    if let message = section.message {
                        ReportBody(source: message)
                    } else {
                        ToolSummary(entries: section.entries)
                    }
                }.transition(reduced ? .identity : .opacity.combined(with: .offset(y: 4)))
            }
            if !turn.reply.isEmpty && turn.mode != .tasks {
                ReportBody(source: turn.reply)
            }
            CurrentOperation(turn: turn)
        }
        .padding(.vertical, 4)
        .animation(reduced ? nil : .smooth(duration: 0.2), value: sections.count)
    }
}

private struct ToolSummary: View {
    let entries: ArraySlice<ProgressEntry>
    @State private var open = false
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var label: (symbol: String, text: String) {
        let count = entries.count
        guard let first = entries.first else { return ("terminal", "작업 내역") }
        let kind = first.text.components(separatedBy: " · ")[0]
        let same = entries.allSatisfy { $0.text.components(separatedBy: " · ")[0] == kind }
        if !same {
            let commands = entries.filter { $0.text.hasPrefix("터미널 실행") }.count
            if commands > 0 { return ("terminal", "명령 \(commands)개 실행 · 다른 작업 \(count - commands)개") }
            return ("square.stack.3d.up", "도구 \(count)회 사용")
        }
        switch kind {
        case "터미널 실행": return ("terminal", count == 1 ? "명령을 실행했습니다" : "명령 \(count)개를 실행했습니다")
        case "파일 읽기", "Read": return ("book", count == 1 ? "파일을 읽었습니다" : "파일 \(count)개를 읽었습니다")
        case "파일 검색", "Grep", "Glob": return ("magnifyingglass", "파일을 검색했습니다")
        case "폴더 확인": return ("folder", "폴더를 확인했습니다")
        case "파일 변경", "Edit", "Write": return ("square.and.pencil", "파일 변경 작업을 실행했습니다")
        case "웹 검색", "WebSearch": return ("globe", "웹을 검색했습니다")
        case "이미지 확인": return ("photo.on.rectangle", "이미지 \(count)개 확인")
        default: return ("wrench.and.screwdriver", first.text + (count > 1 ? " · \(count)회" : ""))
        }
    }
    var body: some View {
        let summary = label
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(reduced ? nil : .smooth(duration: 0.21)) { open.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: summary.symbol).font(.system(size: 12)).frame(width: 16)
                    Text(summary.text).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(hovered || open ? 0.8 : 0.51))
                .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                .contentShape(.rect)
            }.buttonStyle(.plain).actionPointer().onHover { hovered = $0 }
                .accessibilityLabel(summary.text + (open ? " 접기" : " 펼치기"))
            if open {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(entries.indices, id: \.self) { index in
                        let entry = entries[index]
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            if let time = entry.seconds {
                                Text(Exchange.duration(time)).font(.caption.monospacedDigit()).foregroundStyle(
                                    .secondary)
                            }
                            Text(entry.preview ?? entry.text).font(
                                .system(size: 13, design: entry.preview == nil ? .default : .monospaced)
                            )
                            .foregroundStyle(.white.opacity(0.76)).textSelection(.enabled)
                        }
                    }
                }
                .padding(.leading, 14).padding(.vertical, 3)
                .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.12)).frame(width: 1) }
                .padding(.leading, 7).transition(.opacity)
            }
        }
    }
}

private struct CurrentOperation: View {
    let turn: Exchange
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var glowing = false

    var body: some View {
        HStack(spacing: 8) {
            if let title = turn.runningActivity {
                Image(
                    systemName: title.hasPrefix("터미널") ? "terminal" : title.hasPrefix("파일") ? "doc.text" : "gearshape"
                )
                .font(.system(size: 12)).frame(width: 16)
            }
            Text(turn.currentActivity).lineLimit(1).truncationMode(.tail)
                .contentTransition(.opacity)
                .animation(reduced ? nil : .easeOut(duration: 0.16), value: turn.currentActivity)
            TimelineView(.periodic(from: .now, by: 1)) { time in
                Text("·  " + Exchange.duration(max(0, Int(time.date.timeIntervalSince(turn.started)))))
                    .font(.system(size: 12)).monospacedDigit().fixedSize()
            }.foregroundStyle(.white.opacity(0.48))
        }
        .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
        .font(.system(size: 13))
        .foregroundStyle(.white.opacity(reduced ? 0.63 : (glowing ? 0.77 : 0.46)))
        .animation(reduced ? nil : .easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: glowing)
        .onAppear { glowing = true }
        .accessibilityElement(children: .combine)
    }
}
