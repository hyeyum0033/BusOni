import Foundation
import SwiftUI

// MARK: - 지역별 병렬 요청 실행 헬퍼

// 주어진 항목 배열에 대해 비동기 작업을 동시에 실행하고, 각 작업이 끝나는 순서대로 결과를 즉시 소비합니다.
// 매개변수:
// - items: 병렬로 처리할 대상 항목 배열 (예: 서울·경기·인천 지역 목록)
// - request: 각 항목에 대해 실행할 비동기 요청 함수
// - consume: 요청이 완료될 때마다 원본 항목과 결과를 받아 처리하는 함수
nonisolated func forEachCompleted<T: Sendable, R: Sendable>(
    _ items: [T],
    request: @escaping @Sendable (T) async -> R,
    consume: @escaping @Sendable (T, R) async -> Void
) async {
    await withTaskGroup(of: (T, R).self) { group in
        // 모든 대상 항목을 작업 그룹(TaskGroup)에 추가해 동시에 출발시킵니다.
        for item in items {
            group.addTask {
                await (item, request(item))
            }
        }
        // 먼저 끝나는 작업부터 차례대로 결과를 꺼내 consume 콜백에 넘깁니다.
        for await (item, result) in group {
            await consume(item, result)
        }
    }
}

// MARK: - 검색 결과 매칭 및 중복 제거 유틸리티

// 노선 ID나 정류소 ID 앞에 붙은 경기("GGB") 또는 인천("ICB") 지역 접두어를 떼어내 표준 ID로 통일합니다.
nonisolated func canonicalBusRouteId(_ id: String) -> String {
    var trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
    // 경기도 접두어("GGB")가 있으면 앞 3글자를 제거합니다.
    if trimmed.hasPrefix("GGB") { trimmed = String(trimmed.dropFirst(3)) }
    // 인천시 접두어("ICB")가 있으면 앞 3글자를 제거합니다.
    if trimmed.hasPrefix("ICB") { trimmed = String(trimmed.dropFirst(3)) }
    return trimmed
}

// 노선 검색 결과 목록에서 예약/임시 노선을 빼고, 지역·도시코드·표준 노선 ID 기준으로 중복을 제거합니다.
nonisolated func deduplicateRouteSearchResults(_ routes: [StationSearchResult]) -> [StationSearchResult] {
    // 이미 추가한 노선 키("지역|도시코드|노선ID")를 기록하는 집합입니다.
    var seen: Set<String> = []
    // 중복을 거른 최종 결과 배열입니다.
    var result: [StationSearchResult] = []
    // 예약 노선이 아닌 항목만 순회하며 처음 본 키만 결과에 담습니다.
    for route in routes where !isReservedRoute(route.stationName) {
        let region = route.region == "GGB" ? "경기" : route.region
        let key = "\(region)|\(route.cityCode)|\(canonicalBusRouteId(route.stationId))"
        if seen.insert(key).inserted {
            result.append(route)
        }
    }
    return result
}

// 도착 정보의 충실도 점수를 계산합니다. (첫 번째 도착 정보 유효 시 2점, 두 번째 도착 정보 유효 시 1점)
// 여러 출처에서 중복된 도착 정보가 왔을 때 더 자세한 쪽을 남기기 위한 기준입니다.
nonisolated func arrivalCompleteness(_ arrival: UnifiedBusArrival) -> Int {
    let first = hasArrivalInfo(arrival.firstStatus) ? 2 : 0
    let second = hasArrivalInfo(arrival.secondStatus) ? 1 : 0
    return first + second
}

// 같은 노선·방면·순번으로 중복된 도착 정보를 합치고, 정보가 더 풍부한 항목만 유지합니다.
nonisolated func deduplicateBusArrivals(_ arrivals: [UnifiedBusArrival]) -> [UnifiedBusArrival] {
    // 원래 표시 순서를 기억하기 위한 키 목록입니다.
    var orderKeys: [String] = []
    // 키별로 가장 정보 충실도가 높은 도착 정보를 저장하는 딕셔너리입니다.
    var bestByKey: [String: UnifiedBusArrival] = [:]
    // 예약 노선을 제외하고 각 도착 정보의 고유 비교 키를 만듭니다.
    for arrival in arrivals where !isReservedRoute(arrival.busNumber) {
        let key = [
            canonicalBusRouteId(arrival.busRouteId),
            arrival.region,
            arrival.cityCode,
            arrival.destination.trimmingCharacters(in: .whitespacesAndNewlines),
            arrival.nextStationName.trimmingCharacters(in: .whitespacesAndNewlines),
            arrival.stationOrder
        ].joined(separator: "\u{1F}")
        // 이미 같은 키가 있으면 도착 정보가 더 충실한 쪽으로 교체하고, 없으면 새로 등록합니다.
        if let existing = bestByKey[key] {
            if arrivalCompleteness(arrival) > arrivalCompleteness(existing) {
                bestByKey[key] = arrival
            }
        } else {
            orderKeys.append(key)
            bestByKey[key] = arrival
        }
    }
    return orderKeys.compactMap { bestByKey[$0] }
}

// 선택된 검색 지역 설정과 버스 도착 정보의 지역명이 일치하는지 확인합니다.
nonisolated func matchesBusDisplayRegion(selectedRegion: SearchRegion, busRegion: String, apiSource: String = "") -> Bool {
    return busRegion == selectedRegion.regionName
}

// 수도권 통합 중복 판별을 위해 방면 문자열에서 부가 표기('방면', '방향', '종점', 괄호, 공백)를 제거해 정규화합니다.
nonisolated private func metroDirectionKey(_ arrival: UnifiedBusArrival) -> String {
    let raw = !arrival.destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ? arrival.destination : arrival.nextStationName
    var s = regexReplace(stationAnnotationRegex, in: raw, with: "")
    s = s.replacingOccurrences(of: "방면", with: "")
        .replacingOccurrences(of: "방향", with: "")
        .replacingOccurrences(of: "종점", with: "")
    return regexReplace(transitWhitespaceRegex, in: s, with: "")
}

// 두 방면 문자열이 완전히 같거나, 2글자 이상이면서 한쪽이 다른 쪽을 포함하는지 비교합니다.
nonisolated private func sameMetroDirection(_ a: String, _ b: String) -> Bool {
    a == b || (a.count >= 2 && b.count >= 2 && (a.contains(b) || b.contains(a)))
}

// 다중 지역 정류소에서 같은 노선·방면이 서울/경기/인천 API로부터 중복 수신된 경우 가장 정보가 풍부한 제공자의 결과만 남깁니다.
nonisolated func deduplicateMetroArrivals(_ arrivals: [UnifiedBusArrival]) -> [UnifiedBusArrival] {
    // 비어 있는 목록이면 즉시 빈 배열을 반환합니다.
    guard !arrivals.isEmpty else { return [] }
    // 최종적으로 살아남길 도착 정보 ID 집합입니다.
    var keptIds: Set<String> = []
    // 먼저 비교용 정규화 버스 번호(공백/하이픈 등 정리)로 그룹화합니다.
    let grouped = Dictionary(grouping: arrivals) { normalizeBusNumberForComparison($0.busNumber) }
    // 같은 버스 번호 그룹마다 방면이 유사한 항목끼리 클러스터(묶음)로 나눕니다.
    for sameNumber in grouped.values {
        var clusters: [[UnifiedBusArrival]] = []
        for arrival in sameNumber {
            let dir = metroDirectionKey(arrival)
            if let idx = clusters.firstIndex(where: { sameMetroDirection(metroDirectionKey($0[0]), dir) }) {
                clusters[idx].append(arrival)
            } else {
                clusters.append([arrival])
            }
        }
        // 각 방면 클러스터에서 도착 정보 점수가 가장 높은 제공자(winnerProvider)를 골라 그 제공자의 항목만 유지합니다.
        for cluster in clusters {
            guard let best = cluster.max(by: { arrivalCompleteness($0) < arrivalCompleteness($1) }) else { continue }
            let winnerProvider = metroProviderKey(best.apiSource, best.region)
            for item in cluster where metroProviderKey(item.apiSource, item.region) == winnerProvider {
                keptIds.insert(item.id)
            }
        }
    }
    return arrivals.filter { keptIds.contains($0.id) }
}

// MARK: - 통합 제공자 라벨 및 좌표 기반 지역 필터링

// 현재 사용자가 선택한 검색 지역들의 요약 라벨(예: "서울·경기·인천")을 만들어 반환합니다.
@MainActor
func metroProviderLabel() -> String? {
    let selected = AppSettings.shared.selectedRegions
    // 2개 이상 지역을 선택했으면 정해진 정렬 순서대로 짧은 지역명을 점(·)으로 이어 붙입니다.
    if selected.count > 1 {
        return selected
            .sorted { metroProviderSortOrder(metroProviderKey($0.apiSource, $0.regionName)) < metroProviderSortOrder(metroProviderKey($1.apiSource, $1.regionName)) }
            .map { shortRegionName($0.regionName) }
            .joined(separator: "·")
    }
    // 1개 지역만 선택한 경우 해당 지역의 기본 검색 제공자 라벨을 반환합니다.
    return selected.first?.searchProviderLabel
}

// 주어진 위·경도 좌표가 특정 검색 지역(서울·인천·경기)의 지리적 권역 안에 들어가는지 판별합니다.
nonisolated private func isCoordNearRegion(_ region: SearchRegion, lat: Double, lng: Double) -> Bool {
    // 좌표가 비어 있거나(0, 0) 유효 위·경도 범위를 벗어났다면 필터링으로 누락되지 않도록 true를 반환합니다.
    if !(-90.0...90.0).contains(lat) || !(-180.0...180.0).contains(lng) || (lat == 0.0 && lng == 0.0) {
        return true
    }
    // 지역별 대략적인 위도·경도 사각형 권역 안에 속하는지 확인합니다.
    switch region {
    // 서울·인천·경기는 수도권 대략 범위(위도 36.8~38.4, 경도 126.1~128.0)로 확인합니다.
    case .SEOUL, .INCHEON, .GYEONGGI:
        return (36.8...38.4).contains(lat) && (126.1...128.0).contains(lng)
    }
}

// 좌표가 한반도 기본 범위 내에 있고, 사용자가 선택한 지역 중 하나 이상의 권역에 속하는지 판별합니다.
nonisolated func isCoordNearSelectedRegions(
    lat: Double,
    lng: Double,
    selected: Set<SearchRegion>
) -> Bool {
    (33.0...39.0).contains(lat) &&
    (124.0...132.0).contains(lng) &&
    selected.contains { isCoordNearRegion($0, lat: lat, lng: lng) }
}

// MARK: - 동시성 제어 및 타임아웃 헬퍼

// 한 번에 너무 많은 네트워크 요청이 몰리지 않도록 최대 동시 실행 개수를 제한하는 경량 세마포어 액터입니다.
private actor CoordinatorSemaphore {
    // 동시에 실행을 허용할 최대 작업 개수입니다.
    private let limit: Int

    // 현재 실행 허가를 받아 동작 중인 작업 수입니다.
    private var current = 0

    // 허가가 날 때까지 줄 서서 기다리는 대기자(Continuation) 목록입니다.
    private var waiters: [CheckedContinuation<Void, Never>] = []

    // 최소 1개 이상의 동시 실행 개수를 보장하며 세마포어를 초기화합니다.
    init(limit: Int) {
        self.limit = max(1, limit)
    }

    // 동시 실행 허가를 얻은 뒤 전달된 비동기 작업(operation)을 실행하고, 끝나면(에러 포함) 반드시 허가를 반납합니다.
    func withPermit<T: Sendable>(_ operation: @Sendable () async throws -> T) async rethrows -> T {
        await acquire()
        defer { release() }
        return try await operation()
    }

    // 여유 슬롯이 있으면 즉시 진입하고, 꽉 찼으면 앞선 작업이 끝날 때까지 대기합니다.
    private func acquire() async {
        if current < limit {
            current += 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    // 작업 완료 후 대기 중인 다음 작업이 있으면 깨우고, 없으면 현재 실행 수를 1 줄입니다.
    private func release() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
        } else {
            current = max(0, current - 1)
        }
    }
}

// API 요청이 제한 시간을 넘겼을 때 발생시키는 내부 타임아웃 에러입니다.
nonisolated private struct CoordinatorTimeoutError: Error, LocalizedError {
    // 사용자에게 안내할 수 있는 현지화된 에러 설명 문구입니다.
    var errorDescription: String? { String(localized: "요청 제한 시간을 초과했습니다.") }
}

// 실제 작업과 타임아웃 타이머 중 먼저 끝난 쪽을 판별하기 위한 경주 결과 열거형입니다.
nonisolated private enum CoordinatorRaceResult<T: Sendable>: Sendable {
    // 실제 API 작업이 성공 또는 실패로 먼저 끝난 경우입니다.
    case finished(Result<T, Error>)
    // 제한 시간 타이머가 먼저 만료된 경우입니다.
    case timedOut
}

// 지정된 제한 시간(seconds) 안에 비동기 작업을 실행하고, 시간 초과 시 타임아웃 에러 결과를 반환합니다.
nonisolated private func runCoordinatorTimed<T: Sendable>(
    seconds: Double,
    operation: @escaping @Sendable () async throws -> T
) async -> Result<T, Error> {
    return await withTaskGroup(of: CoordinatorRaceResult<T>.self) { group in
        // 첫 번째 작업: 실제 비동기 API 요청을 수행합니다.
        group.addTask {
            do {
                let value = try await operation()
                return .finished(.success(value))
            } catch {
                return .finished(.failure(error))
            }
        }
        // 두 번째 작업: 제한 시간만큼 잠든 뒤 타임아웃 신호를 보냅니다.
        group.addTask {
            try? await Task.sleep(nanoseconds: UInt64(max(0.05, seconds) * 1_000_000_000))
            return .timedOut
        }
        // 둘 중 먼저 도착한 결과를 확인하고 나머지 작업은 즉시 취소합니다.
        guard let first = await group.next() else {
            return .failure(CoordinatorTimeoutError())
        }
        group.cancelAll()
        switch first {
        // 작업이 제시간에 끝난 경우 그 성공/실패 결과를 그대로 반환합니다.
        case .finished(let result):
            return result
        // 제한 시간이 먼저 지난 경우 타임아웃 에러를 반환합니다.
        case .timedOut:
            return .failure(CoordinatorTimeoutError())
        }
    }
}

// 제한 시간 내에 비동기 작업을 실행하되, 작업 취소(CancellationError)만 위로 전달하고 일반 실패나 타임아웃은 nil로 조용히 처리합니다.
nonisolated private func runCoordinatorTimedOrNil<T: Sendable>(
    seconds: Double,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T? {
    let result = await runCoordinatorTimed(seconds: seconds, operation: operation)
    switch result {
    // 성공 시 결과 값을 반환합니다.
    case .success(let value):
        return value
    // 실패 시 취소 에러면 재전파하고, 일반 네트워크/타임아웃 에러면 nil을 반환합니다.
    case .failure(let error):
        if error is CancellationError {
            throw error
        }
        return nil
    }
}

// MARK: - 검색 코디네이터 상수 및 기·종점 메모리 캐시

// 좌표를 격자(약 500m 간격)로 묶을 때 위도·경도 1도를 몇 칸으로 나눌지 정하는 상수입니다.
nonisolated private let gridCellsPerDegree = 200.0

// 정류소 키워드 검색 시 다중 지역 보강을 위해 주변 정류소를 추가 조회할 최대 대표 거점 수입니다.
nonisolated private let maxClusterAnchors = 6

// 대표 거점 주변 정류소 보강 조회의 타임아웃(초)입니다.
nonisolated private let nearbyLookupTimeoutSeconds = 2.5

// 서울 정류소 보강 조회 시 검색 반경(미터)입니다.
nonisolated private let seoulLookupRadiusMeters = 800

// 같은 정류소로 보고 수도권 제공처를 병합할 수 있는 최대 거리 반경(미터)입니다.
nonisolated private let mergeRadiusMeters = 500.0

// 정류소 키워드 검색 결과 중 위치 기반 다중 지역 보강에 사용할 대표 좌표 씨앗 모델입니다.
nonisolated private struct StationSeed: Sendable {
    // 정류소 위도입니다.
    let lat: Double

    // 정류소 경도입니다.
    let lng: Double

    // 기준 위치로부터의 직선 거리(미터)입니다.
    let distance: Double
}

// 주변 노선 검색 시 조회해 둔 "기점 ↔ 종점" 문자열을 메모리에 캐시하는 스레드 안전 저장소입니다.
nonisolated private final class NearbyEndpointCacheStorage: @unchecked Sendable {
    // 전역에서 공유하는 싱글톤 캐시 인스턴스입니다.
    static let shared = NearbyEndpointCacheStorage()

    // 여러 비동기 스레드에서 동시에 읽고 쓸 때 충돌을 막는 잠금(Lock)입니다.
    private let lock = NSLock()

    // "지역:표준노선ID"를 키로, "기점 ↔ 종점" 문자열을 값으로 저장하는 딕셔너리입니다.
    private var storage: [String: String] = [:]

    // 캐시 키에 해당하는 기·종점 문자열이 있으면 꺼내 반환합니다.
    func get(_ key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[key]
    }

    // 기·종점 문자열을 캐시에 저장하며, 1024건을 넘기면 메모리 절약을 위해 초기화합니다.
    func set(_ value: String, for key: String) {
        lock.lock()
        if storage.count > 1024 {
            storage.removeAll()
        }
        storage[key] = value
        lock.unlock()
    }
}

// 정류소 ID에서 경기("GGB")·인천("ICB") 접두어와 공백을 제거합니다.
nonisolated private func removeStationPrefixes(_ id: String) -> String {
    var s = id.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.hasPrefix("GGB") { s = String(s.dropFirst(3)) }
    if s.hasPrefix("ICB") { s = String(s.dropFirst(3)) }
    return s.trimmingCharacters(in: .whitespacesAndNewlines)
}

// 노선명에서 부가 표기(경기도 '마을' 접두어 및 '(' 이후 괄호 설명)를 떼어내 키워드 재검색용 검색어를 만듭니다.
nonisolated private func stripVillageAndParen(_ name: String, stripVillage: Bool) -> String {
    var text = name.trimmingCharacters(in: .whitespacesAndNewlines)
    // 경기도 마을버스처럼 앞에 '마을'이 붙어 있고 제거 옵션이 켜져 있으면 앞 2글자를 뗍니다.
    if stripVillage && text.hasPrefix("마을") {
        text = String(text.dropFirst(2))
    }
    // 괄호 '(' 이후 부가 설명이 있으면 괄호 앞부분만 남깁니다.
    if let parenIndex = text.firstIndex(of: "(") {
        text = String(text[..<parenIndex])
    }
    let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return cleaned.isEmpty ? name.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
}

// MARK: - 통합 버스 검색 코디네이터

// 사용자가 선택한 검색 지역(서울·경기·인천)을 바탕으로 각 지역 BIS API를 병렬 호출하고 결과를 하나로 합쳐 정렬하는 핵심 조정 클래스입니다.
nonisolated final class BusSearchCoordinator: @unchecked Sendable {
    // MARK: 프로퍼티

    // 호출 시점에 전달받은 사용자 선택 지역 집합입니다.
    private let regions: Set<SearchRegion>

    // 서울 버스 API 서비스 싱글톤입니다.
    private let seoul: SeoulBusService

    // 인천 버스 API 서비스 싱글톤입니다.
    private let incheon: IncheonBusService

    // 경기 버스 API 서비스 싱글톤입니다.
    private let gyeonggi: GyeonggiBusService

    // 실제 활성화된 검색 지역을 정해진 순서로 정렬해 보관하는 배열입니다.
    private let activeRegions: [SearchRegion]

    // partialFailures 배열을 여러 스레드에서 안전하게 읽고 쓰기 위한 잠금입니다.
    private let partialFailuresLock = NSLock()

    // 다중 지역 조회 중 실패한 지역 이름을 내부적으로 저장하는 변수입니다.
    private var _partialFailures: [String] = []

    // 다중 지역 조회 중 일부 지역만 실패한 경우, 실패한 지역 이름 목록을 스레드 안전하게 반환합니다.
    var partialFailures: [String] {
        partialFailuresLock.lock()
        defer { partialFailuresLock.unlock() }
        return _partialFailures
    }

    // 부분 실패 지역 이름 목록을 스레드 안전하게 갱신합니다.
    private func setPartialFailures(_ value: [String]) {
        partialFailuresLock.lock()
        _partialFailures = value
        partialFailuresLock.unlock()
    }

    // 검색 대상 지역과 각 지역 버스 서비스 의존성을 주입해 코디네이터를 초기화합니다.
    init(
        regions: Set<SearchRegion> = currentSelectedRegions(),
        seoul: SeoulBusService = .shared,
        incheon: IncheonBusService = .shared,
        gyeonggi: GyeonggiBusService = .shared
    ) {
        self.regions = regions
        self.seoul = seoul
        self.incheon = incheon
        self.gyeonggi = gyeonggi
        // 활성화된 지역만 필터링하고, 모두 비어 있으면 기본값으로 서울을 사용합니다.
        let ordered = SearchRegion.allCases.filter { $0.isEnabled && regions.contains($0) }
        self.activeRegions = ordered.isEmpty ? [.SEOUL] : ordered
    }

    // MARK: 지역별 API 디스패치

    // 지정된 단일 지역 서비스로 노선 번호 키워드 검색을 실행하고, apiSource 필드가 비어 있으면 지역 기본값을 채워줍니다.
    private func routesIn(_ target: SearchRegion, keyword: String) async throws -> [StationSearchResult] {
        let raw: [StationSearchResult]
        // 대상 지역에 맞는 API 서비스를 호출합니다.
        switch target {
        case .SEOUL:
            raw = await seoul.searchRoutes(keyword: keyword)
        case .INCHEON:
            raw = await incheon.searchRoutes(keyword: keyword)
        case .GYEONGGI:
            raw = try await gyeonggi.searchRoutes(keyword: keyword)
        }
        // 반환된 각 노선의 apiSource가 비어 있으면 해당 지역의 표준 apiSource를 채웁니다.
        return raw.map { route in
            let source = target.capitalApiSource
            if !source.isEmpty && route.apiSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return route.copy(apiSource: source)
            }
            return route
        }
    }

    // 지정된 단일 지역 서비스로 정류소 키워드 검색을 실행하고, 동일 지역/도시/ID 중복 항목을 제거합니다.
    private func stationsIn(_ target: SearchRegion, keyword: String) async throws -> [StationSearchResult] {
        let raw: [StationSearchResult]
        // 대상 지역에 맞는 API 서비스로 정류소를 검색합니다.
        switch target {
        case .SEOUL:
            raw = await seoul.searchStations(keyword: keyword)
        case .INCHEON:
            raw = await incheon.searchStations(keyword: keyword)
        case .GYEONGGI:
            raw = try await gyeonggi.searchStations(keyword: keyword)
        }
        // 같은 지역 내 중복 정류소 ID가 있으면 첫 번째 항목만 남깁니다.
        var seen: Set<String> = []
        return raw.filter { seen.insert("\($0.region)|\($0.cityCode)|\($0.stationId)").inserted }
    }

    // 지정된 단일 지역 서비스로 좌표 기준 주변 정류소 검색을 실행하고 중복 ID를 걸러냅니다.
    private func nearbyIn(
        _ target: SearchRegion,
        lat: Double,
        lng: Double,
        seoulRadius: Int = 2000
    ) async throws -> [StationSearchResult] {
        let raw: [StationSearchResult]
        // 대상 지역에 맞는 주변 정류소 API를 호출합니다.
        switch target {
        case .SEOUL:
            raw = await seoul.fetchNearbyStations(latitude: lat, longitude: lng, radius: seoulRadius)
        case .INCHEON:
            raw = await incheon.fetchNearbyStations(latitude: lat, longitude: lng)
        case .GYEONGGI:
            raw = try await gyeonggi.fetchNearbyStations(latitude: lat, longitude: lng)
        }
        // 동일 지역·도시·정류소 ID 중복 항목을 제거해 반환합니다.
        var seen: Set<String> = []
        return raw.filter { seen.insert("\($0.region)|\($0.cityCode)|\($0.stationId)").inserted }
    }

    // 주어진 좌표가 특정 지역 권역 안에 있는지 확인하는 내부 래퍼 함수입니다.
    private func isNearRegion(_ region: SearchRegion, lat: Double, lng: Double) -> Bool {
        isCoordNearRegion(region, lat: lat, lng: lng)
    }

    // MARK: 다중 지역 병렬 쿼리 실행기

    // 여러 지역의 비동기 조회 결과와 부분 실패 지역 정보를 스레드 안전하게 모으는 수집기 클래스입니다.
    private final class QueryCollector<T: Sendable>: @unchecked Sendable {
        // 병렬로 들어오는 결과 추가 작업을 직렬화하기 위한 잠금입니다.
        private let lock = NSLock()

        // 성공한 지역에서 받아온 모든 결과 항목들을 누적하는 배열입니다.
        private var combined: [T] = []

        // 조회에 실패한 지역과 에러 원인을 기록하는 배열입니다.
        private var failed: [(SearchRegion, Error)] = []

        // 한 지역의 조회 결과를 전체 결과에 이어 붙이고, 점진적 UI 업데이트에 쓸 현재까지의 복사본을 반환합니다.
        func appendSuccess(_ items: [T]) -> [T] {
            lock.lock()
            combined.append(contentsOf: items)
            let snapshot = combined
            lock.unlock()
            return snapshot
        }

        // 실패한 지역과 에러 객체를 기록합니다.
        func appendFailure(_ target: SearchRegion, _ error: Error) {
            lock.lock()
            failed.append((target, error))
            lock.unlock()
        }

        // 모든 지역 조회가 끝난 뒤 결과를 최종 정리합니다.
        // 대상 지역 전부 실패한 경우에만 에러를 던지고, 일부만 실패하면 성공한 결과와 실패 지역명 목록을 함께 돌려줍니다.
        func finalize(totalTargets: Int) throws -> (items: [T], failedRegions: [String]) {
            lock.lock()
            defer { lock.unlock() }
            // 대상 지역 전체가 실패한 경우에만 에러를 던지고, 일부만 실패하면 성공 결과와 실패 지역 목록을 반환합니다.
            if !failed.isEmpty && failed.count == totalTargets {
                throw failed[0].1
            }
            return (combined, failed.map(\.0.regionName))
        }
    }

    // 여러 지역(targets)에 대해 타임아웃과 점진적 중간 결과 콜백(onPartial)을 적용해 병렬 조회합니다.
    private func queryRegions<T: Sendable>(
        _ targets: [SearchRegion],
        onPartial: (@Sendable ([T]) async -> Void)? = nil,
        block: @escaping @Sendable (SearchRegion) async throws -> [T]
    ) async throws -> [T] {
        let collector = QueryCollector<T>()
        // 복수 지역 조회이고 '불러온 순서대로 표시' 옵션이 켜져 있을 때만 중간 결과를 즉시 전달합니다.
        let publishPartial = targets.count > 1 && currentDisplayRegionsAsLoaded()
        await forEachCompleted(
            targets,
            request: { target -> Result<[T], Error> in
                // 다중 지역 조회는 더 넉넉한 15초, 단일 지역 조회는 6.5초 타임아웃을 적용합니다.
                let timeoutSeconds = targets.count > 1 ? 15.0 : 6.5
                let result = await runCoordinatorTimed(seconds: timeoutSeconds) {
                    try await block(target)
                }
                if case .failure(let error) = result, error is CancellationError {
                    return .failure(error)
                }
                return result
            },
            consume: { target, result in
                // 완료된 지역 결과가 성공이면 누적 후 필요 시 중간 콜백 호출, 실패면 실패 목록에 기록합니다.
                switch result {
                case .success(let rows):
                    let snapshot = collector.appendSuccess(rows)
                    if publishPartial && !snapshot.isEmpty, let onPartial {
                        await onPartial(snapshot)
                    }
                case .failure(let error):
                    collector.appendFailure(target, error)
                }
            }
        )

        try Task.checkCancellation()
        let finalized = try collector.finalize(totalTargets: targets.count)
        setPartialFailures(finalized.failedRegions)
        return finalized.items
    }

    // MARK: 노선 키워드 검색

    // 활성화된 검색 지역 전체에서 버스 번호 키워드 검색을 수행하고, 정확도·번호순으로 정렬해 반환합니다.
    func routes(
        keyword: String,
        onPartial: (@Sendable ([StationSearchResult]) async -> Void)? = nil
    ) async throws -> [StationSearchResult] {
        setPartialFailures([])
        // 단일 지역만 선택된 경우에는 해당 지역만 조회해 중복 제거 후 바로 반환합니다.
        if activeRegions.count == 1, let single = activeRegions.first {
            return deduplicateRouteSearchResults(try await routesIn(single, keyword: keyword))
        }

        let trimmedKeyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        // 다중 지역 노선 결과를 중복 제거하고 [완전일치 -> 접두일치 -> 숫자순 -> 이름순 -> 제공처순]으로 정렬하는 내부 함수입니다.
        @Sendable func ordered(_ rows: [StationSearchResult]) -> [StationSearchResult] {
            deduplicateRouteSearchResults(rows).sorted { lhs, rhs in
                // 1순위: 검색어와 완전히 같은 노선 번호가 가장 먼저 오도록 합니다.
                let lExact = lhs.stationName.caseInsensitiveCompare(trimmedKeyword) == .orderedSame ? 0 : 1
                let rExact = rhs.stationName.caseInsensitiveCompare(trimmedKeyword) == .orderedSame ? 0 : 1
                if lExact != rExact { return lExact < rExact }

                // 2순위: 검색어로 시작하는 노선 번호를 우선 배치합니다.
                let lPrefix = lhs.stationName.lowercased().hasPrefix(trimmedKeyword.lowercased()) ? 0 : 1
                let rPrefix = rhs.stationName.lowercased().hasPrefix(trimmedKeyword.lowercased()) ? 0 : 1
                if lPrefix != rPrefix { return lPrefix < rPrefix }

                // 3순위: 노선명에서 숫자만 뽑아 작은 번호부터 오름차순 정렬합니다.
                let lNum = Int64(String(lhs.stationName.filter(\.isNumber))) ?? Int64.max
                let rNum = Int64(String(rhs.stationName.filter(\.isNumber))) ?? Int64.max
                if lNum != rNum { return lNum < rNum }

                // 4순위: 숫자까지 같으면 문자열 사전순으로 비교합니다.
                if lhs.stationName != rhs.stationName {
                    return lhs.stationName < rhs.stationName
                }
                // 5순위: 이름까지 완전히 같으면 서울 → 경기 → 인천 순으로 정렬합니다.
                let lOrd = metroProviderSortOrder(metroProviderKey(lhs.apiSource, lhs.region))
                let rOrd = metroProviderSortOrder(metroProviderKey(rhs.apiSource, rhs.region))
                return lOrd < rOrd
            }
        }

        // 모든 활성 지역에 병렬 요청을 보내고 정렬된 최종 결과를 반환합니다.
        let loaded = try await queryRegions(
            activeRegions,
            onPartial: onPartial == nil ? nil : { @Sendable partial in
                await onPartial?(ordered(partial))
            },
            block: { target in
                try await self.routesIn(target, keyword: keyword)
            }
        )
        return ordered(loaded)
    }

    // MARK: 정류소 키워드 검색

    // 활성화된 검색 지역에서 정류소를 검색하고, 수도권 다중 지역 선택 시 좌표 클러스터 기반으로 타 지역 정류소 ID까지 교차 병합합니다.
    func stations(
        keyword: String,
        lat: Double,
        lng: Double,
        onPartial: (@Sendable ([StationSearchResult]) async -> Void)? = nil
    ) async throws -> [StationSearchResult] {
        setPartialFailures([])
        // 단일 지역만 활성화되어 있으면 해당 지역 검색 결과를 그대로 반환합니다.
        if activeRegions.count == 1, let single = activeRegions.first {
            return try await stationsIn(single, keyword: keyword)
        }

        // 1단계: 모든 활성 지역에서 정류소를 키워드 검색한 뒤, 수도권 동일 정류소를 1차 병합합니다.
        let merged = mergeMetroStations(
            try await queryRegions(
                activeRegions,
                onPartial: onPartial == nil ? nil : { @Sendable partial in
                    await onPartial?(mergeMetroStations(partial, keepFirstLocation: true))
                },
                block: { target in
                    try await self.stationsIn(target, keyword: keyword)
                }
            ),
            keepFirstLocation: true
        )
        if merged.isEmpty { return merged }

        // 수도권(서울/인천/경기) 다중 선택 시 한 지역에서만 검색된 정류소에 타 지역 연동 ID를 보강합니다.
        let capitalRegions = activeRegions.filter { $0 == .SEOUL || $0 == .INCHEON || $0 == .GYEONGGI }
        if capitalRegions.count <= 1 { return merged }

        // 아직 다른 지역과 완전히 병합되지 않았고 유효 좌표를 가진 정류소들을 보강 대상 씨앗(seed)으로 추출합니다.
        let hasLocation = lat != 0.0 && lng != 0.0
        let seeds: [StationSeed] = merged.compactMap { station in
            guard let provider = routeProvider(apiSource: station.apiSource, region: station.region),
                  capitalRegions.contains(provider),
                  !(station.isMergedStation && !hasMissingLinkedStationMember(station)) else {
                return nil
            }
            let x = station.getValidLat()
            let y = station.getValidLng()
            guard x != 0.0 && y != 0.0 else { return nil }
            let dist = hasLocation ? haversineMeters(lat1: lat, lng1: lng, lat2: x, lng2: y) : 0.0
            return StationSeed(lat: x, lng: y, distance: dist)
        }
        if seeds.isEmpty { return merged }

        // 사용자 위치와 가까운 순으로 정렬한 뒤, 같은 격자 칸(약 500m)마다 대표 거점(anchor)을 최대 6개만 추립니다.
        let sortedSeeds = hasLocation ? seeds.sorted { $0.distance < $1.distance } : seeds
        var seenGridKeys: Set<String> = []
        var clusterAnchors: [StationSeed] = []
        for seed in sortedSeeds {
            let cellKey = "\(Int(seed.lat * gridCellsPerDegree))|\(Int(seed.lng * gridCellsPerDegree))"
            if seenGridKeys.insert(cellKey).inserted {
                clusterAnchors.append(seed)
                if clusterAnchors.count >= maxClusterAnchors { break }
            }
        }

        // 2단계: 선별된 대표 거점 좌표마다 타 지역 주변 정류소 API를 병렬 호출해 인근 정류소 후보들을 수집합니다.
        let nearbyCandidates: [StationSearchResult] = try await withThrowingTaskGroup(of: [StationSearchResult].self) { group in
            for anchor in clusterAnchors {
                let aLat = anchor.lat
                let aLng = anchor.lng
                for target in capitalRegions where self.isNearRegion(target, lat: aLat, lng: aLng) {
                    group.addTask {
                        (try await runCoordinatorTimedOrNil(seconds: nearbyLookupTimeoutSeconds) {
                            try await self.nearbyIn(
                                target,
                                lat: aLat,
                                lng: aLng,
                                seoulRadius: seoulLookupRadiusMeters
                            )
                        }) ?? []
                    }
                }
            }
            var collected: [StationSearchResult] = []
            for try await batch in group {
                collected.append(contentsOf: batch)
            }
            return collected
        }
        if nearbyCandidates.isEmpty { return merged }

        // 3단계: 각 미병합 정류소 반경 500m 이내의 타 지역 후보들과 다시 병합해 타 지역 버스 정보까지 함께 조회되도록 보강합니다.
        let enriched = merged.map { station -> StationSearchResult in
            let sLat = station.getValidLat()
            let sLng = station.getValidLng()
            if (station.isMergedStation && !hasMissingLinkedStationMember(station)) || sLat == 0.0 || sLng == 0.0 {
                return station
            }
            let seedProvider = metroProviderKey(station.apiSource, station.region)
            let seedIdClean = removeStationPrefixes(station.stationId)
            // 반경 500m 이내이면서 자기 자신(동일 제공처 + 동일 ID)이 아닌 주변 후보만 모읍니다.
            let localCandidates = nearbyCandidates.filter { cand in
                let cLat = cand.getValidLat()
                let cLng = cand.getValidLng()
                guard cLat != 0.0 && cLng != 0.0 else { return false }
                guard haversineMeters(lat1: sLat, lng1: sLng, lat2: cLat, lng2: cLng) <= mergeRadiusMeters else {
                    return false
                }
                let sameMember = metroProviderKey(cand.apiSource, cand.region) == seedProvider &&
                    removeStationPrefixes(cand.stationId) == seedIdClean
                return !sameMember
            }
            if localCandidates.isEmpty {
                return station
            }
            // 기존 정류소와 주변 후보를 병합한 뒤, 원본 정류소가 포함된 병합 결과를 찾아 반환합니다.
            let remerged = mergeMetroStations([station] + localCandidates, keepFirstLocation: true)
            return remerged.first { item in
                item.providerSources.contains {
                    $0.apiSource == seedProvider && removeStationPrefixes($0.stationId) == seedIdClean
                }
            } ?? station
        }
        // 보강 과정으로 새로 중복이 생겼을 수 있으므로 마지막으로 한 번 더 통합 병합합니다.
        return mergeMetroStations(enriched, keepFirstLocation: true)
    }

    // MARK: 주변 정류소 검색

    // 지정된 위·경도 좌표 주변의 정류소를 활성 권역 내에서 조회하고, 수도권 동일 정류소를 병합해 거리값을 다시 계산합니다.
    func nearby(
        lat: Double,
        lng: Double,
        onPartial: (@Sendable ([StationSearchResult]) async -> Void)? = nil
    ) async throws -> [StationSearchResult] {
        setPartialFailures([])
        // 기준 좌표 권역에 해당하는 지역만 골라내고, 모두 벗어나 있으면 전체 활성 지역을 조회합니다.
        let nearTargets = activeRegions.filter { isNearRegion($0, lat: lat, lng: lng) }
        let targets = nearTargets.isEmpty ? activeRegions : nearTargets
        // 단일 지역이면 추가 병합 없이 바로 조회 결과를 반환합니다.
        if targets.count == 1, let single = targets.first {
            return try await nearbyIn(single, lat: lat, lng: lng)
        }
        // 여러 지역을 동시에 조회한 뒤 수도권 동일 정류소 병합 규칙으로 합칩니다.
        let merged = mergeMetroStations(
            try await queryRegions(
                targets,
                onPartial: onPartial == nil ? nil : { @Sendable partial in
                    await onPartial?(mergeMetroStations(partial, keepFirstLocation: true))
                },
                block: { target in
                    try await self.nearbyIn(target, lat: lat, lng: lng)
                }
            ),
            keepFirstLocation: true
        )
        // 각 병합 정류소의 유효 좌표를 기준으로 현재 위치와의 직선 거리(m)를 재계산해 채워 넣습니다.
        return merged.map { station in
            let sLat = station.getValidLat()
            let sLng = station.getValidLng()
            if sLat == 0.0 || sLng == 0.0 { return station }
            let meters = Int(haversineMeters(lat1: lat, lng1: lng, lat2: sLat, lng2: sLng))
            return station.copy(distance: String(meters))
        }
    }

    // 정류소의 GPS 좌표 또는 API가 내려준 거리 문자열을 기준으로 기준 위치와의 거리(미터)를 계산합니다.
    private func stationDistanceMeters(lat: Double, lng: Double, station: StationSearchResult) -> Int {
        let sLat = station.getValidLat()
        let sLng = station.getValidLng()
        // 정류소 좌표가 유효하면 하버사인 공식으로 정확한 직선 거리를 계산합니다.
        if sLat != 0.0 && sLng != 0.0 {
            return Int(haversineMeters(lat1: lat, lng1: lng, lat2: sLat, lng2: sLng))
        }
        // 좌표가 없으면 distance 문자열에서 'm'을 떼고 정수로 변환합니다.
        let distStr = station.distance.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = distStr.hasSuffix("m") ? String(distStr.dropLast()) : distStr
        return Int(stripped) ?? Int.max
    }

    // MARK: 주변 정류소 경유 노선 검색

    // 현재 위치 주변 정류소들을 먼저 찾은 뒤, 각 정류소를 지나가는 노선 목록과 기·종점 정보를 통합 조회해 반환합니다.
    func nearbyRoutes(
        lat: Double,
        lng: Double,
        onPartial: (@Sendable ([StationSearchResult]) async -> Void)? = nil
    ) async throws -> [StationSearchResult] {
        setPartialFailures([])
        // 복수 지역 검색인 경우 각 지역별로 독립 코디네이터를 병렬 실행해 지역별 경유 노선을 모두 수집합니다.
        if activeRegions.count > 1 {
            let loaded = try await queryRegions(
                activeRegions,
                onPartial: onPartial == nil ? nil : { @Sendable partial in
                    await onPartial?(deduplicateRouteSearchResults(partial))
                },
                block: { region in
                    try await BusSearchCoordinator(regions: [region]).nearbyRoutes(lat: lat, lng: lng)
                }
            )
            return deduplicateRouteSearchResults(loaded)
        }

        // 1단계: 현재 위치 주변 정류소 목록을 조회합니다.
        let nearbyStations = try await nearby(lat: lat, lng: lng)
        let stationFailures = partialFailures
        if nearbyStations.isEmpty {
            setPartialFailures(stationFailures)
            return []
        }

        // 거리순 정렬 후 가까운 상위 8개 정류소를 기본 선택합니다.
        let sortedStations = nearbyStations
            .map { (station: $0, distance: stationDistanceMeters(lat: lat, lng: lng, station: $0)) }
            .sorted { $0.distance < $1.distance }

        var selectedOrder: [String] = []
        var selectedMap: [String: (station: StationSearchResult, distance: Int)] = [:]
        for pair in sortedStations.prefix(8) {
            if selectedMap[pair.station.id] == nil {
                selectedOrder.append(pair.station.id)
                selectedMap[pair.station.id] = pair
            }
        }
        // 복수 지역 검색 시 각 권역에서 최소 2개 정류소가 포함되도록 보정합니다(총 10개 상한).
        if activeRegions.count > 1 {
            for region in activeRegions {
                let candidates = sortedStations.filter { pair in
                    pair.station.providerSources.contains {
                        routeProvider(apiSource: $0.apiSource, region: pair.station.region) == region
                    }
                }.prefix(2)
                for pair in candidates where selectedMap.count < 10 {
                    if selectedMap[pair.station.id] == nil {
                        selectedOrder.append(pair.station.id)
                        selectedMap[pair.station.id] = pair
                    }
                }
            }
        }

        // 정류소별 경유 노선 API 조회 단위 모델입니다.
        struct StationRouteQuery: Sendable {
            // 조회할 지역 API 제공자(서울·경기·인천)입니다.
            let provider: SearchRegion

            // API 요청에 사용할 정류소 조회 ID(서울 ARS / 경기·인천 정류소 ID)입니다.
            let queryId: String

            // 노선 설명 fallback("OO정류소 경유")에 쓸 정류소 이름입니다.
            let stationName: String

            // 기준 좌표에서 이 정류소까지의 거리(미터)입니다.
            let distanceMeters: Int

            // 도시 코드입니다.
            let cityCode: String
        }

        // 중복 없이 정렬된 정류소 경유 노선 질의 목록을 구성하기 위한 컬렉션입니다.
        var queryKeysOrder: [String] = []
        var uniqueQueries: [String: StationRouteQuery] = [:]

        // 선택된 정류소의 제공처별 조회 ID(서울 ARS / 경기·인천 stationId)를 추출해 중복 요청을 제거합니다.
        for id in selectedOrder {
            guard let (station, distanceMeters) = selectedMap[id] else { continue }
            let sources = station.providerSources
            for source in sources {
                guard let provider = routeProvider(apiSource: source.apiSource, region: station.region),
                      activeRegions.contains(provider) else {
                    continue
                }
                // 지역 API 규격에 맞는 정류소 식별자(서울은 ARS 번호, 경기는 GGB 제거 ID, 인천은 bstopId)를 꺼냅니다.
                let queryId: String
                switch provider {
                case .SEOUL:
                    queryId = source.arsId
                        .components(separatedBy: CharacterSet(charactersIn: "·,/|"))
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .first { !$0.isEmpty && $0.contains { $0 != "0" } } ?? ""
                case .GYEONGGI:
                    let cleanId = source.stationId.trimmingCharacters(in: .whitespacesAndNewlines)
                    queryId = cleanId.hasPrefix("GGB") ? String(cleanId.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines) : cleanId
                case .INCHEON:
                    queryId = source.stationId.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                guard !queryId.isEmpty else { continue }
                let key = "\(provider.rawValue)|\(queryId)"
                // 같은 정류소 조회 키가 이미 있으면 더 가까운 거리 기준의 정보로 덮어쓰고, 없으면 새로 추가합니다.
                if let existing = uniqueQueries[key] {
                    if distanceMeters < existing.distanceMeters {
                        uniqueQueries[key] = StationRouteQuery(
                            provider: provider,
                            queryId: queryId,
                            stationName: station.stationName,
                            distanceMeters: distanceMeters,
                            cityCode: station.cityCode
                        )
                    }
                } else {
                    queryKeysOrder.append(key)
                    uniqueQueries[key] = StationRouteQuery(
                        provider: provider,
                        queryId: queryId,
                        stationName: station.stationName,
                        distanceMeters: distanceMeters,
                        cityCode: station.cityCode
                    )
                }
            }
        }

        // 거리순 상위 12개 정류소 질의로 제한한 뒤 동시 4개 세마포어로 병렬 조회합니다.
        let queries = queryKeysOrder
            .compactMap { uniqueQueries[$0] }
            .sorted { $0.distanceMeters < $1.distanceMeters }
            .prefix(12)
        if queries.isEmpty {
            setPartialFailures(stationFailures)
            return []
        }

        // 한 번에 최대 4개 정류소만 경유 노선 API를 호출하도록 세마포어로 동시성을 제한합니다.
        let semaphore = CoordinatorSemaphore(limit: 4)
        let outcomes: [(query: StationRouteQuery, result: Result<[StationSearchResult], Error>)] =
            await withTaskGroup(of: (StationRouteQuery, Result<[StationSearchResult], Error>).self) { group in
                for query in queries {
                    group.addTask {
                        await semaphore.withPermit {
                            let res = await runCoordinatorTimed(seconds: 6.5) { () -> [StationSearchResult] in
                                let rawRoutes: [StationSearchResult]
                                // 제공처별 정류소 경유 노선 조회 API를 호출합니다.
                                switch query.provider {
                                case .SEOUL:
                                    rawRoutes = try await self.seoul.fetchRoutesByStation(arsId: query.queryId)
                                case .GYEONGGI:
                                    rawRoutes = try await self.gyeonggi.fetchRoutesByStation(stationId: query.queryId)
                                case .INCHEON:
                                    rawRoutes = await self.incheon.fetchRoutesByStation(bstopId: query.queryId)
                                }
                                // apiSource가 비어 있으면 채우고, 기·종점 설명이 없으면 "OO정류소 경유"로 임시 설명을 넣습니다.
                                return rawRoutes.map { route in
                                    let withSource = route.apiSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        ? route.copy(apiSource: query.provider.capitalApiSource)
                                        : route
                                    if withSource.routeDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                                        !query.stationName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        return withSource.copy(routeDescription: "\(query.stationName) 경유")
                                    }
                                    return withSource
                                }
                            }
                            return (query, res)
                        }
                    }
                }
                var collected: [(StationRouteQuery, Result<[StationSearchResult], Error>)] = []
                for await outcome in group {
                    collected.append(outcome)
                }
                return collected
            }

        try Task.checkCancellation()

        // 실패한 제공처를 집계해 부분 실패 상태를 갱신하고, 성공 결과를 정류소 거리순으로 합칩니다.
        let queriedProviders = Set(queries.map(\.provider))
        let succeededProviders = Set(outcomes.compactMap { outcome -> SearchRegion? in
            if case .success = outcome.result { return outcome.query.provider }
            return nil
        })
        let failedRouteProviders = queriedProviders.subtracting(succeededProviders)
        var allFailedProviders = stationFailures
        for region in failedRouteProviders where !allFailedProviders.contains(region.regionName) {
            allFailedProviders.append(region.regionName)
        }
        // 모든 제공처 조회가 전부 실패했으면 첫 번째 에러를 던집니다.
        if succeededProviders.isEmpty, let firstFailure = outcomes.first(where: {
            if case .failure = $0.result { return true }
            return false
        }) {
            if case .failure(let error) = firstFailure.result {
                throw error
            }
        }
        setPartialFailures(allFailedProviders)

        // 성공한 결과들을 정류소 거리 가까운 순으로 이어 붙입니다.
        let orderedRoutes: [StationSearchResult] = outcomes
            .compactMap { outcome -> (Int, [StationSearchResult])? in
                guard case .success(let routes) = outcome.result else { return nil }
                return (outcome.query.distanceMeters, routes)
            }
            .sorted { $0.0 < $1.0 }
            .flatMap(\.1)

        // 중복 노선을 제거한 뒤, 기·종점("기점 ↔ 종점")이 빠진 노선들을 보강해 최종 반환합니다.
        return try await enrichRouteEndpoints(deduplicateRouteSearchResults(orderedRoutes))
    }

    // MARK: 노선 기·종점 정보 보강

    // 주변 경유 노선 결과에 "기점 ↔ 종점" 설명이 누락된 경우 메모리 캐시 또는 노선 검색/상세 API로 보강합니다.
    private func enrichRouteEndpoints(_ routes: [StationSearchResult]) async throws -> [StationSearchResult] {
        guard !routes.isEmpty else { return routes }
        // 캐시 키별로 최종 확보한 "기점 ↔ 종점" 문자열을 담는 딕셔너리입니다.
        var resolvedByKey: [String: String] = [:]
        // 캐시에도 없어 추가 조회가 필요한 노선 목록입니다.
        var pending: [(route: StationSearchResult, provider: SearchRegion, cacheKey: String)] = []

        // 1단계: 이미 기·종점이 포함된 항목은 캐시에 저장하고, 누락 항목은 메모리 캐시 조회 또는 추가 조회 대상으로 분류합니다.
        for route in routes {
            guard let provider = routeProvider(apiSource: route.apiSource, region: route.region) else { continue }
            let canonicalId = canonicalBusRouteId(route.stationId)
            guard !canonicalId.isEmpty else { continue }
            let cacheKey = "\(provider.rawValue):\(canonicalId)"
            if route.routeDescription.contains("↔") {
                NearbyEndpointCacheStorage.shared.set(route.routeDescription, for: cacheKey)
            } else if let cached = NearbyEndpointCacheStorage.shared.get(cacheKey),
                      !cached.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      cached.contains("↔") {
                resolvedByKey[cacheKey] = cached
            } else {
                pending.append((route, provider, cacheKey))
            }
        }

        // 2단계: 기·종점이 누락된 노선 번호로 키워드 재검색을 병렬 수행해 기·종점 설명을 보강합니다.
        if !pending.isEmpty {
            var seenSearchKeys: Set<String> = []
            var searchQueries: [(provider: SearchRegion, term: String)] = []
            // 같은 노선 번호로 중복 검색하지 않도록 제공처·검색어 단위로 중복을 제거합니다.
            for (route, provider, _) in pending {
                let term = stripVillageAndParen(route.stationName, stripVillage: provider == .GYEONGGI)
                guard !term.isEmpty else { continue }
                let dedupeKey = "\(provider.rawValue)|\(term)"
                if seenSearchKeys.insert(dedupeKey).inserted {
                    searchQueries.append((provider, term))
                }
            }

            // 최대 6개씩 병렬로 노선 번호 키워드 재검색을 실행합니다.
            let semaphore = CoordinatorSemaphore(limit: 6)
            let searchResults: [StationSearchResult] = try await withThrowingTaskGroup(of: [StationSearchResult].self) { group in
                for (provider, term) in searchQueries {
                    group.addTask {
                        await semaphore.withPermit {
                            (try? await runCoordinatorTimedOrNil(seconds: 10.0) {
                                try await self.routesIn(provider, keyword: term)
                            }) ?? []
                        }
                    }
                }
                var collected: [StationSearchResult] = []
                for try await items in group {
                    collected.append(contentsOf: items)
                }
                return collected
            }

            // 재검색 결과에서 "기점 ↔ 종점"이 들어 있는 항목을 찾아 결과 맵과 메모리 캐시에 저장합니다.
            for cand in searchResults {
                guard cand.routeDescription.contains("↔"),
                      let provider = routeProvider(apiSource: cand.apiSource, region: cand.region) else {
                    continue
                }
                let canonicalId = canonicalBusRouteId(cand.stationId)
                guard !canonicalId.isEmpty else { continue }
                let cacheKey = "\(provider.rawValue):\(canonicalId)"
                resolvedByKey[cacheKey] = cand.routeDescription
                NearbyEndpointCacheStorage.shared.set(cand.routeDescription, for: cacheKey)
            }

            // 3단계: 키워드 검색으로도 기·종점이 비어 있는 인천 노선은 노선 상세 API(최대 10건)로 한 번 더 보강합니다.
            let remainingInfo = pending.filter { item in
                item.provider == .INCHEON &&
                resolvedByKey[item.cacheKey] == nil
            }.prefix(10)

            if !remainingInfo.isEmpty {
                let infoResults: [(String, String)] = try await withThrowingTaskGroup(of: (String, String).self) { group in
                    for (route, provider, cacheKey) in remainingInfo {
                        group.addTask {
                            await semaphore.withPermit {
                                let info: BusRouteInfo? = (try? await runCoordinatorTimedOrNil(seconds: 4.0) { () async throws -> BusRouteInfo? in
                                    switch provider {
                                    case .INCHEON:
                                        return await self.incheon.fetchRouteInfo(
                                            routeId: route.stationId,
                                            includeStationDistanceFallback: false
                                        )
                                    default:
                                        return nil
                                    }
                                }) ?? nil
                                // 기점과 종점이 모두 비어 있지 않으면 "기점 ↔ 종점" 형태로 조립합니다.
                                let endpoints: String
                                if let info {
                                    endpoints = [info.startStation, info.endStation]
                                        .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                                        .joined(separator: " ↔ ")
                                } else {
                                    endpoints = ""
                                }
                                return (cacheKey, endpoints)
                            }
                        }
                    }
                    var list: [(String, String)] = []
                    for try await item in group {
                        list.append(item)
                    }
                    return list
                }

                // 노선 상세 API로 얻은 기·종점 문자열도 결과 맵과 메모리 캐시에 저장합니다.
                for (cacheKey, endpoints) in infoResults where endpoints.contains("↔") {
                    resolvedByKey[cacheKey] = endpoints
                    NearbyEndpointCacheStorage.shared.set(endpoints, for: cacheKey)
                }
            }
        }

        // 보강된 기·종점이 하나도 없으면 원본 배열을 그대로 반환합니다.
        if resolvedByKey.isEmpty { return routes }
        // 기·종점이 비어 있던 노선 항목에만 보강된 설명을 덮어써서 반환합니다.
        return routes.map { route in
            if route.routeDescription.contains("↔") { return route }
            guard let provider = routeProvider(apiSource: route.apiSource, region: route.region) else { return route }
            let canonicalId = canonicalBusRouteId(route.stationId)
            let cacheKey = "\(provider.rawValue):\(canonicalId)"
            if let resolved = resolvedByKey[cacheKey],
               !resolved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return route.copy(routeDescription: resolved)
            }
            return route
        }
    }
}
