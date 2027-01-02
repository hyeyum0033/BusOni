import CoreLocation
import ObjectiveC
import Observation
import SwiftUI
import UIKit

// MARK: - 시스템 외관 색상 및 대비 유틸 (Theme & Contrast Utilities)

// 앱 전반의 라이트/다크 대응 시맨틱 컬러 토큰 묶음입니다.
struct BusOniColorScheme: Sendable {
    // MARK: 색상 토큰 프로퍼티

    // 앱의 핵심 강조 색상(액센트 컬러)입니다.
    let primary: Color
    // primary 배경 위에 올라가는 글자·아이콘 색상입니다.
    let onPrimary: Color
    // primary 계열의 연한 강조 컨테이너 배경색입니다.
    let primaryContainer: Color
    // primaryContainer 배경 위에 올라가는 글자·아이콘 색상입니다.
    let onPrimaryContainer: Color
    // 보조 텍스트 및 부가 요소를 위한 색상입니다.
    let secondary: Color
    // secondary 배경 위에 올라가는 글자·아이콘 색상입니다.
    let onSecondary: Color
    // 보조 요소용 컨테이너 채우기 색상입니다.
    let secondaryContainer: Color
    // secondaryContainer 배경 위에 올라가는 글자·아이콘 색상입니다.
    let onSecondaryContainer: Color
    // 세 번째 강조 포인트 색상입니다.
    let tertiary: Color
    // tertiary 배경 위에 올라가는 글자·아이콘 색상입니다.
    let onTertiary: Color
    // tertiary 계열 컨테이너 배경색입니다.
    let tertiaryContainer: Color
    // tertiaryContainer 배경 위에 올라가는 글자·아이콘 색상입니다.
    let onTertiaryContainer: Color
    // 전체 화면의 기본 바탕색(그룹 배경)입니다.
    let background: Color
    // background 위에 올라가는 기본 글자·아이콘 색상입니다.
    let onBackground: Color
    // 기본 표면(시트, 목록 등) 배경색입니다.
    let surface: Color
    // surface 위에 올라가는 기본 글자·아이콘 색상입니다.
    let onSurface: Color
    // 약간 구분된 보조 표면 배경색입니다.
    let surfaceVariant: Color
    // surfaceVariant 위에 올라가는 보조 글자·아이콘 색상입니다.
    let onSurfaceVariant: Color
    // 불투명 구분선 및 테두리 색상입니다.
    let outline: Color
    // 반투명 구분선 및 옅은 테두리 색상입니다.
    let outlineVariant: Color
    // 가장 낮은 계층의 컨테이너 배경색입니다.
    let surfaceContainerLowest: Color
    // 낮은 계층의 컨테이너 배경색입니다.
    let surfaceContainerLow: Color
    // 기본 계층의 컨테이너 배경색입니다.
    let surfaceContainer: Color
    // 한 단계 높은 카드용 컨테이너 배경색입니다.
    let surfaceContainerHigh: Color
    // 가장 높은 계층의 컨테이너 배경색입니다.
    let surfaceContainerHighest: Color
    // 밝은 톤의 표면 배경색입니다.
    let surfaceBright: Color
    // 어두운 톤의 표면 배경색입니다.
    let surfaceDim: Color
    // 현재 다크 모드가 적용된 상태인지 여부입니다.
    let isDark: Bool

    // MARK: 편의 계산 프로퍼티

    // 일반 카드 뷰에서 공통으로 사용하는 카드 배경색입니다.
    var cardBackground: Color { surfaceContainerHigh }
    // 페이지 전체 배경에 사용하는 바탕색입니다.
    var pageBackground: Color { surfaceContainerLow }
}

// SwiftUI Color에 16진수 초기화와 휘도·sRGB 분해 기능을 확장합니다.
extension Color {
    // 24비트 RGB 16진수 정수로 `Color`를 생성합니다.
    init(hexRGB: UInt32) {
        // 16진수 값에서 빨강·초록·파랑 채널(0~255)을 추출해 0.0~1.0 범위로 정규화합니다.
        let r = Double((hexRGB >> 16) & 0xFF) / 255.0
        let g = Double((hexRGB >> 8) & 0xFF) / 255.0
        let b = Double(hexRGB & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }

    // UIColor 변환을 통해 현재 색상의 sRGB(R, G, B, Alpha) 성분 값을 추출합니다.
    fileprivate var sRGBComponents: (r: Double, g: Double, b: Double, a: Double) {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b), Double(a))
    }

    // WCAG 접근성 기준에 따른 상대 휘도(Relative Luminance, 0.0~1.0)를 계산합니다.
    var relativeLuminance: Double {
        let (r, g, b, _) = sRGBComponents
        // 감마 인코딩된 sRGB 값을 선형 빛 세기 값으로 변환하는 보조 함수입니다.
        func linearize(_ c: Double) -> Double {
            let clamped = min(max(c, 0), 1)
            return clamped <= 0.03928 ? clamped / 12.92 : pow((clamped + 0.055) / 1.055, 2.4)
        }
        // 인간의 시각 민감도 가중치(녹색 > 빨강 > 파랑)를 적용해 최종 휘도를 구합니다.
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }
}

// 사람이 눈으로 느끼는 체감 밝기 계산용 내부 확장입니다.
private extension Color {
    // ITU-R BT.601 가중치로 계산한 체감 밝기(0.0~1.0)입니다.
    var perceivedBrightness: Double {
        let (r, g, b, _) = sRGBComponents
        return 0.299 * r + 0.587 * g + 0.114 * b
    }
}

// 두 색상을 비율(`fraction`: 0...1)에 따라 선형 보간해 중간 색상을 만듭니다.
func lerpColor(_ a: Color, _ b: Color, fraction: Double) -> Color {
    // 비율을 0~1 사이로 제한합니다.
    let t = min(max(fraction, 0), 1)
    let ca = a.sRGBComponents
    let cb = b.sRGBComponents
    // R, G, B, 투명도 각 채널을 비율에 맞춰 섞습니다.
    return Color(
        red: ca.r + (cb.r - ca.r) * t,
        green: ca.g + (cb.g - ca.g) * t,
        blue: ca.b + (cb.b - ca.b) * t,
        opacity: ca.a + (cb.a - ca.a) * t
    )
}

// 전경색과 배경색 사이의 WCAG 대비비(Contrast Ratio, 1.0~21.0)를 반환합니다.
func colorContrastRatio(fg: Color, bg: Color) -> Double {
    let fgLum = fg.relativeLuminance
    let bgLum = bg.relativeLuminance
    return (max(fgLum, bgLum) + 0.05) / (min(fgLum, bgLum) + 0.05)
}

// 어두운 배경 위에서 밝은 전경색을 써야 하는지 판별합니다.
func prefersLightForeground(background: Color) -> Bool {
    background.relativeLuminance <= 0.30 && background.perceivedBrightness < 0.56
}

// 노선 고유 색상이 배경 대비 기준(`minContrast`)을 만족하도록 이진 탐색으로 명도를 보정합니다.
func contrastingRouteColor(_ color: Color, background: Color, minContrast: Double = 4.5) -> Color {
    let bgLum = background.relativeLuminance
    // 후보 색상과 배경 간 대비비를 구하는 내부 함수입니다.
    func contrast(_ candidate: Color) -> Double {
        let lum = candidate.relativeLuminance
        return (max(lum, bgLum) + 0.05) / (min(lum, bgLum) + 0.05)
    }
    // 이미 기준 대비비를 넘었다면 원래 색상을 그대로 씁니다.
    if contrast(color) >= minContrast { return color }
    // 밝은 배경이면 검정 쪽으로, 어두운 배경이면 흰색 쪽으로 섞어 대비를 높입니다.
    let target: Color = bgLum > 0.179 ? .black : .white
    var low = 0.0
    var high = 1.0
    // 8회 이진 탐색으로 최소한의 색상 변화로 대비 기준을 통과하는 혼합 비율을 찾습니다.
    for _ in 0..<8 {
        let mid = (low + high) / 2.0
        if contrast(lerpColor(color, target, fraction: mid)) >= minContrast {
            high = mid
        } else {
            low = mid
        }
    }
    return lerpColor(color, target, fraction: high)
}

// 가독성 최소 대비비를 충족하는 전경 텍스트 색상을 선택합니다.
func ensureAccessibleForeground(_ fg: Color, bg: Color, minContrast: Double = 4.5) -> Color {
    // 어두운 배경이고 일반 대비 기준(4.5 이하)이면 원색 또는 흰색을 선택합니다.
    if minContrast <= 4.5 && prefersLightForeground(background: bg) {
        return colorContrastRatio(fg: fg, bg: bg) >= minContrast ? fg : .white
    }
    // 원래 전경색이 이미 기준을 만족하면 그대로 반환합니다.
    if colorContrastRatio(fg: fg, bg: bg) >= minContrast { return fg }
    // 명도 보정된 색상이 기준을 통과하면 해당 색상을 반환합니다.
    let candidate = contrastingRouteColor(fg, background: bg, minContrast: minContrast)
    if colorContrastRatio(fg: candidate, bg: bg) >= minContrast { return candidate }
    // 보정으로도 부족하면 흰색과 진한 회색 중 배경과 대비가 더 큰 쪽을 고릅니다.
    let darkText = Color(hexRGB: 0x1A1C1E)
    return colorContrastRatio(fg: .white, bg: bg) >= colorContrastRatio(fg: darkText, bg: bg) ? .white : darkText
}

// 현재 ColorScheme에 맞는 시스템 그룹 배경 기반 컬러 팔레트를 생성합니다.
func currentBusOniColorScheme(systemScheme: ColorScheme) -> BusOniColorScheme {
    // iOS 시스템 다이나믹 컬러들을 읽어 시맨틱 팔레트로 묶습니다.
    let accent = Color.accentColor
    let label = Color(uiColor: .label)
    let secondaryLabel = Color(uiColor: .secondaryLabel)
    let background = Color(uiColor: .systemGroupedBackground)
    let card = Color(uiColor: .secondarySystemGroupedBackground)
    let elevated = Color(uiColor: .tertiarySystemGroupedBackground)

    return BusOniColorScheme(
        primary: accent,
        onPrimary: .white,
        primaryContainer: accent.opacity(0.16),
        onPrimaryContainer: label,
        secondary: secondaryLabel,
        onSecondary: .white,
        secondaryContainer: Color(uiColor: .secondarySystemFill),
        onSecondaryContainer: label,
        tertiary: accent,
        onTertiary: .white,
        tertiaryContainer: accent.opacity(0.16),
        onTertiaryContainer: label,
        background: background,
        onBackground: label,
        surface: Color(uiColor: .systemBackground),
        onSurface: label,
        surfaceVariant: Color(uiColor: .secondarySystemBackground),
        onSurfaceVariant: secondaryLabel,
        outline: Color(uiColor: .opaqueSeparator),
        outlineVariant: Color(uiColor: .separator),
        surfaceContainerLowest: background,
        surfaceContainerLow: background,
        surfaceContainer: card,
        surfaceContainerHigh: card,
        surfaceContainerHighest: elevated,
        surfaceBright: Color(uiColor: .systemBackground),
        surfaceDim: Color(uiColor: .secondarySystemBackground),
        isDark: systemScheme == .dark
    )
}

// SwiftUI Environment에서 테마 색상 묶음을 전달하기 위한 환경 키입니다.
private struct BusOniColorSchemeKey: EnvironmentKey {
    // 별도 지정이 없을 때 사용할 기본 라이트 모드 컬러 팔레트입니다.
    static let defaultValue = currentBusOniColorScheme(systemScheme: .light)
}

// EnvironmentValues에 `busOniColors` 접근자를 추가해 모든 뷰에서 쉽게 테마 색상을 읽을 수 있게 합니다.
extension EnvironmentValues {
    // 현재 뷰 트리에 주입된 앱 시맨틱 컬러 팔레트입니다.
    var busOniColors: BusOniColorScheme {
        get { self[BusOniColorSchemeKey.self] }
        set { self[BusOniColorSchemeKey.self] = newValue }
    }
}

// 현재 선택된 검색 지역에 대응하는 기본 지도 중심 좌표를 반환합니다.
@MainActor
func getDefaultMapLocation() -> CLLocationCoordinate2D {
    let settings = AppSettings.shared
    // 서울(서울시청), 인천(인천시청), 경기(수원 경기도청) 중심 좌표 중 하나를 반환합니다.
    switch settings.searchRegion {
    case .SEOUL:
        return CLLocationCoordinate2D(latitude: 37.5665, longitude: 126.9780)
    case .INCHEON:
        return CLLocationCoordinate2D(latitude: 37.4563, longitude: 126.7052)
    case .GYEONGGI:
        return CLLocationCoordinate2D(latitude: 37.2636, longitude: 127.0286)
    }
}

// MARK: - 노선 유형별 색상 및 아이콘 (Bus Route Colors & Symbols)

// 다크 모드 여부에 따라 라이트/다크 전용 16진수 색상 중 하나를 선택합니다.
private func busThemeColor(isDark: Bool, light: UInt32, dark: UInt32) -> Color {
    Color(hexRGB: isDark ? dark : light)
}

// 노선 유형 문자열과 지역 정보를 정리해 색상 매핑용 핵심 유형 키("간선", "지선", "광역" 등)를 뽑아냅니다.
private func busColorType(type: String, region: String) -> String {
    // 괄호 지역 표기와 공백, 끝의 "버스" 단어를 제거합니다.
    let base = type.split(separator: "(").first.map(String.init) ?? type
    let withoutSpace = base.filter { !$0.isWhitespace }
    let name = withoutSpace.hasSuffix("버스") ? String(withoutSpace.dropLast(2)) : withoutSpace

    // 지역별(인천/경기/서울) 노선 코드 체계에 맞게 색상 분류명을 통일합니다.
    switch region.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
    case "인천", "INCHEON", "IBIS", "ICB":
        return name == "심야" ? "지선" : name
    case "경기", "GBIS", "GGB":
        switch name {
        case "30", "마을": return "순환"
        case GyeonggiRouteCategory.intercityGeneral, GyeonggiRouteCategory.intercityRural: return "좌석"
        case GyeonggiRouteCategory.singleCityGeneral, GyeonggiRouteCategory.singleCityRural: return "일반"
        case "11", "12", "14", "15", "16", "17", "21", "22", "51", "52", "53":
            let dt = GyeonggiRouteCategory.displayType(busNumber: "", routeType: name)
            return dt.hasSuffix("버스") ? String(dt.dropLast(2)) : dt
        default:
            return name
        }
    case "서울", "SEOUL", "TOPIS", "":
        switch name {
        case "1": return "공항"
        case "2": return "마을"
        case "3": return "간선"
        case "4": return "지선"
        case "5": return "순환"
        case "6": return "광역"
        case "13": return "맞춤"
        case "14": return "한강"
        case "15": return "심야"
        default: return name
        }
    default:
        return name
    }
}

// 노선 유형 문자열과 지역·다크모드 여부에 따라 대표 색상을 반환합니다.
func getBusColor(type: String, region: String = "", isDark: Bool = false) -> Color {
    switch busColorType(type: type, region: region) {
    case "간선", "심야", "급행", "급행간선", "급행좌석", "좌석":
        return busThemeColor(isDark: isDark, light: 0x0085CA, dark: 0x4FC3F7)
    case "지선", "이음", "인천e음", "마을", "맞춤":
        return busThemeColor(isDark: isDark, light: 0x4CAF50, dark: 0x81C784)
    case "순환", "강화군내":
        return busThemeColor(isDark: isDark, light: 0xFFB800, dark: 0xFFD54F)
    case "광역", "직행좌석", "광역급행":
        return busThemeColor(isDark: isDark, light: 0xF44336, dark: 0xEF5350)
    case "공항", "리무진", "프리미엄":
        return busThemeColor(isDark: isDark, light: 0x795548, dark: 0xBCAAA4)
    case "한강":
        return busThemeColor(isDark: isDark, light: 0x2725B5, dark: 0x9391FF)
    default:
        return busThemeColor(isDark: isDark, light: 0x009775, dark: 0x4DB6AC)
    }
}

// 카드 배경과 대비를 맞춘 노선 표시 색상을 계산합니다.
@MainActor
func busTypeDisplayColor(
    busType: String,
    region: String,
    background: Color
) -> Color {
    let isDark = background.relativeLuminance < 0.25
    let raw = getBusColor(type: busType, region: region, isDark: isDark)
    // 어두운 배경 위에서는 WCAG 4.5:1 대비를 넘도록 색상을 한 번 더 보정합니다.
    return isDark ? contrastingRouteColor(raw, background: background, minContrast: 4.5) : raw
}

// 현재 검색 지역과 배경 밝기를 반영해 버스 유형 배지/텍스트 색상을 반환합니다.
@MainActor
func getBusTypeColor(
    _ busType: String,
    region: String? = nil,
    colors: BusOniColorScheme
) -> Color {
    let resolvedRegion: String
    // 호출부에서 지역을 직접 넘겼으면 그대로 쓰고, 없으면 현재 앱 검색 설정의 지역을 사용합니다.
    if let region {
        resolvedRegion = region
    } else {
        let current = AppSettings.shared.searchRegion
        resolvedRegion = (current == .GYEONGGI) ? "GBIS" : current.regionName
    }
    return busTypeDisplayColor(busType: busType, region: resolvedRegion, background: colors.cardBackground)
}

// 한강버스 노선 여부를 판별합니다. (아이콘 분기 등에 활용)
nonisolated func isHangangBusRoute(
    displayType: String? = nil,
    routeType: String? = nil,
    busNumber: String? = nil
) -> Bool {
    let cleanDisplay = (displayType ?? "").split(separator: "(").first.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
    let cleanRouteType = (routeType ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanBusNumber = (busNumber ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return cleanDisplay == "한강버스" ||
        cleanDisplay == "한강" ||
        cleanRouteType == "14" ||
        cleanRouteType.contains("한강") ||
        cleanBusNumber.contains("한강버스") ||
        cleanBusNumber == "잠실행" ||
        cleanBusNumber == "마곡행" ||
        cleanBusNumber.hasPrefix("잠실행(") ||
        cleanBusNumber.hasPrefix("마곡행(")
}

// MARK: - 공통 레이아웃 상수 및 화면 컴포넌트 (Layout Metrics & Shared Components)

extension EnvironmentValues {
    // 폴더블 아이폰(듀오 펼침) 확장 레이아웃 활성 여부입니다. (기본 아이폰·태블릿은 항상 false)
    @Entry var busOniIsExpandedWorkspace = false
}

private struct BusOniPanelBackgroundModifier: ViewModifier {
    @Environment(\.busOniColors) private var colors

    func body(content: Content) -> some View {
        content
            .background(colors.background.ignoresSafeArea())
    }
}

extension View {
    func busOniPanelBackground() -> some View {
        modifier(BusOniPanelBackgroundModifier())
    }
}

enum AppLayoutMetrics {
    // 기본 카드 모서리 둥글기 반지름(pt)입니다.
    static let cardCornerRadius: CGFloat = 16
    // 카드 내부 작은 아이콘 박스 모서리 둥글기 반지름(pt)입니다.
    static let innerIconCornerRadius: CGFloat = 12
    // 큰 화면에서 본문이 너무 넓게 퍼지지 않도록 제한하는 최대 너비(pt)입니다.
    static let maxContentWidth: CGFloat = 720
}

// 루트 앱 창의 전체 크기(pt)를 하위 뷰에서 참조할 수 있도록 전달하는 SwiftUI 환경 키입니다.
private struct WindowSizeEnvironmentKey: EnvironmentKey {
    // 측정 전 기본값은 `.zero`입니다.
    static let defaultValue = CGSize.zero
}

// 현재 뷰가 모달 시트(`.sheet`) 내부에서 표시되고 있는지 전달하는 SwiftUI 환경 키입니다.
private struct InsideSheetEnvironmentKey: EnvironmentKey {
    // 기본값은 일반 탭/루트 화면(false)입니다.
    static let defaultValue = false
}

// 현재 뷰가 속한 메인 탭 번호(0: 홈, 1: 알림, 2: 검색, 3: 설정)를 전달하는 SwiftUI 환경 키입니다.
private struct TabIndexEnvironmentKey: EnvironmentKey {
    // 메인 탭 쉘 외부(위젯·미리보기 등)에서는 nil입니다.
    static let defaultValue: Int? = nil
}

// 상위 모달 시트의 현재 높이 단계(.medium / .large)를 자식 뷰에 전달하는 SwiftUI 환경 키입니다.
private struct ParentSheetDetentEnvironmentKey: EnvironmentKey {
    // 시트 외부에서는 nil입니다.
    static let defaultValue: PresentationDetent? = nil
}

// 상위 모달 시트의 실제 렌더링 크기(pt)를 자식 뷰에 전달하는 SwiftUI 환경 키입니다.
private struct ParentSheetSizeEnvironmentKey: EnvironmentKey {
    // 시트 외부 또는 측정 전 기본값은 `.zero`입니다.
    static let defaultValue = CGSize.zero
}

extension EnvironmentValues {
    // 루트 창(UIWindow)의 전체 크기(pt)입니다.
    var busOniWindowSize: CGSize {
        get { self[WindowSizeEnvironmentKey.self] }
        set { self[WindowSizeEnvironmentKey.self] = newValue }
    }

    // 현재 뷰가 `.sheet` 컨테이너 안에서 렌더링되고 있는지 여부입니다.
    var busOniIsInsideSheet: Bool {
        get { self[InsideSheetEnvironmentKey.self] }
        set { self[InsideSheetEnvironmentKey.self] = newValue }
    }

    // 현재 뷰를 감싸고 있는 상위 `.sheet`의 선택된 높이 단계입니다.
    var busOniParentSheetDetent: PresentationDetent? {
        get { self[ParentSheetDetentEnvironmentKey.self] }
        set { self[ParentSheetDetentEnvironmentKey.self] = newValue }
    }

    // 현재 뷰를 감싸고 있는 상위 `.sheet`의 실제 렌더링 크기(pt)입니다.
    var busOniParentSheetSize: CGSize {
        get { self[ParentSheetSizeEnvironmentKey.self] }
        set { self[ParentSheetSizeEnvironmentKey.self] = newValue }
    }

    // 현재 뷰가 속한 메인 탭 인덱스입니다.
    var busOniTabIndex: Int? {
        get { self[TabIndexEnvironmentKey.self] }
        set { self[TabIndexEnvironmentKey.self] = newValue }
    }
}

// 앱 설정 주기(`positionIntervalSec`)에 맞춰 포그라운드 활성 상태에서만 자동 새로고침을 수행하는 Modifier입니다.
struct BusAutoRefreshModifier: ViewModifier {
    // 현재 이미 새로고침 작업이 진행 중인지 여부입니다.
    let isRefreshing: Bool
    // 자동 새로고침 기능 활성화 여부입니다.
    var enabled: Bool = true
    // 주기가 도래했을 때 실행할 새로고침 클로저입니다.
    let onRefresh: @MainActor () -> Void

    // 앱이 포그라운드 활성 상태인지 백그라운드인지 감시하는 시스템 환경 값입니다.
    @Environment(\.scenePhase) private var scenePhase
    // 새로고침 주기 설정을 담고 있는 전역 앱 설정 객체입니다.
    private let settings = AppSettings.shared

    // 설정된 초 간격마다 반복 타이머를 돌리며 자동 새로고침을 호출합니다.
    func body(content: Content) -> some View {
        content
            // 주기·활성화·새로고침 중 여부·포그라운드 상태 중 하나라도 바뀌면 타이머 태스크를 자동으로 재시작합니다.
            .task(id: RefreshTaskKey(
                interval: settings.positionIntervalSec,
                enabled: enabled,
                isRefreshing: isRefreshing,
                isActive: scenePhase == .active
            )) {
                let interval = settings.positionIntervalSec
                // 비활성 상태이거나, 이미 새로고침 중이거나, 주기가 0 이하이거나, 백그라운드면 대기 루프를 돌지 않습니다.
                guard enabled, !isRefreshing, interval > 0, scenePhase == .active else {
                    return
                }
                // 뷰가 사라지거나 상태가 바뀔 때까지 일정 간격으로 대기 후 새로고침 콜백을 실행합니다.
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(interval))
                    guard !Task.isCancelled else { break }
                    onRefresh()
                }
            }
    }

    // `.task(id:)`가 변경 여부를 감지할 수 있도록 조건 값들을 하나로 묶은 Equatable 키 구조체입니다.
    private struct RefreshTaskKey: Equatable {
        // 자동 새로고침 주기(초)입니다.
        let interval: Int
        // 자동 새로고침 허용 여부입니다.
        let enabled: Bool
        // 현재 수동/자동 새로고침 진행 중 여부입니다.
        let isRefreshing: Bool
        // 앱이 포그라운드 활성 상태인지 여부입니다.
        let isActive: Bool
    }
}

// SwiftUI View에서 자동 새로고침과 공용 카드 배경을 간편하게 적용할 수 있도록 메서드를 확장합니다.
extension View {
    // 설정된 주기에 따라 자동 새로고침을 연결합니다.
    func busAutoRefresh(
        isRefreshing: Bool,
        enabled: Bool = true,
        onRefresh: @escaping @MainActor () -> Void
    ) -> some View {
        modifier(BusAutoRefreshModifier(isRefreshing: isRefreshing, enabled: enabled, onRefresh: onRefresh))
    }

    // 앱 표준 둥근 모서리와 카드 배경색을 적용합니다.
    func busOniCardSurface(cornerRadius: CGFloat = AppLayoutMetrics.cardCornerRadius) -> some View {
        modifier(BusOniCardSurfaceModifier(cornerRadius: cornerRadius))
    }
}

// 뷰 뒤에 둥근 카드 배경색을 그려 주는 ViewModifier입니다.
private struct BusOniCardSurfaceModifier: ViewModifier {
    // 카드 모서리 둥글기 반지름입니다.
    let cornerRadius: CGFloat
    // 현재 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors

    // 콘텐츠 레이어에는 Liquid Glass 대신 시스템 카드 표면을 사용해 Apple HIG 계층 원칙을 따릅니다.
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content.background(colors.cardBackground, in: shape)
    }
}

// MARK: - 교통 UI 배지 및 새로고침 쿨다운 (Transit Badges & Refresh Controller)

// 노선 유형(간선/지선/광역 등)을 색상 배지로 표시하는 컴포넌트입니다.
struct BusTypeBadge: View {
    // 배지에 표시할 버스 유형 문자열입니다.
    let busType: String
    // 기본 글꼴 크기(pt)입니다. (Dynamic Type 배율이 함께 곱해집니다.)
    var fontSize: CGFloat = 11
    // 노선 색상 계산에 사용할 지역 정보(선택 사항)입니다.
    var region: String? = nil

    // 현재 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors
    // 시스템 글자 크기 설정(Dynamic Type)에 맞춰 크기를 조절하는 스케일 계수입니다.
    @ScaledMetric(relativeTo: .caption2) private var scaleFactor: CGFloat = 1.0

    // 노선 고유 색상으로 글자·옅은 배경·테두리를 조합한 둥근 배지를 그립니다.
    var body: some View {
        let textColor = getBusTypeColor(busType, region: region, colors: colors)
        Text(localizedBusTypeName(busType))
            .font(.system(size: fontSize * scaleFactor, weight: .bold))
            .foregroundStyle(textColor)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(textColor.opacity(0.16))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(textColor.opacity(0.4), lineWidth: 0.8)
            )
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

// 도착 시간 배지가 사용할 배경·주 텍스트·보조 텍스트·테두리 색상 묶음입니다.
struct ArrivalBadgePalette {
    // 배지 안쪽 배경색입니다.
    let background: Color
    // 남은 시간 등 주 텍스트 색상입니다.
    let content: Color
    // 남은 정거장 수 등 보조 텍스트 색상입니다.
    let secondaryContent: Color
    // 배지 외곽선 색상입니다. (없으면 nil)
    let border: Color?
}

// 도착 시간 배지의 강조 상태 및 다크 모드 여부에 따른 배경/글자/테두리 색상을 계산합니다.
func arrivalTimeBadgeColors(colors: BusOniColorScheme, isHighlighted: Bool) -> ArrivalBadgePalette {
    let cardBg = colors.cardBackground
    let isDark = colors.isDark

    // 곧 도착하는 첫 번째 버스처럼 강조해야 하는 배지의 색상을 계산합니다.
    if isHighlighted {
        let bg: Color
        if isDark {
            let tinted = lerpColor(cardBg, colors.primary, fraction: 0.16)
            bg = tinted.relativeLuminance <= 0.12 ? tinted : lerpColor(cardBg, tinted, fraction: 0.50)
        } else {
            let tinted = lerpColor(.white, colors.primaryContainer, fraction: 0.42)
            bg = tinted.relativeLuminance >= 0.72 ? tinted : lerpColor(.white, tinted, fraction: 0.55)
        }
        let baseText = isDark ? colors.onSurface : colors.onPrimaryContainer
        let content = ensureAccessibleForeground(baseText, bg: bg, minContrast: 7.0)
        let softened = lerpColor(bg, content, fraction: 0.90)
        let secondary = colorContrastRatio(fg: softened, bg: bg) >= 4.5 ? softened : content
        let border = contrastingRouteColor(colors.primary, background: cardBg, minContrast: 3.0).opacity(0.82)
        return ArrivalBadgePalette(background: bg, content: content, secondaryContent: secondary, border: border)
    }

    // 일반 대기/두 번째 도착 버스 배지용 차분한 배경·텍스트·테두리 색상을 계산합니다.
    let bg = isDark
        ? lerpColor(cardBg, colors.surfaceContainerLowest, fraction: 0.55)
        : lerpColor(cardBg, .black, fraction: 0.06)
    let content = ensureAccessibleForeground(colors.onSurfaceVariant, bg: bg, minContrast: 5.5)
    let softened = lerpColor(bg, content, fraction: 0.88)
    let secondary = colorContrastRatio(fg: softened, bg: bg) >= 4.5 ? softened : content
    let border = ensureAccessibleForeground(colors.outline, bg: cardBg, minContrast: 2.0).opacity(0.45)
    return ArrivalBadgePalette(background: bg, content: content, secondaryContent: secondary, border: border)
}

// 첫 번째/두 번째 도착 예정 시간 및 남은 정거장 수를 표시하는 배지 뷰입니다.
struct ArrivalTimeBadge: View {
    // 도착 예정 시간 문구입니다. (예: "3분 후", "곧 도착")
    let timeText: String
    // 남은 정류장 수 등 보조 문구입니다. (예: "2번째 전")
    var stopsText: String = ""
    // 곧 도착 등 강조 표시할지 여부입니다.
    var isHighlighted: Bool = false

    // 현재 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors

    // 계산된 대비 팔레트를 적용해 도착 시간과 정류장 수 텍스트를 세로로 배치합니다.
    var body: some View {
        let palette = arrivalTimeBadgeColors(colors: colors, isHighlighted: isHighlighted)
        VStack(spacing: 1) {
            // 도착 시간 문구
            Text(timeText)
                .font(.caption2.weight(isHighlighted ? .bold : .semibold))
                .foregroundStyle(palette.content)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            // 남은 정거장 수 문구가 있을 때만 아래 줄에 추가로 표시합니다.
            if !stopsText.isEmpty {
                Text(stopsText)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.secondaryContent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(minWidth: 68, minHeight: 34)
        .background(palette.background)
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(palette.border ?? .clear, lineWidth: isHighlighted ? 1.2 : 1.0)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// 저상·막차·혼잡도·잔여석 등의 속성 태그를 표시하는 작은 캡슐 뷰입니다.
struct BusAttributeTag: View {
    // 태그 안에 표시할 짧은 텍스트입니다.
    let text: String
    // 강조 색상입니다. (지정하지 않으면 기본 보조 텍스트 색상을 사용합니다.)
    var accentColor: Color? = nil

    // 현재 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors

    // 텍스트 색과 같은 계열의 옅은 배경을 가진 작은 둥근 태그를 그립니다.
    var body: some View {
        let accent = accentColor ?? colors.onSurfaceVariant
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(accent)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(accent.opacity(0.16))
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

// 데이터가 비어 있거나 안내가 필요할 때 사용하는 공용 빈 상태 뷰입니다.
struct BusOniEmptyState<ActionContent: View>: View {
    // 상단에 크게 표시할 SF Symbols 아이콘 이름입니다.
    let systemImage: String
    // 안내 제목(다국어 키)입니다.
    let title: String
    // 제목 아래에 표시할 부가 설명 문구(다국어 키)입니다.
    var description: String = ""
    // 하단에 추가로 배치할 액션 버튼 등 뷰 빌더입니다.
    @ViewBuilder var action: () -> ActionContent

    // 아이콘, 제목, 설명, 액션 뷰를 받아 빈 상태 안내 컴포넌트를 초기화합니다.
    init(
        systemImage: String,
        title: String,
        description: String = "",
        @ViewBuilder action: @escaping () -> ActionContent = { EmptyView() }
    ) {
        self.systemImage = systemImage
        self.title = title
        self.description = description
        self.action = action
    }

    // Apple 표준 ContentUnavailableView를 사용해 일관된 빈 상태 화면을 그립니다.
    var body: some View {
        ContentUnavailableView {
            // 아이콘 + 제목 영역
            Label {
                Text(LocalizedStringKey(title))
                    .font(.headline)
            } icon: {
                Image(systemName: systemImage)
            }
        } description: {
            // 부가 설명이 비어 있지 않을 때만 표시합니다.
            if !description.isEmpty {
                Text(LocalizedStringKey(description))
                    .font(.footnote)
            }
        } actions: {
            // 전달된 하단 액션 버튼 영역
            action()
        }
    }
}

// 새로고침 버튼 연타를 방지하기 위해 일정 시간(기본 3초) 동안 쿨다운을 관리하는 컨트롤러입니다.
@Observable
@MainActor
final class CooldownRefreshController {
    // 현재 쿨다운 대기 중인지 여부입니다. (true면 새로고침 버튼 비활성화 등에 활용)
    private(set) var isCooldown = false
    // 한 번 새로고침 후 다시 누르기까지 기다려야 하는 시간 간격입니다.
    private let cooldownDuration: Duration
    // 쿨다운 해제를 예약한 비동기 타이머 태스크입니다.
    private var cooldownTask: Task<Void, Never>?

    // 쿨다운 시간(초)을 지정해 컨트롤러를 초기화합니다.
    init(cooldownSeconds: TimeInterval = 3.0) {
        self.cooldownDuration = .milliseconds(Int(cooldownSeconds * 1000))
    }

    // 쿨다운 중이 아닐 때만 새로고침 액션을 실행합니다.
    func trigger(_ action: () -> Void) {
        guard !isCooldown else { return }
        action()
    }

    // 지정된 시간 동안 재실행을 잠그는 쿨다운 타이머를 시작합니다.
    func startCooldown() {
        isCooldown = true
        cooldownTask?.cancel()
        cooldownTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: cooldownDuration)
            if !Task.isCancelled {
                self.isCooldown = false
            }
        }
    }
}
struct BusOniTabBarVisibilityBridge: UIViewControllerRepresentable {
    // 현재 다크 테마가 활성화되어 있는지 여부입니다.
    let isDarkTheme: Bool
    // 현재 선택된 탭 인덱스입니다.
    let selectedTabIndex: Int
    // 현재 선택된 탭을 다시 눌렀을 때 루트로 복귀시키기 위한 콜백입니다.
    let onReselectCurrentTab: (Int) -> Void

    // UIKit 탭 바 상태 동기화 컨트롤러를 생성합니다.
    func makeUIViewController(context: Context) -> TabBarVisibilityController {
        TabBarVisibilityController(
            isDarkTheme: isDarkTheme,
            selectedTabIndex: selectedTabIndex,
            onReselectCurrentTab: onReselectCurrentTab
        )
    }

    // SwiftUI 상태가 변경되면 최신 옵션을 컨트롤러에 전달하고 비동기 적용을 예약합니다.
    func updateUIViewController(_ uiViewController: TabBarVisibilityController, context: Context) {
        uiViewController.isDarkTheme = isDarkTheme
        uiViewController.selectedTabIndex = selectedTabIndex
        uiViewController.onReselectCurrentTab = onReselectCurrentTab
        uiViewController.scheduleApplyTabBarVisibility()
    }

    // SwiftUI의 UITabBarControllerDelegate 동작을 그대로 전달하면서 이미 선택된 탭 재선택만 가로채는 포워딩 프록시입니다.
    private final class TabBarReTapDelegateProxy: NSObject, UITabBarControllerDelegate {
        nonisolated(unsafe) weak var originalDelegate: (any UITabBarControllerDelegate)?
        var fallbackTabIndex: Int = 0
        var onReselectTab: ((Int) -> Void)?

        override nonisolated func responds(to aSelector: Selector!) -> Bool {
            if super.responds(to: aSelector) {
                return true
            }
            guard let originalDelegate, originalDelegate !== self else {
                return false
            }
            return originalDelegate.responds(to: aSelector)
        }

        override nonisolated func forwardingTarget(for aSelector: Selector!) -> Any? {
            if let originalDelegate, originalDelegate !== self, originalDelegate.responds(to: aSelector) {
                return originalDelegate
            }
            return super.forwardingTarget(for: aSelector)
        }

        func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
            let allowed = originalDelegate?.tabBarController?(tabBarController, shouldSelect: viewController) ?? true
            let wasSelected = (tabBarController.selectedViewController === viewController)
            if allowed && wasSelected {
                let idx = tabBarController.viewControllers?.firstIndex(where: { $0 === viewController }) ?? fallbackTabIndex
                dispatchReselect(idx)
            }
            return allowed
        }

        func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
            originalDelegate?.tabBarController?(tabBarController, didSelect: viewController)
        }

        @available(iOS 18.0, *)
        func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
            let allowed = originalDelegate?.tabBarController?(tabBarController, shouldSelectTab: tab) ?? true
            let wasSelected = isSameTab(tab, as: tabBarController.selectedTab, in: tabBarController)
            if allowed && wasSelected {
                let idx = tabIndex(for: tab, in: tabBarController) ?? fallbackTabIndex
                dispatchReselect(idx)
            }
            return allowed
        }

        @available(iOS 18.0, *)
        func tabBarController(_ tabBarController: UITabBarController, didSelectTab selectedTab: UITab, previousTab: UITab?) {
            originalDelegate?.tabBarController?(tabBarController, didSelectTab: selectedTab, previousTab: previousTab)
            if let previousTab,
               (previousTab === selectedTab || previousTab.identifier == selectedTab.identifier) {
                let idx = tabIndex(for: selectedTab, in: tabBarController) ?? fallbackTabIndex
                dispatchReselect(idx)
            }
        }

        @available(iOS 18.0, *)
        private func isSameTab(_ tab: UITab, as selectedTab: UITab?, in tabBarController: UITabBarController) -> Bool {
            if let selectedTab, selectedTab === tab || selectedTab.identifier == tab.identifier {
                return true
            }
            if let tabVC = tab.viewController, tabBarController.selectedViewController === tabVC {
                return true
            }
            return false
        }

        @available(iOS 18.0, *)
        private func tabIndex(for tab: UITab, in tabBarController: UITabBarController) -> Int? {
            if let idx = tabBarController.tabs.firstIndex(where: { $0 === tab || $0.identifier == tab.identifier }) {
                return idx
            }
            if let vc = tab.viewController,
               let idx = tabBarController.tabs.firstIndex(where: { $0.viewController === vc }) {
                return idx
            }
            return nil
        }

        private func dispatchReselect(_ tabIndex: Int) {
            DispatchQueue.main.async { [weak self] in
                self?.onReselectTab?(tabIndex)
            }
        }
    }

    // 부모 UITabBarController와 윈도우를 찾아 배경색과 재선택 델리게이트를 동기화하는 컨트롤러입니다.
    final class TabBarVisibilityController: UIViewController {
        // UITabBarController 인스턴스에 재선택 프록시를 1개만 연결해 수명을 일치시키는 연관 키입니다.
        private static var reTapProxyAssociatedKey: UInt8 = 0

        // 다크 모드 적용 여부입니다.
        var isDarkTheme: Bool
        // 현재 선택된 탭 인덱스입니다.
        var selectedTabIndex: Int
        // 현재 선택된 탭을 다시 눌렀을 때 실행할 콜백입니다.
        var onReselectCurrentTab: (Int) -> Void
        // 중복 적용을 방지하기 위한 예약 상태 플래그입니다.
        private var isApplyScheduled = false

        init(
            isDarkTheme: Bool,
            selectedTabIndex: Int,
            onReselectCurrentTab: @escaping (Int) -> Void
        ) {
            self.isDarkTheme = isDarkTheme
            self.selectedTabIndex = selectedTabIndex
            self.onReselectCurrentTab = onReselectCurrentTab
            super.init(nibName: nil, bundle: nil)
        }

        // 스토리보드/xib 디코딩 초기화는 지원하지 않습니다.
        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        // 투명하며 터치를 통과시키는 보조 뷰로 설정합니다.
        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
        }

        // 부모 컨트롤러에 연결될 때 탭 바 상태 동기화를 예약합니다.
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            scheduleApplyTabBarVisibility()
        }

        // 화면이 나타나기 직전 탭 바 상태 동기화를 예약합니다.
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            scheduleApplyTabBarVisibility()
        }

        // 화면이 나타난 직후 탭 바 상태 동기화를 예약합니다.
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            scheduleApplyTabBarVisibility()
        }

        // 메인 큐에서 한 번만 탭 바 가시성과 배경색을 적용하도록 예약합니다.
        func scheduleApplyTabBarVisibility() {
            guard !isApplyScheduled else { return }
            isApplyScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isApplyScheduled = false
                self.applyTabBarVisibility()
            }
        }

        // 윈도우·탭바·상위 컨트롤러 배경색과 탭바 상태를 일괄 반영합니다.
        func applyTabBarVisibility() {
            // 현재 테마(라이트/다크)에 맞는 시스템 그룹 배경색을 미리 계산합니다.
            let resolvedBg = UIColor.systemGroupedBackground.resolvedColor(
                with: UITraitCollection(userInterfaceStyle: isDarkTheme ? .dark : .light)
            )
            // 윈도우 배경색이 다르면 회전·전환 시 깜빡임을 막기 위해 동일하게 맞춥니다.
            if let window = view.window, window.backgroundColor != resolvedBg {
                window.backgroundColor = resolvedBg
            }

            // 가장 가까운 UITabBarController를 찾아 배경색을 동기화합니다.
            guard let tabVC = resolvedTabBarController() else { return }
            if tabVC.view.backgroundColor != resolvedBg {
                tabVC.view.backgroundColor = resolvedBg
            }
            // 탭바 컨트롤러 위의 조상 뷰 컨트롤러들도 배경색을 맞춥니다.
            var ancestor: UIViewController? = tabVC.parent
            while let controller = ancestor {
                if controller.view.backgroundColor != resolvedBg {
                    controller.view.backgroundColor = resolvedBg
                }
                ancestor = controller.parent
            }

            attachReTapDelegateIfNeeded(to: tabVC)
        }

        // SwiftUI의 기존 UITabBarControllerDelegate를 보존한 채 재선택 감지를 연결합니다.
        private func attachReTapDelegateIfNeeded(to tabVC: UITabBarController) {
            let existingProxy = objc_getAssociatedObject(tabVC, &Self.reTapProxyAssociatedKey) as? TabBarReTapDelegateProxy
            let proxy = existingProxy ?? TabBarReTapDelegateProxy()
            if existingProxy == nil {
                objc_setAssociatedObject(tabVC, &Self.reTapProxyAssociatedKey, proxy, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            }

            proxy.fallbackTabIndex = selectedTabIndex
            proxy.onReselectTab = { [weak self] index in
                self?.onReselectCurrentTab(index)
            }
            if let currentDelegate = tabVC.delegate, currentDelegate !== proxy {
                proxy.originalDelegate = currentDelegate
            }
            if tabVC.delegate !== proxy {
                tabVC.delegate = proxy
            }
        }

        // 자신 또는 상위 뷰 컨트롤러 계층을 거슬러 올라가 UITabBarController를 찾습니다.
        private func resolvedTabBarController() -> UITabBarController? {
            if let tabVC = tabBarController {
                return tabVC
            }
            var current: UIViewController? = parent
            while let controller = current {
                if let tabVC = controller as? UITabBarController {
                    return tabVC
                }
                current = controller.parent
            }
            return nil
        }
    }
}
