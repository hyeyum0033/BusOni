import Foundation

// MARK: - App Group 공용 위젯 스냅샷 모델 (메인 앱 <-> WidgetKit 확장)

// 메인 앱과 위젯 익스텐션이 즐겨찾기·도착 스냅샷을 공유하기 위해 사용하는 App Group 식별자입니다.
let ieumBusAppGroupID = "group.com.MingSoft.IeumBus"

// 위젯 설정(정류소 + 노선 조합)을 고유하게 식별하기 위한 정규화된 문자열 키를 생성합니다.
nonisolated func makeWidgetRouteKey(
    groupKey: String,
    region: String,
    stationId: String,
    routeId: String,
    busNumber: String,
    nextStationName: String
) -> String {
    // 각 항목의 앞뒤 공백을 제거한 뒤 파이프(|) 문자로 이어 하나의 키로 만듭니다.
    [
        groupKey.trimmingCharacters(in: .whitespacesAndNewlines),
        region.trimmingCharacters(in: .whitespacesAndNewlines),
        stationId.trimmingCharacters(in: .whitespacesAndNewlines),
        routeId.trimmingCharacters(in: .whitespacesAndNewlines),
        busNumber.trimmingCharacters(in: .whitespacesAndNewlines),
        nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)
    ].joined(separator: "|")
}

// 위젯에 표시할 단일 노선의 도착 스냅샷 데이터 모델입니다.
struct WidgetRouteArrivalItem: Codable, Sendable, Identifiable, Hashable {
    // MARK: 식별자 및 저장 프로퍼티

    // SwiftUI 목록이나 해시 비교 시 사용할 고유 ID입니다. (routeKey가 없으면 기본 필드 조합으로 대체)
    var id: String {
        routeKey.isEmpty ? "\(region)|\(stationId)|\(routeId)|\(busNumber)" : routeKey
    }
    // 정류소 그룹과 노선·방향을 함께 묶어 구분하는 고유 키입니다.
    let routeKey: String
    // 노선이 속한 지역 코드 또는 이름입니다. (예: SEOUL, 경기, 인천)
    let region: String
    // API에서 사용하는 정류소 고유 ID입니다.
    let stationId: String
    // 정류소 안내판 등에 표시되는 5자리 정류소 번호(ARS ID)입니다.
    let arsId: String
    // 버스 노선 고유 ID입니다.
    let routeId: String
    // 화면에 표시되는 버스 번호 또는 노선 이름입니다. (예: 402, 7770)
    let busNumber: String
    // 노선 유형입니다. (예: 간선버스, 지선버스, 광역버스)
    let busType: String
    // 버스의 종점(행선지) 이름입니다.
    let destination: String
    // 현재 정류소 기준 다음 정거장 이름입니다. (방면 표기에 사용)
    let nextStationName: String
    // 첫 번째('이번') 도착 버스의 원시 도착 안내 문구입니다. (예: "3분후[2번째 전]")
    let arrmsg1: String
    // 두 번째('다음') 도착 버스의 원시 도착 안내 문구입니다.
    let arrmsg2: String
    // 첫 번째 도착 버스의 혼잡도 또는 잔여 좌석 문구입니다. (예: "보통", "12석")
    let congestion1: String
    // 두 번째 도착 버스의 혼잡도 또는 잔여 좌석 문구입니다.
    let congestion2: String
    // 첫 번째 도착 버스의 차량 형태입니다. (예: "저상", "2층", "굴절")
    let vehicleType1: String
    // 두 번째 도착 버스의 차량 형태입니다.
    let vehicleType2: String
    // 첫 번째 버스의 남은 도착 시간(초 단위)입니다. (카운트다운/정렬 참고용, 없으면 nil)
    let firstRemainingSeconds: Int?
    // 이 도착 정보가 마지막으로 갱신된 시각입니다.
    let updatedAt: Date

    // MARK: 초기화 및 JSON 디코딩

    // 모든 필드를 직접 전달해 위젯 도착 항목을 생성하는 기본 이니셜라이저입니다.
    init(
        routeKey: String = "",
        region: String,
        stationId: String,
        arsId: String = "",
        routeId: String,
        busNumber: String,
        busType: String,
        destination: String = "",
        nextStationName: String = "",
        arrmsg1: String,
        arrmsg2: String,
        congestion1: String = "",
        congestion2: String = "",
        vehicleType1: String = "",
        vehicleType2: String = "",
        firstRemainingSeconds: Int?,
        updatedAt: Date
    ) {
        self.routeKey = routeKey
        self.region = region
        self.stationId = stationId
        self.arsId = arsId
        self.routeId = routeId
        self.busNumber = busNumber
        self.busType = busType
        self.destination = destination
        self.nextStationName = nextStationName
        self.arrmsg1 = arrmsg1
        self.arrmsg2 = arrmsg2
        self.congestion1 = congestion1
        self.congestion2 = congestion2
        self.vehicleType1 = vehicleType1
        self.vehicleType2 = vehicleType2
        self.firstRemainingSeconds = firstRemainingSeconds
        self.updatedAt = updatedAt
    }

    // JSON 인코딩·디코딩 시 사용할 속성 키 목록입니다.
    enum CodingKeys: String, CodingKey {
        // 노선 키, 지역, 정류소 ID, ARS ID, 노선 ID, 버스 번호, 버스 유형 키입니다.
        case routeKey, region, stationId, arsId, routeId, busNumber, busType
        // 종점, 다음 정류소, 1·2번째 도착 메시지 키입니다.
        case destination, nextStationName, arrmsg1, arrmsg2
        // 1·2번째 혼잡도 및 차량 유형 키입니다.
        case congestion1, congestion2, vehicleType1, vehicleType2
        // 첫 번째 버스 잔여 초 및 갱신 시각 키입니다.
        case firstRemainingSeconds, updatedAt
    }

    // 구버전 JSON 스냅샷에 일부 필드가 빠져 있어도 안전하게 기본값으로 복원하는 커스텀 디코더입니다.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.routeKey = (try? c.decodeIfPresent(String.self, forKey: .routeKey)) ?? ""
        self.region = try c.decode(String.self, forKey: .region)
        self.stationId = try c.decode(String.self, forKey: .stationId)
        self.arsId = (try? c.decodeIfPresent(String.self, forKey: .arsId)) ?? ""
        self.routeId = try c.decode(String.self, forKey: .routeId)
        self.busNumber = try c.decode(String.self, forKey: .busNumber)
        self.busType = (try? c.decodeIfPresent(String.self, forKey: .busType)) ?? ""
        self.destination = (try? c.decodeIfPresent(String.self, forKey: .destination)) ?? ""
        self.nextStationName = (try? c.decodeIfPresent(String.self, forKey: .nextStationName)) ?? ""
        self.arrmsg1 = (try? c.decodeIfPresent(String.self, forKey: .arrmsg1)) ?? ""
        self.arrmsg2 = (try? c.decodeIfPresent(String.self, forKey: .arrmsg2)) ?? ""
        self.congestion1 = (try? c.decodeIfPresent(String.self, forKey: .congestion1)) ?? ""
        self.congestion2 = (try? c.decodeIfPresent(String.self, forKey: .congestion2)) ?? ""
        self.vehicleType1 = (try? c.decodeIfPresent(String.self, forKey: .vehicleType1)) ?? ""
        self.vehicleType2 = (try? c.decodeIfPresent(String.self, forKey: .vehicleType2)) ?? ""
        self.firstRemainingSeconds = try? c.decodeIfPresent(Int.self, forKey: .firstRemainingSeconds)
        self.updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? Date()
    }
}

// 위젯 설정 창에서 사용자가 고를 수 있는 즐겨찾기 정류소 선택지 모델입니다.
struct WidgetFavoriteStopOption: Codable, Sendable, Identifiable, Hashable {
    // 고유 식별자로 정류소 그룹 키를 사용합니다.
    var id: String { groupKey }
    // 여러 지역의 동일 정류소를 묶은 그룹 고유 키입니다.
    let groupKey: String
    // 화면에 표시할 정류소 이름입니다.
    let stationName: String
    // 정류소 번호(ARS ID)입니다.
    let arsId: String
    // 정류소가 속한 지역 요약 문자열입니다. (예: "서울 · 경기")
    let regionLabel: String
    // 포함된 지역 코드 배열입니다.
    let regionKeys: [String]
    // 이 정류소에 즐겨찾기로 등록된 노선 개수입니다.
    let routeCount: Int
    // 선택지 정보가 마지막으로 동기화된 시각입니다.
    let updatedAt: Date
}

// 위젯 설정 창에서 사용자가 고를 수 있는 즐겨찾기 노선 선택지 모델입니다.
struct WidgetFavoriteRouteOption: Codable, Sendable, Identifiable, Hashable {
    // MARK: 식별자 및 저장 프로퍼티

    // 고유 식별자로 노선 키를 사용합니다.
    var id: String { routeKey }
    // 정류소와 노선·방향을 구분하는 고유 키입니다.
    let routeKey: String
    // 이 노선이 속한 정류소 그룹 키입니다.
    let groupKey: String
    // 노선의 지역 코드/이름입니다.
    let region: String
    // API 조회용 정류소 ID입니다.
    let stationId: String
    // 정류소 번호(ARS ID)입니다.
    let arsId: String
    // 버스 노선 고유 ID입니다.
    let routeId: String
    // 화면에 표시할 버스 번호입니다.
    let busNumber: String
    // 버스 유형(간선, 지선, 광역 등)입니다.
    let busType: String
    // 종점(행선지) 이름입니다.
    let destination: String
    // 다음 정류소 이름입니다.
    let nextStationName: String
    // 선택지가 마지막으로 동기화된 시각입니다.
    let updatedAt: Date

    // MARK: 초기화 및 JSON 디코딩

    // 노선 선택지 객체를 생성하는 기본 이니셜라이저입니다.
    init(
        routeKey: String,
        groupKey: String,
        region: String,
        stationId: String,
        arsId: String = "",
        routeId: String,
        busNumber: String,
        busType: String,
        destination: String = "",
        nextStationName: String = "",
        updatedAt: Date = Date()
    ) {
        self.routeKey = routeKey
        self.groupKey = groupKey
        self.region = region
        self.stationId = stationId
        self.arsId = arsId
        self.routeId = routeId
        self.busNumber = busNumber
        self.busType = busType
        self.destination = destination
        self.nextStationName = nextStationName
        self.updatedAt = updatedAt
    }

    // JSON 인코딩·디코딩 시 사용할 키 목록입니다.
    enum CodingKeys: String, CodingKey {
        // 노선 키, 정류소 그룹 키, 지역, 정류소 ID, ARS ID, 노선 ID 키입니다.
        case routeKey, groupKey, region, stationId, arsId, routeId
        // 버스 번호, 버스 유형, 종점, 다음 정류소, 갱신 시각 키입니다.
        case busNumber, busType, destination, nextStationName, updatedAt
    }

    // 선택적 필드가 누락된 구버전 데이터도 오류 없이 읽도록 처리하는 디코더입니다.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.routeKey = try c.decode(String.self, forKey: .routeKey)
        self.groupKey = try c.decode(String.self, forKey: .groupKey)
        self.region = (try? c.decodeIfPresent(String.self, forKey: .region)) ?? ""
        self.stationId = (try? c.decodeIfPresent(String.self, forKey: .stationId)) ?? ""
        self.arsId = (try? c.decodeIfPresent(String.self, forKey: .arsId)) ?? ""
        self.routeId = try c.decode(String.self, forKey: .routeId)
        self.busNumber = try c.decode(String.self, forKey: .busNumber)
        self.busType = (try? c.decodeIfPresent(String.self, forKey: .busType)) ?? ""
        self.destination = (try? c.decodeIfPresent(String.self, forKey: .destination)) ?? ""
        self.nextStationName = (try? c.decodeIfPresent(String.self, forKey: .nextStationName)) ?? ""
        self.updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? Date()
    }
}

// 특정 정류소 그룹의 전체 즐겨찾기 노선 도착 정보를 한데 묶은 스냅샷 모델입니다.
struct WidgetStationSnapshot: Codable, Sendable, Identifiable {
    // 고유 식별자로 정류소 그룹 키를 사용합니다.
    var id: String { groupKey }
    // 정류소 그룹 고유 키입니다.
    let groupKey: String
    // 정류소 이름입니다.
    let stationName: String
    // 정류소 번호(ARS ID)입니다.
    let arsId: String
    // 정류소 지역 표시 라벨입니다.
    let regionLabel: String
    // 해당 정류소에 포함된 즐겨찾기 노선별 도착 정보 배열입니다.
    let items: [WidgetRouteArrivalItem]
    // 정류소 스냅샷 전체가 마지막으로 갱신된 시각입니다.
    let updatedAt: Date
}

// MARK: - App Group UserDefaults 공유 저장소 (메인 앱 기록용)

// 메인 앱이 즐겨찾기 목록과 최신 도착 스냅샷을 App Group UserDefaults에 저장·조회하는 헬퍼입니다.
enum WidgetSharedStore {
    // MARK: 저장소 키 및 공유 UserDefaults

    // 즐겨찾기 정류소 선택지 배열을 저장하는 키입니다.
    private static let favoriteStopsKey = "widget_shared_favorite_stops_v1"
    // 즐겨찾기 노선 선택지 배열을 저장하는 키입니다.
    private static let favoriteRoutesKey = "widget_shared_favorite_routes_v1"
    // 정류소별 최신 도착 스냅샷 딕셔너리를 저장하는 키입니다.
    private static let snapshotsKey = "widget_shared_snapshots_v1"
    // 사용자가 정류소를 고르지 않았을 때 기본으로 보여줄 정류소 그룹 키입니다.
    private static let defaultGroupKey = "widget_shared_default_group_key_v1"

    // 메인 앱과 위젯 익스텐션이 함께 접근할 수 있는 App Group 공용 UserDefaults 인스턴스입니다.
    private static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: ieumBusAppGroupID)
    }

    // MARK: 즐겨찾기 정류소·노선 옵션 저장 및 조회

    // 즐겨찾기 정류소 선택 목록을 App Group에 저장하고 기본 정류소 키를 동기화합니다.
    static func saveFavoriteStopOptions(_ options: [WidgetFavoriteStopOption]) {
        // 공유 저장소 접근 및 JSON 인코딩에 실패하면 저장을 중단합니다.
        guard let defaults = sharedDefaults,
              let data = try? JSONEncoder().encode(options) else { return }
        defaults.set(data, forKey: favoriteStopsKey)
        // 첫 번째 정류소가 있으면 현재 기본 키가 유효한지 확인해 필요 시 갱신합니다.
        if let firstKey = options.first?.groupKey {
            let currentDefault = defaults.string(forKey: defaultGroupKey)
            // 기본 키가 아직 없거나 즐겨찾기에서 삭제된 정류소라면 첫 번째 정류소를 기본으로 지정합니다.
            if currentDefault == nil || !options.contains(where: { $0.groupKey == currentDefault }) {
                defaults.set(firstKey, forKey: defaultGroupKey)
            }
        } else {
            // 즐겨찾기 정류소가 하나도 없으면 기본 정류소 키도 지웁니다.
            defaults.removeObject(forKey: defaultGroupKey)
        }
    }

    // App Group에 저장된 즐겨찾기 정류소 선택 목록을 불러옵니다.
    static func loadFavoriteStopOptions() -> [WidgetFavoriteStopOption] {
        // 저장된 데이터가 없거나 디코딩에 실패하면 빈 배열을 반환합니다.
        guard let defaults = sharedDefaults,
              let data = defaults.data(forKey: favoriteStopsKey),
              let decoded = try? JSONDecoder().decode([WidgetFavoriteStopOption].self, from: data) else {
            return []
        }
        return decoded
    }

    // 즐겨찾기 노선 선택 목록을 App Group에 저장합니다.
    static func saveFavoriteRouteOptions(_ options: [WidgetFavoriteRouteOption]) {
        // 공유 저장소와 JSON 직렬화가 모두 가능할 때만 기록합니다.
        guard let defaults = sharedDefaults,
              let data = try? JSONEncoder().encode(options) else { return }
        defaults.set(data, forKey: favoriteRoutesKey)
    }

    // App Group에 저장된 전체 즐겨찾기 노선 선택 목록을 불러옵니다.
    static func loadFavoriteRouteOptions() -> [WidgetFavoriteRouteOption] {
        // 저장된 데이터가 없거나 디코딩에 실패하면 빈 배열을 반환합니다.
        guard let defaults = sharedDefaults,
              let data = defaults.data(forKey: favoriteRoutesKey),
              let decoded = try? JSONDecoder().decode([WidgetFavoriteRouteOption].self, from: data) else {
            return []
        }
        return decoded
    }

    // 지정한 정류소 그룹 키(없으면 기본 정류소 키)에 해당하는 위젯 노선 선택지를 필터링합니다.
    static func favoriteRoutes(for groupKey: String?) -> [WidgetFavoriteRouteOption] {
        let allRoutes = loadFavoriteRouteOptions()
        let resolvedKey: String?
        // 요청한 정류소 키가 있으면 그대로 쓰고, 없으면 기본 정류소 또는 첫 번째 정류소 키를 찾습니다.
        if let groupKey, !groupKey.isEmpty {
            resolvedKey = groupKey
        } else {
            resolvedKey = sharedDefaults?.string(forKey: defaultGroupKey)
                ?? loadFavoriteStopOptions().first?.groupKey
        }
        // 유효한 정류소 키를 결정할 수 없으면 전체 노선 목록을 반환합니다.
        guard let resolvedKey, !resolvedKey.isEmpty else { return allRoutes }
        return allRoutes.filter { $0.groupKey == resolvedKey }
    }

    // MARK: 도착 스냅샷 저장 및 조회

    // 정류소별 최신 도착 스냅샷 딕셔너리를 App Group에 저장합니다.
    static func saveStationSnapshots(_ snapshots: [String: WidgetStationSnapshot]) {
        // 공유 저장소 접근 및 JSON 인코딩에 실패하면 중단합니다.
        guard let defaults = sharedDefaults,
              let data = try? JSONEncoder().encode(snapshots) else { return }
        defaults.set(data, forKey: snapshotsKey)
    }

    // App Group에 저장된 정류소별 도착 스냅샷 전체를 불러옵니다.
    static func loadStationSnapshots() -> [String: WidgetStationSnapshot] {
        // 데이터가 없거나 손상된 경우 빈 딕셔너리를 반환합니다.
        guard let defaults = sharedDefaults,
              let data = defaults.data(forKey: snapshotsKey),
              let decoded = try? JSONDecoder().decode([String: WidgetStationSnapshot].self, from: data) else {
            return [:]
        }
        return decoded
    }

    // 요청한 정류소 키 → 기본 정류소 키 → 가장 최근 갱신된 스냅샷 순으로 위젯 표시 데이터를 조회합니다.
    static func snapshot(for groupKey: String?) -> WidgetStationSnapshot? {
        let map = loadStationSnapshots()
        // 1순위: 사용자가 위젯에서 지정한 정류소 키가 스냅샷에 있으면 반환합니다.
        if let groupKey, !groupKey.isEmpty, let match = map[groupKey] {
            return match
        }
        // 2순위: 지정된 정류소가 없거나 매칭되지 않으면 기본 정류소 키로 찾아봅니다.
        if let defKey = sharedDefaults?.string(forKey: defaultGroupKey), let match = map[defKey] {
            return match
        }
        // 3순위: 그마저 없으면 가장 최근에 업데이트된 정류소 스냅샷을 반환합니다.
        return map.values.sorted { $0.updatedAt > $1.updatedAt }.first
    }
}
