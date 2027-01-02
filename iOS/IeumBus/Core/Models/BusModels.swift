import Foundation
import Observation
import SwiftUI
import WidgetKit

// MARK: - 즐겨찾기 및 검색/도착 모델 (Favorite, Station & Arrival Models)

// 사용자가 즐겨찾기에 등록한 특정 정류소의 버스 노선 항목입니다.
nonisolated struct FavoriteBus: Identifiable, Codable, Hashable, Sendable {
    // MARK: 프로퍼티

    // 즐겨찾기 항목을 구분하기 위한 고유 식별자(UUID 문자열)입니다.
    let id: String
    // 버스를 타는 정류소의 이름입니다. (예: "강남역")
    let stationName: String
    // 정류소 표지판에 적힌 5자리 정류소 번호(ARS ID)입니다.
    let stationArsId: String
    // 버스 노선을 시스템에서 구분하기 위한 고유 ID입니다.
    let busRouteId: String
    // 실제 버스 앞면에 표시되는 노선 번호입니다. (예: "140", "M4101")
    let busNumber: String
    // 버스가 향하는 종점이나 방면 이름입니다.
    let destination: String
    // 버스 종류(간선, 지선, 광역 등)를 나타내는 문자열입니다.
    let busType: String
    // 이 정류소 다음에 버스가 도착할 다음 정류소 이름입니다.
    let nextStationName: String
    // API에서 내려준 원본 노선 유형 코드 또는 이름입니다.
    let routeType: String
    // 정류소와 노선이 속한 지역 이름입니다. (예: "서울", "경기", "인천")
    let region: String
    // 버스 회사/공공 API에서 내부적으로 쓰는 정류소 고유 ID입니다.
    let stationId: String
    // 데이터를 가져온 API 출처 이름입니다. (예: "SEOUL", "GBIS", "INCHEON")
    let apiSource: String
    // 국토교통부 TAGOS 등에서 사용하는 도시 구분 코드입니다.
    let cityCode: String

    // MARK: 초기화 및 디코딩

    // 새 즐겨찾기 버스 항목을 만들 때 각 정보를 초기화합니다.
    init(
        id: String = UUID().uuidString,
        stationName: String,
        stationArsId: String,
        busRouteId: String,
        busNumber: String,
        destination: String,
        busType: String,
        nextStationName: String = "",
        routeType: String = "",
        region: String = "서울",
        stationId: String = "",
        apiSource: String = "",
        cityCode: String = ""
    ) {
        self.id = id
        self.stationName = stationName
        self.stationArsId = stationArsId
        self.busRouteId = busRouteId
        self.busNumber = busNumber
        self.destination = destination
        self.busType = busType
        self.nextStationName = nextStationName
        self.routeType = routeType
        self.region = region
        self.stationId = stationId
        self.apiSource = apiSource
        self.cityCode = cityCode
    }

    // JSON 데이터를 저장하거나 불러올 때 사용할 키 이름 목록입니다.
    enum CodingKeys: String, CodingKey {
        // 기본 식별 정보 및 정류소·노선 핵심 필드 키입니다.
        case id, stationName, stationArsId, busRouteId, busNumber
        // 방면, 버스 종류, 다음 정류소, 노선 유형, 지역 필드 키입니다.
        case destination, busType, nextStationName, routeType, region
        // 내부 정류소 ID, API 출처, 도시 코드 필드 키입니다.
        case stationId, apiSource, cityCode
    }

    // 저장된 JSON 데이터에서 즐겨찾기 항목을 복원합니다. (과거 버전 데이터에 누락된 필드가 있어도 안전하게 기본값으로 채웁니다.)
    init(from decoder: Decoder) throws {
        // 디코딩 컨테이너를 엽니다.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // id가 없으면 새 UUID를 발급합니다.
        self.id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        self.stationName = try c.decode(String.self, forKey: .stationName)
        self.stationArsId = (try? c.decode(String.self, forKey: .stationArsId)) ?? ""
        self.busRouteId = try c.decode(String.self, forKey: .busRouteId)
        self.busNumber = try c.decode(String.self, forKey: .busNumber)
        self.destination = (try? c.decode(String.self, forKey: .destination)) ?? ""
        self.busType = (try? c.decode(String.self, forKey: .busType)) ?? ""
        self.nextStationName = (try? c.decode(String.self, forKey: .nextStationName)) ?? ""
        self.routeType = (try? c.decode(String.self, forKey: .routeType)) ?? ""
        // 지역 값이 비어 있거나 없으면 기본값인 "서울"로 설정합니다.
        let decodedRegion = (try? c.decode(String.self, forKey: .region)) ?? "서울"
        self.region = decodedRegion.isEmpty ? "서울" : decodedRegion
        self.stationId = (try? c.decode(String.self, forKey: .stationId)) ?? ""
        let decodedSource = (try? c.decode(String.self, forKey: .apiSource)) ?? ""
        self.apiSource = decodedSource
        self.cityCode = (try? c.decode(String.self, forKey: .cityCode)) ?? ""
    }

    // MARK: 식별 및 그룹화 계산 프로퍼티

    // 중복 즐겨찾기 추가를 방지하기 위한 정류소+노선+방면 고유 키입니다.
    var identityKey: String {
        [
            stationId.trimmingCharacters(in: .whitespacesAndNewlines),
            stationArsId.trimmingCharacters(in: .whitespacesAndNewlines),
            busRouteId.trimmingCharacters(in: .whitespacesAndNewlines),
            destination.trimmingCharacters(in: .whitespacesAndNewlines),
            nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)
        ].joined(separator: "|")
    }

    // 노선 색상 조회 시 경기(GBIS)·인천·서울 지역 구분을 정규화해 반환합니다.
    var colorRegion: String {
        let cleanSource = apiSource.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRegion = region.trimmingCharacters(in: .whitespacesAndNewlines)
        // 경기 버스 출처이거나 지역명이 경기 계열이면 경기 표준 출처 문자열을 반환합니다.
        if cleanSource == GyeonggiRouteCategory.source || ["경기", "GGB", "GBIS"].contains(cleanRegion) {
            return GyeonggiRouteCategory.source
        }
        // 인천 버스 출처이거나 지역명이 인천 계열이면 "인천"을 반환합니다.
        if cleanSource.caseInsensitiveCompare("INCHEON") == .orderedSame ||
            ["인천", "INCHEON"].contains(cleanRegion) {
            return "인천"
        }
        // 그 외에는 지역명(비어 있으면 API 출처)을 그대로 반환합니다.
        return cleanRegion.isEmpty ? cleanSource : cleanRegion
    }

    // 수도권 통합 정류소 그룹화를 위한 권역 식별자를 반환합니다.
    var stationScope: String {
        // 서울·경기·인천 관련 지역이나 출처, 접두어를 가진 경우 모두 "수도권"으로 묶습니다.
        if ["서울", "경기", "인천", "GGB", "ICB"].contains(region) ||
            ["SEOUL", "GBIS", "INCHEON"].contains(apiSource) ||
            stationId.hasPrefix("GGB") || stationId.hasPrefix("ICB") ||
            busRouteId.hasPrefix("GGB") || busRouteId.hasPrefix("ICB") {
            return "수도권"
        }
        return region.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // 정류소 ID·ARS 번호 등 같은 정류소임을 나타내는 식별 토큰 목록입니다. (하나라도 겹치면 같은 정류소 카드로 병합합니다.)
    var stationLinkTokens: [String] {
        let scope = stationScope
        var tokens: [String] = []
        // 수도권 통합 정류소 묶음(클러스터)에 속한다면 해당 클러스터 번호를 토큰으로 추가합니다.
        if scope == "수도권", let clusterIdx = linkedMetroStationClusterIndex(stationId) {
            tokens.append("cluster|\(scope)|\(clusterIdx)")
        }
        // 파이프(|)로 이어진 정류소 ID들을 각각 분리해 접두어(GGB, ICB)를 제거한 뒤 토큰으로 넣습니다.
        for raw in stationId.split(separator: "|") {
            let t = String(raw)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "GGB", with: "")
                .replacingOccurrences(of: "ICB", with: "")
            // 5자리 이상의 유효한 정류소 ID만 연결 토큰으로 인정합니다.
            if t.count >= 5 && t != "0" {
                tokens.append("sid|\(scope)|\(t)")
            }
        }
        // 정류소 기본 이름에서 공백을 제거해 ARS 번호와 조합한 보조 토큰을 만듭니다.
        let cleanName = cleanStationBaseName(stationName).replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
        for ars in arsIds(stationArsId) {
            tokens.append("ars|\(scope)|\(ars)|\(cleanName)")
        }
        return tokens
    }

    // 동일 정류소 즐겨찾기들을 하나의 정류소 카드로 묶기 위한 대표 그룹 키입니다.
    var stationGroupKey: String {
        let scope = stationScope

        // 1순위: 수도권 연계 정류소 클러스터 인덱스가 있으면 클러스터 키를 사용합니다.
        if scope == "수도권", let clusterIdx = linkedMetroStationClusterIndex(stationId) {
            return "cluster|\(scope)|\(clusterIdx)"
        }

        // 2순위: 8자리 이상 숫자로 된 표준 정류소 ID가 있으면 가장 앞선 번호로 묶습니다.
        let stdIds = stationId
            .split(separator: "|")
            .map {
                String($0)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "GGB", with: "")
                    .replacingOccurrences(of: "ICB", with: "")
            }
            .filter { $0.count >= 8 && $0.allSatisfy(\.isNumber) }
            .sorted()
        if let firstStd = stdIds.first {
            return "stid|\(scope)|\(firstStd)"
        }

        // 3순위: ARS 번호와 정제된 정류소 이름을 조합해 그룹 키로 사용합니다.
        let parsedArs = arsIds(stationArsId)
        let cleanName = cleanStationBaseName(stationName).replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
        if let firstArs = parsedArs.first, !cleanName.isEmpty {
            return "ars|\(scope)|\(firstArs)|\(cleanName)"
        }
        // 4순위: 위 기준이 모두 없을 때는 원본 stationId, ARS 번호, 이름, 고유 id 순서로 대체 키를 만듭니다.
        let fallbackStation = !stationId.trimmingCharacters(in: .whitespaces).isEmpty
            ? stationId.trimmingCharacters(in: .whitespaces)
            : (parsedArs.first ?? (!cleanName.isEmpty ? cleanName : id))
        return "id|\(scope)|\(fallbackStation)"
    }
}

// 통합 정류소 검색 결과에서 병합된 개별 API 출처 정보입니다.
nonisolated struct StationSource: Codable, Hashable, Sendable {
    // 데이터를 제공한 API 출처 이름입니다. (예: "SEOUL", "GBIS", "INCHEON")
    let apiSource: String
    // 해당 API에서 사용하는 정류소 고유 ID입니다.
    let stationId: String
    // 해당 API에서 사용하는 정류소 ARS 번호입니다.
    let arsId: String
}

// 정류소 또는 노선 검색 결과 1건을 표현하는 통합 모델입니다.
nonisolated struct StationSearchResult: Identifiable, Codable, Hashable, Sendable {
    // MARK: 프로퍼티

    // 정류소(또는 노선 검색 결과의 경우 노선) 고유 ID입니다.
    let stationId: String
    // 정류소 표지판에 표시되는 ARS 번호입니다.
    let arsId: String
    // 정류소 이름(또는 노선 검색 시 노선 번호)입니다.
    let stationName: String
    // 현재 위치로부터의 거리(또는 노선 유형 요약 텍스트)입니다.
    let distance: String
    // 지역 구분 문자열입니다. (예: "서울", "인천", "경기")
    let region: String
    // 정류소의 경도(X 좌표) 문자열입니다.
    let gpsX: String
    // 정류소의 위도(Y 좌표) 문자열입니다.
    let gpsY: String
    // 노선 검색 결과일 때 버스 유형을 담는 문자열입니다.
    let routeType: String
    // 도시 코드 문자열입니다.
    let cityCode: String
    // 데이터를 내려준 API 출처 문자열입니다.
    let apiSource: String
    // 노선의 기·종점이나 경유 설명 텍스트입니다.
    let routeDescription: String
    // 같은 위치의 정류소가 여러 지역 API에서 함께 검색되어 합쳐졌을 때 원본 출처 목록입니다.
    let sources: [StationSource]?

    // MARK: 초기화

    // 정류소/노선 검색 결과 모델을 초기화합니다.
    init(
        stationId: String,
        arsId: String,
        stationName: String,
        distance: String,
        region: String,
        gpsX: String,
        gpsY: String,
        routeType: String = "",
        cityCode: String = "",
        apiSource: String = "",
        routeDescription: String = "",
        sources: [StationSource]? = nil
    ) {
        self.stationId = stationId
        self.arsId = arsId
        self.stationName = stationName
        self.distance = distance
        self.region = region
        self.gpsX = gpsX
        self.gpsY = gpsY
        self.routeType = routeType
        self.cityCode = cityCode
        self.apiSource = apiSource
        self.routeDescription = routeDescription
        self.sources = sources
    }

    // MARK: 계산 프로퍼티 및 변환 메서드

    // SwiftUI 목록에서 각 검색 결과를 구분하는 고유 식별자입니다.
    var id: String {
        [region, stationId, arsId, stationName].joined(separator: "|")
    }

    // 병합된 출처 목록이 있으면 반환하고, 단일 출처면 현재 정류소 정보로 1개짜리 배열을 만들어 반환합니다.
    var providerSources: [StationSource] {
        if let sources, !sources.isEmpty { return sources }
        return [StationSource(apiSource: apiSource, stationId: stationId, arsId: arsId)]
    }

    // 2개 이상의 API 출처가 하나로 합쳐진 정류소인지 여부를 반환합니다.
    var isMergedStation: Bool {
        (sources?.count ?? 0) > 1
    }

    // 다중 제공처가 병합된 정류소에서 특정 API 제공처(`providerKey`) 기준 정류소 모델로 분리합니다.
    func forProvider(_ providerKey: String?) -> StationSearchResult {
        // 병합된 정류소가 아니거나 제공처 키가 없으면 자기 자신을 그대로 반환합니다.
        guard isMergedStation, let providerKey else { return self }
        // 출처 목록에서 요청한 제공처 키와 일치하는 항목을 찾습니다.
        guard let source = providerSources.first(where: { metroProviderKey($0.apiSource, "") == providerKey }) else {
            return self
        }
        // 제공처 키에 맞는 한글 지역명을 결정합니다.
        let resolvedRegion: String
        switch providerKey {
        case MetroProvider.seoul: resolvedRegion = "서울"
        case MetroProvider.incheon: resolvedRegion = "인천"
        default: resolvedRegion = "경기"
        }
        // 선택된 제공처의 ID와 출처 정보만 담은 단일 정류소 모델로 새로 생성해 반환합니다.
        return StationSearchResult(
            stationId: source.stationId,
            arsId: source.arsId,
            stationName: stationName,
            distance: distance,
            region: resolvedRegion,
            gpsX: gpsX,
            gpsY: gpsY,
            routeType: routeType,
            cityCode: cityCode,
            apiSource: source.apiSource,
            routeDescription: routeDescription,
            sources: nil
        )
    }

    // 노선 색상 계산 시 사용할 정규화된 지역 구분 문자열입니다.
    var colorRegion: String {
        if apiSource == GyeonggiRouteCategory.source || ["경기", "GGB"].contains(region) {
            return GyeonggiRouteCategory.source
        }
        return region
    }

    // 위도(`gpsY`) 문자열을 Double 숫자로 변환합니다. (유효하지 않으면 0.0을 반환합니다.)
    func getValidLat() -> Double {
        Double(gpsY.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0.0
    }

    // 경도(`gpsX`) 문자열을 Double 숫자로 변환합니다. (유효하지 않으면 0.0을 반환합니다.)
    func getValidLng() -> Double {
        Double(gpsX.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0.0
    }

    // 거리 표시 문자열만 교체한 복제본을 반환합니다.
    func withDistance(_ newDistance: String) -> StationSearchResult {
        StationSearchResult(
            stationId: stationId, arsId: arsId, stationName: stationName,
            distance: newDistance, region: region, gpsX: gpsX, gpsY: gpsY,
            routeType: routeType, cityCode: cityCode, apiSource: apiSource,
            routeDescription: routeDescription, sources: sources
        )
    }

    // 지정한 필드만 덮어쓴 정류소 검색 결과 복제본을 생성합니다.
    func copy(
        stationId: String? = nil,
        arsId: String? = nil,
        stationName: String? = nil,
        distance: String? = nil,
        region: String? = nil,
        gpsX: String? = nil,
        gpsY: String? = nil,
        routeType: String? = nil,
        cityCode: String? = nil,
        apiSource: String? = nil,
        routeDescription: String? = nil,
        sources: [StationSource]?? = nil
    ) -> StationSearchResult {
        StationSearchResult(
            stationId: stationId ?? self.stationId,
            arsId: arsId ?? self.arsId,
            stationName: stationName ?? self.stationName,
            distance: distance ?? self.distance,
            region: region ?? self.region,
            gpsX: gpsX ?? self.gpsX,
            gpsY: gpsY ?? self.gpsY,
            routeType: routeType ?? self.routeType,
            cityCode: cityCode ?? self.cityCode,
            apiSource: apiSource ?? self.apiSource,
            routeDescription: routeDescription ?? self.routeDescription,
            sources: sources ?? self.sources
        )
    }
}

// 모든 지역 API 응답을 공통 형식으로 정규화한 실시간 버스 도착 정보 모델입니다.
nonisolated struct UnifiedBusArrival: Identifiable, Codable, Hashable, Sendable {
    // MARK: 프로퍼티

    // 버스 노선 고유 ID입니다.
    let busRouteId: String
    // 화면에 표시할 버스 번호입니다.
    let busNumber: String
    // 버스가 향하는 방면/종점 이름입니다.
    let destination: String
    // 첫 번째로 도착할 버스의 상태 문자열입니다. (예: "3분 후 [2번째 전 · 저상]")
    let firstStatus: String
    // 두 번째로 도착할 버스의 상태 문자열입니다.
    let secondStatus: String
    // 첫 번째 버스의 혼잡도 또는 잔여 좌석 정보입니다.
    let congestion: String
    // 두 번째 버스의 혼잡도 또는 잔여 좌석 정보입니다.
    let congestion2: String
    // 노선이 속한 지역 이름입니다.
    let region: String
    // 다음 정류소 이름입니다.
    let nextStationName: String
    // API 원본 노선 유형 코드 또는 명칭입니다.
    let routeType: String
    // 첫 번째 버스의 차량 유형 코드입니다. ("1": 저상, "0": 일반 등)
    let busType1: String
    // 두 번째 버스의 차량 유형 코드입니다.
    let busType2: String
    // 노선 내에서 현재 정류소의 순번입니다.
    let stationOrder: String
    // 도시 구분 코드입니다.
    let cityCode: String
    // 데이터를 가져온 API 출처입니다.
    let apiSource: String
    // 정류소 방면이나 기종점 방향을 구분하는 코드입니다.
    let directionCode: String
    // 혼잡·막차·저상 외 별도 안내 문구입니다.
    let attributeNotice: String

    // MARK: 초기화

    // 실시간 버스 도착 정보 모델을 초기화합니다.
    init(
        busRouteId: String,
        busNumber: String,
        destination: String,
        firstStatus: String,
        secondStatus: String,
        congestion: String,
        congestion2: String = "",
        region: String = "서울",
        nextStationName: String = "",
        routeType: String = "",
        busType1: String = "0",
        busType2: String = "0",
        stationOrder: String = "",
        cityCode: String = "",
        apiSource: String = "",
        directionCode: String = "",
        attributeNotice: String = ""
    ) {
        self.busRouteId = busRouteId
        self.busNumber = busNumber
        self.destination = destination
        self.firstStatus = firstStatus
        self.secondStatus = secondStatus
        self.congestion = congestion
        self.congestion2 = congestion2
        self.region = region
        self.nextStationName = nextStationName
        self.routeType = routeType
        self.busType1 = busType1
        self.busType2 = busType2
        self.stationOrder = stationOrder
        self.cityCode = cityCode
        self.apiSource = apiSource
        self.directionCode = directionCode
        self.attributeNotice = attributeNotice
    }

    // MARK: 계산 프로퍼티 및 복제 메서드

    // 동일 노선이 양방향으로 정차하는 정류소도 구분할 수 있도록 순번까지 포함한 고유 식별자입니다.
    var id: String {
        if !stationOrder.isEmpty {
            return "\(region)|\(busRouteId)|\(busNumber)|\(destination)|\(nextStationName)|\(stationOrder)"
        }
        return "\(region)|\(busRouteId)|\(busNumber)|\(destination)|\(nextStationName)"
    }

    // 지역 코드·노선 번호·노선 유형 코드를 조합해 사람이 읽을 수 있는 버스 유형명을 추론합니다.
    var displayType: String {
        // 경기도 노선은 전용 분류 헬퍼로 판별합니다.
        if apiSource == GyeonggiRouteCategory.source || ["경기", "GGB"].contains(region) {
            return GyeonggiRouteCategory.displayType(busNumber: busNumber, routeType: routeType)
        }
        let upper = busNumber.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        // 인천 노선은 전용 분류 헬퍼로 판별합니다.
        if region == "인천" || busRouteId.hasPrefix("ICB") {
            return IncheonRouteCategory.displayType(number: busNumber, routeType: routeType, routeId: busRouteId)
        }
        // 한강버스, 광역급행(M), 직행좌석, 광역(G/6), 심야(N/A), 순환(TOUR/5), 마을(2), 공항(1), 지선/맞춤(4), 급행, 간선(3) 순으로 판별합니다.
        if isHangangBusRoute(routeType: routeType, busNumber: busNumber) { return "한강버스" }
        if upper.hasPrefix("M") || routeType.contains("광역급행") { return "광역급행버스" }
        if routeType.contains("직행좌석") { return "직행좌석버스" }
        if upper.hasPrefix("G") || routeType == "6" || routeType.contains("광역") { return "광역버스" }
        if busNumber.hasPrefix("A") || busNumber.hasPrefix("N") ||
            upper.contains("심야") || busNumber.contains("새벽") || busNumber.contains("청와") {
            return "심야버스"
        }
        if upper.hasPrefix("TOUR") || routeType == "5" || routeType.contains("순환") { return "순환버스" }
        if routeType == "2" || busNumber.hasPrefix("마을") || routeType.contains("마을") { return "마을버스" }
        if routeType == "1" || routeType.contains("공항") { return "공항버스" }
        if routeType == "4" || routeType.contains("지선") {
            return busNumber.hasPrefix("8") ? "맞춤버스" : "지선버스"
        }
        if routeType.contains("급행") { return "급행버스" }
        if routeType == "3" || routeType.contains("간선") { return "간선버스" }
        if routeType == "13" || routeType.contains("맞춤") { return "맞춤버스" }
        if routeType == "15" || routeType.contains("심야") { return "심야버스" }
        // 유형 코드가 누락된 경우 버스 번호 자릿수로 대략적인 유형을 추론합니다.
        if let num = Int(busNumber) {
            if (100...999).contains(num) { return "간선버스" }
            if (1000...8999).contains(num) { return "지선버스" }
            if (9000...9999).contains(num) { return "광역버스" }
        }
        if busNumber.hasPrefix("마을") { return "마을버스" }
        return "일반버스"
    }

    // 노선 배지 색상 조회에 사용할 정규화된 지역명입니다.
    var colorRegion: String {
        if apiSource == GyeonggiRouteCategory.source || ["경기", "GGB"].contains(region) {
            return GyeonggiRouteCategory.source
        }
        return region
    }

    // 현재 노선 유형과 지역에 맞는 테마 대표 색상을 반환합니다.
    @MainActor
    var busColor: Color {
        getBusColor(type: displayType, region: colorRegion)
    }

    // 전달된 일부 필드만 새 값으로 교체한 도착 정보 복제본을 생성합니다.
    func copy(
        busRouteId: String? = nil,
        busNumber: String? = nil,
        destination: String? = nil,
        firstStatus: String? = nil,
        secondStatus: String? = nil,
        congestion: String? = nil,
        congestion2: String? = nil,
        region: String? = nil,
        nextStationName: String? = nil,
        routeType: String? = nil,
        busType1: String? = nil,
        busType2: String? = nil,
        stationOrder: String? = nil,
        cityCode: String? = nil,
        apiSource: String? = nil,
        directionCode: String? = nil,
        attributeNotice: String? = nil
    ) -> UnifiedBusArrival {
        UnifiedBusArrival(
            busRouteId: busRouteId ?? self.busRouteId,
            busNumber: busNumber ?? self.busNumber,
            destination: destination ?? self.destination,
            firstStatus: firstStatus ?? self.firstStatus,
            secondStatus: secondStatus ?? self.secondStatus,
            congestion: congestion ?? self.congestion,
            congestion2: congestion2 ?? self.congestion2,
            region: region ?? self.region,
            nextStationName: nextStationName ?? self.nextStationName,
            routeType: routeType ?? self.routeType,
            busType1: busType1 ?? self.busType1,
            busType2: busType2 ?? self.busType2,
            stationOrder: stationOrder ?? self.stationOrder,
            cityCode: cityCode ?? self.cityCode,
            apiSource: apiSource ?? self.apiSource,
            directionCode: directionCode ?? self.directionCode,
            attributeNotice: attributeNotice ?? self.attributeNotice
        )
    }
}

// MARK: - 노선 상세, 경유 정류소 및 실시간 위치 모델 (Route Info, Station & Position Models)

// 요일별 첫차/막차 운행 시간표 항목입니다.
nonisolated struct BusServiceHours: Codable, Hashable, Sendable {
    // 운행 요일 구분입니다. (예: "평일", "토요일", "공휴일")
    let day: String
    // 첫차 출발 시각 문자열입니다.
    let first: String
    // 막차 출발 시각 문자열입니다.
    let last: String
}

// 노선 경로 지도 폴리라인을 구성하는 좌표 점입니다.
nonisolated struct BusRoutePathPoint: Codable, Hashable, Sendable {
    // 경로 상에서 점의 순번입니다.
    let order: Int
    // 경도(WGS84) 값입니다.
    let longitude: Double
    // 위도(WGS84) 값입니다.
    let latitude: Double
}

// 노선 상세 화면에서 표시하는 기점/종점, 배차 간격, 첫차/막차, 운수사 정보 모델입니다.
nonisolated struct BusRouteInfo: Codable, Hashable, Sendable {
    // MARK: 프로퍼티

    // 노선 고유 ID입니다.
    let routeId: String
    // 노선 번호입니다.
    let routeNumber: String
    // 노선 유형 문자열 또는 코드입니다.
    let routeType: String
    // 기점(출발) 정류소 이름입니다.
    let startStation: String
    // 종점(도착) 정류소 이름입니다.
    let endStation: String
    // 첫차 운행 시각입니다.
    let firstBusTime: String
    // 막차 운행 시각입니다.
    let lastBusTime: String
    // 평일 기본 배차 간격입니다.
    let interval: String
    // 토요일 배차 간격입니다.
    let saturdayInterval: String
    // 일요일/공휴일 배차 간격입니다.
    let sundayInterval: String
    // 노선을 운영하는 운수 회사 이름입니다.
    let operatorName: String
    // 운수 회사 문의 전화번호입니다.
    let operatorPhone: String
    // 전체 노선 왕복 또는 편도 길이(km)입니다.
    let lengthKm: Double?
    // 회차 정류소 ID입니다.
    let turnStationId: String
    // 회차 정류소 이름입니다.
    let turnStationName: String
    // 파싱 전 원본 API 필드 딕셔너리입니다.
    let raw: BusApiRecord
    // 공휴일 배차 간격입니다.
    let holidayInterval: String
    // 출퇴근(첨두시) 배차 간격입니다.
    let peakInterval: String
    // 평일 배차 간격을 꾸민 라벨 문자열입니다.
    let intervalLabel: String
    // 일요일 배차 간격을 꾸민 라벨 문자열입니다.
    let sundayIntervalLabel: String
    // 요일별 상세 첫차/막차 시간표 목록입니다.
    let serviceHours: [BusServiceHours]
    // 공식 노선 안내 웹페이지 URL입니다.
    let officialInfoUrl: String
    // 공휴일 배차 간격 라벨 문자열입니다.
    let holidayIntervalLabel: String
    // 운수사 안내 페이지 URL입니다.
    let operatorDirectoryUrl: String
    // 차고지 이름입니다. (경기 GBIS 등 제공 시)
    let garageName: String
    // 차고지 문의 전화번호입니다. (경기 GBIS 등 제공 시)
    let garagePhone: String
    // 노선 관할·운행 지역명입니다. (예: "수원시", "성남시")
    let regionName: String
    // 인가 대수입니다. (API 또는 카탈로그 제공 시)
    let authorizedVehicleCount: Int?
    // 예비 대수입니다. (API 또는 카탈로그 제공 시)
    let spareVehicleCount: Int?
    // 평일 운행 대수입니다. (API 또는 카탈로그 제공 시)
    let weekdayVehicleCount: Int?
    // 토요일 운행 대수입니다. (API 또는 카탈로그 제공 시)
    let saturdayVehicleCount: Int?
    // 공휴일 운행 대수입니다. (API 또는 카탈로그 제공 시)
    let holidayVehicleCount: Int?
    // 일일 운행 횟수입니다. (API 제공 시)
    let dailyTripCount: Int?

    // MARK: 초기화 및 복제

    // 노선 상세 정보 모델을 초기화합니다.
    init(
        routeId: String,
        routeNumber: String,
        routeType: String,
        startStation: String,
        endStation: String,
        firstBusTime: String,
        lastBusTime: String,
        interval: String,
        saturdayInterval: String = "",
        sundayInterval: String = "",
        operatorName: String = "",
        operatorPhone: String = "",
        lengthKm: Double? = nil,
        turnStationId: String = "",
        turnStationName: String = "",
        raw: BusApiRecord = BusApiRecord(),
        holidayInterval: String = "",
        peakInterval: String = "",
        intervalLabel: String = "",
        sundayIntervalLabel: String = "",
        serviceHours: [BusServiceHours] = [],
        officialInfoUrl: String = "",
        holidayIntervalLabel: String = "",
        operatorDirectoryUrl: String = "",
        garageName: String = "",
        garagePhone: String = "",
        regionName: String = "",
        authorizedVehicleCount: Int? = nil,
        spareVehicleCount: Int? = nil,
        weekdayVehicleCount: Int? = nil,
        saturdayVehicleCount: Int? = nil,
        holidayVehicleCount: Int? = nil,
        dailyTripCount: Int? = nil
    ) {
        self.routeId = routeId
        self.routeNumber = routeNumber
        self.routeType = routeType
        self.startStation = startStation
        self.endStation = endStation
        self.firstBusTime = firstBusTime
        self.lastBusTime = lastBusTime
        self.interval = interval
        self.saturdayInterval = saturdayInterval
        self.sundayInterval = sundayInterval
        self.operatorName = operatorName
        self.operatorPhone = operatorPhone
        self.lengthKm = lengthKm
        self.turnStationId = turnStationId
        self.turnStationName = turnStationName
        self.raw = raw
        self.holidayInterval = holidayInterval
        self.peakInterval = peakInterval
        self.intervalLabel = intervalLabel
        self.sundayIntervalLabel = sundayIntervalLabel
        self.serviceHours = serviceHours
        self.officialInfoUrl = officialInfoUrl
        self.holidayIntervalLabel = holidayIntervalLabel
        self.operatorDirectoryUrl = operatorDirectoryUrl
        self.garageName = garageName
        self.garagePhone = garagePhone
        self.regionName = regionName
        self.authorizedVehicleCount = authorizedVehicleCount
        self.spareVehicleCount = spareVehicleCount
        self.weekdayVehicleCount = weekdayVehicleCount
        self.saturdayVehicleCount = saturdayVehicleCount
        self.holidayVehicleCount = holidayVehicleCount
        self.dailyTripCount = dailyTripCount
    }

    // 지정한 필드만 새 값으로 교체한 노선 상세 정보 복제본을 반환합니다.
    func copy(
        routeId: String? = nil,
        routeNumber: String? = nil,
        routeType: String? = nil,
        startStation: String? = nil,
        endStation: String? = nil,
        firstBusTime: String? = nil,
        lastBusTime: String? = nil,
        interval: String? = nil,
        saturdayInterval: String? = nil,
        sundayInterval: String? = nil,
        operatorName: String? = nil,
        operatorPhone: String? = nil,
        lengthKm: Double?? = nil,
        turnStationId: String? = nil,
        turnStationName: String? = nil,
        raw: BusApiRecord? = nil,
        holidayInterval: String? = nil,
        peakInterval: String? = nil,
        intervalLabel: String? = nil,
        sundayIntervalLabel: String? = nil,
        serviceHours: [BusServiceHours]? = nil,
        officialInfoUrl: String? = nil,
        holidayIntervalLabel: String? = nil,
        operatorDirectoryUrl: String? = nil,
        garageName: String? = nil,
        garagePhone: String? = nil,
        regionName: String? = nil,
        authorizedVehicleCount: Int?? = nil,
        spareVehicleCount: Int?? = nil,
        weekdayVehicleCount: Int?? = nil,
        saturdayVehicleCount: Int?? = nil,
        holidayVehicleCount: Int?? = nil,
        dailyTripCount: Int?? = nil
    ) -> BusRouteInfo {
        BusRouteInfo(
            routeId: routeId ?? self.routeId,
            routeNumber: routeNumber ?? self.routeNumber,
            routeType: routeType ?? self.routeType,
            startStation: startStation ?? self.startStation,
            endStation: endStation ?? self.endStation,
            firstBusTime: firstBusTime ?? self.firstBusTime,
            lastBusTime: lastBusTime ?? self.lastBusTime,
            interval: interval ?? self.interval,
            saturdayInterval: saturdayInterval ?? self.saturdayInterval,
            sundayInterval: sundayInterval ?? self.sundayInterval,
            operatorName: operatorName ?? self.operatorName,
            operatorPhone: operatorPhone ?? self.operatorPhone,
            lengthKm: lengthKm ?? self.lengthKm,
            turnStationId: turnStationId ?? self.turnStationId,
            turnStationName: turnStationName ?? self.turnStationName,
            raw: raw ?? self.raw,
            holidayInterval: holidayInterval ?? self.holidayInterval,
            peakInterval: peakInterval ?? self.peakInterval,
            intervalLabel: intervalLabel ?? self.intervalLabel,
            sundayIntervalLabel: sundayIntervalLabel ?? self.sundayIntervalLabel,
            serviceHours: serviceHours ?? self.serviceHours,
            officialInfoUrl: officialInfoUrl ?? self.officialInfoUrl,
            holidayIntervalLabel: holidayIntervalLabel ?? self.holidayIntervalLabel,
            operatorDirectoryUrl: operatorDirectoryUrl ?? self.operatorDirectoryUrl,
            garageName: garageName ?? self.garageName,
            garagePhone: garagePhone ?? self.garagePhone,
            regionName: regionName ?? self.regionName,
            authorizedVehicleCount: authorizedVehicleCount ?? self.authorizedVehicleCount,
            spareVehicleCount: spareVehicleCount ?? self.spareVehicleCount,
            weekdayVehicleCount: weekdayVehicleCount ?? self.weekdayVehicleCount,
            saturdayVehicleCount: saturdayVehicleCount ?? self.saturdayVehicleCount,
            holidayVehicleCount: holidayVehicleCount ?? self.holidayVehicleCount,
            dailyTripCount: dailyTripCount ?? self.dailyTripCount
        )
    }

    // MARK: API 레코드 변환

    // API 공통 레코드(`BusApiRecord`)를 각 제공처의 필드 규칙에 맞춰 `BusRouteInfo`로 변환합니다.
    static func from(_ record: BusApiRecord, provider: BusApiProvider) -> BusRouteInfo {
        // 인천 API는 최소/최대 배차 간격이 분리되어 있으므로 범위 문자열로 조합합니다.
        let minGap = record["MIN_ALLOCGAP"]
        let maxGap = record["MAX_ALLOCGAP"]
        let interval: String
        if provider != .incheon {
            interval = record.firstOf("term", "intervaltime")
        } else if !minGap.isEmpty && !maxGap.isEmpty && minGap != maxGap {
            interval = "\(minGap)~\(maxGap)"
        } else {
            interval = !minGap.isEmpty ? minGap : maxGap
        }

        // 노선 길이가 0보다 큰 양수일 때만 유효 길이로 채택합니다.
        let rawLength = Double(record.firstOf("length", "ROUTELEN"))
        let validLength = rawLength.flatMap { $0 > 0.0 ? $0 : nil }
        // 인천 API는 노선 길이를 미터 단위로 내려주므로 km로 환산합니다.
        let lengthKm = validLength.map { provider == .incheon ? $0 / 1000.0 : $0 }

        // 양수 정수 필드(인가대수·예비대수·운행횟수 등)를 안전하게 파싱하는 보조 함수입니다.
        func positiveInt(_ keys: String...) -> Int? {
            for key in keys {
                let raw = record[key].trimmingCharacters(in: .whitespacesAndNewlines)
                if let value = Int(raw), value > 0 {
                    return value
                }
            }
            return nil
        }

        // 제공처별 서로 다른 키 이름 우선순위를 적용해 표준 노선 정보 모델로 반환합니다.
        return BusRouteInfo(
            routeId: record.firstOf("busRouteId", "ROUTEID", "routeid"),
            routeNumber: record.firstOf("busRouteAbrv", "busRouteNm", "ROUTENO", "routeno"),
            routeType: record.firstOf("routeType", "ROUTETPCD", "routetp"),
            startStation: record.firstOf("stStationNm", "ORIGIN_BSTOPNM", "startnodenm"),
            endStation: record.firstOf("edStationNm", "DEST_BSTOPNM", "endnodenm"),
            firstBusTime: formatBusTimeGlobal(record.firstOf("firstBusTm", "FBUS_DEPHMS", "startvehicletime")),
            lastBusTime: formatBusTimeGlobal(record.firstOf("lastBusTm", "LBUS_DEPHMS", "endvehicletime")),
            interval: interval,
            saturdayInterval: record["intervalsattime"],
            sundayInterval: record["intervalsuntime"],
            operatorName: record.firstOf("corpNm", "compnm"),
            operatorPhone: record.firstOf("corpTel", "telno", "telephone"),
            lengthKm: lengthKm,
            turnStationId: record.firstOf("TURN_BSTOPID", "turn_bstopid"),
            turnStationName: record.firstOf("TURN_BSTOPNM", "turn_bstopnm"),
            raw: record,
            regionName: record.firstOf("ADMINNM", "adminnm", "regionName", "adminName"),
            authorizedVehicleCount: positiveInt("LIC_BUSCNT", "lic_buscnt"),
            spareVehicleCount: positiveInt("RSV_BUSCNT", "rsv_buscnt"),
            dailyTripCount: positiveInt("RUNCNT", "runcnt")
        )
    }
}

// 노선이 경유하는 개별 정류소 순번·좌표·운행 시간 정보입니다.
nonisolated struct RouteStation: Identifiable, Codable, Hashable, Sendable {
    // 정류소 고유 ID입니다.
    let stationId: String
    // 정류소 ARS 번호입니다.
    let arsId: String
    // 정류소 이름입니다.
    let stationName: String
    // 노선 경로 내에서 정류소가 등장하는 순번(1부터 시작)입니다.
    let order: Int
    // 상행/하행 등 진행 방향 텍스트입니다.
    let direction: String
    // 정류소 경도(X 좌표) 문자열입니다.
    let gpsX: String
    // 정류소 위도(Y 좌표) 문자열입니다.
    let gpsY: String
    // 이 정류소의 첫차 통과 시각입니다.
    let firstTime: String
    // 이 정류소의 막차 통과 시각입니다.
    let lastTime: String

    // 경유 정류소 모델을 초기화합니다.
    init(
        stationId: String,
        arsId: String,
        stationName: String,
        order: Int,
        direction: String,
        gpsX: String = "",
        gpsY: String = "",
        firstTime: String = "",
        lastTime: String = ""
    ) {
        self.stationId = stationId
        self.arsId = arsId
        self.stationName = stationName
        self.order = order
        self.direction = direction
        self.gpsX = gpsX
        self.gpsY = gpsY
        self.firstTime = firstTime
        self.lastTime = lastTime
    }

    // 동일 정류소를 왕복으로 두 번 지나는 노선도 구별하기 위해 순번(`order`)까지 포함한 ID입니다.
    var id: String {
        "\(stationId)|\(arsId)|\(order)"
    }

    // 첫차와 막차 시각을 `"05:10~23:40"` 형태의 한 줄 문자열로 조합합니다.
    var timeRangeText: String {
        if firstTime.isEmpty && lastTime.isEmpty { return "" }
        if !firstTime.isEmpty && !lastTime.isEmpty { return "\(firstTime)~\(lastTime)" }
        return firstTime.isEmpty ? lastTime : firstTime
    }
}

// 혼잡도·잔여석 태그에 표시할 텍스트와 색상 정보입니다.
nonisolated struct CongestionDisplayInfo: Hashable, Sendable {
    // 화면에 표시할 혼잡도 또는 잔여석 문구입니다.
    let text: String
    // 태그에 적용할 강조 색상입니다.
    let color: Color
}

// 노선 위에서 운행 중인 개별 차량의 실시간 위치·혼잡도·저상 여부 모델입니다.
nonisolated struct BusPosition: Identifiable, Codable, Hashable, Sendable {
    // 차량을 식별하는 고유 ID입니다.
    let vehicleId: String
    // 버스 차량 번호판 문자열입니다.
    let plateNumber: String
    // 버스가 현재 위치하거나 지나고 있는 정류소 순번입니다.
    let sectionOrder: Int
    // 정류소에 완전히 정차/도착한 상태인지(true) 아니면 정류소 사이 구간을 주행 중인지(false) 나타냅니다.
    let isArrivedAtStop: Bool
    // 차량 내부 혼잡도 코드 또는 상태 문자열입니다.
    let congestion: String
    // 차량 종류 코드입니다. ("1": 저상, "0": 일반 등)
    let busType: String
    // 현재 위치와 연관된 정류소 ID입니다.
    let stationId: String
    // 현재 위치와 연관된 정류소 이름입니다.
    let stationName: String
    // 실시간 차량 경도(X 좌표) 문자열입니다.
    let gpsX: String
    // 실시간 차량 위도(Y 좌표) 문자열입니다.
    let gpsY: String
    // 차량의 현재 진행 방향 코드입니다.
    let directionCode: String
    // 좌석제 버스의 남은 좌석 수입니다. (정보가 없으면 nil)
    let remainingSeats: Int?
    // 막차 차량인지 여부입니다.
    let isLastBus: Bool

    // 실시간 차량 위치 모델을 초기화합니다.
    init(
        vehicleId: String,
        plateNumber: String,
        sectionOrder: Int,
        isArrivedAtStop: Bool,
        congestion: String,
        busType: String,
        stationId: String = "",
        stationName: String = "",
        gpsX: String = "",
        gpsY: String = "",
        directionCode: String = "",
        remainingSeats: Int? = nil,
        isLastBus: Bool = false
    ) {
        self.vehicleId = vehicleId
        self.plateNumber = plateNumber
        self.sectionOrder = sectionOrder
        self.isArrivedAtStop = isArrivedAtStop
        self.congestion = congestion
        self.busType = busType
        self.stationId = stationId
        self.stationName = stationName
        self.gpsX = gpsX
        self.gpsY = gpsY
        self.directionCode = directionCode
        self.remainingSeats = remainingSeats
        self.isLastBus = isLastBus
    }

    // 차량 ID가 비어 있을 경우 번호판과 순번을 조합해 고유 식별자를 만듭니다.
    var id: String {
        vehicleId.isEmpty ? "\(plateNumber)|\(sectionOrder)" : vehicleId
    }
}
