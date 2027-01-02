import Foundation
import Observation
import SwiftUI
import WidgetKit

// MARK: - 노선 표시, 혼잡도 및 번호 정규화 (Route Display & Congestion Helpers)

// 버스 유형 섹션 헤더의 표시 정렬 순위(간선 → 심야 → 지선 → 순환 → 마을 → 광역/직행 → 한강 → 일반 → 기타)를 반환합니다.
nonisolated func getBusCategoryRank(_ categoryTitle: String) -> Int {
    // '지선'이나 '급행'이 섞이지 않은 순수 간선 버스를 최우선(1순위)으로 배치합니다.
    if categoryTitle.contains("간선") && !categoryTitle.contains("지선") && !categoryTitle.contains("급행") {
        return 1
    }
    // 심야 버스는 2순위입니다.
    if categoryTitle.contains("심야") { return 2 }
    // 지선 버스 및 인천 이음 버스는 3순위입니다.
    if categoryTitle.contains("지선") || categoryTitle.contains("이음") { return 3 }
    // 순환 버스는 4순위입니다.
    if categoryTitle.contains("순환") { return 4 }
    // 마을 버스 및 마실 버스는 5순위입니다.
    if categoryTitle.contains("마을") || categoryTitle.contains("마실") { return 5 }
    // 광역·급행·직행·좌석 계열 버스는 6순위입니다.
    if categoryTitle.contains("광역") || categoryTitle.contains("급행") ||
        categoryTitle.contains("직행") || categoryTitle.contains("좌석") { return 6 }
    // 한강 버스는 7순위입니다.
    if categoryTitle.contains("한강") { return 7 }
    // 일반·시내·경기 버스는 8순위입니다.
    if categoryTitle.contains("일반") || categoryTitle.contains("시내") || categoryTitle.contains("경기버스") { return 8 }
    // 그 외 분류되지 않은 노선은 가장 마지막(9순위)으로 보냅니다.
    return 9
}

// 좌석 정보(잔여석) 표시 대상 광역/좌석형 노선인지 판별합니다.
@MainActor
func isWideAreaOrSeatBus(
    displayType: String?,
    region: String?,
    routeType: String?,
    busRouteId: String? = nil
) -> Bool {
    // 괄호 뒤에 붙는 지역명 등을 떼어내고 순수 버스 유형 이름만 남깁니다.
    let cleanType = displayType?.components(separatedBy: "(").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let reg = region?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    // 경기 지역 전용 분류 모델인 경우 경기 기준 좌석형 여부를 바로 반환합니다.
    if reg == GyeonggiRouteCategory.source {
        return GyeonggiRouteCategory.isSeatBased(cleanType)
    }
    // 좌석 기반 버스 유형이 아니면 잔여석 표시 대상에서 제외합니다.
    if !isSeatBasedBusType(cleanType) {
        return false
    }
    // 일반 경기/GGB 표기 노선은 별도 처리되므로 제외합니다.
    if ["경기", "GGB"].contains(reg) {
        return false
    }
    // 노선 ID가 경기 버스 체계(GGB 접두사 또는 2로 시작하는 9자리 이상 ID)라면 제외합니다.
    if let busRouteId {
        if busRouteId.hasPrefix("GGB") || (busRouteId.hasPrefix("2") && busRouteId.count >= 9) {
            return false
        }
    }
    // 인천 지역이거나 인천 노선 ID 규칙에 해당하면 좌석 표시 대상으로 인정합니다.
    if reg == "인천" || reg == "ICB" ||
        busRouteId?.hasPrefix("ICB") == true ||
        busRouteId?.hasPrefix("16") == true ||
        busRouteId?.hasPrefix("368") == true ||
        (reg.isEmpty && AppSettings.shared.searchRegion == .INCHEON) {
        return true
    }
    // 서울 광역 노선 코드("6")이거나 서울 지역이면 좌석형으로 판별합니다.
    return routeType == "6" || reg == "서울"
}

// 서울 및 수도권 광역 버스 여부를 판별하는 호환용 래퍼 함수입니다.
@MainActor
func isSeoulWideAreaBus(
    displayType: String?,
    region: String?,
    routeType: String?,
    busRouteId: String? = nil
) -> Bool {
    isWideAreaOrSeatBus(displayType: displayType, region: region, routeType: routeType, busRouteId: busRouteId)
}

// 지역별 API 혼잡도/잔여석 원시 값을 화면 표시용 `CongestionDisplayInfo`(텍스트+색상)로 변환합니다.
@MainActor
func congestionDisplayInfo(
    congestion: String,
    busNumber: String? = nil,
    routeType: String? = nil,
    displayType: String? = nil,
    region: String? = nil,
    busRouteId: String? = nil,
    arrivalStatus: String? = nil
) -> CongestionDisplayInfo? {
    // 운행 종료·출발 대기 등 실제 운행 중이 아닌 도착 상태라면 혼잡도를 표시하지 않습니다.
    if let arrivalStatus, !isArrivalOperating(arrivalStatus) {
        return nil
    }
    let type = (displayType ?? "").components(separatedBy: "(").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let value = congestion.trimmingCharacters(in: .whitespacesAndNewlines)
    // 비어 있거나 의미 없는 기본 코드("0", "99", "저상")는 혼잡도 배지를 만들지 않습니다.
    if value.isEmpty || value == "0" || value == "99" || value == "저상" {
        return nil
    }

    // 지역과 버스 ID를 바탕으로 인천·경기(GBIS)·좌석형 노선 여부를 판별합니다.
    let reg = region?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let isIncheon =
        reg == "인천" || reg == "ICB" ||
        busRouteId?.hasPrefix("ICB") == true ||
        busRouteId?.hasPrefix("16") == true ||
        busRouteId?.hasPrefix("368") == true ||
        (reg.isEmpty && AppSettings.shared.searchRegion == .INCHEON)
    let isGbis = (reg == GyeonggiRouteCategory.source)
    let seatBased = isGbis ? GyeonggiRouteCategory.isSeatBased(type) : isSeatBasedBusType(type)

    // 좌석형 노선은 남은 좌석 수 기준으로 색상 분기
    if value.hasPrefix("SEAT_") || (value.hasSuffix("석") && seatBased) {
        // 좌석 표시 대상 노선이 아니라면 빈 좌석 수를 노출하지 않습니다.
        if !isWideAreaOrSeatBus(displayType: displayType, region: region, routeType: routeType, busRouteId: busRouteId) {
            return nil
        }
        // "SEAT_12" 또는 "12석" 형태에서 숫자(남은 좌석 수)만 안전하게 추출합니다.
        let seatNum: Int?
        if value.hasPrefix("SEAT_") {
            seatNum = Int(value.dropFirst(5))
        } else if let captured = regexFirstCapture(remainingSeatsRegex, in: value) {
            seatNum = Int(captured)
        } else {
            seatNum = nil
        }
        // 숫자가 유효하지 않거나 음수면 무시합니다.
        guard let seatNum, seatNum >= 0 else { return nil }
        // 만석(0석)이면 빨간색 경고 배지를 반환합니다.
        if seatNum == 0 {
            return CongestionDisplayInfo(text: localizedCongestionText("0석"), color: Color(hexRGB: 0xF44336))
        }
        // 1~5석은 주황색(임박), 6석 이상은 초록색(여유)으로 구분합니다.
        let seatColor = (1...5).contains(seatNum) ? Color(hexRGB: 0xFF9800) : Color(hexRGB: 0x4CAF50)
        return CongestionDisplayInfo(text: localizedCongestionText("\(seatNum)석"), color: seatColor)
    }

    // 경기(GBIS)는 1~4 단계, 인천은 1~3 단계, 서울(TOPIS)은 3~6 단계 코드를 사용
    if isGbis {
        // 경기 좌석형 버스에서 일반 혼잡도 코드가 내려오면 표시하지 않습니다.
        if seatBased { return nil }
        switch value {
        case "1", "여유": return CongestionDisplayInfo(text: localizedCongestionText("여유"), color: Color(hexRGB: 0x4CAF50))
        case "2", "보통": return CongestionDisplayInfo(text: localizedCongestionText("보통"), color: Color(hexRGB: 0xFF9800))
        case "3", "혼잡": return CongestionDisplayInfo(text: localizedCongestionText("혼잡"), color: Color(hexRGB: 0xF44336))
        case "4", "매우혼잡": return CongestionDisplayInfo(text: localizedCongestionText("매우혼잡"), color: Color(hexRGB: 0xB71C1C))
        default: return nil
        }
    }

    // 좌석형 전용 버스인데 위에서 잔여석으로 처리되지 않은 경우 일반 혼잡도를 숨깁니다.
    if ["공항버스", "직행좌석", "직행좌석버스", "광역급행버스", "광역버스", "좌석버스"].contains(type) {
        return nil
    }

    // 인천 버스의 1~3단계 혼잡도 코드를 색상·텍스트로 매핑합니다.
    if isIncheon {
        switch value {
        case "1", "여유": return CongestionDisplayInfo(text: localizedCongestionText("여유"), color: Color(hexRGB: 0x4CAF50))
        case "2", "보통": return CongestionDisplayInfo(text: localizedCongestionText("보통"), color: Color(hexRGB: 0xFF9800))
        case "3", "혼잡": return CongestionDisplayInfo(text: localizedCongestionText("혼잡"), color: Color(hexRGB: 0xF44336))
        default: return nil
        }
    }

    // 서울(TOPIS) 버스의 3~6단계 혼잡도 코드를 색상·텍스트로 매핑합니다.
    switch value {
    case "3", "여유": return CongestionDisplayInfo(text: localizedCongestionText("여유"), color: Color(hexRGB: 0x4CAF50))
    case "4", "보통": return CongestionDisplayInfo(text: localizedCongestionText("보통"), color: Color(hexRGB: 0xFF9800))
    case "5", "혼잡": return CongestionDisplayInfo(text: localizedCongestionText("혼잡"), color: Color(hexRGB: 0xF44336))
    case "6", "매우혼잡": return CongestionDisplayInfo(text: localizedCongestionText("매우혼잡"), color: Color(hexRGB: 0xB71C1C))
    default: return nil
    }
}

// 서울·수도권 정류소 ID/ARS 번호 규칙 및 예약 노선 여부 판별 헬퍼입니다.
// 9자리 이상이며 "1" 또는 "2"로 시작하는 수도권 표준 정류소 ID인지 확인합니다.
nonisolated func isSeoulStationId(_ stationId: String) -> Bool {
    let clean = stationId.trimmingCharacters(in: .whitespacesAndNewlines)
    return clean.count >= 9 && (clean.hasPrefix("1") || clean.hasPrefix("2"))
}

// 5자리 숫자이면서 서울 자치구(01~25) 또는 서울 경계/외곽(36~39) 코드에 해당하는 정식 ARS 번호인지 확인합니다.
nonisolated func isGenuineSeoulArsId(_ arsId: String) -> Bool {
    let clean = arsId.trimmingCharacters(in: .whitespacesAndNewlines)
    // 5자리 순수 숫자이며 앞 2자리 자치구 코드를 정수로 읽을 수 있어야 합니다.
    guard clean.count == 5, clean.allSatisfy(\.isNumber), let guCode = Int(clean.prefix(2)) else {
        return false
    }
    return (1...25).contains(guCode) || (36...39).contains(guCode)
}

// 5자리 ARS 번호 중 앞 두 자리가 36~39인 서울-경기 경계 지역 정류소인지 판별합니다.
nonisolated func isSeoulBorderArsId(_ arsId: String) -> Bool {
    let clean = arsId.trimmingCharacters(in: .whitespacesAndNewlines)
    // 5자리 숫자 형식인지 먼저 검증합니다.
    guard clean.count == 5, clean.allSatisfy(\.isNumber), let code = Int(clean.prefix(2)) else {
        return false
    }
    return (36...39).contains(code)
}

// 노선 번호 문자열에 "예약", "(예)", "[예]" 등 예약제 버스 표기가 포함되어 있는지 판별합니다.
nonisolated func isReservedRoute(_ busNumber: String) -> Bool {
    let clean = busNumber.trimmingCharacters(in: .whitespacesAndNewlines)
    // 빈 문자열이면 예약 노선이 아닙니다.
    if clean.isEmpty { return false }
    // "예약" 단어가 직접 포함된 경우입니다.
    if clean.contains("예약") { return true }
    // 괄호로 감싼 약어 표기가 포함된 경우입니다.
    if clean.contains("(예)") || clean.contains("[예]") { return true }
    // 2글자 이상이면서 끝이 "예"로 끝나는 축약 노선명(예: "G6000예")을 감지합니다.
    if clean.hasSuffix("예") && clean.count >= 2 { return true }
    return false
}

// API에서 축약되어 내려오는 노선 번호(예: `영등`, `반딧`, `급하`, `출`)를 사용자 친화적인 전체 표기로 확장합니다.
// 여러 화면/저장 경로에서 중복 호출되어도 깨지지 않도록 멱등성(idempotent)을 보장합니다.
nonisolated func getDisplayBusNumber(_ busNumber: String) -> String {
    var result = busNumber.trimmingCharacters(in: .whitespacesAndNewlines)
    // 지역명·특수 노선명 축약어 목록입니다.
    let abbreviations: [(short: String, full: String)] = [
        ("영등", "영등포"),
        ("서대", "서대문"),
        ("동대", "동대문"),
        ("청와", "청와대"),
        ("반딧", "반딧불이")
    ]
    // 이미 전체 이름이 들어있지 않을 때만 축약어를 전체 표기로 바꿉니다.
    for item in abbreviations {
        if !result.contains(item.full) && result.contains(item.short) {
            result = result.replacingOccurrences(of: item.short, with: item.full)
        }
    }

    // 급행 상·하행 및 일반 급행 축약 표기를 읽기 쉬운 전체 단어로 확장합니다.
    if !result.contains("급행하행") && result.contains("급하") {
        result = result.replacingOccurrences(of: "급하", with: "급행하행")
    } else if !result.contains("급행상행") && result.contains("급상") {
        result = result.replacingOccurrences(of: "급상", with: "급행상행")
    } else if !result.contains("급행") && result.contains("급") {
        result = result.replacingOccurrences(of: "급", with: "급행")
    }

    // 예약 버스 약어("예")를 "예약"으로 확장합니다.
    if !result.contains("예약") && result.contains("예") {
        result = result.replacingOccurrences(of: "예", with: "예약")
    }

    // 출근/퇴근 맞춤 노선의 끝 글자를 "(출근)"/"(퇴근)"으로 풀어줍니다.
    if result.hasSuffix("출") {
        result = String(result.dropLast()) + "(출근)"
    } else if result.hasSuffix("퇴") {
        result = String(result.dropLast()) + "(퇴근)"
    }
    return result
}

// 경기도 시외·직행 노선 등에 붙는 지역 접미사(`인천`, `수원` 등)를 제거해 동일 노선 비교 키를 만듭니다.
nonisolated func normalizeBusNumberForComparison(_ busNo: String) -> String {
    var s = busNo.trimmingCharacters(in: .whitespacesAndNewlines)
    // 노선 번호 뒤에 붙을 수 있는 수도권 지자체 접미사 목록입니다.
    let cities = [
        "인천", "안양", "안산", "광명", "부천", "수원", "고양", "성남", "용인", "화성",
        "시흥", "김포", "파주", "의정부", "하남", "남양주", "구리", "양주", "포천", "동두천",
        "과천", "의왕", "군포", "오산", "이천", "안성", "평택", "여주", "가평", "양평", "연천"
    ]
    // 노선 번호 전체가 도시 이름과 같지 않고 뒤에만 붙은 경우 접미사를 잘라냅니다.
    for city in cities {
        if s.hasSuffix(city) && s.count > city.count {
            s = String(s.dropLast(city.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
    }
    return s
}

// "HHmm" 또는 "HH:mm" 문자열을 자정 기준 분(minute) 단위로 변환하고 역포맷합니다.
nonisolated func parseTimeToMinutes(_ timeStr: String) -> Int {
    let clean = timeStr.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ":", with: "")
    let head = String(clean.prefix(4))
    // 앞 4자리가 모두 숫자인 경우 앞 2자리(시)와 뒤 2자리(분)를 합산해 총 분을 계산합니다.
    if head.count == 4 && head.allSatisfy(\.isNumber) {
        let h = Int(head.prefix(2)) ?? 0
        let m = Int(head.suffix(2)) ?? 0
        return h * 60 + m
    }
    return -1
}

// 자정 기준 총 분(minute) 값을 `"HH:mm"` 형식의 시각 문자열로 변환합니다.
nonisolated func formatMinutesToTime(_ totalMinutes: Int) -> String {
    // 음수(파싱 실패 값)이면 빈 문자열을 반환합니다.
    guard totalMinutes >= 0 else { return "" }
    // 24시간(1440분)을 넘는 심야 시각도 00~23시 범위로 정규화합니다.
    let normalized = totalMinutes % (24 * 60)
    let hh = normalized / 60
    let mm = normalized % 60
    return String(format: "%02d:%02d", hh, mm)
}

// MARK: - 지역 및 노선 유형별 결과 그룹화 (Regional Result Grouping)

// 정류소 상세 화면 등에서 동일한 버스 유형(간선, 지선 등)으로 묶은 도착 정보 그룹 모델입니다.
nonisolated struct ArrivalCategoryGroup: Identifiable, Sendable, Hashable {
    // MARK: 프로퍼티
    // 화면 섹션 헤더에 표시할 버스 유형 제목입니다.
    let title: String
    // 해당 버스 유형에 속하며 정렬이 끝난 도착 정보 목록입니다.
    let arrivals: [UnifiedBusArrival]
    // SwiftUI 목록 식별을 위해 유형 제목을 고유 ID로 사용합니다.
    var id: String { title }
}

// 수도권 통합 정류소에서 지역(서울·인천·경기)별로 나뉜 도착 정보 섹션 모델입니다.
nonisolated struct RegionArrivalSection: Identifiable, Sendable, Hashable {
    // MARK: 프로퍼티
    // API 제공처를 구분하는 내부 키(seoul, incheon, gyeonggi 등)입니다.
    let providerKey: String
    // 사용자에게 보여줄 지역 섹션 제목(예: "서울 버스")입니다.
    let title: String
    // 이 지역 섹션에 포함된 전체 도착 노선 수입니다.
    let totalCount: Int
    // 지역 내부에서 버스 유형별로 다시 나뉜 하위 그룹 목록입니다.
    let categories: [ArrivalCategoryGroup]
    // 목록 식별자로 제공처 키를 사용합니다.
    var id: String { providerKey }
}

// 노선 검색 결과를 수도권 지역(서울·인천·경기)별로 묶은 섹션 모델입니다.
nonisolated struct RegionRouteSection: Identifiable, Sendable, Hashable {
    // MARK: 프로퍼티
    // API 제공처 식별 키입니다.
    let providerKey: String
    // 섹션 헤더에 표시할 지역 이름입니다.
    let title: String
    // 해당 지역에서 검색된 노선/정류소 결과 목록입니다.
    let routes: [StationSearchResult]
    // 목록 식별자로 제공처 키를 사용합니다.
    var id: String { providerKey }
}

// 섹션 내부의 도착 버스 목록을 운행 여부 → 노선 번호 숫자 → 문자열 → 제공처 순으로 정렬합니다.
nonisolated private func sortArrivalsForSection(_ arrivals: [UnifiedBusArrival], includeProviderOrder: Bool) -> [UnifiedBusArrival] {
    arrivals.sorted { lhs, rhs in
        // 1순위: 현재 도착 예정 정보가 있는 운행 중 버스를 운행 종료/대기 버스보다 먼저 보여줍니다.
        let lMissing = !hasArrivalInfo(lhs.firstStatus)
        let rMissing = !hasArrivalInfo(rhs.firstStatus)
        if lMissing != rMissing { return !lMissing }
        // 2순위: 노선 번호에서 숫자 부분만 추출해 오름차순으로 정렬합니다.
        let lNum = Int64(lhs.busNumber.filter(\.isNumber)) ?? 999_999
        let rNum = Int64(rhs.busNumber.filter(\.isNumber)) ?? 999_999
        if lNum != rNum { return lNum < rNum }
        // 3순위: 숫자가 같다면 전체 노선 번호 문자열 순으로 정렬합니다.
        if lhs.busNumber != rhs.busNumber { return lhs.busNumber < rhs.busNumber }
        // 4순위: 필요 시 서울 → 인천 → 경기 제공처 순서를 적용합니다.
        if includeProviderOrder {
            let lOrd = metroProviderSortOrder(metroProviderKey(lhs.apiSource, lhs.region))
            let rOrd = metroProviderSortOrder(metroProviderKey(rhs.apiSource, rhs.region))
            if lOrd != rOrd { return lOrd < rOrd }
        }
        // 최종 동률 시 고유 ID 기준으로 일관된 순서를 유지합니다.
        return lhs.id < rhs.id
    }
}

// 도착 목록을 노선 유형별 그룹으로 묶어 정렬합니다.
@MainActor
func groupArrivalsByType(_ arrivals: [UnifiedBusArrival]) -> [ArrivalCategoryGroup] {
    // 비어 있으면 빈 배열을 즉시 반환합니다.
    guard !arrivals.isEmpty else { return [] }
    // 각 도착 버스의 표시 유형 제목을 키로 삼아 딕셔너리로 묶습니다.
    let grouped = Dictionary(grouping: arrivals) { arrival in
        formatBusTypeTitle(
            displayType: arrival.displayType,
            region: arrival.colorRegion.isEmpty ? arrival.region : arrival.colorRegion,
            hasConflictingTypes: false
        )
    }
    // 버스 유형 순위대로 정렬한 뒤 각 그룹 내부의 노선도 정렬해 반환합니다.
    return grouped
        .sorted { lhs, rhs in
            let lr = getBusCategoryRank(lhs.key)
            let rr = getBusCategoryRank(rhs.key)
            return lr != rr ? lr < rr : lhs.key < rhs.key
        }
        .map { key, list in
            ArrivalCategoryGroup(title: key, arrivals: sortArrivalsForSection(list, includeProviderOrder: true))
        }
}

// 제공처 키에 대응하는 화면 표시용 지역 버스 섹션 제목을 반환합니다.
nonisolated func busSectionTitle(for providerKey: String) -> String {
    switch providerKey {
    case MetroProvider.seoul: return "서울 버스"
    case MetroProvider.incheon: return "인천 버스"
    case MetroProvider.gyeonggi: return "경기 버스"
    default: return "버스"
    }
}

// 통합 정류소 등에서 여러 지역 API 응답이 섞여 있을 때 지역 → 노선유형 2단 섹션으로 분류합니다.
@MainActor
func groupArrivalsByRegionAndType(_ arrivals: [UnifiedBusArrival]) -> [RegionArrivalSection] {
    // 도착 정보가 없으면 빈 배열을 반환합니다.
    guard !arrivals.isEmpty else { return [] }
    // 1단계: API 제공처(서울·인천·경기)별로 도착 목록을 나눕니다.
    let byProvider = Dictionary(grouping: arrivals) { arrival in
        let key = metroProviderKey(arrival.apiSource, arrival.region)
        return key.isEmpty ? metroSeoul : key
    }
    // 지역 순서대로 정렬한 뒤, 각 지역 내부를 다시 버스 유형별 그룹으로 묶습니다.
    return byProvider
        .sorted { metroProviderSortOrder($0.key) < metroProviderSortOrder($1.key) }
        .map { providerKey, regionArrivals in
            let byType = Dictionary(grouping: regionArrivals) { arrival in
                formatBusTypeTitle(
                    displayType: arrival.displayType,
                    region: arrival.colorRegion.isEmpty ? arrival.region : arrival.colorRegion,
                    hasConflictingTypes: false
                )
            }
            let categories = byType
                .sorted { lhs, rhs in
                    let lr = getBusCategoryRank(lhs.key)
                    let rr = getBusCategoryRank(rhs.key)
                    return lr != rr ? lr < rr : lhs.key < rhs.key
                }
                .map { key, list in
                    ArrivalCategoryGroup(title: key, arrivals: sortArrivalsForSection(list, includeProviderOrder: false))
                }
            return RegionArrivalSection(
                providerKey: providerKey,
                title: busSectionTitle(for: providerKey),
                totalCount: regionArrivals.count,
                categories: categories
            )
        }
}

// 노선 검색 결과를 수도권 제공처(서울·인천·경기)별 섹션으로 그룹화합니다.
@MainActor
func groupRoutesByRegion(_ routes: [StationSearchResult]) -> [RegionRouteSection] {
    // 검색 결과가 없으면 빈 배열을 반환합니다.
    guard !routes.isEmpty else { return [] }
    // 각 노선 결과를 제공처 키 기준으로 묶습니다.
    let byProvider = Dictionary(grouping: routes) { route in
        let key = metroProviderKey(route.apiSource, route.region)
        return key.isEmpty ? metroSeoul : key
    }
    // 서울 → 인천 → 경기 순으로 정렬해 섹션 목록으로 변환합니다.
    return byProvider
        .sorted { metroProviderSortOrder($0.key) < metroProviderSortOrder($1.key) }
        .map { providerKey, regionRoutes in
            RegionRouteSection(
                providerKey: providerKey,
                title: busSectionTitle(for: providerKey),
                routes: regionRoutes
            )
        }
}

// MARK: - 정류소 ARS/방면/리스트 표시 포맷팅 (Station Display Helpers)

// 다중 ARS 구분자를 분리하고 유효한 번호 토큰만 추출합니다("00000"/"-" 제외).
nonisolated func metroArsNumbers(_ ars: String) -> [String] {
    ars.components(separatedBy: CharacterSet(charactersIn: "·,/|"))
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && $0 != "-" && $0.contains { $0 != "0" } }
}

// 비교·중복 제거를 위해 5자리 0-패딩 기준 ARS 비교 키로 정규화합니다.
nonisolated func arsCanonicalKey(_ raw: String) -> String {
    let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "-", with: "")
    // 비어 있거나 0으로만 이루어진 무효 ARS 번호는 빈 문자열로 버립니다.
    if clean.isEmpty || clean == "-" || !clean.contains(where: { ("1"..."9").contains($0) }) {
        return ""
    }
    // 1~4자리 숫자 ARS는 앞에 0을 채워 5자리 문자열로 맞춥니다.
    if clean.allSatisfy(\.isNumber) && (1...4).contains(clean.count) {
        return String(repeating: "0", count: 5 - clean.count) + clean
    }
    return clean
}

// 여러 제공처의 ARS 번호를 5자리 0-패딩 정규화 및 중복 제거하여 `"02507 · 22014"` 형식으로 포맷합니다.
nonisolated func formatDisplayArsId(_ rawArs: String) -> String {
    let tokens = metroArsNumbers(rawArs)
    // 유효한 ARS 토큰이 없으면 빈 문자열을 반환합니다.
    guard !tokens.isEmpty else { return "" }
    var orderedKeys: [String] = []
    var orderedMap: [String: String] = [:]
    // 각 토큰을 순회하며 정규화된 5자리 문자열로 바꾸고 중복을 제거합니다.
    for token in tokens {
        let canonical = arsCanonicalKey(token)
        let key = canonical.isEmpty ? token : canonical
        let normalized: String
        if token.allSatisfy(\.isNumber) && (1...4).contains(token.count) {
            normalized = String(repeating: "0", count: 5 - token.count) + token
        } else {
            normalized = token
        }
        // 같은 키가 이미 있으면 더 완전한(길이가 긴) 표기를 유지합니다.
        if let existing = orderedMap[key] {
            if normalized.count > existing.count {
                orderedMap[key] = normalized
            }
        } else {
            orderedKeys.append(key)
            orderedMap[key] = normalized
        }
    }
    return orderedKeys.compactMap { orderedMap[$0] }.joined(separator: " · ")
}

// 정류소 방면 추론 결과(방면/다음 정류장 이름 및 다음 정류장 여부)를 담는 모델입니다.
nonisolated struct StationDirectionResult: Sendable, Hashable {
    // MARK: 프로퍼티
    // 화면에 표시할 방면 또는 다음 정류소 이름입니다.
    let stopName: String
    // 추론된 이름이 '다음 정류장' 기준인지 여부를 나타냅니다.
    let isNextStation: Bool

    // MARK: 초기화
    // 방면 이름과 다음 정류장 여부를 받아 결과 모델을 초기화합니다.
    init(stopName: String, isNextStation: Bool = true) {
        self.stopName = stopName
        self.isNextStation = isNextStation
    }
}

// 정류소 검색 결과 카드나 목록 행에 표시할 정리된 텍스트 묶음 모델입니다.
nonisolated struct StationListDisplay: Sendable, Hashable {
    // MARK: 프로퍼티
    // 괄호 주석을 제거한 깔끔한 정류소 기본 이름입니다.
    let name: String
    // 지역 배지에 표시할 짧은 지역 표기(예: "서울", "서울·경기")입니다.
    let regionLabel: String
    // ARS 번호, 차로 유형(중앙차로 등), 거리 등을 `·`로 이어 붙인 부가 정보 문자열입니다.
    let metadata: String
    // 사용자에게 안내할 방면 문구(예: "강남역 방면", "다음: 역삼역")입니다.
    let directionText: String

    // MARK: 초기화
    // 목록 표시에 필요한 정류소 이름, 지역 배지, 메타데이터, 방면 문구를 초기화합니다.
    init(name: String, regionLabel: String, metadata: String, directionText: String = "") {
        self.name = name
        self.regionLabel = regionLabel
        self.metadata = metadata
        self.directionText = directionText
    }
}

// 경유 노선들의 다음 정류장 이름 목록에서 가장 빈도가 높은 대표 방면 정류소를 추출합니다.
nonisolated func pickPrimaryDirectionStop(_ names: [String]) -> String {
    let laneOrTerminalTokens: Set<String> = ["종점", "기점", "회차", "종점(회차)", "-"]
    // 승강장 번호 등을 제거하고 "종점"·숫자 전용 등 무의미한 토큰은 제외합니다.
    let cleaned = names.compactMap { raw -> String? in
        let stripped = regexReplace(platformSuffixRegex, in: raw, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        if stripped.isEmpty || laneOrTerminalTokens.contains(stripped) || stripped.allSatisfy(\.isNumber) {
            return nil
        }
        return stripped
    }
    // 유효한 후보가 없으면 빈 문자열을 반환합니다.
    guard !cleaned.isEmpty else { return "" }
    var counts: [String: Int] = [:]
    // 각 정류소 이름의 등장 횟수를 집계해 최다 빈도 이름을 선택합니다.
    for name in cleaned {
        counts[name, default: 0] += 1
    }
    return counts.max(by: { $0.value < $1.value })?.key ?? ""
}

// 방면 문자열 뒤에 "방면" 또는 "방향" 접미사가 없으면 자동으로 `" 방면"`을 붙여 줍니다.
nonisolated func formatStationDirectionHint(_ rawDirection: String) -> String {
    let trimmed = rawDirection.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "" }
    if trimmed.hasSuffix("방면") || trimmed.hasSuffix("방향") {
        return trimmed
    }
    return "\(trimmed) 방면"
}

// 검색 결과·정류소 카드 등에 사용할 이름, 지역 배지, 메타데이터(`ARS · 중앙차로 · 거리`), 방면 문구를 조합합니다.
nonisolated func formatStationListDisplay(
    station: StationSearchResult,
    resolvedDirection: String = "",
    isNextStation: Bool = false
) -> StationListDisplay {
    let rawName = station.stationName.trimmingCharacters(in: .whitespacesAndNewlines)
    let extractedDirection = extractStationDirection(rawName)
    // 정류소명 괄호 안에 차로/방면 주석이 들어있다면 이를 분리해 기본 정류소 이름만 남깁니다.
    let baseName: String
    if !extractedDirection.isEmpty {
        let stripped = regexReplace(firstAnnotationRegex, in: rawName, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        baseName = stripped.isEmpty ? rawName : stripped
    } else {
        baseName = rawName
    }

    // 괄호에서 꺼낸 문구가 "중앙차로" 또는 "가변차로" 표기인지 확인하고 표준 명칭으로 다듬습니다.
    let laneTags: Set<String> = ["중", "중앙", "중앙차로", "가", "가변", "가변차로"]
    let isLaneTag = laneTags.contains(extractedDirection)
    let directionLabel: String
    switch extractedDirection {
    case "중", "중앙", "중앙차로": directionLabel = "중앙차로"
    case "가", "가변", "가변차로": directionLabel = "가변차로"
    default: directionLabel = extractedDirection
    }

    // 외부에서 별도로 조회해 온 방면 정보가 있으면 우선 포맷합니다.
    let cleanResolved = resolvedDirection.trimmingCharacters(in: .whitespacesAndNewlines)
    let formattedResolved: String
    if cleanResolved.isEmpty {
        formattedResolved = ""
    } else if cleanResolved.hasSuffix("방면") || cleanResolved.hasSuffix("방향") {
        formattedResolved = cleanResolved
    } else if isNextStation {
        formattedResolved = "다음: \(cleanResolved)"
    } else {
        formattedResolved = formatStationDirectionHint(cleanResolved)
    }

    // 별도 방면 정보가 없을 때는 정류소 이름에 적혀 있던 방면 문구를 대신 사용합니다.
    let explicitNameDirection = (!isLaneTag && (extractedDirection.contains("방면") || extractedDirection.contains("방향")))
        ? extractedDirection : ""
    let directionText = formattedResolved.isEmpty ? explicitNameDirection : formattedResolved

    // 유효한 ARS 번호가 있으면 "ARS 00000" 형태로 라벨을 만듭니다.
    let formattedArs = formatDisplayArsId(station.arsId)
    let arsLabel = (!formattedArs.isEmpty && formattedArs != "0") ? "ARS \(formattedArs)" : ""

    // 부가 설명 문자열에서 차로 축약어 등을 풀어서 조각 리스트로 분리합니다.
    let descriptionParts = station.routeDescription
        .components(separatedBy: "·")
        .map { part -> String in
            switch part.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "중", "중앙", "중앙차로": return "중앙차로"
            case "가", "가변", "가변차로": return "가변차로"
            default: return part.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        .filter { !$0.isEmpty }

    // 거리 숫자(미터)를 파싱해 1km 이상은 km, 미만은 m 단위로 포맷합니다.
    let distNum = Double(station.distance.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "m", with: ""))
    let meters = distNum.flatMap { Int($0) > 0 ? Int($0) : nil }
    let distanceLabel: String
    if let meters {
        if meters >= 1000 {
            distanceLabel = String(format: "%.1fkm", locale: Locale(identifier: "ko_KR"), Double(meters) / 1000.0)
        } else {
            distanceLabel = "\(meters)m"
        }
    } else {
        distanceLabel = ""
    }

    // 중복 항목을 방지하면서 메타데이터 조각(ARS, 차로 태그, 추가 설명, 거리)을 순서대로 모읍니다.
    var metadataParts: [String] = []
    // 비어 있지 않고 아직 추가되지 않은 메타데이터 문자열만 추가하는 내부 도우미입니다.
    func appendUnique(_ text: String) {
        if !text.isEmpty && !metadataParts.contains(text) {
            metadataParts.append(text)
        }
    }
    appendUnique(arsLabel)
    if !directionLabel.isEmpty && directionLabel != directionText {
        appendUnique(directionLabel)
    }
    descriptionParts.forEach(appendUnique)
    appendUnique(distanceLabel)

    // 제공처 키에 따라 짧은 지역 표기("서울", "인천", "경기")를 돌려주는 내부 도우미입니다.
    func shortRegionForProvider(_ key: String, fallbackRegion: String) -> String {
        switch key {
        case metroSeoul: return shortRegionName("서울")
        case metroIncheon: return shortRegionName("인천")
        case metroGyeonggi: return shortRegionName("경기")
        default: return shortRegionName(fallbackRegion)
        }
    }

    // 병합된 정류소라면 포함된 모든 제공처의 지역 라벨을 중복 없이 `·`로 연결합니다.
    let regionLabel: String
    if station.isMergedStation {
        var labels: [String] = []
        for source in station.providerSources {
            let label = shortRegionForProvider(metroProviderKey(source.apiSource, station.region), fallbackRegion: station.region)
            if !label.isEmpty && !labels.contains(label) {
                labels.append(label)
            }
        }
        regionLabel = labels.joined(separator: "·")
    } else {
        regionLabel = shortRegionForProvider(metroProviderKey(station.apiSource, station.region), fallbackRegion: station.region)
    }

    return StationListDisplay(
        name: baseName,
        regionLabel: regionLabel,
        metadata: metadataParts.joined(separator: " · "),
        directionText: directionText
    )
}

// MARK: - 정류소 지오메트리 병합 및 즐겨찾기 그룹 매칭 (Station Geometry Merge & Matching)

// 정류소 이름의 괄호 주석(예: "강남역(중)"의 "중")을 추출합니다.
nonisolated func extractStationDirection(_ name: String) -> String {
    (regexFirstCapture(annotationContentRegex, in: name) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
}

// 정류소 이름에서 괄호 주석과 여분의 공백을 제거한 비교용 순수 이름을 반환합니다.
nonisolated func cleanStationBaseName(_ name: String) -> String {
    let noAnnotations = regexReplace(stationAnnotationRegex, in: name, with: "")
    return regexReplace(transitWhitespaceRegex, in: noAnnotations, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
}

// 지역 정보와 버스 유형을 조합해 "간선버스(서울)" 등 지역 표기가 포함된 전체 유형 제목을 생성합니다.
nonisolated func getFullBusTypeTitle(_ displayType: String, region: String = "서울") -> String {
    var rawType = normalizeBusTypeName(displayType)
    // 경기 API 전용 분류 소스인 경우 "(경기)" 접미사를 붙여 바로 반환합니다.
    if region == GyeonggiRouteCategory.source {
        return rawType.hasPrefix("경기") ? rawType : "\(rawType)(경기)"
    }
    // 심야버스·한강버스는 지역과 무관하게 단일 명칭을 사용합니다.
    if rawType == "심야버스" || rawType == "한강버스" { return rawType }
    var targetRegion = region.trimmingCharacters(in: .whitespacesAndNewlines)

    // 광역·직행좌석 계열은 "광역버스"로 통일합니다.
    if ["광역급행버스", "직행좌석버스", "직행좌석", "광역버스"].contains(rawType) || rawType.hasPrefix("광역버스") {
        return "광역버스"
    }
    // 경기 지역에서 간선/지선 등으로 표기된 일반 시내 버스는 "일반버스"로 정규화합니다.
    if ["경기", "GGB"].contains(targetRegion) &&
        ["간선버스", "지선버스", "일반버스", "경기버스", "경기시내버스"].contains(rawType) {
        rawType = "일반버스"
    }
    // 이미 "(지역)" 형태가 완성되어 있다면 그대로 반환합니다.
    if rawType.contains("(") && rawType.hasSuffix(")") {
        return rawType
    }

    // 버스 유형 문자열 앞에 "서울 ", "인천 ", "경기 "가 붙어 있으면 분리해 지역 정보로 활용합니다.
    let prefixes: [(prefix: String, region: String)] = [
        ("서울 ", "서울"), ("인천 ", "인천"), ("경기 ", "경기")
    ]
    var matchedPrefix = false
    for item in prefixes {
        if rawType.hasPrefix(item.prefix) {
            targetRegion = item.region
            rawType = String(rawType.dropFirst(item.prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            matchedPrefix = true
            break
        }
    }
    // "시내 " 접두사가 붙은 경우 기본 지역을 경기로 보정합니다.
    if !matchedPrefix && rawType.hasPrefix("시내 ") {
        rawType = String(rawType.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        if targetRegion.isEmpty || targetRegion == "서울" {
            targetRegion = "경기"
        }
    }

    // 최종 지역명을 서울/인천/경기 중 하나로 정규화합니다.
    let normalizedRegion: String
    if targetRegion == "인천" {
        normalizedRegion = "인천"
    } else if targetRegion == "GGB" || targetRegion == "경기" {
        normalizedRegion = "경기"
    } else {
        normalizedRegion = "서울"
    }

    // 비어 있거나 지역 특유의 일반 명칭을 표준 버스 유형으로 맞춥니다.
    let baseType: String
    if rawType.isEmpty {
        baseType = normalizedRegion == "서울" ? "간선버스" : "일반버스"
    } else if normalizedRegion == "서울" && ["일반버스", "경기버스", "경기시내버스"].contains(rawType) {
        baseType = "간선버스"
    } else if normalizedRegion == "경기" && ["경기버스", "경기시내버스"].contains(rawType) {
        baseType = "일반버스"
    } else if ["광역급행버스", "직행좌석버스", "직행좌석", "광역버스"].contains(rawType) {
        baseType = "광역버스"
    } else {
        baseType = rawType
    }

    // 광역버스는 지역 표기 없이 반환하고, 그 외에는 "(지역)"을 붙여 완성합니다.
    if baseType == "광역버스" { return "광역버스" }
    if baseType.hasPrefix(normalizedRegion) { return baseType }
    return "\(baseType)(\(normalizedRegion))"
}

// 버스 유형 표시 제목을 생성하며, 지역 간 유형명이 충돌할 때만 지역 괄호를 붙입니다.
nonisolated func formatBusTypeTitle(displayType: String, region: String, hasConflictingTypes: Bool) -> String {
    let type = normalizeBusTypeName(displayType)
    let label = busTypeLabelBase(type)
    return (hasConflictingTypes && type == label) ? getFullBusTypeTitle(label, region: region) : label
}

// 노선 정류장 목록의 위경도 좌표를 순번대로 이어 전체 노선 운행 거리(km)를 계산합니다.
nonisolated func calculateStationRouteLengthKm(_ stations: [RouteStation]) -> Double? {
    let coords: [(lat: Double, lng: Double)] = stations
        .sorted { $0.order < $1.order }
        .compactMap { st in
            guard let lat = Double(st.gpsY), let lng = Double(st.gpsX) else { return nil }
            return (lat, lng)
        }
    return calculatePathLengthKm(coords)
}

// 정류소 이름에서 괄호·구분자 뒤 부가 표기를 떼어내고 첫 번째 핵심 정류소명만 소문자로 추출합니다.
nonisolated private func primaryStationName(_ name: String) -> String {
    let noBrackets = regexReplace(stationAnnotationRegex, in: name, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    let firstPart = noBrackets.components(separatedBy: CharacterSet(charactersIn: ".·/,")).first ?? ""
    return regexReplace(transitWhitespaceRegex, in: firstPart, with: "").lowercased()
}

// 파이프(`|`)로 연결된 정류소 ID에서 지역 접두사(`GGB`, `ICB`)를 제거한 8자리 이상 핵심 ID 토큰 배열을 뽑습니다.
nonisolated private func metroStationIdTokens(_ stationId: String) -> [String] {
    stationId
        .split(separator: "|")
        .map {
            String($0)
                .replacingOccurrences(of: "GGB", with: "")
                .replacingOccurrences(of: "ICB", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        .filter { $0.count >= 8 }
}

// 9자리 표준 정류소 ID의 앞 3자리 번호 대역으로 관할 지역(서울·인천·경기)을 판별합니다.
nonisolated private func metroStationJurisdiction(_ token: String) -> String? {
    // 9자리 숫자가 아니면 관할 지역을 특정할 수 없습니다.
    guard token.count == 9, token.allSatisfy(\.isNumber), let prefix3 = Int(token.prefix(3)) else {
        return nil
    }
    if (100...129).contains(prefix3) { return metroSeoul }
    if (161...169).contains(prefix3) || prefix3 == 249 { return metroIncheon }
    if (200...248).contains(prefix3) { return metroGyeonggi }
    return nil
}

// 서울/경기 경계 등에서 실제로 같은 정류소지만 ID 체계가 두 개로 나뉜 특수 묶음 정의
nonisolated private let linkedMetroStationGroups: [Set<String>] = [
    ["117900181", "117000321"]
]

// 정류소 ID가 특수 연계 정류소 묶음(`linkedMetroStationGroups`)에 속해 있으면 해당 묶음의 인덱스를 반환합니다.
nonisolated func linkedMetroStationClusterIndex(_ stationId: String) -> Int? {
    let tokens = metroStationIdTokens(stationId)
    guard !tokens.isEmpty else { return nil }
    return linkedMetroStationGroups.firstIndex { cluster in
        tokens.contains { cluster.contains($0) }
    }
}

// 특수 연계 묶음에 속한 정류소에서 아직 병합되지 않고 빠진 짝꿍 ID가 남아 있는지 검사합니다.
nonisolated func hasMissingLinkedStationMember(_ station: StationSearchResult) -> Bool {
    guard let clusterIdx = linkedMetroStationClusterIndex(station.stationId) else { return false }
    let expectedIds = linkedMetroStationGroups[clusterIdx]
    let presentIds = Set(station.providerSources.flatMap { metroStationIdTokens($0.stationId) })
    return expectedIds.contains { !presentIds.contains($0) }
}

// 승강장 위치나 차로 성격을 나타내는 정류소 주석 태그 집합입니다.
nonisolated private let stationPlatformTypeTags: Set<String> = [
    "중", "중앙", "중앙차로", "마을", "가변", "가변차로", "시외", "공항", "전철", "지하철"
]

// 중앙차로/가변차로, 상행/하행, 출구 번호 등 반대편 승강장 오병합을 막기 위한 방면 충돌 검사입니다.
nonisolated private func hasConflictingDirection(_ dirA: String, _ dirB: String) -> Bool {
    let a = regexReplace(transitWhitespaceRegex, in: dirA, with: "")
    let b = regexReplace(transitWhitespaceRegex, in: dirB, with: "")
    // 둘 중 하나가 비었거나 완전히 같으면 충돌하지 않은 것으로 봅니다.
    if a.isEmpty || b.isEmpty || a == b { return false }
    // 서로 다른 승강장 차로/성격 태그(예: 중앙 vs 가변)가 부딪히면 다른 정류장으로 판단합니다.
    if stationPlatformTypeTags.contains(a) && stationPlatformTypeTags.contains(b) {
        return true
    }
    // 상행/하행, 내선/외선, 동/서 등 명백히 반대 방향을 뜻하는 쌍이면 충돌로 판정합니다.
    let oppositePairs: [(String, String)] = [
        ("상행", "하행"), ("내선", "외선"), ("상선", "하선"), ("정방향", "역방향"),
        ("동", "서"), ("남", "북"), ("동측", "서측"), ("남측", "북측"),
        ("동부", "서부"), ("남부", "북부"), ("동행", "서행"), ("남행", "북행"),
        ("상", "하"), ("시내", "시외"), ("상행방면", "하행방면")
    ]
    if oppositePairs.contains(where: { (a == $0.0 && b == $0.1) || (a == $0.1 && b == $0.0) }) {
        return true
    }
    // 지하철 출구 번호가 서로 다르면 길 건너 정류소일 가능성이 높으므로 충돌로 판정합니다.
    if let exitA = regexFirstCapture(exitNumberRegex, in: a),
       let exitB = regexFirstCapture(exitNumberRegex, in: b),
       exitA != exitB {
        return true
    }
    // 둘 다 "~방면" 또는 "~방향"인데 목적지가 서로 포함 관계도 없이 다르면 충돌로 봅니다.
    let isWayA = a.hasSuffix("방면") || a.hasSuffix("방향")
    let isWayB = b.hasSuffix("방면") || b.hasSuffix("방향")
    if isWayA && isWayB {
        let targetA = String(a.dropLast(2))
        let targetB = String(b.dropLast(2))
        if !targetA.isEmpty && !targetB.isEmpty &&
            targetA != targetB && !targetA.contains(targetB) && !targetB.contains(targetA) {
            return true
        }
    }
    return false
}

// 두 수도권 정류소 후보가 물리적으로 같은 정류소인지 판별하고 매칭 점수(추정 거리 m, 불일치 시 nil)를 계산합니다.
nonisolated private func metroMatchScore(_ a: StationSearchResult, _ b: StationSearchResult) -> Double? {
    // 괄호와 공백을 뺀 정류소 이름과 핵심 이름을 비교해 이름 일치 수준을 계산합니다.
    let nameA = cleanStationBaseName(a.stationName).lowercased()
    let nameB = cleanStationBaseName(b.stationName).lowercased()
    let primaryA = primaryStationName(a.stationName)
    let primaryB = primaryStationName(b.stationName)
    let sameName = !nameA.isEmpty && nameA == nameB
    let samePrimaryName = !sameName && primaryA.count >= 2 && primaryA == primaryB
    let containedName = !sameName && !samePrimaryName && nameA.count >= 2 && nameB.count >= 2 &&
        (nameA.contains(nameB) || nameB.contains(nameA))

    // 두 정류소에 유효한 GPS 좌표가 모두 있으면 실제 거리(미터)를 계산합니다.
    let aHasCoords = a.getValidLat() != 0.0 && a.getValidLng() != 0.0
    let bHasCoords = b.getValidLat() != 0.0 && b.getValidLng() != 0.0
    let distance: Double? = (aHasCoords && bHasCoords)
        ? haversineMeters(lat1: a.getValidLat(), lng1: a.getValidLng(), lat2: b.getValidLat(), lng2: b.getValidLng())
        : nil

    // 1단계: 동일한 표준 정류소 ID 토큰을 공유하고 거리가 500m 이내면 같은 정류소로 봅니다.
    let idTokensA = metroStationIdTokens(a.stationId)
    let idTokensB = metroStationIdTokens(b.stationId)
    if idTokensA.contains(where: { idTokensB.contains($0) }) && (distance == nil || (distance ?? 0) <= 500.0) {
        return distance ?? 0.0
    }

    // 2단계: 특수 연계 ID 묶음에 함께 속해 있고 거리가 500m 이내면 같은 정류소로 봅니다.
    let clusterA = linkedMetroStationClusterIndex(a.stationId)
    let clusterB = linkedMetroStationClusterIndex(b.stationId)
    if let clusterA, clusterA == clusterB, (distance == nil || (distance ?? 0) <= 500.0) {
        return distance ?? 0.0
    }

    // 3단계: ID가 다른데 관할 지역(예: 서울 vs 서울)이 겹치면 서로 다른 정류소이므로 병합하지 않습니다.
    let jurisdictionsA = Set(idTokensA.compactMap(metroStationJurisdiction))
    let jurisdictionsB = Set(idTokensB.compactMap(metroStationJurisdiction))
    if jurisdictionsA.contains(where: { jurisdictionsB.contains($0) }) {
        return nil
    }

    // 4단계: ARS 번호가 겹치고 이름이나 80m 이내 거리가 맞으면 같은 정류소로 인정합니다.
    let arsA = Array(Set(metroArsNumbers(a.arsId).compactMap { let k = arsCanonicalKey($0); return k.isEmpty ? nil : k }))
    let arsB = Array(Set(metroArsNumbers(b.arsId).compactMap { let k = arsCanonicalKey($0); return k.isEmpty ? nil : k }))
    let arsOverlap = !arsA.isEmpty && !arsB.isEmpty && arsA.contains { arsB.contains($0) }
    if arsOverlap {
        if sameName || samePrimaryName || containedName || (distance != nil && (distance ?? 999) <= 80.0) {
            return distance ?? 0.0
        }
    }

    // 같은 자치구/지역 ARS 체계인데 번호가 서로 다르면 다른 정류소로 판정해 배제합니다.
    let sameSystemArsConflict = !arsA.isEmpty && !arsB.isEmpty && !arsOverlap && arsA.contains { s in
        arsB.contains { e in s.count == 5 && e.count == 5 && s.prefix(2) == e.prefix(2) }
    }
    if sameSystemArsConflict { return nil }

    // 괄호 방면 표기가 반대 방향(상행/하행 등)으로 충돌하면 병합하지 않습니다.
    if hasConflictingDirection(extractStationDirection(a.stationName), extractStationDirection(b.stationName)) {
        return nil
    }

    // 5단계: 이름 일치도와 GPS 거리(완전 일치 50m 이하, 부분 일치 35m 이하)로 최종 판정합니다.
    guard let distance else { return nil }
    if sameName && distance <= 50.0 { return distance }
    if (samePrimaryName || containedName) && distance <= 35.0 { return distance }
    return nil
}

// 수도권 통합 검색/주변 정류소 결과에서 서울·인천·경기 API에 중복 등록된 물리적 동일 정류소를 병합합니다.
nonisolated func mergeMetroStations(
    _ stations: [StationSearchResult],
    keepFirstLocation: Bool = false
) -> [StationSearchResult] {
    guard !stations.isEmpty else { return [] }
    var groups: [[StationSearchResult]] = []

    // 각 정류소를 기존 그룹들과 비교해 가장 매칭 점수가 좋은(가까운) 그룹에 합칩니다.
    for station in stations {
        let provider = metroProviderKey(station.apiSource, station.region)
        let stationCluster = linkedMetroStationClusterIndex(station.stationId)
        var bestGroupIdx: Int?
        var bestScore = Double.greatestFiniteMagnitude

        if !provider.isEmpty {
            for (idx, group) in groups.enumerated() {
                // 같은 지역 제공처의 서로 다른 정류소 ID는 원칙적으로 한 그룹에 합치지 않습니다.
                let sameProviderExists = group.contains { existing in
                    existing.providerSources.contains { exSrc in
                        let exKey = metroProviderKey(exSrc.apiSource, existing.region)
                        return !exKey.isEmpty && station.providerSources.contains { stSrc in
                            let stKey = metroProviderKey(stSrc.apiSource, station.region)
                            return exKey == stKey && exSrc.stationId != stSrc.stationId
                        }
                    }
                }
                // 단, 특수 연계 묶음에 속하는 짝꿍 정류소라면 예외적으로 병합을 허용합니다.
                let sameLinkedCluster = stationCluster != nil &&
                    group.contains { linkedMetroStationClusterIndex($0.stationId) == stationCluster } &&
                    group.allSatisfy { !(metroProviderKey($0.apiSource, $0.region) == provider && $0.stationId == station.stationId) }

                if sameProviderExists && !sameLinkedCluster { continue }

                if let score = group.compactMap({ metroMatchScore(station, $0) }).min(), score < bestScore {
                    bestScore = score
                    bestGroupIdx = idx
                }
            }
        }
        // 적합한 기존 그룹이 있으면 합치고, 없으면 새 그룹을 만듭니다.
        if let bestGroupIdx {
            groups[bestGroupIdx].append(station)
        } else {
            groups.append([station])
        }
    }

    // 그룹별로 묶인 정류소들을 하나의 대표 `StationSearchResult`로 정리합니다.
    return groups.map { group in
        let isLinkedClusterGroup = group.contains { linkedMetroStationClusterIndex($0.stationId) != nil } &&
            Set(group.map(\.stationId)).count > 1
        // 특수 연계 그룹은 7로 시작하는 경계 ARS를 뒤로 보내고 지역 제공처 순서대로 정렬합니다.
        let orderedGroup: [StationSearchResult]
        if isLinkedClusterGroup {
            orderedGroup = group.sorted { lhs, rhs in
                let lSeven = formatDisplayArsId(lhs.arsId).hasPrefix("7") ? 1 : 0
                let rSeven = formatDisplayArsId(rhs.arsId).hasPrefix("7") ? 1 : 0
                if lSeven != rSeven { return lSeven < rSeven }
                return metroProviderSortOrder(metroProviderKey(lhs.apiSource, lhs.region)) <
                    metroProviderSortOrder(metroProviderKey(rhs.apiSource, rhs.region))
            }
        } else {
            orderedGroup = group
        }

        // 그룹 내 모든 정류소의 제공처 정보(StationSource)를 중복 없이 모읍니다.
        var seenSourceKeys: Set<String> = []
        var providerSources: [StationSource] = []
        for item in orderedGroup {
            for src in item.providerSources {
                let key = metroProviderKey(src.apiSource, item.region)
                let pairKey = "\(key)|\(src.stationId)"
                if seenSourceKeys.insert(pairKey).inserted {
                    providerSources.append(StationSource(
                        apiSource: key,
                        stationId: src.stationId,
                        arsId: metroArsNumbers(src.arsId).joined(separator: " · ")
                    ))
                }
            }
        }

        // 그룹에 정류소가 1개뿐이라면 ARS와 apiSource만 깔끔히 다듬어 반환합니다.
        if orderedGroup.count == 1, let single = orderedGroup.first {
            let key = metroProviderKey(single.apiSource, single.region)
            let normalizedArs = formatDisplayArsId(single.arsId)
            return single.copy(
                arsId: normalizedArs.isEmpty ? single.arsId : normalizedArs,
                apiSource: key.isEmpty ? single.apiSource : key,
                sources: providerSources
            )
        }

        // 여러 지역이 병합된 경우 대표 정류소, 좌표, 방면 포함 이름, ARS, 설명을 조합해 하나로 합칩니다.
        let locationOrder = keepFirstLocation ? group : orderedGroup
        let representative = locationOrder.first { $0.getValidLat() != 0.0 && $0.getValidLng() != 0.0 } ?? locationOrder[0]
        let centerLaneTags: Set<String> = ["중", "중앙", "중앙차로"]
        let coordSource: StationSearchResult
        if keepFirstLocation {
            coordSource = representative
        } else {
            coordSource = orderedGroup.first {
                $0.getValidLat() != 0.0 && $0.getValidLng() != 0.0 &&
                centerLaneTags.contains(extractStationDirection($0.stationName))
            } ?? representative
        }
        let directionName = orderedGroup.map(\.stationName).first { !extractStationDirection($0).isEmpty }
        let linkedSpecificName: String? = isLinkedClusterGroup
            ? orderedGroup.map { $0.stationName.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.max(by: { $0.count < $1.count })
            : nil
        let mergedDisplayArs = formatDisplayArsId(orderedGroup.map(\.arsId).joined(separator: " · "))
        let mergedDescription = orderedGroup.first { !$0.routeDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }?.routeDescription ?? ""
        return representative.copy(
            arsId: mergedDisplayArs.isEmpty ? representative.arsId : mergedDisplayArs,
            stationName: keepFirstLocation ? representative.stationName : (directionName ?? linkedSpecificName ?? representative.stationName),
            gpsX: coordSource.gpsX,
            gpsY: coordSource.gpsY,
            apiSource: metroProviderKey(representative.apiSource, representative.region),
            routeDescription: mergedDescription,
            sources: providerSources
        )
    }
}

// 검색 결과 목록 내 중복 정류소 ID/ARS/근접 좌표를 하나로 합칩니다.
nonisolated func mergeStationSearchResults(_ stations: [StationSearchResult]) -> [StationSearchResult] {
    guard !stations.isEmpty else { return [] }
    var merged: [StationSearchResult] = []

    // 검색 결과를 하나씩 돌며 이미 모인 목록에 같은 정류소가 있는지 찾습니다.
    for st in stations {
        let lat = st.getValidLat()
        let lng = st.getValidLng()
        let stDir = extractStationDirection(st.stationName)
        let stArsList = st.arsId
            .components(separatedBy: CharacterSet(charactersIn: "·,/"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "0" && $0 != "00000" && $0 != "-" }
        let stIds = st.stationId
            .split(separator: "|")
            .map {
                String($0)
                    .replacingOccurrences(of: "GGB", with: "")
                    .replacingOccurrences(of: "ICB", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }

        // 기존 목록에서 ID·ARS·(30m 이내+동일 이름) 조건을 만족하는 정류소 인덱스를 찾습니다.
        let matchIndex = merged.firstIndex { existing in
            let exDir = extractStationDirection(existing.stationName)
            // 방면 주석이 둘 다 있고 서로 다르면 다른 정류소로 봅니다.
            if !stDir.isEmpty && !exDir.isEmpty && stDir != exDir {
                return false
            }
            let exArsList = existing.arsId
                .components(separatedBy: CharacterSet(charactersIn: "·,/"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0 != "0" && $0 != "00000" && $0 != "-" }
            let exIds = existing.stationId
                .split(separator: "|")
                .map {
                    String($0)
                        .replacingOccurrences(of: "GGB", with: "")
                        .replacingOccurrences(of: "ICB", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                .filter { !$0.isEmpty }

            let isIdMatch = stIds.contains { $0.count >= 8 && exIds.contains($0) }
            let arsOverlap = !stArsList.isEmpty && !exArsList.isEmpty && stArsList.contains { exArsList.contains($0) }
            // 같은 자치구/체계 ARS 번호인데 숫자가 다르면 병합하지 않습니다.
            let isSameSystemArsConflict = !stArsList.isEmpty && !exArsList.isEmpty && !arsOverlap && stArsList.contains { s in
                exArsList.contains { e in s.count == e.count && s.prefix(2) == e.prefix(2) }
            }
            if isSameSystemArsConflict { return false }

            // 좌표가 모두 있을 때 30m 미만이고 기본 이름이 같으면 동일 정류소로 봅니다.
            let isDistanceAndNameMatch: Bool
            if lat != 0.0 && lng != 0.0 && existing.getValidLat() != 0.0 && existing.getValidLng() != 0.0 {
                let d = haversineMeters(lat1: lat, lng1: lng, lat2: existing.getValidLat(), lng2: existing.getValidLng())
                isDistanceAndNameMatch = d < 30.0 && cleanStationBaseName(st.stationName) == cleanStationBaseName(existing.stationName)
            } else {
                isDistanceAndNameMatch = false
            }
            return isIdMatch || arsOverlap || isDistanceAndNameMatch
        }

        // 일치하는 정류소가 있으면 ARS, 이름, 좌표, 지역, ID를 합쳐 갱신합니다.
        if let matchIndex {
            let existing = merged[matchIndex]
            var allArs: [String] = []
            for item in (existing.arsId.components(separatedBy: CharacterSet(charactersIn: "·,/")) + st.arsId.components(separatedBy: CharacterSet(charactersIn: "·,/"))) {
                let t = item.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty && t != "0" && t != "00000" && t != "-" && !allArs.contains(t) {
                    allArs.append(t)
                }
            }
            let mergedArs = !allArs.isEmpty ? allArs.joined(separator: " · ") : (existing.arsId.isEmpty ? st.arsId : existing.arsId)

            // 방면/방향 정보가 들어 있거나 더 상세한 이름을 우선 채택합니다.
            let chosenName: String
            if st.stationName.contains("방향") || st.stationName.contains("방면") {
                chosenName = st.stationName
            } else if existing.stationName.contains("방향") || existing.stationName.contains("방면") {
                chosenName = existing.stationName
            } else if st.stationName.count > existing.stationName.count && st.stationName.contains("(") {
                chosenName = st.stationName
            } else {
                chosenName = existing.stationName
            }

            let chosenX = (!existing.gpsX.isEmpty && existing.gpsX != "0") ? existing.gpsX : st.gpsX
            let chosenY = (!existing.gpsY.isEmpty && existing.gpsY != "0") ? existing.gpsY : st.gpsY
            let isGyeonggi = existing.region == "경기" || st.region == "경기" ||
                existing.stationId.hasPrefix("GGB") || st.stationId.hasPrefix("GGB") ||
                (existing.stationId.count >= 9 && existing.stationId.hasPrefix("2")) ||
                (st.stationId.count >= 9 && st.stationId.hasPrefix("2"))

            let chosenRegion: String
            if isGyeonggi {
                chosenRegion = "경기"
            } else if existing.region == "인천" || st.region == "인천" {
                chosenRegion = "인천"
            } else if existing.region == "서울" || st.region == "서울" {
                chosenRegion = "서울"
            } else {
                chosenRegion = existing.region.isEmpty ? st.region : existing.region
            }

            let chosenStationId: String
            if !existing.stationId.isEmpty && !st.stationId.isEmpty && existing.stationId != st.stationId {
                chosenStationId = "\(existing.stationId)|\(st.stationId)"
            } else if !existing.stationId.isEmpty {
                chosenStationId = existing.stationId
            } else {
                chosenStationId = st.stationId
            }

            merged[matchIndex] = existing.copy(
                stationId: chosenStationId,
                arsId: mergedArs,
                stationName: chosenName,
                region: chosenRegion,
                gpsX: chosenX,
                gpsY: chosenY,
                cityCode: existing.cityCode.isEmpty ? st.cityCode : existing.cityCode
            )
        } else {
            // 처음 등장한 정류소라면 ARS 포맷과 경기 지역 여부를 정리한 뒤 결과에 추가합니다.
            var cleanArsList: [String] = []
            for item in st.arsId.components(separatedBy: CharacterSet(charactersIn: "·,/")) {
                let t = item.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty && t != "0" && t != "00000" && t != "-" && !cleanArsList.contains(t) {
                    cleanArsList.append(t)
                }
            }
            let cleanArs = cleanArsList.joined(separator: " · ")
            let isGyeonggi = st.region == "경기" || st.stationId.hasPrefix("GGB") || (st.stationId.count >= 9 && st.stationId.hasPrefix("2"))
            merged.append(st.copy(
                arsId: cleanArs.isEmpty ? st.arsId : cleanArs,
                region: isGyeonggi ? "경기" : st.region
            ))
        }
    }
    return merged
}

// Union-Find 알고리즘으로 ID/ARS 표기가 일부 다른 같은 정류소 즐겨찾기들을 하나의 그룹 키로 묶습니다.
// - Returns: `즐겨찾기 id -> 정류소 그룹 키`
nonisolated func mergedStationGroupKeys(_ list: [FavoriteBus]) -> [String: String] {
    var parent = Array(0..<list.count)
    // 경로 압축(Path Compression)을 적용해 최상위 대표 그룹 인덱스를 찾는 내부 함수입니다.
    func find(_ x: Int) -> Int {
        var x = x
        while parent[x] != x {
            parent[x] = parent[parent[x]]
            x = parent[x]
        }
        return x
    }
    var owner: [String: Int] = [:]
    // 동일한 정류소 연결 토큰(ID 또는 ARS)을 공유하는 즐겨찾기들을 하나의 집합으로 합칩니다.
    for (i, fav) in list.enumerated() {
        for token in fav.stationLinkTokens {
            if let j = owner[token] {
                let a = find(i)
                let b = find(j)
                if a != b { parent[max(a, b)] = min(a, b) }
            } else {
                owner[token] = i
            }
        }
    }
    // 각 즐겨찾기 항목 ID를 대표 정류소의 그룹 키에 매핑해 반환합니다.
    var result: [String: String] = [:]
    for (i, fav) in list.enumerated() {
        result[fav.id] = list[find(i)].stationGroupKey
    }
    return result
}
