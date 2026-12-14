import GyeotCore
import SwiftUI

struct ModelChooser: View {
    @ObservedObject var state: Workspace
    let fixed: Bool
    @Binding var browsing: Provider
    let select: (Model) -> Void
    let accounts: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var showingProviders = false
    @State private var pointer: CGPoint?
    @Namespace private var viewport
    @State private var position = ScrollPosition(idType: String.self)
    @State private var geometry: ScrollGeometry?
    @State private var dragStart: CGFloat?

    private var models: [Model] { state.catalogs[browsing]?.models ?? [] }
    private var selected: String { state.choice(for: browsing).model }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("모델 선택").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                if !fixed { providerButton }
            }
            .padding(.leading, 13).padding(.trailing, 8).frame(height: 38)
            modelList
                .opacity(showingProviders ? 0.38 : 1)
                .animation(reduced ? nil : .easeOut(duration: 0.14), value: showingProviders)
                .allowsHitTesting(!showingProviders)
                .accessibilityHidden(showingProviders)
        }
        .frame(width: 256, height: 324)
        .clipShape(.rect(cornerRadius: 17, style: .circular))
        .pickerSurface(shade: 36)
    }

    private var providerButton: some View {
        Button {
            showingProviders.toggle()
        } label: {
            HStack(spacing: 6) {
                ProviderLogo(provider: browsing, size: 14)
                Text(browsing.rawValue).font(.system(size: 12, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 11, height: 12)
                    .rotationEffect(.degrees(showingProviders ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.white.opacity(showingProviders ? 1 : 0.82))
            .padding(.horizontal, 9).frame(height: 25)
            .background(.white.opacity(showingProviders ? 0.13 : 0.055), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain).controlHover(.capsule)
        .accessibilityLabel("AI 제공자 선택").accessibilityValue(browsing.rawValue)
        .help("AI 제공자 선택")
        .animation(reduced ? nil : .smooth(duration: 0.18), value: showingProviders)
        .modifier(MenuSurface(shown: $showingProviders, width: 188, entries: providerEntries))
    }

    private func providerEntries() -> [MenuEntry] {
        let choices = Provider.allCases.map { provider in
            MenuEntry(provider.rawValue, "cpu", provider: provider, checked: provider == browsing) {
                browsing = provider
            }
        }
        return choices + [MenuEntry("제공자와 계정 설정", "gearshape", separated: true, run: accounts)]
    }

    private var modelList: some View {
        ScrollView {
            VStack(spacing: 0) {
                if state.loading.contains(browsing) {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("모델 확인 중")
                    }.padding()
                } else if models.isEmpty {
                    Text(
                        state.disabled.contains(browsing)
                            ? "연결 해제됨" : state.catalogs[browsing]?.error?.localizedDescription ?? "연결을 확인해 주세요."
                    )
                    .font(.callout).foregroundStyle(.secondary).padding(12)
                    if !fixed { row("제공자와 계정 설정", action: accounts) }
                } else {
                    if let recommended = models.first(where: \.recommended) {
                        row("기본", subtitle: "추천 모델 · " + recommended.pickerName) { select(recommended) }
                    }
                    ForEach(models) { model in
                        row(model.pickerName, checked: selected == model.id) { select(model) }
                            .id(model.id)
                    }
                }
            }
            .padding(.leading, 4).padding(.trailing, 16).padding(.bottom, 5)
        }
        .scrollIndicators(.never)
        .scrollPosition($position)
        .onScrollGeometryChange(for: ScrollGeometry.self) {
            $0
        } action: { _, next in
            geometry = next
        }
        .id(browsing)
        .onAppear {
            if let index = models.firstIndex(where: { $0.id == selected }), index >= 8 {
                position.scrollTo(id: selected, anchor: .bottom)
            } else {
                position.scrollTo(edge: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) { scrollThumb }
        .coordinateSpace(name: viewport)
        .onContinuousHover(coordinateSpace: .named(viewport)) { phase in
            switch phase {
            case .active(let pt): pointer = pt
            case .ended: pointer = nil
            }
        }
        .onChange(of: browsing) { _, _ in
            pointer = nil
            dragStart = nil
        }
    }

    @ViewBuilder private var scrollThumb: some View {
        if let geometry, geometry.contentSize.height > geometry.containerSize.height {
            let height = geometry.containerSize.height
            let scale = (height - 8) / geometry.contentSize.height
            let limit = geometry.contentSize.height - height
            let offset = max(0, min(geometry.contentOffset.y, limit))
            Capsule().fill(.white.opacity(dragStart == nil ? 0.22 : 0.42))
                .frame(width: 6, height: height * scale)
                .padding(.horizontal, 3).contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { event in
                            let start = dragStart ?? offset
                            dragStart = start
                            position.scrollTo(y: max(0, min(start + event.translation.height / scale, limit)))
                        }
                        .onEnded { _ in dragStart = nil }
                )
                .offset(y: 4 + offset * scale)
                .accessibilityHidden(true)
        }
    }

    private func row(
        _ name: String, subtitle: String? = nil, checked: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    if let subtitle {
                        Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }.lineLimit(1)
                Spacer()
                if checked { Image(systemName: "checkmark").font(.system(size: 12)).opacity(0.78) }
            }
            .font(.system(size: 13, weight: .regular)).foregroundStyle(.white.opacity(0.78))
            .padding(.leading, 9).padding(.trailing, 16).frame(height: subtitle == nil ? 29 : 41)
            .contentShape(.rect)
            .background {
                // 화면에 배치된 버튼 자체의 좌표를 사용해 스크롤과 행 높이 변화도 반영합니다.
                GeometryReader { geo in
                    let hovered = pointer.map { geo.frame(in: .named(viewport)).contains($0) } ?? false
                    RoundedRectangle(cornerRadius: 11).fill(.white.opacity(hovered ? 0.052 : 0))
                        .animation(reduced || !hovered ? nil : .easeOut(duration: 0.09), value: hovered)
                }
            }
        }
        .actionPointer()
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}
