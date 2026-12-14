import AppKit
import ApplicationServices
import GyeotCore
import SwiftUI

struct MacControlSettings: View {
    @State private var accessibility = false
    @State private var capture = false
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Mac 제어와 스킬").font(.title2.bold())
            VStack(alignment: .leading, spacing: 14) {
                guide("@", "실행 중인 앱 · 연결 앱", "Mac 앱은 창과 화면을 대상으로 작업합니다. 연결 앱은 해당 계정의 도구로 요청합니다.")
                Divider()
                guide("$", "스킬 선택", "현재 제공자와 프로젝트, 이 Mac의 스킬을 찾습니다. 파일 기반 스킬은 본문이 선택한 AI에 전달될 수 있습니다.")
            }.padding(16).background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 17))
            Text("검색어를 입력하고 ↑ ↓ 로 이동한 뒤 Enter 또는 Tab으로 선택하세요. Esc로 목록만 닫을 수 있습니다.").font(.callout).foregroundStyle(
                .secondary)
            HStack {
                Text("macOS 권한").font(.headline)
                Spacer()
                Button("다시 확인", systemImage: "arrow.clockwise") { refresh() }.controlSize(.small).buttonStyle(.glass)
                    .controlHover(.capsule)
            }
            permission("손쉬운 사용", "창의 글과 버튼을 읽고, 클릭하거나 입력합니다.", symbol: "accessibility", enabled: accessibility) {
                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
                open("Accessibility")
            }
            permission("화면 기록", "선택한 앱의 창 한 개를 이미지로 전달할 때 사용합니다.", symbol: "macwindow", enabled: capture) {
                _ = CGRequestScreenCaptureAccess()
                open("ScreenCapture")
            }
            Text("선택한 앱과 동작을 먼저 확인하세요. macOS에서는 Gyeot으로 표시될 수 있습니다. 앱을 다시 열라는 안내가 나오면 재실행 후 권한을 확인해 주세요.").font(
                .caption
            ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.padding(22).onAppear { refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                refresh()
            }
    }
    func guide(_ key: String, _ name: String, _ note: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(key).font(.system(size: 21, weight: .medium, design: .rounded)).frame(width: 37, height: 37)
                .glassEffect(.regular, in: .rect(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 5) {
                Text(name).font(.headline)
                Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    func permission(_ label: String, _ note: String, symbol: String, enabled: Bool, request: @escaping () -> Void)
        -> some View
    {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title2).frame(width: 29)
            VStack(alignment: .leading, spacing: 5) {
                Text(label).font(.headline)
                Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if enabled {
                Label("허용됨", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.green)
            } else {
                Button(label + " 설정", action: request).buttonStyle(.glass).controlSize(.small).controlHover(.capsule)
            }
        }.padding(14).background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 14))
    }
    private func refresh() {
        accessibility = AXIsProcessTrusted()
        capture = CGPreflightScreenCaptureAccess()
    }
    private func open(_ name: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + name) {
            NSWorkspace.shared.open(url)
        }
    }
}
