import GyeotCore
import SwiftUI
import UserNotifications

struct PreferencesView: View {
    @ObservedObject var state: Workspace
    @Environment(\.accessibilityReduceMotion) var reduce
    var body: some View {
        TabView(selection: $state.settingsTab) {
            Tab("모양", systemImage: "paintpalette", value: Workspace.SettingsTab.appearance) {
                VStack(spacing: 13) {
                    ZStack {
                        ComposerGlass().offset(y: 7)
                        Atmosphere(kind: state.season, power: state.power, visible: true).frame(width: 590, height: 340)
                            .id(state.season).allowsHitTesting(false)
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("오늘은 어떤 일을 할까요?").font(.system(size: 18))
                                Spacer()
                                Image(systemName: "sidebar.left")
                            }
                            Spacer()
                            HStack {
                                GyeotLogo().fill(.white).frame(width: 20, height: 20)
                                Text(state.season.title)
                                Spacer()
                                Image(systemName: "arrow.up.circle.fill").font(.system(size: 30))
                            }
                        }.frame(width: 469, height: 86).offset(y: 7)
                        GlassModes(state: state).allowsHitTesting(false).offset(y: 108)
                    }.environment(\.colorScheme, .dark).foregroundStyle(.white).frame(width: 590, height: 340)
                    WeatherSettings(state: state).frame(width: 475)
                    Text(reduce ? "동작 줄이기가 켜져 있어 정지 화면을 표시합니다." : "입력창을 숨기면 효과를 멈춥니다. 저전력 모드에서는 밝기와 프레임을 줄입니다.").font(
                        .caption
                    ).foregroundStyle(.secondary)
                }
            }
            Tab("제공자", systemImage: "square.stack.3d.up", value: Workspace.SettingsTab.providers) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        Text("계정과 추론 수준").font(.title2.bold())
                        Text("각 공식 도구에 직접 로그인합니다. 인증 토큰을 복사하지 않습니다. 선택한 AI에 요청과 최근 문맥을 보냅니다. 공용 연결 사용 시 전송 대상을 확인하세요.")
                            .font(
                                .callout
                            ).foregroundStyle(.secondary)
                        ForEach(Provider.allCases) { p in ProviderRow(state: state, p: p) }
                        if let note = state.loginInfo { Text(note).font(.callout).foregroundStyle(.secondary) }
                        HStack {
                            Button("전체 새로고침") { state.refreshAll() }.controlHover(.capsule)
                            Spacer()
                            Text("연결 해제는 공식 도구에서 로그아웃하지 않습니다.").font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(25)
                }
            }
            Tab("연결과 도구", systemImage: "puzzlepiece.extension", value: Workspace.SettingsTab.tools) {
                ToolLibrary(state: state)
            }
            Tab("Mac 제어", systemImage: "macwindow", value: Workspace.SettingsTab.macControl) { MacControlSettings() }
            Tab("호출과 기록", systemImage: "keyboard", value: Workspace.SettingsTab.controls) {
                Form {
                    Section("키보드") {
                        LabeledContent("입력창 단축키") {
                            GlassMenuButton(
                                title: "입력창 단축키",
                                entries: {
                                    Shortcut.allCases.map { key in
                                        MenuEntry(
                                            key.rawValue, key == .none ? "nosign" : "keyboard",
                                            checked: key == state.shortcut
                                        ) {
                                            state.shortcut = key
                                        }
                                    }
                                }
                            ) { MenuLabel(title: state.shortcut.rawValue) }
                        }
                        if !state.shortcutMessage.isEmpty { Text(state.shortcutMessage).foregroundStyle(.orange) }
                        if state.shortcut == .shiftF13 {
                            Text(
                                "Karabiner에서 오른쪽 Command를 F13으로 바꾼 경우, 왼쪽 Shift를 누른 채 오른쪽 Command를 누르세요. F13만 누르면 기존 동작이 유지됩니다."
                            )
                            .font(.callout).foregroundStyle(.secondary)
                        }
                        if state.shortcut == .chord {
                            Text("왼쪽 Shift와 오른쪽 Command를 함께 누르면 입력창이 열리거나 닫힙니다.")
                                .font(.callout).foregroundStyle(.secondary)
                            Text("오른쪽 Command를 F13으로 바꿨다면 ‘\(Shortcut.shiftF13.rawValue)’을 선택하세요.")
                                .font(.callout).foregroundStyle(.secondary)
                            if state.fallbackActive {
                                Text("다른 앱에서는 ⌃⌥G로 여세요. 입력 모니터링을 허용하면 \(Shortcut.chord.rawValue)로 전환됩니다.")
                                    .font(.callout)
                            }
                            if !Shortcuts.canListen {
                                Button("입력 모니터링 허용…") {
                                    _ = CGRequestListenEventAccess()
                                    state.onShortcut?()
                                    if !Shortcuts.canListen,
                                        let url = URL(
                                            string:
                                                "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
                                        )
                                    {
                                        NSWorkspace.shared.open(url)
                                    }
                                }.controlHover(.capsule)
                            }
                        }
                    }
                    Section("마우스") {
                        LabeledContent("바로가기") {
                            GlassMenuButton(
                                title: "바로가기 위치",
                                entries: {
                                    Trigger.allCases.map { trigger in
                                        MenuEntry(
                                            trigger.rawValue,
                                            trigger == .orb
                                                ? "circle.circle"
                                                : trigger == .off
                                                    ? "eye.slash" : trigger == .left ? "sidebar.left" : "sidebar.right",
                                            checked: trigger == state.trigger
                                        ) {
                                            state.trigger = trigger
                                        }
                                    }
                                }
                            ) { MenuLabel(title: state.trigger.rawValue) }
                        }
                        Text("원형 버튼은 드래그해서 옮길 수 있습니다. 가장자리는 화면 높이의 중간 부분에 마우스를 잠시 두면 열립니다.").font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Section("기록과 알림") {
                        Toggle(
                            "백그라운드 작업 완료 알림",
                            isOn: Binding(
                                get: { state.notifications },
                                set: { enabled in
                                    if !enabled {
                                        state.notifications = false
                                        return
                                    }
                                    UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) {
                                        granted, _ in DispatchQueue.main.async { state.notifications = granted }
                                    }
                                })
                        ).controlHover()
                        Text(
                            "세션은 이 Mac에만 저장됩니다. 공식 도구와 AI 제공자에서도 자체 정책에 따라 기록을 보관할 수 있습니다. 세션 목록에서 개별 기록을 삭제할 수 있습니다."
                        ).font(.callout).foregroundStyle(.secondary)
                    }
                }.formStyle(.grouped)
            }
        }.padding(12).frame(width: 656, height: 687)
    }
}
struct ProviderRow: View {
    @ObservedObject var state: Workspace
    let p: Provider
    @State private var confirmLogout = false
    var body: some View {
        let cat = state.catalogs[p]
        let off = state.disabled.contains(p)
        let c = state.choice(for: p)
        let busy = state.loading.contains(p)
        let signingIn = state.authenticating.contains(p)
        let authURL = state.authURLs[p]
        let m = cat?.models.first { $0.id == c.model }
        let installed = ProviderClient.binary(p) != nil
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ProviderLogo(provider: p)
                Text(p.rawValue).font(.headline)
                if signingIn {
                    ProgressView().controlSize(.small)
                    Text("로그인 중…").font(.caption).foregroundStyle(.secondary)
                } else if busy {
                    ProgressView().controlSize(.small)
                } else if off {
                    Text("연결 해제됨").foregroundStyle(.secondary)
                } else if let cat, cat.error == nil {
                    Label(
                        cat.account.map { "연결됨 · \($0)" } ?? "연결됨",
                        systemImage: "checkmark.circle.fill"
                    )
                    .font(.caption).foregroundStyle(.green).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if signingIn {
                    if let authURL {
                        Button("브라우저 열기") { NSWorkspace.shared.open(authURL) }
                            .controlSize(.small).controlHover(.capsule)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(authURL.absoluteString, forType: .string)
                            state.loginInfo = "\(p.rawValue) 로그인 링크를 복사했습니다."
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }.controlSize(.small).controlHover(.capsule).help("로그인 링크 복사")
                    }
                    Button("취소") { state.cancelLogin(p) }.controlSize(.small).controlHover(.capsule)
                } else if !off && !busy {
                    if cat?.error != nil {
                        Button(installed ? "OAuth 로그인" : "설치 안내") { state.login(p) }.controlHover(.capsule)
                        if !installed, let cmd = p.installCommand {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(cmd, forType: .string)
                                state.loginInfo = "\(p.rawValue) 설치 명령을 복사했습니다. 터미널에 붙여 넣어 설치해 주세요."
                            } label: {
                                Image(systemName: "terminal")
                            }.controlHover(.capsule).help("설치 명령 복사")
                        }
                    } else if cat != nil {
                        GlassMenuButton(
                            title: "\(p.rawValue) 계정",
                            entries: {
                                [
                                    MenuEntry("다른 계정으로 로그인", "person.badge.key") { state.login(p) },
                                    MenuEntry("로그아웃", "rectangle.portrait.and.arrow.right", destructive: true) {
                                        confirmLogout = true
                                    },
                                ]
                            }
                        ) {
                            Image(systemName: "person.crop.circle").frame(width: 24, height: 24)
                        }.help("계정 관리")
                    }
                    Button {
                        state.refresh(p)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }.controlHover(.capsule).help("연결 확인")
                }
                Button(off ? "다시 연결" : "연결 해제") { state.toggleConnection(p) }.controlSize(.small).controlHover(.capsule)
                    .disabled(signingIn)
            }
            if signingIn {
                Text("브라우저에서 \(p.rawValue) 계정 인증을 완료하면 자동으로 연결됩니다.").font(.callout).foregroundStyle(.secondary)
            } else if !off, let cat {
                if let error = cat.error {
                    Text(error.localizedDescription).font(.callout)
                } else {
                    ModelControl(state: state, fixedProvider: p)
                    HStack {
                        Text("\(cat.models.count)개 모델").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(state.current.provider == p ? "이어서 쓰기" : "새 대화 시작") {
                            if state.current.provider != p { state.new(p) }
                            state.onPanel?()
                        }.buttonStyle(.glass).controlHover(.capsule).disabled(m == nil)
                    }
                }
            }
        }.padding(14).background(.quaternary.opacity(0.48), in: .rect(cornerRadius: 16))
            .alert("\(p.rawValue)에서 로그아웃할까요?", isPresented: $confirmLogout) {
                Button("로그아웃", role: .destructive) { state.logout(p) }
                Button("취소", role: .cancel) {}
            } message: {
                Text("공식 \(p.rawValue) CLI의 저장된 로그인 세션도 함께 해제됩니다.")
            }
    }
}
