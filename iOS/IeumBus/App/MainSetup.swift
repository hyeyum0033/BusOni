import Foundation
import Observation
import SwiftUI
import WidgetKit

// MARK: - 검색 지역 및 사용자 환경설정 열거형 (Region & Setting Enums)

// 앱에서 지원하는 버스 검색 및 도착 정보 제공 지역 단위입니다.
nonisolated enum SearchRegion: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    // 서울특별시 버스 권역입니다.
    case SEOUL
    // 인천광역시 버스 권역입니다.
    case INCHEON
    // 경기도 버스 권역입니다.
    case GYEONGGI

    // 리스트나 선택 UI에서 각 지역을 고유하게 식별하기 위한 ID입니다.
    var id: String { rawValue }

    // 화면 배지 및 요약 표시용 짧은 한글 지역명입니다.
    var regionName: String {
        switch self {
        case .SEOUL: return "서울"
        case .INCHEON: return "인천"
        case .GYEONGGI: return "경기"
        }
    }

    // 현재 해당 지역 검색 기능이 활성화되어 있는지 여부입니다.
    var isEnabled: Bool { true }

    // 데이터 계층 및 캐시 키에서 사용하는 API 출처 식별자입니다.
    var apiSource: String {
        switch self {
        // 경기도는 내부적으로 GBIS 식별자를 사용합니다.
        case .GYEONGGI: return "GBIS"
        default: return rawValue
        }
    }

    // 로컬 파일이나 저장소 키 뒤에 붙이는 소문자 접미사입니다.
    var storageSuffix: String { rawValue.lowercased() }

    // 화면 배지 및 요약 표시용 다국어 지원 짧은 지역명입니다.
    var localizedRegionName: String {
        switch self {
        case .SEOUL: return String(localized: "서울")
        case .INCHEON: return String(localized: "인천")
        case .GYEONGGI: return String(localized: "경기")
        }
    }

    // 설정 화면 등에 표시되는 전체 공식 지역 명칭입니다.
    var displayName: String {
        switch self {
        case .SEOUL: return String(localized: "서울특별시")
        case .INCHEON: return String(localized: "인천광역시")
        case .GYEONGGI: return String(localized: "경기도")
        }
    }

    // 검색 화면 상단에 표시되는 보조 정보 제공처 라벨입니다.
    @MainActor
    var searchProviderLabel: String? {
        switch self {
        // 경기도는 '경기버스정보' 출처 표기를 추가로 보여줍니다.
        case .GYEONGGI: return String(localized: "경기버스정보")
        default: return nil
        }
    }
}

// 정적 노선·정류소 메타데이터 캐시 보관 정책입니다.
enum AppCachePolicy: String, CaseIterable, Codable, Sendable {
    // 캐시를 사용하지 않고 필요할 때마다 새로 조회합니다.
    case DISABLED
    // 최소한의 핵심 데이터만 짧게 보관합니다.
    case MINIMAL
    // 저장 공간과 속도 균형을 맞춘 기본 보관 정책입니다.
    case BALANCED
    // 최대한 많은 정적 데이터를 길게 보관해 재조회 횟수를 줄입니다.
    case AGGRESSIVE
}

// 앱 라이트/다크 테마 모드입니다.
enum AppThemeMode: String, CaseIterable, Sendable {
    // iOS 기기 설정(자동 전환 포함)을 그대로 따릅니다.
    case system = "SYSTEM"
    // 항상 밝은 화면(라이트 모드)을 사용합니다.
    case light = "LIGHT"
    // 항상 어두운 화면(다크 모드)을 사용합니다.
    case dark = "DARK"

    // SwiftUI의 `.preferredColorScheme()`에 넘길 색상 스킴 값입니다.
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    // 설정 화면에 표시할 다국어 지원 테마 이름입니다.
    var label: String {
        switch self {
        case .system: String(localized: "시스템 설정")
        case .light: String(localized: "라이트")
        case .dark: String(localized: "다크")
        }
    }
}

// 앱 내 글자 크기(Dynamic Type) 덮어쓰기 설정입니다.
enum AppTextSize: String, CaseIterable, Sendable {
    // 기기의 시스템 글자 크기 설정을 따릅니다.
    case system = "SYSTEM"
    // 기본보다 작은 글자 크기입니다.
    case small = "SMALL"
    // 표준 크기입니다.
    case standard = "STANDARD"
    // 기본보다 큰 글자 크기입니다.
    case large = "LARGE"
    // 시력이 약한 사용자를 위한 아주 큰 손쉬운 사용 글자 크기입니다.
    case accessibility = "ACCESSIBILITY"

    // SwiftUI의 `.dynamicTypeSize()` 환경 값에 넘길 크기 단계입니다.
    var dynamicTypeSize: DynamicTypeSize? {
        switch self {
        case .system: nil
        case .small: .small
        case .standard: .large
        case .large: .xxLarge
        case .accessibility: .accessibility1
        }
    }

    // 설정 화면에 표시할 다국어 지원 글자 크기 이름입니다.
    var label: String {
        switch self {
        case .system: String(localized: "시스템 설정")
        case .small: String(localized: "작게")
        case .standard: String(localized: "기본")
        case .large: String(localized: "크게")
        case .accessibility: String(localized: "아주 크게")
        }
    }
}

// MARK: - 공통 상수

// 실시간 위치 및 도착 정보 자동 새로고침 간격 후보 목록입니다. (초 단위, 0은 수동 새로고침)
let busRefreshIntervals: [Int] = [0, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60]

// MARK: - 앱 환경설정 싱글턴 저장소 (AppSettings)

// `UserDefaults.standard`를 기반으로 앱 전반의 환경설정을 관리하고,
// 설정이 변경되면 각 데이터 저장소와 위젯에 즉시 반영합니다.
@Observable
@MainActor
final class AppSettings {
    // MARK: 싱글턴 및 기본 지역 상수

    // 앱 전역에서 공유해 사용하는 단일 설정 인스턴스입니다.
    static let shared = AppSettings()

    // 수도권 전체(서울·인천·경기)를 나타내는 고정 집합입니다.
    static let capitalRegionSet: Set<SearchRegion> = [.SEOUL, .INCHEON, .GYEONGGI]
    // 사용자가 별도로 지역을 고르기 전 기본으로 선택되는 지역(서울)입니다.
    static let defaultSelectedRegions: Set<SearchRegion> = [.SEOUL]

    // MARK: UserDefaults 저장 키

    // UserDefaults 키 정의입니다. (기존 버전 호환을 위해 키 문자열 유지 필수)
    private enum Keys {
        // 구버전 도착 정보 새로고침 주기 키입니다.
        static let arrivalInterval = "key_arrival_interval"
        // 실시간 버스 위치·도착 새로고침 주기(초) 키입니다.
        static let positionInterval = "key_position_interval"
        // 단일 대표 검색 지역 키입니다.
        static let searchRegion = "key_search_region"
        // 다중 지역 통합 검색 여부 키입니다.
        static let searchIntegrated = "key_search_integrated"
        // 선택된 검색 지역 목록 키입니다.
        static let selectedRegions = "key_selected_regions"
        // 다중 지역 검색 시 로딩 완료 순 표시 여부 키입니다.
        static let showRegionsAsLoaded = "key_show_regions_as_loaded"
        // 순수 검정 다크 테마(레거시) 키입니다.
        static let pureBlack = "pure_black"
        // 앱 라이트/다크/시스템 테마 모드 키입니다.
        static let appThemeMode = "key_app_theme_mode"
        // 앱 내 글자 크기 배율 키입니다.
        static let appTextSize = "key_app_text_size"
        // 앱 테마 포인트 색상(레거시) 키입니다.
        static let appThemeColor = "key_app_theme_color"
        // 사용자 지정 테마 HEX 색상(레거시) 키입니다.
        static let appThemeCustomHex = "key_app_theme_custom_hex"
        // 테마 색상 강도(레거시) 키입니다.
        static let appThemeColorIntensity = "key_app_theme_color_intensity"
        // 위젯 배경 투명도(레거시) 키입니다.
        static let widgetBackgroundTransparency = "key_widget_background_transparency"
        // 정적 데이터 캐시 보관 정책 키입니다.
        static let appCachePolicy = "key_app_cache_policy"
        // 수도권 지역 목록 동기화용 키입니다.
        static let capitalRegions = "key_capital_regions"
        // 초기 온보딩 화면 완료 여부 키입니다.
        static let onboardingCompleted = "key_onboarding_completed"
    }

    // MARK: 저장소 및 상태 프로퍼티

    // 설정 값을 영구 저장하는 표준 UserDefaults 객체입니다.
    private let defaults = UserDefaults.standard

    // 초기 설정 로드가 한 번 이상 완료되었는지 여부입니다.
    private(set) var initialized = false
    // 실시간 버스 위치·도착 자동 새로고침 간격(초)입니다. (0이면 수동)
    private(set) var positionIntervalSec: Int = 30
    // 정적 노선·정류소 캐시 보관 정책입니다.
    private(set) var appCachePolicy: AppCachePolicy = .BALANCED
    // 현재 적용 중인 앱 테마 모드(시스템/라이트/다크)입니다.
    private(set) var appThemeMode: AppThemeMode = .system
    // 현재 적용 중인 앱 내 글자 크기 설정입니다.
    private(set) var appTextSize: AppTextSize = .system
    // 현재 검색·조회에 활성화된 지역 집합입니다.
    private(set) var selectedRegions: Set<SearchRegion> = AppSettings.defaultSelectedRegions
    // 여러 지역을 검색할 때 응답이 도착한 지역부터 순차적으로 보여줄지 여부입니다.
    private(set) var showRegionsAsLoaded: Bool = false
    // 사용자가 첫 실행 온보딩을 완료했는지 여부입니다.
    private(set) var hasCompletedOnboarding: Bool = false

    // 앱 초기화 완료 후 상위 매니저(즐겨찾기·알람·위젯)에서 등록하는 지역 변경 콜백입니다.
    var onRegionsChanged: ((Set<SearchRegion>) -> Void)?

    // 싱글턴 생성 시 UserDefaults에 저장된 모든 설정을 즉시 불러옵니다.
    private init() {
        loadFromDefaults()
    }

    // MARK: Info.plist 기반 API 인증키

    // 앱 번들 Info.plist에서 난독화 해제해 꺼내온 공공데이터 포털 API 키입니다.
    var publicApiKey: String {
        bundlePublicApiKey()
    }

    // 앱 번들 Info.plist에서 난독화 해제해 꺼내온 서울시 버스 API 키입니다.
    var seoulApiKey: String {
        bundleSeoulApiKey()
    }

    // MARK: 파생 상태 프로퍼티

    // 선택된 지역 중 수도권(서울·인천·경기)이 하나라도 포함되어 있는지 반환합니다.
    var isCapitalAreaSelected: Bool {
        selectedRegions.contains(where: { Self.capitalRegionSet.contains($0) })
    }

    // 단일 지역 기준이 필요할 때 정렬된 첫 번째 대표 지역을 반환합니다. (없으면 서울)
    var searchRegion: SearchRegion {
        orderedRegions(selectedRegions).first ?? .SEOUL
    }

    // 선택된 지역 집합을 고정 선언 순서(서울 → 인천 → 경기) 배열로 반환합니다.
    var orderedSelectedRegions: [SearchRegion] {
        orderedRegions(selectedRegions)
    }

    // 2개 이상의 지역이 동시에 선택되어 통합 검색 모드인지 반환합니다.
    var integratedSearch: Bool {
        selectedRegions.count > 1
    }

    // 통합 검색이면서 로딩 완료 순 표시 옵션이 켜져 있는지 반환합니다.
    var displayRegionsAsLoaded: Bool {
        selectedRegions.count > 1 && showRegionsAsLoaded
    }

    // 선택된 지역 코드를 쉼표(,)로 연결한 문자열 키입니다. (예: "SEOUL,GYEONGGI")
    var selectedRegionsKey: String {
        orderedRegions(selectedRegions).map(\.rawValue).joined(separator: ",")
    }

    // UI에 표시하기 좋은 형태로 지역 이름을 요약해 반환합니다. (예: "서울특별시" 또는 "서울 · 경기")
    var selectedRegionsSummary: String {
        let ordered = orderedRegions(selectedRegions)
        // 지역이 1개 이하이면 공식 전체 이름(예: 서울특별시)을 표시합니다.
        if ordered.count <= 1 {
            return (ordered.first ?? .SEOUL).displayName
        }
        // 여러 지역이면 짧은 이름을 가운뎃점으로 이어서 표시합니다.
        return ordered.map(\.localizedRegionName).joined(separator: " · ")
    }

    // `SearchRegion.allCases` 선언 순서대로 지역 집합을 정렬해 배열로 만듭니다.
    func orderedRegions(_ regions: Set<SearchRegion>) -> [SearchRegion] {
        SearchRegion.allCases.filter { regions.contains($0) }
    }

    // MARK: 초기화 및 동기화

    // `UserDefaults`에서 모든 설정 값을 복원하고 레거시 키 및 비활성 지역 값을 정규화합니다.
    func loadFromDefaults() {
        showRegionsAsLoaded = defaults.bool(forKey: Keys.showRegionsAsLoaded)
        // 신규 키(`positionInterval`)가 없으면 과거 키(`arrivalInterval`)에서 주기를 읽어옵니다.
        let intervalKey = defaults.object(forKey: Keys.positionInterval) == nil
            ? Keys.arrivalInterval : Keys.positionInterval
        let storedInterval = defaults.object(forKey: intervalKey) as? Int
        // 허용된 후보 배열(`busRefreshIntervals`)에 있는 유효한 숫자일 때만 사용하고, 아니면 기본값 30초를 씁니다.
        positionIntervalSec = storedInterval.flatMap { busRefreshIntervals.contains($0) ? $0 : nil } ?? 30
        appThemeMode = defaults.string(forKey: Keys.appThemeMode).flatMap(AppThemeMode.init(rawValue:)) ?? .system
        appTextSize = defaults.string(forKey: Keys.appTextSize).flatMap(AppTextSize.init(rawValue:)) ?? .system

        appCachePolicy = defaults.string(forKey: Keys.appCachePolicy).flatMap(AppCachePolicy.init(rawValue:)) ?? .BALANCED
        hasCompletedOnboarding = defaults.bool(forKey: Keys.onboardingCompleted)

        // 저장된 지역 목록을 정규화해 불러와 메모리 상태와 각 호환 키에 다시 기록합니다.
        let savedSelection = currentSelectedRegions()
        selectedRegions = savedSelection

        defaults.set(selectedRegionsKey, forKey: Keys.selectedRegions)
        defaults.set(selectedRegionsKey, forKey: Keys.capitalRegions)
        defaults.set(searchRegion.rawValue, forKey: Keys.searchRegion)
        defaults.set(integratedSearch, forKey: Keys.searchIntegrated)

        initialized = true
        // 복원된 설정에 맞춰 위젯 타임라인도 최신화합니다.
        reloadWidgetTimelines()
    }

    // MARK: 설정 변경 메서드

    // 온보딩 완료 여부를 저장합니다.
    func markOnboardingCompleted() {
        hasCompletedOnboarding = true
        defaults.set(true, forKey: Keys.onboardingCompleted)
    }

    // 정적 메타데이터 캐시 보관 정책을 갱신하고 캐시 매니저에 비동기로 알립니다.
    func updateAppCachePolicy(_ policy: AppCachePolicy) {
        appCachePolicy = policy
        defaults.set(policy.rawValue, forKey: Keys.appCachePolicy)
        // 캐시 정리·보관 규칙 적용은 백그라운드 액터에서 비동기로 처리합니다.
        Task {
            await TransitStaticCache.shared.onPolicyChanged(policy)
        }
    }

    // 라이트/다크/시스템 테마 설정을 저장합니다.
    func updateAppThemeMode(_ mode: AppThemeMode) {
        // 기존 설정과 같다면 불필요한 디스크 쓰기를 건너뜁니다.
        guard appThemeMode != mode else { return }
        appThemeMode = mode
        defaults.set(mode.rawValue, forKey: Keys.appThemeMode)
    }

    // 앱 내 Dynamic Type 글자 크기 배율을 저장합니다.
    func updateAppTextSize(_ size: AppTextSize) {
        // 기존 설정과 같다면 변경하지 않고 종료합니다.
        guard appTextSize != size else { return }
        appTextSize = size
        defaults.set(size.rawValue, forKey: Keys.appTextSize)
    }

    // 실시간 위치·도착 자동 새로고침 주기(초, 0은 수동)를 저장합니다.
    func updatePositionInterval(_ sec: Int) {
        // 기존 주기와 같다면 변경하지 않고 종료합니다.
        guard positionIntervalSec != sec else { return }
        positionIntervalSec = sec
        defaults.set(sec, forKey: Keys.positionInterval)
    }

    // 다중 지역 검색 시 로딩 완료된 지역부터 순차 표시할지 여부를 저장합니다.
    func updateShowRegionsAsLoaded(_ enabled: Bool) {
        // 기존 값과 같다면 변경하지 않고 종료합니다.
        guard showRegionsAsLoaded != enabled else { return }
        showRegionsAsLoaded = enabled
        defaults.set(enabled, forKey: Keys.showRegionsAsLoaded)
    }

    // 지정한 검색 지역의 활성 상태를 토글합니다. (최소 1개 지역은 유지)
    @discardableResult
    func toggleSearchRegion(_ region: SearchRegion) -> Bool {
        // 비활성화된 지역은 켜거나 끌 수 없도록 막습니다.
        guard region.isEnabled else { return false }
        var regions = selectedRegions
        // 이미 들어있던 지역이면 제거하고, 없던 지역이면 추가합니다.
        if regions.remove(region) == nil {
            regions.insert(region)
        }
        return updateSearchRegions(regions)
    }

    // 선택된 수도권 검색 지역 집합을 정규화해 저장하고 즐겨찾기·위젯을 동기화합니다.
    @discardableResult
    func updateSearchRegions(_ regions: Set<SearchRegion>) -> Bool {
        // 지원하는 수도권 집합과의 교집합만 남깁니다.
        let normalized = regions.intersection(Self.capitalRegionSet)
        // 최소 1개 지역은 선택되어 있어야 하므로 비어 있으면 실패(false)를 반환합니다.
        guard !normalized.isEmpty else { return false }
        selectedRegions = normalized
        defaults.set(selectedRegionsKey, forKey: Keys.selectedRegions)
        defaults.set(searchRegion.rawValue, forKey: Keys.searchRegion)
        defaults.set(integratedSearch, forKey: Keys.searchIntegrated)
        defaults.set(selectedRegionsKey, forKey: Keys.capitalRegions)
        // 등록된 콜백을 호출해 즐겨찾기 등 관련 저장소에 변경을 알립니다.
        onRegionsChanged?(normalized)
        reloadWidgetTimelines()
        return true
    }

    // 홈 화면 및 잠금 화면 위젯 타임라인을 즉시 새로고침합니다.
    func reloadWidgetTimelines() {
        WidgetCenter.shared.reloadAllTimelines()
    }
}

// MARK: - Set 유틸리티 확장

// Set 컬렉션이 비어 있는지 간편하게 확인하기 위한 파일 내부 전용 확장입니다.
private extension Set {
    // 비어 있지 않을 때만 자기 자신을 반환하고, 비어 있으면 nil을 반환합니다.
    var nonEmpty: Set<Element>? {
        isEmpty ? nil : self
    }
}
