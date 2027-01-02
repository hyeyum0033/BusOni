import Foundation
import Observation
import SwiftUI
import Translation
import UIKit
import UserNotifications
import WidgetKit

// MARK: - UIKit 앱 델리게이트 브리지

// 콜드 스타트 알림 탭 응답을 누락 없이 수신하기 위해 UIApplicationDelegate 초기화 시점에 알림 대리자를 연결합니다.
@MainActor
final class BusOniAppDelegate: NSObject, UIApplicationDelegate {
    // 앱 실행 초기 준비 단계에서 UNUserNotificationCenter 대리자를 즉시 연결합니다.
    func application(
        _ application: UIApplication,
        willFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        BoardingAlarmNotificationCenter.shared.configure()
        return true
    }

    // 앱 실행 완료 시점에도 대리자 연결 상태를 보장합니다.
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        BoardingAlarmNotificationCenter.shared.configure()
        return true
    }
}

// MARK: - 앱 진입점 (App Entry Point)

// 버스오니(이음버스) 앱의 최상위 진입점입니다.
// 앱 실행 직후 알림 정리와 지역 변경 콜백 등록을 수행합니다.
@main
struct MingTransitApp: App {
    // 콜드 스타트 알림 응답 수신을 위해 UIKit 앱 델리게이트를 연결합니다.
    @UIApplicationDelegateAdaptor(BusOniAppDelegate.self) private var appDelegate

    // MARK: 초기화 및 화면 구성

    // 앱이 처음 메모리에 올라올 때 한 번 실행되는 초기화 메서드입니다.
    init() {
        // 승차알림 로컬 알림 대리자를 연결해 포그라운드 표시 및 알림 탭 이동을 처리하고, 저장된 알람과 시스템 예약을 동기화합니다.
        BoardingAlarmNotificationCenter.shared.configure()
        Task { @MainActor in
            await BoardingAlarmStore.shared.syncNotificationsOnLaunch()
        }

        // 사용자가 설정에서 검색 지역(서울/인천/경기)을 바꿨을 때 호출될 동작을 등록합니다.
        AppSettings.shared.onRegionsChanged = { _ in
            // UI와 데이터 저장소를 안전하게 다루기 위해 메인 스레드(MainActor)에서 비동기 실행합니다.
            Task { @MainActor in
                // 바뀐 지역 기준에 맞게 즐겨찾기 목록을 다시 불러옵니다.
                FavoriteBusStore.shared.reload()
                // 홈·잠금 화면 위젯들도 최신 상태를 반영하도록 새로고침합니다.
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }

    // 앱이 화면에 띄울 기본 창(Scene)을 정의하는 계산 프로퍼티입니다.
    var body: some Scene {
        WindowGroup {
            // 앱 전체의 최상위 화면인 루트 쉘 뷰를 표시합니다.
            ContentView()
        }
    }
}

// MARK: - 루트 쉘 뷰 (Root Shell)

// 스플래시 화면 → 온보딩 화면 → 메인 탭 쉘(홈·알림·검색·설정) 전환과
// 딥링크(`busoni://`) 처리를 총괄하는 루트 뷰입니다.
struct ContentView: View {
    // MARK: 환경 값 및 화면 상태

    // 기기 전체의 라이트/다크 모드 설정을 시스템 환경에서 읽어옵니다.
    @Environment(\.colorScheme) private var systemColorScheme
    // 기기 설정에서 지정한 시스템 글자 크기 배율을 읽어옵니다.
    @Environment(\.dynamicTypeSize) private var systemDynamicTypeSize
    // 앱 포그라운드·백그라운드 전환 상태를 감지해 하차알림 실시간 추적 및 Live Activity 동기화에 사용합니다.
    @Environment(\.scenePhase) private var scenePhase
    // 가로 크기 등급을 읽어 폴더블(듀오) 펼침·닫힘 판별 보조 신호로 사용합니다.
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    // 앱 시작 직후 스플래시(로고) 화면을 보여주고 있는지 여부입니다.
    @State private var isShowingSplash = true
    // 홈 화면이 컴팩트/확장 레이아웃 사이를 전환해도 상세 경로를 유지합니다.
    @State private var homePath: [PersonalNavigationDestination] = []
    // 키보드 표시와 무관한 전체 창 크기입니다.
    @State private var containerSize: CGSize = .zero
    // 폴더블 하드웨어(힌지·분할 영역) 감지 상태입니다.
    @State private var hasHinge: Bool = false
    @State private var isHingeClosed: Bool = false
    @State private var hasFoldDivision: Bool = false

    // 앱 환경설정 싱글턴 객체에 쉽게 접근하기 위한 계산 프로퍼티입니다.
    private var settings: AppSettings { AppSettings.shared }
    // 전역 탭·내비게이션 상태 관리자 싱글턴에 접근하기 위한 계산 프로퍼티입니다.
    private var navigation: TabNavigationManager { TabNavigationManager.shared }

    // 힌지 또는 분할 영역(비활성 포함) 존재 여부로 폴더블 iPhone(듀오) 기기를 식별합니다.
    private var isFoldableHardware: Bool {
        hasHinge || hasFoldDivision
    }

    // 폴더블 아이폰(듀오) 펼침 상태에서만 확장 디자인(SplitView·지도 사이드바)을 활성화합니다.
    private var isExpandedDesign: Bool {
        guard isFoldableHardware else {
            return false
        }
        if isHingeClosed {
            return false
        }
        return horizontalSizeClass == .regular || containerSize.width >= 600
    }

    // MARK: 메인 화면 본문

    // 현재 앱 상태(스플래시/온보딩/메인 탭)에 따라 알맞은 화면을 그려주는 본문입니다.
    var body: some View {
        // 사용자 테마 설정이 '시스템'이면 기기 테마를 따르고, 아니면 사용자가 고른 테마를 적용합니다.
        let resolvedColorScheme = settings.appThemeMode.preferredColorScheme ?? systemColorScheme
        // 결정된 라이트/다크 모드에 맞는 버스오니 전용 색상 팔레트를 생성합니다.
        let busOniColors = currentBusOniColorScheme(systemScheme: resolvedColorScheme)
        let usesExpandedDesign = isExpandedDesign

        // 현재 진행 단계에 맞는 최상위 화면을 선택해 표시합니다.
        ZStack {
            // 키보드가 올라와도 전체 창 크기를 안정적으로 측정해 화면 크기 판별이 흔들리지 않게 합니다.
            busOniColors.background
                .ignoresSafeArea()
                .onGeometryChange(for: CGSize.self) { proxy in
                    proxy.size
                } action: { newSize in
                    if newSize.width > 0, newSize.height > 0, containerSize == .zero {
                        containerSize = newSize
                    }
                }
                .onGeometryChange(for: Bool.self) { proxy in
                    if #available(iOS 27.1, *) {
                        return !proxy.reservedRegions(kind: .division, options: [.includeInactive]).isEmpty
                    } else {
                        return false
                    }
                } action: { hasDivision in
                    if hasDivision {
                        hasFoldDivision = true
                    }
                }

            WindowBoundsObserver { newSize in
                if containerSize != newSize {
                    containerSize = newSize
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            Group {
                if isShowingSplash {
                    // 앱 시작 직후에는 브랜드 스플래시 화면을 보여줍니다.
                    SplashView()
                        .ignoresSafeArea()
                } else if !settings.hasCompletedOnboarding {
                    // 처음 실행해 온보딩을 마치지 않은 경우 안내/초기 설정 화면을 보여줍니다.
                    OnboardingView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // 홈·알림·검색·설정 4개 메인 탭을 표시합니다.
                    // iPhone Duo에서는 시스템 세로/가로 축 컨트롤과 힌지 안전 영역을 자동으로 따릅니다.
                    mainTabShell(
                        colors: busOniColors
                    )
                }
            }
        }
        .modifier(
            FoldableHingeObserverModifier { available, closed in
                hasHinge = available
                isHingeClosed = closed
            }
        )
        .environment(\.busOniWindowSize, containerSize)
        .environment(\.busOniIsExpandedWorkspace, usesExpandedDesign)
        // 하위 모든 뷰가 커스텀 색상 팔레트를 꺼내 쓸 수 있도록 환경 값에 주입합니다.
        .environment(\.busOniColors, busOniColors)
        // 사용자가 앱 내 글자 크기를 따로 지정했다면 해당 크기를 환경 값에 반영합니다.
        .environment(\.dynamicTypeSize, settings.appTextSize.dynamicTypeSize ?? systemDynamicTypeSize)
        // 앱 전체의 색상 스킴(라이트/다크)을 선호 설정에 맞게 고정하거나 시스템에 맡깁니다.
        .preferredColorScheme(settings.appThemeMode.preferredColorScheme)
        // 버튼·링크 등 기본 강조(tint) 색상을 테마의 기본 색상으로 설정합니다.
        .tint(busOniColors.primary)
        // 뷰가 화면에 나타날 때 한 번 비동기 초기화 작업을 수행합니다.
        .task {
            // 승차 알림 탭으로 진입한 경우 스플래시 대기를 건너뛰고 즉시 상세 화면을 표시합니다.
            if isShowingSplash && navigation.pendingAlarmRoute != nil {
                isShowingSplash = false
            } else if isShowingSplash {
                // 스플래시 화면이 켜져 있다면 약 1.1초 대기 후 부드럽게 메인 화면으로 전환합니다.
                try? await Task.sleep(for: .milliseconds(1100))
                withAnimation(.easeOut(duration: 0.25)) {
                    isShowingSplash = false
                }
            }
            // 영어 모드 등에서 사용하는 기기 내장(On-device) 번역 리소스를 미리 준비합니다.
            await OnDeviceBusTranslator.shared.prepareOnLaunchIfNeeded()
        }
        // 승차알림 또는 하차알림을 탭해 앱이 열렸을 때 스플래시가 남아 있으면 즉시 닫고 해당 화면으로 전환합니다.
        .onChange(of: navigation.alarmNavigationCounter) { _, _ in
            if isShowingSplash {
                withAnimation(.easeOut(duration: 0.15)) {
                    isShowingSplash = false
                }
            }
        }
        .onChange(of: navigation.arrivalNavigationCounter) { _, _ in
            if isShowingSplash {
                withAnimation(.easeOut(duration: 0.15)) {
                    isShowingSplash = false
                }
            }
        }
        // 앱 활성/백그라운드 전환에 따라 하차알림 실시간 위치 폴링 및 Live Activity 상태를 동기화합니다.
        .onChange(of: scenePhase) { _, newPhase in
            ArrivalAlarmStore.shared.handleScenePhaseChange(newPhase)
        }
        // Apple Translation 프레임워크의 번역 세션 요청을 처리합니다.
        .translationTask(OnDeviceBusTranslator.shared.translationConfiguration) { session in
            await OnDeviceBusTranslator.shared.handleTranslationTask(session: session)
        }
        // 위젯 탭 딥링크 등으로 앱이 호출되었을 때 URL을 처리합니다.
        .onOpenURL { url in
            handleIncomingURL(url)
        }
    }

    // MARK: 탭 화면 구성 및 딥링크 처리

    // 홈·알림·검색·설정 4개 메인 탭을 구성합니다.
    @ViewBuilder
    private func mainTabShell(
        colors: BusOniColorScheme
    ) -> some View {
        // 현재 선택된 탭 인덱스를 읽고, 같은 탭을 다시 누르면 첫 화면으로 되돌리는 바인딩입니다.
        let tabSelection = Binding<Int>(
            get: { navigation.selectedTabIndex },
            set: { newValue in
                // 이미 보고 있는 탭을 한 번 더 누르면 해당 탭의 내비게이션 스택을 맨 처음으로 초기화합니다.
                if newValue == navigation.selectedTabIndex {
                    navigation.resetToRoot(tabIndex: newValue)
                } else {
                    // 다른 탭을 눌렀다면 선택된 탭 인덱스를 변경합니다.
                    navigation.selectedTabIndex = newValue
                }
            }
        )

        TabView(selection: tabSelection) {
            Tab("홈", systemImage: "house", value: 0) {
                configuredTabContent(PersonalView(navigationStack: $homePath), tabIndex: 0, isDarkTheme: colors.isDark)
            }
            Tab("알림", systemImage: "bell", value: 1) {
                configuredTabContent(AlarmTabView(), tabIndex: 1, isDarkTheme: colors.isDark)
            }
            Tab("검색", systemImage: "magnifyingglass", value: 2) {
                configuredTabContent(BusSearchView(), tabIndex: 2, isDarkTheme: colors.isDark)
            }
            Tab("설정", systemImage: "gearshape", value: 3) {
                configuredTabContent(SettingsView(), tabIndex: 3, isDarkTheme: colors.isDark)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func configuredTabContent<Content: View>(
        _ content: Content,
        tabIndex: Int,
        isDarkTheme: Bool
    ) -> some View {
        content
            .environment(\.busOniTabIndex, tabIndex)
            .background(
                BusOniTabBarVisibilityBridge(
                    isDarkTheme: isDarkTheme,
                    selectedTabIndex: navigation.selectedTabIndex,
                    onReselectCurrentTab: { navigation.resetToRoot(tabIndex: $0) }
                )
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            )
    }

    // 외부에서 전달된 `busoni://` 딥링크 URL을 해석해 적절한 탭·화면으로 이동시킵니다.
    private func handleIncomingURL(_ url: URL) {
        // 앱 전용 URL 스킴(`busoni://`)이 아니면 무시합니다.
        guard url.scheme?.lowercased() == "busoni" else { return }

        // URL의 쿼리 파라미터와 호스트 경로를 파싱합니다.
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let host = url.host?.lowercased() ?? ""

        if let groupKey = components?.queryItems?.first(where: { $0.name == "groupKey" || $0.name == "group" })?.value,
           !groupKey.isEmpty {
            let routeKey = components?.queryItems?.first(where: { $0.name == "routeKey" || $0.name == "route" })?.value
            navigation.openWidgetStop(groupKey: groupKey, routeKey: routeKey)
            return
        }

        // 쿼리 파라미터 없이 탭 이름만 지정된 경우 해당 탭으로 전환합니다.
        switch host {
        case "personal", "favorites", "widget":
            navigation.selectedTabIndex = 0
        case "alarm", "boarding":
            navigation.selectedAlarmSection = .boarding
            navigation.selectedTabIndex = 1
        case "arrival":
            navigation.openArrivalAlarm()
        case "search":
            navigation.selectedTabIndex = 2
        case "settings":
            navigation.selectedTabIndex = 3
        default:
            break
        }
    }
}

// MARK: - 시작 스플래시 화면 (Splash Screen)

// 앱 초기 로딩 시 잠시 노출되는 스플래시 뷰입니다.
struct SplashView: View {
    // MARK: 크기 및 화면 본문

    // 사용자 글자 크기 설정(Dynamic Type)에 맞춰 아이콘 크기를 비례 조정합니다.
    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 64
    @Environment(\.busOniWindowSize) private var windowSize

    // 스플래시 로고, 앱 이름, 설명 문구, 로딩 인디케이터를 창 전체 정중앙(폴더블 힌지 중심)에 배치합니다.
    var body: some View {
        ZStack {
            // 시스템 기본 그룹 배경색으로 전체 바탕을 채웁니다.
            Color(uiColor: .systemGroupedBackground)
                .ignoresSafeArea()

            GeometryReader { proxy in
                let global = proxy.frame(in: .global)
                let fullW = windowSize.width > 0 ? windowSize.width : proxy.size.width
                let fullH = windowSize.height > 0 ? windowSize.height : proxy.size.height

                // 브랜드 마크와 타이틀, 로딩 스피너를 세로로 정렬합니다.
                VStack(spacing: 16) {
                    // 버스오니(따봄) 브랜드 심볼 아이콘입니다.
                    TabomMark()

                    // 앱 대표 이름을 큰 굵은 글씨로 표시합니다.
                    Text("버스오니")
                        .font(.largeTitle.bold())

                    // 앱의 핵심 기능을 한 줄 부제로 안내합니다.
                    Text("실시간 수도권 시내버스 도착 정보 알림e")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    // 초기 데이터 준비 중임을 알리는 회전 로딩 표시기입니다.
                    ProgressView()
                        .padding(.top, 12)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .position(
                    x: fullW / 2 - global.minX,
                    y: fullH / 2 - global.minY
                )
            }
            .ignoresSafeArea()
        }
    }
}

// MARK: - 전역 탭 및 화면 내비게이션 상태 (Navigation State)

// 홈 탭에서 상세 화면으로 푸시 이동할 때 사용하는 목적지 목록입니다.
@MainActor
enum PersonalNavigationDestination: Hashable {
    // 즐겨찾기 정류소의 전체 도착 정보를 보는 정류소 상세 화면으로 이동합니다.
    case station(StationSearchResult)
    // 특정 버스 노선의 실시간 위치·경로·도착 정보를 보는 노선 상세 화면으로 이동합니다.
    case bus(
        arrival: UnifiedBusArrival,
        stationArsId: String,
        nextStationName: String
    )
    // 공지사항 목록 및 안내 화면으로 이동합니다.
    case notice
    // 공지사항 상세 화면으로 이동합니다.
    case noticeDetail(TopisNotice)
    // 위젯 설정 안내 및 관리 화면으로 이동합니다.
    case widgets
}

// 검색 탭에서 상세 화면으로 푸시 이동할 때 사용하는 목적지 목록입니다.
@MainActor
enum SearchNavigationDestination: Hashable {
    // 검색 결과에서 선택한 정류소의 도착 정보 상세 화면으로 이동합니다.
    case stationDetail(StationSearchResult)
    // 검색 결과에서 선택한 버스 노선의 상세 화면으로 이동합니다.
    case routeDetail(
        arrival: UnifiedBusArrival,
        stationArsId: String,
        nextStationName: String
    )
}

// 탭 전환, 탭 재클릭 루트 복귀, 딥링크/위젯/승차알림/하차알림 진입 이벤트를 조율하는 전역 내비게이션 관리자입니다.
@Observable
@MainActor
final class TabNavigationManager {
    // MARK: 싱글턴 및 전역 내비게이션 상태

    // 앱 전체에서 하나만 공유해 쓰는 싱글턴 인스턴스입니다.
    static let shared = TabNavigationManager()

    // 현재 화면에 표시 중인 탭 번호입니다. (0: 홈, 1: 알림, 2: 검색, 3: 설정)
    var selectedTabIndex: Int = 0
    // 알림 탭(1번) 내부에서 현재 선택된 세그먼트(승차알림 / 하차알림)입니다.
    var selectedAlarmSection: AlarmSection = .boarding
    // 루트로 되돌리기 이벤트가 발생한 대상 탭 번호입니다.
    var resetEventTab: Int? = nil
    // 루트 복귀 이벤트가 발생할 때마다 1씩 증가시켜 뷰가 변화를 감지하게 하는 카운터입니다.
    var resetEventCounter: Int = 0
    // 위젯을 눌러 진입했을 때 열어야 할 정류소 그룹 키입니다.
    var widgetSelectedStopKey: String? = nil
    // 위젯을 눌러 진입했을 때 함께 강조하거나 열 노선 키입니다.
    var widgetSelectedRouteKey: String? = nil
    // 위젯 진입 이벤트가 발생할 때마다 1씩 증가시켜 홈 화면이 반응하도록 하는 카운터입니다.
    var widgetNavigationCounter: Int = 0
    // 승차알림을 눌러 진입했을 때 실시간 버스 위치 화면으로 열 알람 정보입니다.
    var pendingAlarmRoute: BoardingAlarm? = nil
    // 승차알림 진입 이벤트가 발생할 때마다 1씩 증가시켜 홈 화면이 반응하도록 하는 카운터입니다.
    var alarmNavigationCounter: Int = 0
    // 하차알림(Live Activity·상단 알림)을 눌러 진입했을 때 반응하도록 하는 카운터입니다.
    var arrivalNavigationCounter: Int = 0
    // 동일한 단일 탭 재선택에 대해 SwiftUI 바인딩과 UIKit 델리게이트가 동시에 호출될 때 중복 초기화를 막는 타임스탬프입니다.
    @ObservationIgnored private var lastResetTimestamp: TimeInterval = 0
    // 직전에 루트 복귀를 실행한 탭 인덱스입니다.
    @ObservationIgnored private var lastResetTabIndex: Int? = nil

    // MARK: 초기화 및 화면 전환 메서드

    // 외부에서 새 인스턴스를 만들지 못하도록 private으로 막은 생성자입니다.
    private init() {}

    // 지정된 탭의 내비게이션 스택을 루트(맨 첫 화면)로 되돌리는 이벤트를 발생시킵니다.
    func resetToRoot(tabIndex: Int) {
        let now = ProcessInfo.processInfo.systemUptime
        if lastResetTabIndex == tabIndex, (now - lastResetTimestamp) < 0.12 {
            return
        }
        lastResetTimestamp = now
        lastResetTabIndex = tabIndex
        resetEventTab = tabIndex
        resetEventCounter += 1
    }

    // 위젯에서 선택한 정류소·노선으로 홈 탭을 전환해 상세 화면을 엽니다.
    func openWidgetStop(groupKey: String, routeKey: String? = nil) {
        selectedTabIndex = 0
        widgetSelectedStopKey = groupKey
        widgetSelectedRouteKey = routeKey
        widgetNavigationCounter += 1
    }

    // 승차알림을 탭했을 때 홈 탭으로 전환하고 지정된 정류소·노선의 실시간 버스 위치 화면을 엽니다.
    func openBoardingAlarmRoute(_ alarm: BoardingAlarm) {
        selectedTabIndex = 0
        pendingAlarmRoute = alarm
        alarmNavigationCounter += 1
    }

    // 하차알림 Live Activity 또는 상단 알림을 탭했을 때 알림 탭의 하차알림 화면으로 전환합니다.
    func openArrivalAlarm() {
        selectedAlarmSection = .arrival
        selectedTabIndex = 1
        arrivalNavigationCounter += 1
    }
}

// MARK: - 창 크기 감시 브리지

// 키보드 표시로 safe area가 줄어들더라도 실제 UIWindow 전체 크기를 안정적으로 읽어 전달하는 UIKit 브리지 뷰입니다.
private struct WindowBoundsObserver: UIViewRepresentable {
    // 실제 창 크기가 바뀔 때 호출할 콜백입니다.
    let onSizeChange: (CGSize) -> Void

    // 투명하고 터치를 가로채지 않는 관찰용 UIView를 생성합니다.
    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onSizeChange = onSizeChange
        return view
    }

    // SwiftUI 갱신 시 최신 콜백을 연결하고 현재 창 크기를 다시 확인합니다.
    func updateUIView(_ uiView: ObserverView, context: Context) {
        uiView.onSizeChange = onSizeChange
        uiView.reportCurrentWindowBounds()
    }

    // UIWindow에 붙거나 레이아웃이 바뀔 때 키보드 영향이 없는 window.bounds.size를 보고하는 내부 뷰입니다.
    final class ObserverView: UIView {
        // 창 크기 변경 시 호출할 클로저입니다.
        var onSizeChange: ((CGSize) -> Void)?
        // 중복 호출을 막기 위해 직전에 전달한 크기를 보관합니다.
        private var lastReportedSize: CGSize = .zero

        // 터치를 가로채지 않고 화면에 보이지 않도록 초기화합니다.
        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isUserInteractionEnabled = false
        }

        // 스토리보드/xib 디코딩 초기화는 지원하지 않습니다.
        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        // 창에 연결되는 즉시 현재 UIWindow 전체 크기를 보고합니다.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            reportCurrentWindowBounds()
        }

        // 기기 회전이나 멀티태스킹 크기 변경으로 레이아웃이 갱신될 때 UIWindow 크기를 다시 확인합니다.
        override func layoutSubviews() {
            super.layoutSubviews()
            reportCurrentWindowBounds()
        }

        // 유효한 window.bounds.size가 바뀌었을 때만 메인 큐에서 콜백을 호출합니다.
        func reportCurrentWindowBounds() {
            let size = window?.bounds.size ?? .zero
            guard size.width > 0, size.height > 0 else { return }
            guard size != lastReportedSize else { return }
            lastReportedSize = size
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onSizeChange?(size)
            }
        }
    }
}

// iOS 27.1 이상에서만 사용 가능한 `onHingeChange` API를 배포 타겟(27.0)과 안전하게 호환시키는 래퍼입니다.
private struct FoldableHingeObserverModifier: ViewModifier {
    let onUpdate: @MainActor (_ hasHinge: Bool, _ isClosed: Bool) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, newContext in
                let hinge = newContext.hinge
                onUpdate(hinge != nil, hinge?.status == .closed)
            }
        } else {
            content
        }
    }
}
