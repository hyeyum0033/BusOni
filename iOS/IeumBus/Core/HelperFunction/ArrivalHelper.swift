import Foundation
import SwiftUI

// MARK: - 정규식 및 텍스트/캐시 정책 헬퍼 (Transit Text & Runtime Cache Policy)

// 노선 번호나 정류소 이름에 섞여 들어오는 다양한 유니코드 하이픈·대시 문자를 찾는 정규식입니다.
nonisolated private let routeDashRegex = try? NSRegularExpression(pattern: "[‐‑‒–—−]")
// 대괄호(`[...]`) 또는 소괄호(`(...)`)로 감싸진 정류소 부가 표기를 찾는 정규식입니다.
nonisolated let stationAnnotationRegex = try? NSRegularExpression(pattern: "[\\[(][^\\])]*[\\])]")
// 연속된 공백(스페이스, 탭, 줄바꿈)을 하나로 정리하기 위한 정규식입니다.
nonisolated let transitWhitespaceRegex = try? NSRegularExpression(pattern: "\\s+")
// "150m"처럼 거리만 단독으로 적혀 있는 문자열인지 검사하는 정규식입니다.
nonisolated private let distanceOnlyRegex = try? NSRegularExpression(pattern: "^[0-9]+m$")
// 문자열 끝의 잔여 좌석 수("12석", "5 석")에서 숫자를 추출하는 정규식입니다.
nonisolated let remainingSeatsRegex = try? NSRegularExpression(pattern: #"(\d+)\s*석$"#)
// 도착 시간 문구에서 막차·저상·혼잡도·잔여석 같은 부가 속성 토큰을 걸러내는 정규식입니다.
nonisolated let arrivalAttributeRegex = try? NSRegularExpression(pattern: #"\(막차\)|막차|저상|매우혼잡|혼잡|여유|보통|\d+\s*석"#)
// 문자열 안에서 연속된 숫자 덩어리(예: 한강버스 선박 번호)를 찾는 정규식입니다.
nonisolated let digitRunRegex = try? NSRegularExpression(pattern: #"\d+"#)
// "1번출구"처럼 출구 번호만 단독으로 표기된 문자열에서 번호를 추출하는 정규식입니다.
nonisolated let exitNumberRegex = try? NSRegularExpression(pattern: #"^(\d+)번출구$"#)
// 정류소명 뒤의 정차 위치·유형 주석("(중)", "(중앙차로)", "(가상)" 등)을 찾는 정규식입니다.
nonisolated let platformSuffixRegex = try? NSRegularExpression(pattern: #"\s*[\[(](?:중|중앙|중앙차로|가|가변|가변차로|미정차|가상)[\])]"#)
// 문자열에서 첫 번째 괄호 주석 블록을 찾는 정규식입니다.
nonisolated let firstAnnotationRegex = try? NSRegularExpression(pattern: #"\s*[\[(][^\]\)]+[\])]"#)
// 괄호 안쪽 내용만 캡처 그룹으로 추출하는 정규식입니다.
nonisolated let annotationContentRegex = try? NSRegularExpression(pattern: #"[\[(]([^\]\)]+)[\])]"#)
// 1로 시작하는 9자리 서울 버스 노선 ID 형식인지 확인하는 정규식입니다.
nonisolated let seoulRouteIdRegex = try? NSRegularExpression(pattern: #"^1\d{8}$"#)
// 방면 문자열의 공백이나 끝부분 "방면", "방향" 글자를 제거하기 위한 정규식입니다.
nonisolated let directionSuffixRegex = try? NSRegularExpression(pattern: #"\s+|방면$|방향$"#)
// "N15"처럼 심야버스 노선 번호 형식인지 검사하는 정규식입니다.
nonisolated let nightRouteRegex = try? NSRegularExpression(pattern: #"^N[0-9]+$"#)
// 노선 번호 앞부분의 숫자 접두어를 추출하는 정규식입니다.
nonisolated let routeNumberPrefixRegex = try? NSRegularExpression(pattern: #"^(\d+)"#)

// 정규식과 일치하는 모든 구간을 지정한 문자열(`replacement`)로 치환합니다.
nonisolated func regexReplace(_ regex: NSRegularExpression?, in text: String, with replacement: String) -> String {
    guard let regex else { return text }
    let range = NSRange(text.startIndex..., in: text)
    return regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
}

// 문자열 안에 정규식과 일치하는 부분이 하나라도 있는지 검사합니다.
nonisolated func regexMatches(_ regex: NSRegularExpression?, in text: String) -> Bool {
    guard let regex else { return false }
    let range = NSRange(text.startIndex..., in: text)
    return regex.firstMatch(in: text, range: range) != nil
}

// 정규식 첫 번째 일치 결과에서 지정한 캡처 그룹(`group`)의 부분 문자열을 꺼내 반환합니다.
nonisolated func regexFirstCapture(_ regex: NSRegularExpression?, in text: String, group: Int = 1) -> String? {
    guard let regex else { return nil }
    let range = NSRange(text.startIndex..., in: text)
    guard let match = regex.firstMatch(in: text, range: range),
          group < match.numberOfRanges,
          let swiftRange = Range(match.range(at: group), in: text) else {
        return nil
    }
    return String(text[swiftRange])
}

// 백그라운드 액터나 Data 계층에서도 안전하게 현재 캐시 정책을 조회할 수 있도록 UserDefaults에서 직접 읽습니다.
nonisolated func currentAppCachePolicy() -> AppCachePolicy {
    let raw = UserDefaults.standard.string(forKey: "key_app_cache_policy") ?? ""
    return AppCachePolicy(rawValue: raw) ?? .BALANCED
}

// 다중 지역 검색 시 지역별 결과를 불러온 순서대로 분리해 표시할지 여부를 반환합니다.
nonisolated func currentDisplayRegionsAsLoaded() -> Bool {
    currentSelectedRegions().count > 1 && UserDefaults.standard.bool(forKey: "key_show_regions_as_loaded")
}

// nonisolated 환경(검색 코디네이터·API 클라이언트 등)에서 현재 활성 검색 지역 집합을 동기 조회합니다.
nonisolated func currentSelectedRegions() -> Set<SearchRegion> {
    let defaults = UserDefaults.standard
    // 수도권 통합 검색 시 사용하는 전체 지역(서울·인천·경기) 집합입니다.
    let capitalSet: Set<SearchRegion> = [.SEOUL, .INCHEON, .GYEONGGI]
    // 쉼표로 구분된 지역 문자열을 활성화된 SearchRegion 집합으로 파싱하는 보조 클로저입니다.
    let parseSet: (String?) -> Set<SearchRegion>? = { raw in
        guard let raw else { return nil }
        let items = raw.split(separator: ",")
            .compactMap { SearchRegion(rawValue: String($0).trimmingCharacters(in: .whitespaces)) }
            .filter(\.isEnabled)
        return items.isEmpty ? nil : Set(items)
    }

    // 1순위: 다중 선택된 지역 목록 키가 저장되어 있으면 우선 적용합니다.
    if let raw = defaults.string(forKey: "key_selected_regions") {
        return parseSet(raw) ?? parseSet(defaults.string(forKey: "key_capital_regions")) ?? [.SEOUL]
    }
    // 2순위: 구버전 통합 검색 플래그가 켜져 있으면 수도권 전체를 반환합니다.
    if defaults.bool(forKey: "key_search_integrated") {
        return capitalSet
    }
    // 3순위: 단일 지역 선택 값이 저장되어 있으면 해당 지역 1개만 반환합니다.
    if let singleRaw = defaults.string(forKey: "key_search_region"),
       let saved = SearchRegion(rawValue: singleRaw), saved.isEnabled {
        return [saved]
    }
    // 기본값: 수도권 설정을 따르거나 서울을 반환합니다.
    return parseSet(defaults.string(forKey: "key_capital_regions")) ?? [.SEOUL]
}

// 다양한 유니코드 하이픈/대시 문자를 표준 ASCII `-` 로 통일합니다.
nonisolated func normalizeRouteDashes(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return regexReplace(routeDashRegex, in: trimmed, with: "-")
}

// 문자열이 거리 표시("120m")가 아닌 실제 노선 방면/행선지 이름인지 판별합니다.
nonisolated func isRouteDestination(_ value: String) -> Bool {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return !trimmed.isEmpty && !regexMatches(distanceOnlyRegex, in: trimmed)
}

// MARK: - 제공처 및 노선 유형명 정규화 (Provider & Bus Type Normalization)

// 수도권 3개 버스 정보 API 제공처를 구분하기 위한 표준 문자열 상수 모음입니다.
nonisolated enum MetroProvider {
    // 서울 TOPIS API 출처 식별자입니다.
    static let seoul = "SEOUL"
    // 인천 BIS API 출처 식별자입니다.
    static let incheon = "INCHEON"
    // 경기 GBIS API 출처 식별자입니다.
    static let gyeonggi = "GBIS"
}

// 경기도 버스 노선 분류 코드 및 유형명 판별 헬퍼입니다.
nonisolated enum GyeonggiRouteCategory {
    // MARK: 경기도 제공처 및 세부 유형 상수

    // 경기도 버스 API 출처 키입니다.
    static let source = "GBIS"
    // 경기도 시군 간 일반버스 내부 분류명입니다.
    static let intercityGeneral = "시군간일반"
    // 경기도 시군 간 농어촌버스 내부 분류명입니다.
    static let intercityRural = "시군간농어촌"
    // 경기도 단일 시군 일반버스 내부 분류명입니다.
    static let singleCityGeneral = "단일시군일반"
    // 경기도 단일 시군 농어촌버스 내부 분류명입니다.
    static let singleCityRural = "단일시군농어촌"

    // 화면에 공통으로 표시할 표준 버스 유형명 상수들입니다.
    private static let general = "일반버스"
    private static let direct = "직행좌석버스"
    private static let rapid = "광역급행버스"
    private static let wideArea = "광역버스"
    private static let seat = "좌석버스"
    private static let custom = "맞춤버스"
    private static let village = "마을버스"
    private static let premium = "프리미엄버스"
    private static let circular = "순환버스"
    private static let airport = "공항버스"
    private static let intercity = "시외버스"
    private static let rural = "농어촌버스"

    // MARK: 유형 판별 메서드

    // 노선 번호와 유형 코드를 조합해 경기 버스 표시 유형명을 결정합니다.
    static func displayType(busNumber: String, routeType: String) -> String {
        let number = busNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let type = routeType.filter { !$0.isWhitespace }
        // P로 시작하고 뒤에 숫자가 오는 노선(예: P9110)은 프리미엄버스로 분류합니다.
        if type.contains("프리미엄") ||
            (number.uppercased().hasPrefix("P") && number.dropFirst().first?.isNumber == true) {
            return premium
        }
        // 시군간/단일시군 세분화 코드면 뒤에 "버스"를 붙여 반환합니다.
        if type == intercityGeneral || type == intercityRural ||
            type == singleCityGeneral || type == singleCityRural {
            return "\(type)버스"
        }
        // 경기 버스 유형 숫자 코드(14: 광역급행, 11/17/21: 직행좌석, 30: 마을, 15: 따복, 16: 순환, 51~53: 공항, 41~43: 시외, 12/22: 좌석, 23: 농어촌)를 매핑합니다.
        if type == "14" || type.contains("광역급행") { return rapid }
        if ["11", "17", "21"].contains(type) || type.contains("직행좌석") { return direct }
        if type.contains("광역") { return wideArea }
        if type == "30" || type.contains("마을") { return village }
        if type == "15" || type.contains("따복") { return "따복버스" }
        if type.contains("맞춤") { return custom }
        if type == "16" || type.contains("순환") { return circular }
        if ["51", "52", "53"].contains(type) || type.contains("공항") { return airport }
        if ["41", "42", "43"].contains(type) || type.contains("시외") { return intercity }
        if ["12", "22"].contains(type) || type.contains("좌석") { return seat }
        if type == "23" || type.contains("농어촌") { return rural }
        return general
    }

    // 일반/농어촌 계열 버스인지(입석형 일반 노선 여부) 판별합니다.
    static func isGeneralBus(busNumber: String, routeType: String) -> Bool {
        let dt = displayType(busNumber: busNumber, routeType: routeType)
        return [
            general, rural,
            "\(intercityGeneral)버스", "\(intercityRural)버스",
            "\(singleCityGeneral)버스", "\(singleCityRural)버스"
        ].contains(dt)
    }

    // 농어촌버스 노선 코드인지 판별합니다.
    static func isRuralBus(_ routeType: String) -> Bool {
        let type = routeType.filter { !$0.isWhitespace }
        return type == "23" || type.contains("농어촌")
    }

    // 잔여 좌석 정보 표시가 의미 있는 좌석제 노선인지 판별합니다.
    static func isSeatBased(_ displayType: String) -> Bool {
        [direct, rapid, wideArea, seat, premium, circular, airport, intercity].contains(displayType)
    }
}

// 괄호 지역 표기를 보존하면서 버스 유형명 끝에 "버스" 접미사를 정규화합니다.
nonisolated func normalizeBusTypeName(_ type: String) -> String {
    let base: String
    let suffix: String
    // "(경기)" 같은 괄호 지역 표기가 있으면 본문과 괄호를 잠시 분리합니다.
    if let idx = type.firstIndex(of: "(") {
        base = String(type[..<idx]).trimmingCharacters(in: .whitespacesAndNewlines)
        suffix = String(type[idx...])
    } else {
        base = type.trimmingCharacters(in: .whitespacesAndNewlines)
        suffix = ""
    }
    // 특수 교통수단이나 빈 값은 그대로 두고, "심야"/"한강"은 표준 명칭으로 통일합니다.
    if base.isEmpty || base == "DRT" || base == "타바라" { return type }
    if base == "심야버스" || base == "심야" { return "심야버스" }
    if base == "한강버스" || base == "한강" { return "한강버스" }
    return (base.hasSuffix("버스") ? base : base + "버스") + suffix
}

// "공공버스", "시군간일반버스" 등 세분화 명칭을 기본 유형("일반버스"/"농어촌버스")으로 묶습니다.
nonisolated func busTypeLabelBase(_ type: String) -> String {
    switch type {
    case "", "공공버스", "공공관리버스",
         "\(GyeonggiRouteCategory.intercityGeneral)버스",
         "\(GyeonggiRouteCategory.singleCityGeneral)버스":
        return "일반버스"
    case "\(GyeonggiRouteCategory.intercityRural)버스",
         "\(GyeonggiRouteCategory.singleCityRural)버스":
        return "농어촌버스"
    default:
        return type
    }
}

// 다양한 지역 코드("SEOUL", "ICB", "GBIS" 등)를 짧은 한글 지역명("서울"/"인천"/"경기")으로 바꿉니다.
nonisolated func shortRegionName(_ regionKey: String) -> String {
    switch regionKey.trimmingCharacters(in: .whitespacesAndNewlines) {
    case "서울", "SEOUL": return "서울"
    case "인천", "INCHEON", "ICB", "IBIS": return "인천"
    case "경기", "GGB", "GBIS", "GYEONGGI": return "경기"
    default: return regionKey
    }
}

// 원본 버스 유형 문자열을 표준화된 표시용 버스 유형명(예: "직행좌석버스(경기)")으로 변환합니다.
nonisolated func displayBusTypeName(_ rawType: String) -> String {
    let normalized = normalizeBusTypeName(rawType)
    let base: String
    let rawSuffix: String
    // 괄호로 붙은 지역 suffix가 있으면 떼어 내고 기본 유형명만 먼저 판별합니다.
    if let open = normalized.firstIndex(of: "(") {
        base = String(normalized[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
        rawSuffix = String(normalized[normalized.index(after: open)...])
            .replacingOccurrences(of: ")", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    } else {
        base = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        rawSuffix = ""
    }
    // 유사 명칭들을 표준 버스 유형명으로 매핑합니다.
    let resolvedBase: String
    switch busTypeLabelBase(base) {
    case "간선버스": resolvedBase = "간선버스"
    case "지선버스", "이음버스", "인천e음버스": resolvedBase = "지선버스"
    case "광역버스": resolvedBase = "광역버스"
    case "마을버스": resolvedBase = "마을버스"
    case "순환버스": resolvedBase = "순환버스"
    case "심야버스": resolvedBase = "심야버스"
    case "공항버스": resolvedBase = "공항버스"
    case "맞춤버스": resolvedBase = "맞춤버스"
    case "일반버스", "경기버스", "경기시내버스": resolvedBase = "일반버스"
    case "직행좌석버스", "직행좌석": resolvedBase = "직행좌석버스"
    case "광역급행버스": resolvedBase = "광역급행버스"
    case "좌석버스", "좌석", "급행좌석버스", "급행좌석": resolvedBase = "좌석버스"
    case "프리미엄버스": resolvedBase = "프리미엄버스"
    case "강화군내버스": resolvedBase = "강화군내버스"
    case "급행간선버스": resolvedBase = "급행간선버스"
    case "급행버스": resolvedBase = "급행버스"
    case "리무진버스": resolvedBase = "리무진버스"
    case "따복버스": resolvedBase = "따복버스"
    case "시외버스": resolvedBase = "시외버스"
    case "농어촌버스": resolvedBase = "농어촌버스"
    case "공영버스": resolvedBase = "공영버스"
    case "한강버스": resolvedBase = "한강버스"
    default: resolvedBase = "일반버스"
    }
    // 지역 표기가 없으면 기본 유형명만 반환하고, 있으면 짧은 지역명을 괄호에 넣어 함께 반환합니다.
    if rawSuffix.isEmpty { return resolvedBase }
    let knownRegions = ["서울", "인천", "경기"]
    let resolvedSuffix = knownRegions.contains(rawSuffix) ? shortRegionName(rawSuffix) : rawSuffix
    return "\(resolvedBase)(\(resolvedSuffix))"
}

// 배지 공간을 절약하기 위해 버스 유형명에서 뒤쪽 "버스" 글자를 뗀 짧은 라벨(예: "간선", "직행좌석")을 만듭니다.
nonisolated func shortBusType(_ busType: String) -> String {
    let name = displayBusTypeName(busType)
    let shortName = name.hasSuffix("버스") ? String(name.dropLast(2)) : name
    let trimmed = shortName.trimmingCharacters(in: .whitespaces)
    return trimmed.isEmpty ? "버스" : trimmed
}

// 문자열 안에서 "N석" 형태의 잔여 좌석 숫자를 추출합니다.
nonisolated func extractSeatCount(_ text: String) -> Int? {
    guard let regex = try? NSRegularExpression(pattern: #"(\d+)\s*석"#),
          let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
          let range = Range(match.range(at: 1), in: text) else {
        return nil
    }
    return Int(text[range])
}

// 수도권 3개 API 제공처 상수를 전역에서 짧게 쓰기 위한 별칭입니다.
nonisolated let metroSeoul = MetroProvider.seoul
nonisolated let metroIncheon = MetroProvider.incheon
nonisolated let metroGyeonggi = MetroProvider.gyeonggi

// SearchRegion 열거형에 수도권 API 출처 문자열 접근자를 추가합니다.
extension SearchRegion {
    // 각 지역에 대응하는 표준 API 출처 문자열입니다.
    nonisolated var capitalApiSource: String { apiSource }
}

// apiSource와 지역명을 바탕으로 수도권 제공처 열거형(SearchRegion)을 판별합니다.
nonisolated func routeProvider(apiSource: String, region: String) -> SearchRegion? {
    switch apiSource.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
    case "SEOUL", "TOPIS": return .SEOUL
    case "INCHEON", "IBIS", "ICB": return .INCHEON
    case "GBIS", "GYEONGGI", "GGB": return .GYEONGGI
    default:
        let cleanRegion = region.trimmingCharacters(in: .whitespacesAndNewlines)
        return SearchRegion.allCases.first { $0.regionName == cleanRegion }
    }
}

// 제공처·지역 문자열을 표준 수도권 API 제공처 키("SEOUL"/"INCHEON"/"GBIS")로 정규화합니다.
nonisolated func metroProviderKey(_ apiSource: String, _ region: String) -> String {
    switch apiSource.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
    case "SEOUL", "TOPIS": return metroSeoul
    case "INCHEON", "IBIS", "ICB": return metroIncheon
    case "GBIS", "GYEONGGI", "GGB": return metroGyeonggi
    default:
        switch region.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "서울": return metroSeoul
        case "인천": return metroIncheon
        case "경기", "GGB": return metroGyeonggi
        default: return ""
        }
    }
}

// 병합 정류소·정렬 시 수도권 제공처 우선순위(서울 -> 인천 -> 경기)를 반환합니다.
nonisolated func metroProviderSortOrder(_ providerKey: String) -> Int {
    switch providerKey {
    case metroSeoul: return 0
    case metroIncheon: return 1
    case metroGyeonggi: return 2
    default: return 3
    }
}

// MARK: - 도착 정보 파싱 및 차량 속성 보강 (Arrival Status & Vehicle Attributes)

// 도착 예정 정보가 아예 없을 때 쓰이는 문구 집합입니다.
nonisolated private let noArrivalLiterals: Set<String> = [
    "", "도착정보 없음", "도착 정보 없음", "정보 없음"
]

// 버스 운행이 끝났음을 나타내는 문구 집합입니다.
nonisolated private let serviceEndedLiterals: Set<String> = [
    "운행종료", "운행 종료"
]

// 차고지나 회차지에서 출발을 기다리는 중임을 나타내는 문구 집합입니다.
nonisolated private let waitingTurnLiterals: Set<String> = [
    "회차지대기", "회차지 대기", "차고지대기", "차고지 대기"
]

// 유효한 도착 예정 상태 문구가 들어 있는지(정보 없음이 아닌지) 확인합니다.
nonisolated func hasArrivalInfo(_ status: String) -> Bool {
    let trimmed = status.trimmingCharacters(in: .whitespacesAndNewlines)
    return !trimmed.isEmpty
        && !noArrivalLiterals.contains(trimmed)
        && !trimmed.hasPrefix("도착정보 없음")
        && !trimmed.hasPrefix("도착 정보 없음")
}

// 차량이 실제 운행 중인 도착 상태인지(운행종료/회차지대기/정보없음 제외) 판별합니다.
nonisolated func isArrivalOperating(_ status: String?) -> Bool {
    guard let status else { return false }
    let clean = status.trimmingCharacters(in: .whitespacesAndNewlines)
    if clean.isEmpty { return false }
    if noArrivalLiterals.contains(clean) || serviceEndedLiterals.contains(clean) || waitingTurnLiterals.contains(clean) {
        return false
    }
    if clean.hasPrefix("운행종료") || clean.hasPrefix("도착정보 없음") {
        return false
    }
    return true
}

// `"5분 12초 [3번째 전 · 저상]"` 형태의 도착 문자열을 `(time, detail)` 쌍으로 분리합니다.
nonisolated func parseStatus(_ status: String) -> (time: String, detail: String) {
    let clean = status.trimmingCharacters(in: .whitespacesAndNewlines)
    if clean.isEmpty
        || noArrivalLiterals.contains(clean)
        || clean.hasPrefix("도착정보 없음")
        || clean.hasPrefix("도착 정보 없음") {
        return ("", "")
    }
    // 대괄호([])를 기준으로 앞부분은 도착 예정 시간, 대괄호 안쪽은 정류장 수·부가 정보로 분리합니다.
    let parts = clean.components(separatedBy: CharacterSet(charactersIn: "[]"))
    let first = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? clean
    let second = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
    return (first, second)
}

// 리스트 배지에 표시할 시간과 남은 정거장 문자열만 추출하고 부가 속성(저상/혼잡 등)은 제거합니다.
nonisolated func parseListArrivalStatus(_ status: String) -> (time: String, detail: String) {
    let (time, details) = parseStatus(status)
    let cleanTime = regexReplace(arrivalAttributeRegex, in: time, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    let stops = details
        .components(separatedBy: " · ")
        .filter { !regexMatches(arrivalAttributeRegex, in: $0) }
        .joined(separator: " · ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return (cleanTime, stops)
}

// 광역·직행좌석·공항·좌석버스 등 좌석 수가 중요한 좌석제 노선인지 판별합니다.
nonisolated func isSeatBasedBusType(_ displayType: String) -> Bool {
    let base = displayType.components(separatedBy: "(").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? displayType
    let seatTypes: Set<String> = [
        "광역버스", "직행좌석", "광역급행버스", "직행좌석버스", "직행버스",
        "급행간선버스", "급행좌석버스", "좌석버스", "공항버스", "리무진버스",
        "급행버스", "심야좌석버스", "심야급행버스", "광역리무진버스", "좌석", "광역"
    ]
    return seatTypes.contains(base)
}

// API 응답 및 지역 정보를 바탕으로 차량 유형 배지 문자열("저상", "일반", "2층", "굴절" 등)을 결정합니다.
nonisolated func vehicleTypeLabel(
    type: String,
    displayType: String? = nil,
    routeType: String? = nil,
    busNumber: String? = nil,
    region: String? = nil,
    apiSource: String? = nil
) -> String? {
    // 한강버스는 수상 선박이므로 육상 버스 차량 유형(저상/일반 등) 배지를 표시하지 않습니다.
    if isHangangBusRoute(displayType: displayType, routeType: routeType, busNumber: busNumber) {
        return nil
    }
    let cleanType = type.trimmingCharacters(in: .whitespacesAndNewlines)
    // 숫자 코드 "2"는 경기 지역이면 2층버스, 서울 등 타 지역이면 굴절버스로 해석합니다.
    switch cleanType {
    case "1", "저상": return "저상"
    case "0", "일반": return "일반"
    case "2":
        let provider = routeProvider(apiSource: apiSource ?? "", region: region ?? "")
        return provider == .GYEONGGI ? "2층" : "굴절"
    case "2층", "굴절", "전세", "예약", "트롤리":
        return cleanType
    default:
        return nil
    }
}

// 차량 번호판 문자열에서 UI 배지용 뒷 4자리(한강버스는 선박 번호)만 추출합니다.
nonisolated func vehicleBadgePlate(
    plateNumber: String,
    displayType: String? = nil,
    routeType: String? = nil,
    busNumber: String? = nil
) -> String {
    let clean = plateNumber.trimmingCharacters(in: .whitespacesAndNewlines)
    if clean.isEmpty { return "" }
    // 한강버스는 번호판 대신 선박 번호(마지막 숫자) 또는 접두어 뒤 명칭을 추출합니다.
    if isHangangBusRoute(displayType: displayType, routeType: routeType, busNumber: busNumber) || clean.hasPrefix("한강버스") {
        if let regex = digitRunRegex {
            let range = NSRange(clean.startIndex..., in: clean)
            let matches = regex.matches(in: clean, range: range)
            if let last = matches.last, let swiftRange = Range(last.range, in: clean) {
                return String(clean[swiftRange])
            }
        }
        let stripped = clean.hasPrefix("한강버스") ? String(clean.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines) : clean
        return stripped.isEmpty ? clean : stripped
    }
    // 일반 버스는 번호판 마지막 4자리만 간결하게 표시합니다.
    return clean.count >= 4 ? String(clean.suffix(4)) : clean
}

// 좌석제 노선 여부에 따라 실시간 버스 위치의 혼잡도/잔여석 표시 값을 정규화합니다.
nonisolated func busPositionCongestionValue(bus: BusPosition, displayType: String, region: String = "") -> String {
    let base = displayType.components(separatedBy: "(").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? displayType
    let seatBased = (region == GyeonggiRouteCategory.source)
        ? GyeonggiRouteCategory.isSeatBased(base)
        : isSeatBasedBusType(displayType)
    // 좌석제 노선이고 잔여 좌석 숫자가 있으면 "SEAT_N" 형식으로 반환합니다.
    if seatBased {
        if let remaining = bus.remainingSeats {
            return "SEAT_\(remaining)"
        }
        return bus.congestion
    }
    // 일반 입석 노선에서는 실수로 들어온 SEAT_ 값을 무시하고 일반 혼잡도만 반환합니다.
    return bus.congestion.hasPrefix("SEAT_") ? "" : bus.congestion
}

// 정류소 도착 API 등 보조 경로에서 얻은 차량의 저상·혼잡도·잔여석·막차 정보를 병합하기 위한 구조체입니다.
nonisolated struct BusVehicleAttributes: Sendable, Hashable {
    // 차량 유형 코드입니다. ("1": 저상, "0": 일반 등)
    let busType: String
    // 혼잡도 코드 또는 문자열입니다.
    let congestion: String
    // 잔여 좌석 수입니다.
    let remainingSeats: Int?
    // 막차 여부입니다.
    let isLastBus: Bool
}

// BusPosition 모델에 보조 차량 속성 병합 메서드를 추가합니다.
extension BusPosition {
    // 위치 API에 누락된 저상/혼잡도/잔여석/막차 속성을 보조 정보로 채워 새 `BusPosition`을 반환합니다.
    nonisolated func withAttributes(_ attributes: BusVehicleAttributes?) -> BusPosition {
        guard let attributes else { return self }
        // 저상버스("1") 또는 특수 차량 정보를 우선적으로 보존해 최종 차량 유형을 결정합니다.
        let resolvedBusType: String
        if busType == "1" || attributes.busType == "1" {
            resolvedBusType = "1"
        } else if !attributes.busType.isEmpty && attributes.busType != "0" {
            resolvedBusType = attributes.busType
        } else if !busType.isEmpty {
            resolvedBusType = busType
        } else {
            resolvedBusType = attributes.busType
        }
        // 유효한 혼잡도 값 목록에 속할 때만 보조 혼잡도 값으로 덮어씁니다.
        let validCongestions: Set<String> = ["3", "4", "5", "6", "여유", "보통", "혼잡", "매우혼잡"]
        let resolvedCongestion = validCongestions.contains(attributes.congestion) ? attributes.congestion : congestion
        return BusPosition(
            vehicleId: vehicleId,
            plateNumber: plateNumber,
            sectionOrder: sectionOrder,
            isArrivedAtStop: isArrivedAtStop,
            congestion: resolvedCongestion,
            busType: resolvedBusType,
            stationId: stationId,
            stationName: stationName,
            gpsX: gpsX,
            gpsY: gpsY,
            directionCode: directionCode,
            remainingSeats: attributes.remainingSeats ?? remainingSeats,
            isLastBus: isLastBus || attributes.isLastBus
        )
    }
}

// MARK: - UI 표시용 다국어 변환 헬퍼 (Localizable.xcstrings 연동)

// "약 1시간 5분 30초 후" 같은 한국어 도착 예정 시간 문구에서 시/분/초 숫자를 추출하는 정규식입니다.
nonisolated private let arrivalMinuteSecondRegex = try? NSRegularExpression(
    pattern: #"^(?:(약)\s*)?(?:(\d+)\s*시간\s*)?(?:(\d+)\s*분\s*)?(?:(\d+)\s*초)?\s*후?$"#
)
// "3번째 전" 문구에서 남은 정류장 숫자를 추출하는 정규식입니다.
nonisolated private let arrivalStopOrderRegex = try? NSRegularExpression(pattern: #"^(\d+)\s*번째\s*전$"#)

// 내부 권역 키(`"서울"`, `"INCHEON"`, `"GBIS"` 등)를 현재 앱 로케일의 표시명으로 변환합니다.
nonisolated func localizedRegionName(_ regionKey: String) -> String {
    let short = shortRegionName(regionKey)
    switch short {
    case "서울": return String(localized: "서울")
    case "인천": return String(localized: "인천")
    case "경기": return String(localized: "경기")
    case "수도권": return String(localized: "수도권")
    default: return short
    }
}

// 정규화된 버스 유형명(`displayBusTypeName` 출력)을 현재 앱 로케일에 맞게 반환합니다.
nonisolated func localizedBusTypeName(_ rawType: String) -> String {
    let canonical = displayBusTypeName(rawType)
    let base: String
    let suffix: String
    // 지역 괄호 표기가 붙어 있으면 지역명만 따로 다국어 변환해 뒤에 붙입니다.
    if let open = canonical.firstIndex(of: "("), canonical.hasSuffix(")") {
        base = String(canonical[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
        let inner = String(canonical[canonical.index(after: open)..<canonical.index(before: canonical.endIndex)])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        suffix = inner.isEmpty ? "" : " (\(localizedRegionName(inner)))"
    } else {
        base = canonical
        suffix = ""
    }

    // 기본 버스 유형명을 로컬라이징 사전에서 찾습니다.
    let localizedBase: String
    switch base {
    case "간선버스": localizedBase = String(localized: "간선버스")
    case "지선버스": localizedBase = String(localized: "지선버스")
    case "광역버스": localizedBase = String(localized: "광역버스")
    case "마을버스": localizedBase = String(localized: "마을버스")
    case "순환버스": localizedBase = String(localized: "순환버스")
    case "심야버스": localizedBase = String(localized: "심야버스")
    case "공항버스": localizedBase = String(localized: "공항버스")
    case "맞춤버스": localizedBase = String(localized: "맞춤버스")
    case "일반버스": localizedBase = String(localized: "일반버스")
    case "직행좌석버스": localizedBase = String(localized: "직행좌석버스")
    case "광역급행버스": localizedBase = String(localized: "광역급행버스")
    case "좌석버스": localizedBase = String(localized: "좌석버스")
    case "프리미엄버스": localizedBase = String(localized: "프리미엄버스")
    case "강화군내버스": localizedBase = String(localized: "강화군내버스")
    case "급행간선버스": localizedBase = String(localized: "급행간선버스")
    case "급행버스": localizedBase = String(localized: "급행버스")
    case "리무진버스": localizedBase = String(localized: "리무진버스")
    case "따복버스": localizedBase = String(localized: "따복버스")
    case "시외버스": localizedBase = String(localized: "시외버스")
    case "농어촌버스": localizedBase = String(localized: "농어촌버스")
    case "공영버스": localizedBase = String(localized: "공영버스")
    case "한강버스": localizedBase = String(localized: "한강버스")
    default: localizedBase = String(localized: "버스")
    }
    return localizedBase + suffix
}

// 배지용 짧은 버스 유형 라벨을 현재 앱 로케일에 맞게 반환합니다.
nonisolated func localizedShortBusType(_ busType: String) -> String {
    let short = shortBusType(busType)
    switch short {
    case "간선": return String(localized: "간선")
    case "지선": return String(localized: "지선")
    case "광역": return String(localized: "광역")
    case "마을": return String(localized: "마을")
    case "순환": return String(localized: "순환")
    case "심야": return String(localized: "심야")
    case "공항": return String(localized: "공항")
    case "맞춤": return String(localized: "맞춤")
    case "일반": return String(localized: "일반")
    case "직행좌석": return String(localized: "직행좌석")
    case "광역급행": return String(localized: "광역급행")
    case "좌석": return String(localized: "좌석")
    case "프리미엄": return String(localized: "프리미엄")
    case "강화군내": return String(localized: "강화군내")
    case "급행간선": return String(localized: "급행간선")
    case "급행": return String(localized: "급행")
    case "리무진": return String(localized: "리무진")
    case "따복": return String(localized: "따복")
    case "시외": return String(localized: "시외")
    case "농어촌": return String(localized: "농어촌")
    case "공영": return String(localized: "공영")
    case "한강": return String(localized: "한강")
    default: return String(localized: "버스")
    }
}

// 차량 속성 배지(`저상`, `2층`, `굴절` 등)를 현재 앱 로케일에 맞게 반환합니다.
nonisolated func localizedVehicleTypeLabel(_ rawLabel: String) -> String {
    let trimmed = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
    switch trimmed {
    case "저상": return String(localized: "저상")
    case "일반": return String(localized: "일반 (차량)", defaultValue: "일반")
    case "2층": return String(localized: "2층")
    case "굴절": return String(localized: "굴절")
    case "전세": return String(localized: "전세")
    case "예약": return String(localized: "예약")
    case "트롤리": return String(localized: "트롤리")
    default: return trimmed
    }
}

// 혼잡도·잔여석 텍스트(`여유`, `보통`, `혼잡`, `매우혼잡`, `N석`)를 현재 앱 로케일에 맞게 반환합니다.
nonisolated func localizedCongestionText(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    switch trimmed {
    case "여유": return String(localized: "여유")
    case "보통": return String(localized: "보통")
    case "혼잡": return String(localized: "혼잡")
    case "매우혼잡": return String(localized: "매우혼잡")
    default:
        // "N석" 형식이면 숫자만 뽑아 다국어 좌석 수 문구로 변환합니다.
        if let seatStr = regexFirstCapture(remainingSeatsRegex, in: trimmed),
           let count = Int(seatStr) {
            return String(localized: "\(count)석")
        }
        return trimmed
    }
}

// 파싱된 도착 시간 문구(`"약 4분후"`, `"곧 도착"`, `"출발대기"`, `"운행종료"`)를 현재 로케일에 맞게 변환합니다.
nonisolated func localizedArrivalTimeText(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    // 영어 모드가 아니거나 빈 값이면 원문을 그대로 돌려줍니다.
    guard OnDeviceBusTranslator.isEnglishActive, !trimmed.isEmpty else { return raw }

    // 고정 상태 문구(정보 없음, 운행종료, 회차지/출발대기, 곧 도착, 막차)를 먼저 매핑합니다.
    if noArrivalLiterals.contains(trimmed) || trimmed.hasPrefix("도착정보 없음") {
        return String(localized: "정보 없음")
    }
    if serviceEndedLiterals.contains(trimmed) || trimmed.hasPrefix("운행종료") {
        return String(localized: "운행종료")
    }
    if waitingTurnLiterals.contains(trimmed) {
        return trimmed.contains("회차") ? String(localized: "회차지대기") : String(localized: "출발대기")
    }
    if trimmed == "출발대기" || trimmed == "출발 대기" {
        return String(localized: "출발대기")
    }
    if trimmed == "곧 도착" || trimmed == "잠시 후 도착" || trimmed == "잠시후 도착" {
        return String(localized: "곧 도착")
    }
    if trimmed == "막차" {
        return String(localized: "막차")
    }

    // "약 N시간 M분 S초 후" 형태면 시·분·초 값을 추출해 영어 시간 표현으로 조립합니다.
    if let regex = arrivalMinuteSecondRegex {
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        if let match = regex.firstMatch(in: trimmed, range: range) {
            let capture: (Int) -> String? = { idx in
                guard idx < match.numberOfRanges,
                      let r = Range(match.range(at: idx), in: trimmed) else { return nil }
                return String(trimmed[r])
            }
            let hasApprox = capture(1) != nil
            let hours = capture(2).flatMap(Int.init)
            let mins = capture(3).flatMap(Int.init)
            let secs = capture(4).flatMap(Int.init)

            var parts: [String] = []
            if let hours { parts.append(String(localized: "\(hours)시간")) }
            if let mins {
                if hours != nil || secs != nil {
                    parts.append(String(localized: "\(mins)분"))
                } else {
                    parts.append(String(localized: "\(mins)분후"))
                }
            }
            if let secs { parts.append(String(localized: "\(secs)초")) }
            if !parts.isEmpty {
                let joined = parts.joined(separator: " ")
                return hasApprox ? String(localized: "약 \(joined)") : joined
            }
        }
    }
    return trimmed
}

// 파싱된 도착 보조 정보(`"2번째 전 · 저상 · 막차"`)를 현재 로케일에 맞게 변환합니다.
nonisolated func localizedArrivalDetailText(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard OnDeviceBusTranslator.isEnglishActive, !trimmed.isEmpty else { return raw }

    // 가운뎃점(" · ")으로 구분된 각 보조 정보 토큰을 분리합니다.
    let tokens = trimmed
        .components(separatedBy: " · ")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }

    // 각 토큰(N번째 전, 저상, 막차, 대기 상태, 혼잡도, 잔여석)을 알맞은 다국어 문자열로 바꿉니다.
    let converted = tokens.map { token -> String in
        if let stopStr = regexFirstCapture(arrivalStopOrderRegex, in: token),
           let stops = Int(stopStr) {
            return String(localized: "\(stops)번째 전")
        }
        switch token {
        case "저상", "(저상)": return String(localized: "저상")
        case "일반": return String(localized: "일반 (차량)", defaultValue: "일반")
        case "막차", "(막차)": return String(localized: "막차")
        case "출발대기", "출발 대기", "차고지대기", "차고지 대기": return String(localized: "출발대기")
        case "회차지대기", "회차지 대기": return String(localized: "회차지대기")
        case "여유", "보통", "혼잡", "매우혼잡": return localizedCongestionText(token)
        default:
            if token.hasSuffix("석") {
                return localizedCongestionText(token)
            }
            return token
        }
    }
    return converted.joined(separator: " · ")
}

// 지역 버스 섹션 제목(`"서울 버스"`, `"인천 버스"`, `"경기 버스"`)을 현재 앱 로케일에 맞게 반환합니다.
nonisolated func localizedBusSectionTitle(_ rawTitle: String) -> String {
    let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    switch trimmed {
    case "서울 버스": return String(localized: "서울 버스")
    case "인천 버스": return String(localized: "인천 버스")
    case "경기 버스": return String(localized: "경기 버스")
    case "버스": return String(localized: "버스")
    default: return trimmed
    }
}
