import CoreLocation
import Observation
import SwiftUI
import Translation
import UIKit

// MARK: - 루트 환경설정 화면

// iPhone Duo 펼침 분할 설정 화면에서 선택할 카테고리입니다.
private enum SettingsCategory: String, CaseIterable, Identifiable, Hashable {
    case display
    case searchRegion
    case language
    case permissionsInfo

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .display: "화면 설정"
        case .searchRegion: "검색 및 지역"
        case .language: "언어 및 번역"
        case .permissionsInfo: "권한 및 앱 정보"
        }
    }

    var systemImage: String {
        switch self {
        case .display: "textformat.size"
        case .searchRegion: "map"
        case .language: "globe"
        case .permissionsInfo: "info.circle"
        }
    }
}

struct SettingsView: View {
    // MARK: 환경 및 내부 상태

    // 앱 커스텀 색상 팔레트를 가져옵니다.
    @Environment(\.busOniColors) private var colors
    @Environment(\.busOniIsExpandedWorkspace) private var isExpandedWorkspace
    private let tabManager = TabNavigationManager.shared

    // iPhone Duo 펼침 설정 분할 뷰의 사이드바 표시 상태 및 선택 카테고리입니다.
    @State private var splitColumnVisibility: NavigationSplitViewVisibility = .all
    @State private var selectedCategory: SettingsCategory? = .display

    // MARK: 화면 본문

    var body: some View {
        if isExpandedWorkspace {
            expandedSplitSettings
        } else {
            NavigationStack {
                ScrollViewReader { scrollProxy in
                    SettingsForm {
                        PersonalSettingsSections(topAnchorId: "settingsTop")
                        SearchSettingsSections()
                    }
                    .scrollContentBackground(.hidden)
                    .busOniPanelBackground()
                    .containerBackground(colors.background, for: .navigation)
                    .navigationTitle("설정")
                    .navigationBarTitleDisplayMode(.large)
                    .onChange(of: tabManager.resetEventCounter) { _, _ in
                        if tabManager.resetEventTab == 3 {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                scrollProxy.scrollTo("settingsTop", anchor: .top)
                            }
                        }
                    }
                }
            }
        }
    }

    // Apple 공식 설정 앱 스타일의 iPhone Duo 펼침 2열 분할 설정 화면입니다.
    private var expandedSplitSettings: some View {
        let activeCategory = selectedCategory ?? .display

        return NavigationSplitView(columnVisibility: $splitColumnVisibility) {
            List(selection: $selectedCategory) {
                Section("일반") {
                    NavigationLink(value: SettingsCategory.display) {
                        Label(SettingsCategory.display.title, systemImage: SettingsCategory.display.systemImage)
                    }
                    NavigationLink(value: SettingsCategory.searchRegion) {
                        Label(SettingsCategory.searchRegion.title, systemImage: SettingsCategory.searchRegion.systemImage)
                    }
                }

                Section("시스템") {
                    NavigationLink(value: SettingsCategory.language) {
                        Label(SettingsCategory.language.title, systemImage: SettingsCategory.language.systemImage)
                    }
                    NavigationLink(value: SettingsCategory.permissionsInfo) {
                        Label(SettingsCategory.permissionsInfo.title, systemImage: SettingsCategory.permissionsInfo.systemImage)
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .containerBackground(.thinMaterial, for: .navigation)
            .navigationTitle("설정")
            .navigationSplitViewColumnWidth(min: 250, ideal: 290, max: 330)
        } detail: {
            NavigationStack {
                Form {
                    switch activeCategory {
                    case .display:
                        PersonalSettingsSections()
                    case .searchRegion:
                        SearchSettingsSections()
                    case .language:
                        SettingsSystemSections(mode: .languageOnly)
                    case .permissionsInfo:
                        SettingsSystemSections(mode: .permissionsInfoOnly)
                    }
                }
                .scrollContentBackground(.hidden)
                .busOniPanelBackground()
                .containerBackground(colors.background, for: .navigation)
                .navigationTitle(activeCategory.title)
                .navigationBarTitleDisplayMode(.large)
            }
        }
        .navigationSplitViewStyle(.balanced)
        .containerBackground(colors.background, for: .navigationSplitView)
        .onChange(of: tabManager.resetEventCounter) { _, _ in
            if tabManager.resetEventTab == 3 {
                selectedCategory = .display
            }
        }
    }
}

// MARK: - 개인 설정 (화면 테마 / 글자 크기)

// 앱 테마(시스템/라이트/다크)와 앱 내부 글자 크기 배율을 설정하는 폼 섹션입니다.
private struct PersonalSettingsSections: View {
    // MARK: 설정 저장소

    // 스크롤 최상단 복원 시 기준이 될 첫 번째 행 식별자입니다.
    var topAnchorId: String? = nil

    // 테마 및 글자 크기 변경을 저장할 공용 앱 설정 인스턴스입니다.
    private var settings: AppSettings { AppSettings.shared }

    // MARK: 화면 본문

    // 테마 선택기와 글자 크기 선택기를 포함한 화면 설정 섹션을 그립니다.
    var body: some View {
        Section {
            // 시스템 설정 따르기 / 라이트 / 다크 모드를 선택하는 피커입니다.
            Picker("앱 테마", selection: Binding(
                get: { settings.appThemeMode },
                set: settings.updateAppThemeMode
            )) {
                ForEach(AppThemeMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .id(topAnchorId ?? "personalSettingsTop")

            // 앱 내 글자 크기 단계를 선택하는 피커입니다.
            Picker("앱 글자 크기", selection: Binding(
                get: { settings.appTextSize },
                set: settings.updateAppTextSize
            )) {
                ForEach(AppTextSize.allCases, id: \.self) { size in
                    Text(size.label).tag(size)
                }
            }
        } header: {
            Text("화면 설정")
        }
    }
}

// MARK: - 검색 및 지역 설정

// 도착정보 자동 새로고침 주기, 수도권 병렬 로딩 표시 방식 및 검색 지역을 선택하는 폼 섹션입니다.
private struct SearchSettingsSections: View {
    // MARK: 설정 저장소 및 임시 슬라이더 상태

    @Environment(\.busOniColors) private var colors

    // 검색 및 새로고침 옵션을 관리하는 공용 앱 설정 객체입니다.
    private var settings: AppSettings { AppSettings.shared }

    // 사용자가 슬라이더를 드래그하는 동안 화면 표시용으로 임시 보관하는 인덱스입니다.
    @State private var draftRefreshIndex: Int?

    // MARK: 계산 프로퍼티

    // 드래그 중에는 임시 인덱스를, 평소에는 저장된 주기에 해당하는 인덱스를 반환합니다.
    private var refreshIndex: Int {
        draftRefreshIndex ?? busRefreshIntervals.firstIndex(of: settings.positionIntervalSec) ?? 0
    }

    // 현재 선택된 새로고침 주기 숫자를 '비활성화' 또는 'N초' 문자열로 변환합니다.
    private var refreshIntervalLabel: String {
        let seconds = busRefreshIntervals[refreshIndex]
        return seconds == 0 ? String(localized: "비활성화") : String(localized: "\(seconds)초")
    }

    private var refreshSlider: some View {
        Slider(
            value: Binding(
                get: { Double(refreshIndex) },
                set: { value in
                    let index = Int(value.rounded())
                    // 슬라이더 조작 중에는 임시 상태만 바꾸고, 탭 이동 등 단발 변경은 바로 저장합니다.
                    if draftRefreshIndex != nil {
                        draftRefreshIndex = index
                    } else {
                        settings.updatePositionInterval(busRefreshIntervals[index])
                    }
                }
            ),
            in: 0...Double(busRefreshIntervals.count - 1),
            step: 1,
            onEditingChanged: { editing in
                // 드래그 시작 시 현재 값으로 임시 상태를 열고, 손을 떼면 최종 값을 저장합니다.
                if editing {
                    draftRefreshIndex = refreshIndex
                } else if let index = draftRefreshIndex {
                    settings.updatePositionInterval(busRefreshIntervals[index])
                    draftRefreshIndex = nil
                }
            }
        )
        .tint(colors.primary)
        .accessibilityLabel("자동 새로고침")
        .accessibilityValue(refreshIntervalLabel)
    }

    private var refreshTickLabels: some View {
        HStack {
            Text("비활성화")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(busRefreshIntervals[busRefreshIntervals.count / 2])초")
                .frame(maxWidth: .infinity)
            Text("\(busRefreshIntervals.last ?? 60)초")
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.caption)
        .foregroundStyle(colors.onSurfaceVariant)
        .monospacedDigit()
        .accessibilityHidden(true)
    }

    // MARK: 화면 본문

    // 자동 새로고침, 검색 결과, 검색 지역 3개 섹션을 구성합니다.
    var body: some View {
        // 섹션 1: 도착 정보·버스 위치 자동 새로고침 주기 슬라이더
        Section {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("새로고침 주기") {
                    Text(refreshIntervalLabel)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                refreshSlider
                refreshTickLabels
            }
        } header: {
            Text("자동 새로고침")
        }

        // 섹션 2: 서울·인천·경기 동시 검색 시 결과가 도착하는 대로 보여줄지 모두 모아서 보여줄지 선택
        Section {
            Picker("수도권 검색 결과 표시", selection: Binding(
                get: { settings.showRegionsAsLoaded },
                set: settings.updateShowRegionsAsLoaded
            )) {
                Text("로딩된 지역부터 표시").tag(true)
                Text("전 지역 로딩 완료 시 표시").tag(false)
            }
        } header: {
            Text("검색 결과")
        } footer: {
            // 선택된 방식에 맞춰 응답 대기 시간 안내 문구를 다르게 표시합니다.
            Text(
                settings.showRegionsAsLoaded
                    ? String(localized: "여러 수도권 지역을 함께 조회할 때 결과 표시 방식을 선택해요.")
                    : String(localized: "여러 수도권 지역을 함께 조회할 때 결과 표시 방식을 선택해요.\n응답이 늦는 지역이 있으면 결과가 표시되기까지 오래 걸릴 수 있어요.")
            )
        }

        // 섹션 3: 검색 대상에 포함할 수도권 지역(서울·인천·경기) 스위치
        Section {
            // 서울, 인천, 경기 각 지역별 켜기/끄기 스위치를 생성합니다.
            ForEach([SearchRegion.SEOUL, .INCHEON, .GYEONGGI]) { region in
                let selected = settings.selectedRegions.contains(region)

                Toggle(isOn: Binding(
                    get: { settings.selectedRegions.contains(region) },
                    set: { enabled in
                        // 현재 상태와 달라진 경우에만 지역 토글을 반영합니다.
                        if enabled != settings.selectedRegions.contains(region) {
                            settings.toggleSearchRegion(region)
                        }
                    }
                )) {
                    Text(region.localizedRegionName)
                }
                .toggleStyle(.switch)
                // 마지막 남은 1개 지역은 끄지 못하도록 비활성화합니다.
                .disabled(selected && settings.selectedRegions.count == 1)
            }
        } header: {
            Text("검색 지역")
        } footer: {
            Text("검색 지역은 최소 한 곳을 켜야 해요.")
        }
    }
}

// MARK: - 온보딩 / 브랜드 마크 / 위젯 설정 안내

// 온보딩 및 앱 소개 화면에서 사용하는 '타봄(TABOM)' 심볼 마크 뷰입니다.
struct TabomMark: View {
    // MARK: 크기 및 테마 환경

    // 정사각형 심볼 마크의 가로·세로 크기(포인트)입니다.
    var size: CGFloat = 72
    // 브랜드 컬러 토큰을 가져옵니다.
    @Environment(\.busOniColors) private var colors

    // MARK: 화면 본문

    // 둥근 사각형 배지 안에 '타봄'과 'TABOM' 텍스트를 중앙 정렬로 그립니다.
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
                .fill(colors.primaryContainer)
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
                        .strokeBorder(colors.outlineVariant.opacity(0.45), lineWidth: 1)
                )

            VStack(spacing: max(1, size * 0.02)) {
                Text("타봄")
                    .font(.system(size: size * 0.30, weight: .heavy, design: .rounded))
                    .foregroundStyle(colors.onPrimaryContainer)
                Text("TABOM")
                    .font(.system(size: size * 0.13, weight: .bold, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(colors.primary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("버스오니")
    }
}

// 온보딩 화면에서 위치 권한 상태를 실시간으로 확인하고 권한 요청 팝업을 띄우는 헬퍼 객체입니다.
@Observable
@MainActor
private final class OnboardingLocationRequester: NSObject, CLLocationManagerDelegate {
    // MARK: 프로퍼티

    // iOS 위치 서비스와 통신하는 시스템 매니저입니다. (직접 관찰 대상에서 제외)
    @ObservationIgnored private let manager = CLLocationManager()
    // 현재 앱에 부여된 위치 권한 상태입니다.
    private(set) var authorizationStatus: CLAuthorizationStatus

    // MARK: 초기화 및 권한 요청

    // 생성 시 현재 권한 상태를 읽고 델리게이트를 연결합니다.
    override init() {
        self.authorizationStatus = manager.authorizationStatus
        super.init()
        manager.delegate = self
    }

    // 시스템 설정 등에서 변경된 최신 위치 권한 상태를 다시 읽어옵니다.
    func refreshStatus() {
        authorizationStatus = manager.authorizationStatus
    }

    // 사용자에게 '앱을 사용하는 동안 위치 허용' 권한 팝업을 요청합니다.
    func requestWhenInUse() {
        manager.requestWhenInUseAuthorization()
    }

    // 사용자가 권한 팝업이나 설정에서 권한을 바꿨을 때 호출되는 시스템 콜백입니다.
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        // UI 상태 갱신은 메인 액터에서 안전하게 수행합니다.
        Task { @MainActor in
            self.authorizationStatus = status
        }
    }

    // 위치 권한이 허용('사용 중 허용' 또는 '항상 허용') 상태인지 여부를 반환합니다.
    var isAuthorized: Bool {
        authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways
    }
}

// 앱 첫 실행 시 주요 기능 소개와 위치 권한 허용을 안내하는 온보딩 화면입니다.
struct OnboardingView: View {
    // MARK: 환경 및 내부 상태

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors
    // 설정 앱에서 돌아왔을 때 권한 상태를 갱신하기 위한 앱 생명주기 상태입니다.
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.busOniWindowSize) private var windowSize

    // 0단계(기능 소개)와 1단계(권한 안내)를 전환하는 인덱스입니다.
    @State private var stepIndex: Int = 0
    // 위치 권한 상태를 관찰하고 요청을 처리하는 헬퍼입니다.
    @State private var locationRequester = OnboardingLocationRequester()

    // MARK: 화면 본문

    var body: some View {
        ZStack {
            colors.pageBackground.ignoresSafeArea()

            GeometryReader { proxy in
                let global = proxy.frame(in: .global)
                let fullWidth = windowSize.width > 0 ? windowSize.width : proxy.size.width
                let centerX = fullWidth > 0 ? (fullWidth / 2 - global.minX) : (proxy.size.width / 2)
                let maxSymHalf = max(140, min(centerX - 16, proxy.size.width - centerX - 16))
                let contentWidth = min(520, max(280, min(proxy.size.width - 40, maxSymHalf * 2)))

                Group {
                    if stepIndex == 0 {
                        introPane
                    } else {
                        permissionPane
                    }
                }
                .frame(width: contentWidth)
                .frame(maxHeight: .infinity)
                .position(
                    x: centerX,
                    y: proxy.size.height / 2
                )
                .animation(.easeInOut(duration: 0.22), value: stepIndex)
            }
        }
        // 화면 진입 시 위치 권한 상태를 확인합니다.
        .task {
            refreshPermissionStates()
        }
        // 설정 앱에서 권한을 바꾸고 돌아왔을 때 최신 상태를 다시 반영합니다.
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                refreshPermissionStates()
            }
        }
    }

    // MARK: 소개 및 권한 화면 조각

    // 브랜드 마크와 앱 핵심 기능 카드 2개를 보여주는 소개 영역입니다.
    private var introPane: some View {
        ScrollView {
            VStack(spacing: 20) {
                Spacer(minLength: 16)

                TabomMark(size: 88)

                VStack(spacing: 8) {
                    Text("버스오니")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(colors.onBackground)

                    Text("실시간 버스 도착 정보")
                        .font(.subheadline)
                        .foregroundStyle(colors.onSurfaceVariant)
                        .multilineTextAlignment(.center)
                }

                // 앱이 제공하는 두 가지 핵심 기능을 카드 형태로 소개합니다.
                VStack(spacing: 12) {
                    featureCard(
                        icon: "magnifyingglass",
                        title: "수도권 실시간 버스 조회",
                        description: "서울·인천·경기 정류장의 버스 도착 정보를 빠르게 확인합니다."
                    )
                    featureCard(
                        icon: "square.grid.2x2.fill",
                        title: "홈 화면 위젯",
                        description: "자주 타는 정류장의 버스 도착 정보를 홈 화면 위젯으로 바로 확인합니다."
                    )
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        stepIndex = 1
                    }
                } label: {
                    Text("다음")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .tint(colors.primary)
                .padding(.top, 8)

                Spacer(minLength: 12)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
    }

    // 위치 권한 안내 카드와 설정 이동·온보딩 완료 버튼을 보여주는 권한 영역입니다.
    private var permissionPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Spacer(minLength: 12)

                VStack(alignment: .leading, spacing: 6) {
                    Text("버스오니 시작하기")
                        .font(.headline)
                        .foregroundStyle(colors.onBackground)

                    Text("위치 권한은 주변 정류장 검색에 사용하며 시스템 설정에서 변경할 수 있습니다.")
                        .font(.subheadline)
                        .foregroundStyle(colors.onSurfaceVariant)
                }

                // 위치 권한 허용 여부 확인 및 요청 카드입니다.
                permissionCard(
                    icon: "location.fill",
                    title: "위치",
                    description: "현재 위치로 주변 정류소를 찾을 때 사용합니다.",
                    isGranted: locationRequester.isAuthorized,
                    isBusy: false
                ) {
                    locationRequester.requestWhenInUse()
                }

                // 사용자가 권한을 직접 바꾸고 싶을 때 iOS 설정 앱을 열어주는 버튼입니다.
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    HStack {
                        Image(systemName: "gearshape")
                        Text("앱 권한 관리")
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.caption)
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(colors.primary)
                    .padding(14)
                    .frame(maxWidth: .infinity)
                    .busOniCardSurface(cornerRadius: 16)
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)

                // 온보딩을 마치고 메인 앱으로 진입하는 버튼과 이전 단계 버튼입니다.
                VStack(spacing: 10) {
                    Button {
                        AppSettings.shared.markOnboardingCompleted()
                    } label: {
                        Text("시작하기")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .tint(colors.primary)

                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            stepIndex = 0
                        }
                    } label: {
                        Text("이전")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                }
                .padding(.top, 6)

                Spacer(minLength: 12)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
    }

    // MARK: 재사용 카드 및 상태 갱신

    // 아이콘, 제목, 설명으로 구성된 기능 소개 카드 뷰를 생성합니다.
    private func featureCard(icon: String, title: LocalizedStringKey, description: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(colors.primaryContainer)
                    .frame(width: 40, height: 40)
                Image(systemName: icon)
                    .foregroundStyle(colors.onPrimaryContainer)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(colors.onSurface)
                Text(description)
                    .font(.caption)
                    .foregroundStyle(colors.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .busOniCardSurface(cornerRadius: 16)
    }

    // 권한 상태 배지(허용됨/선택 사항)와 권한 요청 버튼을 포함한 권한 카드를 생성합니다.
    private func permissionCard(
        icon: String,
        title: LocalizedStringKey,
        description: LocalizedStringKey,
        isGranted: Bool,
        isBusy: Bool,
        onRequest: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isGranted ? colors.primaryContainer : colors.surfaceContainerHigh)
                        .frame(width: 40, height: 40)
                    Image(systemName: isGranted ? "checkmark.circle.fill" : icon)
                        .foregroundStyle(isGranted ? colors.primary : colors.onSurfaceVariant)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(colors.onSurface)
                        Spacer()
                        // 권한 허용 여부에 따라 상태 뱃지 문구와 색상을 바꿉니다.
                        Text(isGranted
                             ? String(localized: "허용됨")
                             : String(localized: "선택 사항"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(isGranted ? colors.primary : colors.onSurfaceVariant)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(isGranted ? colors.primaryContainer : colors.surfaceContainerHigh)
                        )
                    }

                    Text(description)
                        .font(.caption)
                        .foregroundStyle(colors.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // 아직 권한이 허용되지 않은 경우에만 '권한 요청하기' 버튼을 노출합니다.
            if !isGranted {
                Button(action: onRequest) {
                    HStack(spacing: 6) {
                        // 요청 진행 중이면 작은 로딩 인디케이터를 함께 표시합니다.
                        if isBusy {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text("권한 요청하기")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .tint(colors.primary)
                .disabled(isBusy)
            }
        }
        .padding(14)
        .busOniCardSurface(cornerRadius: 18)
    }

    // 온보딩 화면에서 추적하는 권한 상태를 최신 값으로 새로고침합니다.
    private func refreshPermissionStates() {
        locationRequester.refreshStatus()
    }
}

// 위젯 딥링크로 진입했을 때 홈 화면 위젯 추가·편집 방법을 안내하는 가이드 화면입니다.
struct FavoriteWidgetGuideView: View {
    // MARK: 테마 환경

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors

    // MARK: 화면 본문

    // 위젯 아이콘과 설정 안내 문구가 담긴 카드를 스크롤 영역에 배치합니다.
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(colors.primaryContainer)
                            .frame(width: 44, height: 44)
                        Image(systemName: "square.grid.2x2.fill")
                            .foregroundStyle(colors.onPrimaryContainer)
                    }
                    Text("위젯 설정")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(colors.onSurface)
                }

                Text("홈 화면에 중간 크기 위젯을 추가한 뒤, 위젯을 길게 눌러 정류소와 노선을 선택해 주세요.")
                    .font(.subheadline)
                    .foregroundStyle(colors.onSurfaceVariant)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .busOniCardSurface()
            .frame(maxWidth: AppLayoutMetrics.maxContentWidth)
            .padding(16)
        }
        .busOniPanelBackground()
        .containerBackground(colors.background, for: .navigation)
        .navigationTitle("위젯 설정")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 환경설정 폼 및 언어·권한 관리

// 분할 설정 상세 화면과 공용 폼에서 언어·온디바이스 번역 및 권한·앱 정보 섹션을 재사용하는 내부 뷰입니다.
private struct SettingsSystemSections: View {
    enum Mode {
        case languageOnly
        case permissionsInfoOnly
    }

    let mode: Mode

    @Environment(\.scenePhase) private var scenePhase
    @State private var locationAllowed = false
    private let locationManager = CLLocationManager()

    var body: some View {
        Group {
            if mode == .languageOnly {
                Section {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        actionRow(
                            icon: "globe",
                            title: "앱 언어 (시스템 설정)",
                            subtitle: OnDeviceBusTranslator.isEnglishActive
                                ? String(localized: "현재: English")
                                : String(localized: "현재: 한국어")
                        )
                    }
                    .buttonStyle(.plain)

                    Button {
                        OnDeviceBusTranslator.shared.requestLanguagePackDownload()
                    } label: {
                        actionRow(
                            icon: "translate",
                            title: "온디바이스 번역 언어팩 (한→영)",
                            subtitle: translationPackSubtitle
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(OnDeviceBusTranslator.shared.isPreparingDownload)

                    if OnDeviceBusTranslator.shared.cachedEntryCount > 0 {
                        Button(role: .destructive) {
                            OnDeviceBusTranslator.shared.clearTranslationCache()
                        } label: {
                            Label(
                                String(localized: "번역 캐시 지우기 (\(OnDeviceBusTranslator.shared.cachedEntryCount)개)"),
                                systemImage: "arrow.triangle.2.circlepath"
                            )
                        }
                    }
                } header: {
                    Text("언어 및 온디바이스 번역")
                }
            } else {
                Section {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        actionRow(
                            icon: "location.fill",
                            title: "위치 권한 허용 여부",
                            subtitle: locationAllowed
                                ? String(localized: "허용됨")
                                : String(localized: "허용되지 않음")
                        )
                    }
                    .buttonStyle(.plain)

                    LabeledContent {
                        Text("\(appVersion) (\(buildNumber))")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    } label: {
                        Label {
                            Text("앱 버전")
                                .foregroundStyle(.primary)
                        } icon: {
                            Image(systemName: "info.circle.fill")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                } header: {
                    Text("권한 및 앱 정보")
                }
            }
        }
        .task {
            refreshPermissions()
            await OnDeviceBusTranslator.shared.refreshAvailability()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                Task {
                    refreshPermissions()
                    await OnDeviceBusTranslator.shared.refreshAvailability()
                }
            }
        }
    }

    private var translationPackSubtitle: String {
        let translator = OnDeviceBusTranslator.shared
        if translator.isPreparingDownload {
            return String(localized: "언어팩 준비 중...")
        }
        switch translator.availabilityStatus {
        case .installed:
            return String(localized: "설치됨 · 기기 내 번역 사용 가능")
        case .supported:
            return String(localized: "다운로드 필요 · 탭하여 설치")
        case .unsupported:
            return String(localized: "이 기기에서는 지원되지 않음")
        case .none:
            return String(localized: "상태 확인 중...")
        @unknown default:
            return String(localized: "상태 확인 중...")
        }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-"
    }

    private var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-"
    }

    private func actionRow(icon: String, title: LocalizedStringKey, subtitle: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(Color.accentColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func refreshPermissions() {
        let locStatus = locationManager.authorizationStatus
        locationAllowed = locStatus == .authorizedWhenInUse || locStatus == .authorizedAlways
    }
}

// 외부에서 전달받은 설정 섹션(`content`) 아래에 언어·번역·권한·앱 정보 섹션을 함께 묶어 보여주는 공통 폼 뷰입니다.
struct SettingsForm<Content: View>: View {
    // MARK: 외부 주입 콘텐츠

    // 호출부에서 폼 상단에 넣어줄 추가 설정 섹션 빌더입니다.
    @ViewBuilder let content: () -> Content

    // MARK: 화면 본문

    // 설정 항목과 언어·온디바이스 번역, 권한·앱 정보 섹션을 조합한 메인 폼입니다.
    var body: some View {
        Form {
            content()
            SettingsSystemSections(mode: .languageOnly)
            SettingsSystemSections(mode: .permissionsInfoOnly)
        }
    }
}
