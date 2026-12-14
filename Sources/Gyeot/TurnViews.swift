import AppKit
import GyeotCore
import SwiftUI

struct TurnProgress: View {
    let turn: Exchange
    @Binding var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var hovered = false

    private func heading(_ count: Int) -> String {
        if let time = turn.elapsed {
            return Exchange.duration(time) + (turn.stage == .done ? " 작업함" : " 작업 후 " + turn.stage.rawValue)
        }
        if turn.stage.active { return Exchange.duration(max(0, Int(Date().timeIntervalSince(turn.started)))) + " 작업 중" }
        if count > 0 { return "도구 사용 · \(count)회" }
        return "작업 내역"
    }

    var body: some View {
        let entries = turn.history
        let tools = entries.filter { $0.kind == .tool }.count
        let title = heading(tools)
        VStack(alignment: .leading, spacing: 9) {
            Button {
                withAnimation(reduced ? nil : .smooth(duration: 0.21)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text(title).monospacedDigit()
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(hovered ? 0.92 : 0.63))
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .background(.primary.opacity(hovered ? 0.045 : 0), in: .rect(cornerRadius: 7))
                .contentShape(.rect)
            }.buttonStyle(.plain).actionPointer().onHover { hovered = $0 }
                .accessibilityLabel(title + (expanded ? " 접기" : " 펼치기"))
                .help(expanded ? "작업 내역 접기" : "작업 내역 펼치기")

            if expanded {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        Text(turn.mode.rawValue)
                        Text(turn.model)
                        if let effort = turn.effort, !effort.isEmpty { Text(effort.effortName) }
                        if let access = turn.access { Text(access.title) }
                        if tools > 0 { Text("· 도구 사용 \(tools)회") }
                    }.font(.caption).foregroundStyle(.secondary)
                    ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(entry.seconds.map(Exchange.duration) ?? "\(index + 1)")
                                .font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                                .frame(minWidth: 36, alignment: .trailing)
                            if entry.kind == .tool {
                                Label(entry.text, systemImage: entry.text.hasPrefix("파일") ? "doc.text" : "terminal")
                                    .font(.callout).foregroundStyle(.white.opacity(0.72)).textSelection(.enabled)
                            } else {
                                ReportBody(source: entry.text)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let summary = turn.reasoningSummary, !summary.isEmpty {
                        Text(summary).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                .padding(.leading, 15).padding(.vertical, 4)
                .overlay(alignment: .leading) { Capsule().fill(.primary.opacity(0.1)).frame(width: 2) }
                .transition(.opacity)
            }
        }
    }
}

struct ContinueButton: View {
    @ObservedObject var state: Workspace
    let turn: Exchange

    var body: some View {
        GlassMenuButton(
            title: "여기서 이어가기", width: 314,
            entries: {
                [
                    MenuEntry(
                        "새 세션에서 이어가기", "bubble.left.and.bubble.right",
                        detail: "이 답변까지의 대화를 복사합니다."
                    ) { state.branch(turn, worktree: false) },
                    MenuEntry(
                        "워크트리에서 이어가기", "arrow.triangle.branch",
                        detail: "별도의 Git 작업 폴더와 세션을 만듭니다."
                    ) { state.branch(turn, worktree: true) },
                ]
            }
        ) {
            Image(systemName: "arrow.triangle.branch").font(.system(size: 13)).frame(width: 29, height: 29)
        }.foregroundStyle(.secondary)
    }
}

struct ChangesCard: View {
    @ObservedObject var state: Workspace
    let turn: Exchange
    let changes: TurnChanges
    @State private var all = false
    @State private var detail = false
    @State private var selected: String?
    @Environment(\.accessibilityReduceMotion) private var reduced

    private func highlight(_ patch: String) -> AttributedString {
        var result = AttributedString()
        for line in patch.split(separator: "\n") {
            var segment = AttributedString(String(line) + "\n")
            if line.hasPrefix("+") { segment.foregroundColor = .mint }
            if line.hasPrefix("-") { segment.foregroundColor = Color(red: 1, green: 0.56, blue: 0.54) }
            if line.hasPrefix("@@") { segment.foregroundColor = .cyan }
            result += segment
        }
        return result
    }

    private func counts(_ edits: [FileEdit]) -> some View {
        HStack(spacing: 6) {
            Text("+\(edits.reduce(0) { $0 + $1.added })").foregroundStyle(Color(red: 0.31, green: 0.82, blue: 0.7))
            Text("−\(edits.reduce(0) { $0 + $1.removed })").foregroundStyle(Color(red: 1, green: 0.45, blue: 0.43))
        }.font(.system(size: 13)).monospacedDigit()
    }

    var body: some View {
        let files = changes.files
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                Image(systemName: "doc.badge.plus").font(.title3).foregroundStyle(.secondary)
                    .frame(width: 37, height: 37).background(.black.opacity(0.28), in: .rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text("파일 \(files.count)개 변경").font(.system(size: 14, weight: .medium))
                    counts(files)
                }
                Spacer()
                if changes.undone {
                    Text("취소됨").foregroundStyle(.secondary)
                } else if changes.canUndo && !state.index.archived(state.current.id) {
                    Button {
                        state.undo(turn)
                    } label: {
                        Label("실행 취소", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.plain).controlHover().foregroundStyle(.secondary).disabled(state.current.active)
                }
                Button("변경 사항 보기") {
                    selected = nil
                    detail = true
                }.buttonStyle(.bordered).controlHover(.capsule)
            }.padding(13)
            Divider()
            ForEach(Array(files.prefix(all ? files.count : 3).enumerated()), id: \.offset) { _, file in
                Button {
                    selected = file.path
                    detail = true
                } label: {
                    HStack {
                        Text(file.path).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        counts([file])
                    }.padding(.horizontal, 13).frame(height: 35).contentShape(.rect)
                }.buttonStyle(.plain).controlHover().help(file.path)
            }
            if files.count > 3 {
                Divider()
                Button {
                    withAnimation(reduced ? nil : .smooth(duration: 0.2)) { all.toggle() }
                } label: {
                    HStack {
                        Text(all ? "접기" : "파일 \(files.count - 3)개 더 보기")
                        Image(systemName: "chevron.down").font(.caption).rotationEffect(.degrees(all ? 180 : 0))
                        Spacer()
                    }.padding(.horizontal, 13).frame(height: 35).contentShape(.rect)
                }.buttonStyle(.plain).controlHover()
            }
        }.background(.primary.opacity(0.037), in: .rect(cornerRadius: 13))
            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.09)).allowsHitTesting(false) }
            .sheet(isPresented: $detail) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("변경 사항").font(.headline)
                        counts(files)
                        Spacer()
                        Button("닫기") { detail = false }.controlHover(.capsule).keyboardShortcut(.cancelAction)
                    }
                    Text("작업 중 같은 폴더를 직접 편집한 내용이 포함될 수 있습니다.").foregroundStyle(.secondary)
                    ScrollViewReader { reader in
                        ScrollView([.horizontal, .vertical]) {
                            LazyVStack(alignment: .leading, spacing: 16) {
                                ForEach(Array(files.enumerated()), id: \.offset) { _, file in
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(file.path).font(.headline)
                                        Text(highlight(file.patch)).font(.system(size: 12, design: .monospaced))
                                            .textSelection(.enabled)
                                    }.id(file.path)
                                }
                            }
                        }.onAppear { if let selected { reader.scrollTo(selected, anchor: .topLeading) } }
                    }
                }.padding(20).frame(width: 730, height: 500).preferredColorScheme(.dark)
            }
    }
}
