import Foundation
import Observation
import SwiftUI
import WidgetKit

// MARK: - 즐겨찾기 영구 저장소 (지역별 분리 및 위젯 동기화)

// 사용자가 등록한 즐겨찾기 버스 목록을 지역별로 저장·로드·정렬·편집하고 위젯 데이터를 동기화하는 저장소입니다.
@Observable
@MainActor
final class FavoriteBusStore {
    // MARK: 프로퍼티

    // 앱 전역에서 공유해 사용하는 싱글톤 인스턴스입니다.
    static let shared = FavoriteBusStore()

    // 현재 선택된 지역 설정에 맞춰 불러온 즐겨찾기 버스 목록입니다.
    private(set) var favorites: [FavoriteBus] = []
    // 즐겨찾기 변경 감지를 위해 저장 시마다 증가하는 개정 번호입니다.
    private(set) var revision: Int = 0

    // 예전 단일 저장 방식에서 사용하던 UserDefaults 키 이름입니다.
    private let legacyStorageKey = "favorite_buses"
    // 즐겨찾기 목록을 영구 저장할 UserDefaults 인스턴스입니다.
    private let defaults: UserDefaults

    // MARK: 초기화

    // UserDefaults를 주입받아 초기 즐겨찾기 데이터를 즉시 불러옵니다.
    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    // MARK: 즐겨찾기 조회 및 편집

    // 지정한 검색 지역에 해당하는 UserDefaults 저장 키 문자열을 반환합니다.
    static func storageKey(for region: SearchRegion) -> String {
        "favorite_buses_\(region.storageSuffix)"
    }

    // 현재 선택된 검색 지역 설정에 맞춰 즐겨찾기 목록을 다시 불러옵니다.
    func reload() {
        load()
    }

    // 지정한 정류소·노선·방면 조합이 즐겨찾기에 등록되어 있는지 확인합니다.
    func isFavorite(
        stationArsId: String,
        busRouteId: String,
        destination: String = "",
        nextStationName: String = "",
        stationId: String = ""
    ) -> Bool {
        let targetArs = stationArsId.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetRoute = busRouteId.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetNext = nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetStId = stationId.trimmingCharacters(in: .whitespacesAndNewlines)

        // 정류소 식별자(ARS 또는 정류소 ID)나 노선 ID가 비어 있으면 판별할 수 없으므로 false를 반환합니다.
        if (targetArs.isEmpty && targetStId.isEmpty) || targetRoute.isEmpty {
            return false
        }
        return favorites.contains { fav in
            matchesFavoriteBus(
                favorite: fav,
                stationArsId: targetArs,
                routeId: targetRoute,
                nextStationName: targetNext,
                stationId: targetStId
            )
        }
    }

    // 즐겨찾기 항목을 추가하거나 이미 존재하면 제거합니다.
    func toggle(
        station: StationSearchResult,
        arrival: UnifiedBusArrival,
        busType: String,
        nextStationName: String
    ) {
        let targetStId = station.stationId.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetArs = station.arsId.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetRoute = arrival.busRouteId.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetNext = nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)

        // 도착 정보나 정류소 정보에서 API 제공 지역을 추론하고, 없으면 현재 설정 지역을 기본값으로 씁니다.
        let resolvedRegion = routeProvider(
            apiSource: arrival.apiSource.isEmpty ? station.apiSource : arrival.apiSource,
            region: arrival.region.isEmpty ? station.region : arrival.region
        ) ?? AppSettings.shared.searchRegion

        // 이미 같은 정류소·노선·방면 항목이 있으면 삭제하고, 없으면 새 즐겨찾기 항목을 만들어 추가합니다.
        if let index = favorites.firstIndex(where: { fav in
            matchesFavoriteBus(
                favorite: fav,
                stationArsId: targetArs,
                routeId: targetRoute,
                nextStationName: targetNext,
                stationId: targetStId
            )
        }) {
            favorites.remove(at: index)
        } else {
            let apiSource = !arrival.apiSource.isEmpty
                ? arrival.apiSource
                : (!station.apiSource.isEmpty ? station.apiSource : resolvedRegion.apiSource)
            let cityCode = !arrival.cityCode.isEmpty ? arrival.cityCode : station.cityCode
            favorites.append(
                FavoriteBus(
                    stationName: station.stationName,
                    stationArsId: targetArs,
                    busRouteId: targetRoute,
                    busNumber: arrival.busNumber,
                    destination: arrival.destination,
                    busType: busType,
                    nextStationName: targetNext,
                    routeType: arrival.routeType,
                    region: arrival.region.isEmpty ? resolvedRegion.regionName : arrival.region,
                    stationId: targetStId,
                    apiSource: apiSource,
                    cityCode: cityCode
                )
            )
        }
        save()
    }

    // 지정한 즐겨찾기 노선 한 건을 제거하고 저장합니다.
    func removeFavorite(_ favorite: FavoriteBus) {
        favorites.removeAll { $0.id == favorite.id }
        save()
    }

    // 정류소 그룹 키에 속한 모든 즐겨찾기 노선을 일괄 삭제합니다.
    func removeStationGroup(groupKey: String) {
        let targetKey = groupKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let keys = mergedStationGroupKeys(favorites)
        favorites.removeAll { (keys[$0.id] ?? $0.stationGroupKey) == targetKey }
        save()
    }

    // 지정한 정류소 ARS 번호를 가진 모든 즐겨찾기 항목을 일괄 삭제합니다.
    func removeStationGroup(stationArsId: String) {
        favorites.removeAll { $0.stationArsId == stationArsId }
        save()
    }

    // 지정한 정류소 카드 그룹을 위 또는 아래로 한 칸 이동시킵니다.
    func moveStationGroup(groupKey: String, moveUp: Bool) {
        let keys = mergedStationGroupKeys(favorites)
        // 현재 표시 순서대로 고유 정류소 그룹 키 목록을 수집합니다.
        var groups: [String] = []
        for fav in favorites {
            let k = keys[fav.id] ?? fav.stationGroupKey
            if !groups.contains(k) { groups.append(k) }
        }
        let targetKey = groupKey.trimmingCharacters(in: .whitespacesAndNewlines)
        // 이동 대상 그룹과 인접 목표 인덱스가 유효한 범위인지 확인합니다.
        guard let currentIndex = groups.firstIndex(of: targetKey) else { return }
        let targetIndex = moveUp ? currentIndex - 1 : currentIndex + 1
        guard groups.indices.contains(targetIndex) else { return }

        // 그룹 순서를 맞바꾼 뒤 전체 즐겨찾기 배열을 새 그룹 순서대로 재정렬해 저장합니다.
        groups.swapAt(currentIndex, targetIndex)
        favorites = groups.flatMap { key in favorites.filter { (keys[$0.id] ?? $0.stationGroupKey) == key } }
        save()
    }

    // 드래그 앤 드롭(`.onMove`)으로 전달된 오프셋에 맞춰 정류소 카드 그룹 순서를 재배치합니다.
    func moveStationGroup(from source: IndexSet, to destination: Int) {
        let keys = mergedStationGroupKeys(favorites)
        // 현재 화면에 나열된 순서대로 정류소 그룹 키 배열을 만듭니다.
        var groupKeys: [String] = []
        for fav in favorites {
            let k = keys[fav.id] ?? fav.stationGroupKey
            if !groupKeys.contains(k) { groupKeys.append(k) }
        }
        groupKeys.move(fromOffsets: source, toOffset: destination)
        favorites = groupKeys.flatMap { key in favorites.filter { (keys[$0.id] ?? $0.stationGroupKey) == key } }
        save()
    }

    // 특정 지역 키에 실제로 저장되어 있는 즐겨찾기 개수를 반환합니다.
    func storedCount(for region: SearchRegion) -> Int {
        decodeFavorites(from: defaults.data(forKey: regionStorageKey(region)), defaultRegion: region).count
    }

    // 현재 선택 지역과 무관하게 전체 수도권 즐겨찾기를 읽어 위젯 선택지/스냅샷 구성에 제공합니다.
    func readAllForWidget() -> [FavoriteBus] {
        var result: [FavoriteBus] = []
        for region in SearchRegion.allCases {
            let key = Self.storageKey(for: region)
            let data = defaults.data(forKey: key)
                ?? (region == .SEOUL ? defaults.data(forKey: legacyStorageKey) : nil)
            result.append(contentsOf: decodeFavorites(from: data, defaultRegion: region))
        }
        return result
    }

    // 즐겨찾기 항목의 API 소스와 지역 정보로 어느 지역 저장소에 속하는지 결정합니다.
    func storageRegion(for fav: FavoriteBus, fallback: SearchRegion? = nil) -> SearchRegion {
        if let resolved = routeProvider(apiSource: fav.apiSource, region: fav.region) {
            return resolved
        }
        if fav.busRouteId.hasPrefix("ICB") || fav.region == "인천" {
            return .INCHEON
        }
        return fallback ?? AppSettings.shared.searchRegion
    }

    // MARK: 내부 저장 및 마이그레이션 로직

    // 현재 사용자 설정에서 활성화된 지역 목록을 순서대로 반환합니다.
    private func activeStorageRegions() -> [SearchRegion] {
        let settings = AppSettings.shared
        // 수도권 통합 선택 상태이면 서울·인천·경기 순서를 모두 포함합니다.
        if settings.isCapitalAreaSelected {
            return [.SEOUL, .INCHEON, .GYEONGGI]
        }
        let selected = settings.orderedSelectedRegions
        return selected.isEmpty ? [.SEOUL] : selected
    }

    // 지역별 UserDefaults 키를 반환하며, 예전 단일 키 데이터가 남아 있으면 서울 키로 자동 이관합니다.
    private func regionStorageKey(_ region: SearchRegion) -> String {
        let key = Self.storageKey(for: region)
        // 기존 단일 키(`favorite_buses`) 데이터를 서울 키로 자동 이관합니다.
        if region == .SEOUL, defaults.object(forKey: key) == nil,
           let legacyData = defaults.data(forKey: legacyStorageKey) {
            defaults.set(legacyData, forKey: key)
        }
        return key
    }

    // 활성화된 지역들의 즐겨찾기 데이터를 읽어 중복 ID를 제거한 뒤 메모리에 반영합니다.
    private func load() {
        var loaded: [FavoriteBus] = []
        var seenIds = Set<String>()
        for region in activeStorageRegions() {
            let decoded = decodeFavorites(
                from: defaults.data(forKey: regionStorageKey(region)),
                defaultRegion: region
            )
            for fav in decoded where seenIds.insert(fav.id).inserted {
                loaded.append(fav)
            }
        }
        favorites = loaded
        revision += 1
        syncWidgetOptionsSnapshot()
    }

    // 메모리상의 즐겨찾기 목록을 각 항목의 소속 지역별 저장 키에 나누어 저장하고 위젯을 갱신합니다.
    private func save() {
        let activeRegions = activeStorageRegions()
        let defaultRegion = activeRegions.first ?? AppSettings.shared.searchRegion
        let activeSet = Set(activeRegions)

        // 각 즐겨찾기 버스를 저장 대상 지역 버킷으로 분류합니다.
        var grouped: [SearchRegion: [FavoriteBus]] = [:]
        for fav in favorites {
            let resolved = storageRegion(for: fav, fallback: defaultRegion)
            let bucket = activeSet.contains(resolved) ? resolved : defaultRegion
            grouped[bucket, default: []].append(fav)
        }

        // 활성화된 모든 지역 키에 분류된 목록을 기록합니다.
        for region in activeRegions {
            writeFavorites(grouped[region] ?? [], toKey: regionStorageKey(region))
        }
        revision += 1
        notifyWidgetFavoritesChanged()
    }

    // JSON 바이너리에서 즐겨찾기 목록을 디코딩하고 누락된 버스 유형·지역·API 소스 값을 보정합니다.
    private func decodeFavorites(from data: Data?, defaultRegion: SearchRegion) -> [FavoriteBus] {
        guard let data, !data.isEmpty else { return [] }
        guard let rawList = try? JSONDecoder().decode([FavoriteBus].self, from: data) else {
            return []
        }
        return rawList.map { raw in
            let busRegion = raw.region.isEmpty ? defaultRegion.regionName : raw.region
            // 과거 저장 데이터에 routeType이 없더라도 기존 busType이 유효하면 그대로 살리고, 아니면 재계산합니다.
            let resolvedBusType: String
            if raw.routeType.trimmingCharacters(in: .whitespaces).isEmpty,
               !raw.busType.trimmingCharacters(in: .whitespaces).isEmpty,
               !isHangangBusRoute(displayType: raw.busType, routeType: raw.routeType, busNumber: raw.busNumber),
               !(busRegion == "서울" && raw.busType == "일반버스"),
               ["서울", "인천", "경기", "GGB"].contains(busRegion) {
                resolvedBusType = normalizeBusTypeName(raw.busType)
            } else {
                resolvedBusType = UnifiedBusArrival(
                    busRouteId: raw.busRouteId,
                    busNumber: raw.busNumber,
                    destination: "",
                    firstStatus: "",
                    secondStatus: "",
                    congestion: "",
                    region: busRegion,
                    routeType: raw.routeType.isEmpty ? raw.busType : raw.routeType,
                    apiSource: raw.apiSource
                ).displayType
            }
            let fallbackSource = SearchRegion.allCases.first { $0.regionName == busRegion }?.capitalApiSource ?? "SEOUL"
            return FavoriteBus(
                id: raw.id,
                stationName: raw.stationName,
                stationArsId: raw.stationArsId,
                busRouteId: raw.busRouteId,
                busNumber: raw.busNumber,
                destination: raw.destination,
                busType: resolvedBusType,
                nextStationName: raw.nextStationName,
                routeType: raw.routeType,
                region: busRegion,
                stationId: raw.stationId,
                apiSource: raw.apiSource.isEmpty ? fallbackSource : raw.apiSource,
                cityCode: raw.cityCode
            )
        }
    }

    // 즐겨찾기 배열을 JSON으로 인코딩해 지정한 UserDefaults 키에 저장합니다.
    private func writeFavorites(_ list: [FavoriteBus], toKey key: String) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        defaults.set(data, forKey: key)
    }

    // 최신 즐겨찾기 정류소·노선 선택지 목록을 App Group 공유 저장소로 동기화합니다.
    private func syncWidgetOptionsSnapshot() {
        let all = readAllForWidget()
        let groups = buildFavoriteStationGroups(from: all)
        let now = Date()

        var stopOptions: [WidgetFavoriteStopOption] = []
        var routeOptions: [WidgetFavoriteRouteOption] = []

        // 위젯 설정 화면에서 고를 수 있도록 정류소 옵션과 개별 노선 옵션을 함께 생성합니다.
        for group in groups {
            var regions: [String] = []
            var seenRegions = Set<String>()
            for item in group.favorites where seenRegions.insert(item.region).inserted {
                regions.append(item.region)
            }

            let cleanedArs = formatDisplayArsId(group.stationArsId)
            stopOptions.append(
                WidgetFavoriteStopOption(
                    groupKey: group.groupKey,
                    stationName: group.stationName,
                    arsId: cleanedArs,
                    regionLabel: regions.joined(separator: "·"),
                    regionKeys: regions,
                    routeCount: group.favorites.count,
                    updatedAt: now
                )
            )

            // 해당 정류소 그룹 안에 포함된 개별 즐겨찾기 노선들을 위젯 노선 선택지로 변환합니다.
            for item in group.favorites {
                let routeKey = makeWidgetRouteKey(
                    groupKey: group.groupKey,
                    region: item.region,
                    stationId: item.stationId,
                    routeId: item.busRouteId,
                    busNumber: item.busNumber,
                    nextStationName: item.nextStationName
                )
                routeOptions.append(
                    WidgetFavoriteRouteOption(
                        routeKey: routeKey,
                        groupKey: group.groupKey,
                        region: item.region,
                        stationId: item.stationId,
                        arsId: item.stationArsId,
                        routeId: item.busRouteId,
                        busNumber: item.busNumber,
                        busType: item.busType,
                        destination: item.destination,
                        nextStationName: item.nextStationName,
                        updatedAt: now
                    )
                )
            }
        }

        WidgetSharedStore.saveFavoriteStopOptions(stopOptions)
        WidgetSharedStore.saveFavoriteRouteOptions(routeOptions)
    }

    // 위젯 선택지 스냅샷을 갱신하고 시스템에 모든 위젯 타임라인을 새로 그리도록 요청합니다.
    private func notifyWidgetFavoritesChanged() {
        syncWidgetOptionsSnapshot()
        WidgetCenter.shared.reloadAllTimelines()
    }
}

// MARK: - 즐겨찾기 일치 판별 헬퍼

// 즐겨찾기 항목이 주어진 정류소(ID/ARS) 및 노선·방면과 일치하는지 판정합니다.
nonisolated func matchesFavoriteBus(
    favorite: FavoriteBus,
    stationArsId: String,
    routeId: String,
    nextStationName: String,
    stationId: String
) -> Bool {
    let splitSeparators = CharacterSet(charactersIn: "·,/|")
    // 비교 대상 정류소의 ARS 번호들과 정류소 ID 토큰들을 분리해 정리합니다.
    let targetArsTokens = stationArsId
        .components(separatedBy: splitSeparators)
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && $0 != "0" && $0 != "00000" && $0 != "-" }
    let targetIdTokens = stationId
        .split(separator: "|")
        .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }

    // 저장된 즐겨찾기 정류소의 ARS 번호들과 정류소 ID 토큰들을 분리해 정리합니다.
    let favArsTokens = favorite.stationArsId
        .components(separatedBy: splitSeparators)
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty && $0 != "0" && $0 != "00000" && $0 != "-" }
    let favIdTokens = favorite.stationId
        .split(separator: "|")
        .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }

    // 1단계: 정류소 ID가 양쪽 모두 있으면 ID 일치로, 없으면 ARS 번호 겹침 여부로 같은 정류소인지 판별합니다.
    let isSameStation: Bool
    if !targetIdTokens.isEmpty && !favIdTokens.isEmpty {
        isSameStation = targetIdTokens.contains { t in
            let cleanT = t.hasPrefix("GGB") ? String(t.dropFirst(3)) : t
            return favIdTokens.contains { f in
                let cleanF = f.hasPrefix("GGB") ? String(f.dropFirst(3)) : f
                return t == f || (cleanT == cleanF && cleanT.count >= 8)
            }
        }
    } else if !targetArsTokens.isEmpty && !favArsTokens.isEmpty {
        isSameStation = targetArsTokens.contains { favArsTokens.contains($0) }
    } else {
        isSameStation = favorite.stationArsId.trimmingCharacters(in: .whitespacesAndNewlines) ==
            stationArsId.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // 2단계: 노선 ID 또는 노선 번호가 일치하는지 확인합니다.
    let trimmedRoute = routeId.trimmingCharacters(in: .whitespacesAndNewlines)
    let isSameRoute = favorite.busRouteId.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedRoute ||
        favorite.busNumber.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedRoute

    // 3단계: 양쪽 모두 다음 정류소 이름(방면) 정보가 있으면 상·하행 구분을 위해 방면까지 일치해야 합니다.
    let trimmedNext = nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)
    let favNext = favorite.nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)
    if isSameStation && isSameRoute && !trimmedNext.isEmpty && !favNext.isEmpty {
        return favNext == trimmedNext
    }
    return isSameStation && isSameRoute
}

// 구분자로 연결된 ARS 문자열에서 유효한 5자리 숫자 ARS 번호 배열만 추출합니다.
nonisolated func arsIds(_ ids: String) -> [String] {
    ids.components(separatedBy: CharacterSet(charactersIn: "·,/|"))
        .map { $0.replacingOccurrences(of: "-", with: "").filter { !$0.isWhitespace } }
        .filter { $0.count == 5 && $0.allSatisfy(\.isNumber) && $0 != "00000" }
}

// MARK: - 즐겨찾기 도착 정보 메모리 캐시 및 일괄 조회

// 동일한 정류소 카드로 묶어 표시하기 위한 정류소 그룹 모델입니다.
struct FavoriteStationGroup: Identifiable, Hashable {
    // MARK: 프로퍼티
    // 정류소 카드를 구분하고 정렬·삭제할 때 사용하는 고유 그룹 키입니다.
    let groupKey: String
    // 카드 상단에 표시할 정류소 이름입니다.
    let stationName: String
    // 카드 부제목에 표시할 정류소 ARS 번호 문자열입니다.
    let stationArsId: String
    // 이 정류소에 속한 즐겨찾기 버스 노선 목록입니다.
    let favorites: [FavoriteBus]

    // SwiftUI 목록 식별자로 그룹 키를 반환합니다.
    var id: String { groupKey }
}

// 동일 API 엔드포인트(정류소)에 대해 한 번만 네트워크 요청을 보내기 위한 내부 요청 대상 모델입니다.
private struct FavoriteFetchTarget: Sendable {
    // MARK: 프로퍼티
    // 제공처·정류소 ID·ARS 조합으로 만든 중복 방지 요청 키입니다.
    let requestKey: String
    // API 제공처 식별자(SEOUL, INCHEON, GBIS 등)입니다.
    let source: String
    // 지역명(서울, 인천, 경기)입니다.
    let region: String
    // 정류소 고유 ID입니다.
    let stationId: String
    // 정류소 ARS 번호입니다.
    let arsId: String
    // 시/군 코드입니다.
    let cityCode: String
    // 이 정류소에서 걸러낼 즐겨찾기 노선 ID 집합입니다.
    let routeIds: Set<String>
}

// 즐겨찾기 화면의 실시간 도착 정보와 TOPIS 공지 목록을 메모리에 캐시하고 병렬로 갱신하는 스토어입니다.
@Observable
@MainActor
final class FavoriteArrivalsCacheStore {
    // MARK: 프로퍼티

    // 앱 전역에서 공유해 사용하는 캐시 스토어 인스턴스입니다.
    static let shared = FavoriteArrivalsCacheStore()

    // 즐겨찾기 항목 ID별로 매칭된 최신 버스 도착 정보 캐시입니다.
    var arrivalCache: [String: UnifiedBusArrival] = [:]
    // 정류소 엔드포인트 키별로 받아온 도착 노선 목록 캐시입니다.
    var stationArrivals: [String: [UnifiedBusArrival]] = [:]
    // 홈 화면 상단 배너 및 공지 목록에 공유하는 TOPIS 공지사항 목록입니다.
    var notices: [TopisNotice] = []

    // 중복 병렬 요청을 막기 위한 로딩 진행 중 여부 플래그입니다.
    private var isLoadingArrivals = false

    // MARK: 초기화

    // 외부에서 임의로 생성하지 못하도록 private 생성자로 제한합니다.
    private init() {}

    // MARK: 도착 정보 일괄 로드 및 위젯 동기화

    // 즐겨찾기 버스들의 도착 정보를 API 엔드포인트별로 묶어 병렬 조회하고 위젯 스냅샷을 갱신합니다.
    func loadArrivals(favorites: [FavoriteBus], useCached: Bool = false) async {
        // 이미 다른 갱신 작업이 돌고 있으면 중복 실행하지 않습니다.
        guard !isLoadingArrivals else { return }
        isLoadingArrivals = true
        defer { isLoadingArrivals = false }

        // 즐겨찾기가 비어 있으면 메모리 캐시와 위젯 스냅샷을 모두 초기화합니다.
        if favorites.isEmpty {
            arrivalCache = [:]
            stationArrivals = [:]
            WidgetSharedStore.saveStationSnapshots([:])
            WidgetCenter.shared.reloadAllTimelines()
            return
        }

        // 같은 정류소에 등록된 여러 버스를 하나의 API 호출로 묶기 위해 엔드포인트 키로 그룹화합니다.
        let groupedByEndpoint = Dictionary(grouping: favorites) { favorite in
            Self.endpointKey(for: favorite)
        }

        // 캐시 재사용 옵션이 켜져 있고 모든 엔드포인트가 이미 캐시에 있으면 네트워크 호출을 건너뜁니다.
        if useCached, groupedByEndpoint.keys.allSatisfy({ stationArrivals[$0] != nil }) {
            return
        }

        // 각 엔드포인트 그룹에서 필요한 요청 파라미터와 필터링할 노선 ID 집합을 조립합니다.
        let targets: [FavoriteFetchTarget] = groupedByEndpoint.compactMap { key, routes in
            guard let sample = routes.first else { return nil }
            let source = Self.resolvedApiSource(for: sample)
            let cityCode = routes
                .map { $0.cityCode.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty }) ?? ""
            let routeIds = Set(routes.map(\.busRouteId))
            return FavoriteFetchTarget(
                requestKey: key,
                source: source,
                region: sample.region,
                stationId: sample.stationId,
                arsId: sample.stationArsId,
                cityCode: cityCode,
                routeIds: routeIds
            )
        }

        // TaskGroup으로 모든 대상 정류소의 도착 정보를 동시에 비동기 조회합니다.
        let fetchedStations: [String: [UnifiedBusArrival]] = await withTaskGroup(
            of: (String, [UnifiedBusArrival]).self
        ) { group in
            for target in targets {
                group.addTask {
                    let arrivals = await Self.fetchStationArrivals(target: target)
                    // 해당 정류소에서 즐겨찾기된 노선 ID와 일치하는 항목만 추려 메모리를 절약합니다.
                    let filtered = arrivals.filter { arrival in
                        target.routeIds.contains(arrival.busRouteId) ||
                        target.routeIds.contains { canonicalBusRouteId($0) == canonicalBusRouteId(arrival.busRouteId) }
                    }
                    return (target.requestKey, filtered)
                }
            }

            var collected: [String: [UnifiedBusArrival]] = [:]
            for await (key, arrivals) in group {
                collected[key] = arrivals
            }
            return collected
        }

        // 작업 도중 취소되었다면 오래된 결과를 반영하지 않고 종료합니다.
        guard !Task.isCancelled else { return }

        // 조회된 정류소별 응답에서 각 즐겨찾기 항목(방면/행선지 포함)에 정확히 대응하는 도착 정보를 매칭합니다.
        var nextArrivalCache: [String: UnifiedBusArrival] = [:]
        for favorite in favorites {
            let key = Self.endpointKey(for: favorite)
            let arrivals = fetchedStations[key] ?? []
            let routeMatches = arrivals.filter {
                canonicalBusRouteId($0.busRouteId) == canonicalBusRouteId(favorite.busRouteId)
            }
            let match = routeMatches.first { isSameFavoriteArrival(favorite: favorite, arrival: $0) }
                ?? (routeMatches.count == 1 ? routeMatches.first : nil)
            if let match {
                nextArrivalCache[favorite.id] = match
            }
        }

        arrivalCache = nextArrivalCache
        stationArrivals = fetchedStations
        syncWidgetSnapshots(favorites: favorites, arrivalCache: nextArrivalCache)
    }

    // 즐겨찾기 항목의 `apiSource`가 비어 있을 때 지역명을 기준으로 기본 API 소스를 추론합니다.
    nonisolated static func resolvedApiSource(for favorite: FavoriteBus) -> String {
        let trimmed = favorite.apiSource.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return SearchRegion.allCases.first { $0.regionName == favorite.region }?.capitalApiSource ?? "SEOUL"
    }

    // 동일 정류소·동일 제공처 요청을 하나로 합치기 위한 캐시/요청 고유 키를 만듭니다.
    nonisolated static func endpointKey(for favorite: FavoriteBus) -> String {
        let source = resolvedApiSource(for: favorite)
        return "\(source)|\(favorite.stationId)|\(favorite.stationArsId)"
    }

    // 제공처(인천·경기·서울)에 맞는 서비스 API를 호출해 해당 정류소의 전체 도착 정보를 받아옵니다.
    private nonisolated static func fetchStationArrivals(target: FavoriteFetchTarget) async -> [UnifiedBusArrival] {
        let source = target.source
        guard routeProvider(apiSource: source, region: target.region)?.isEnabled != false else { return [] }
        let stationId = target.stationId.trimmingCharacters(in: .whitespacesAndNewlines)
        let arsId = target.arsId.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            // 인천 버스 API 조회 분기입니다.
            if source.caseInsensitiveCompare("INCHEON") == .orderedSame
                || source == "인천"
                || target.region == "인천" {
                return await IncheonBusService.shared.fetchArrivals(
                    bstopId: stationId.isEmpty ? arsId : stationId
                )
            }
            // 경기 버스(GBIS) API 조회 분기입니다.
            if source.caseInsensitiveCompare("GBIS") == .orderedSame
                || source == "경기"
                || target.region == "경기" {
                return try await GyeonggiBusService.shared.fetchArrivals(stationId: stationId)
            }

            // 서울 버스는 노선 ID를 함께 넘겨 최적의 정류소 조회 엔드포인트를 확인한 뒤 도착 정보를 조회합니다.
            let endpoint: StationSource
            if let routeID = target.routeIds.sorted().first {
                endpoint = await SeoulBusService.shared.arrivalSource(
                    stationId: stationId, arsId: arsId, routeId: routeID
                )
            } else {
                endpoint = StationSource(apiSource: source, stationId: stationId, arsId: arsId)
            }
            return await SeoulBusService.shared.fetchStationArrivals(
                stationId: endpoint.stationId, arsId: endpoint.arsId
            )
        } catch {
            return []
        }
    }

    // 즐겨찾기 노선과 실시간 도착 정보가 노선 ID뿐만 아니라 행선지·다음 정류장까지 일치하는지 확인합니다.
    private func isSameFavoriteArrival(favorite: FavoriteBus, arrival: UnifiedBusArrival) -> Bool {
        let sameRoute = arrival.busRouteId == favorite.busRouteId
            || canonicalBusRouteId(arrival.busRouteId) == canonicalBusRouteId(favorite.busRouteId)
        guard sameRoute else { return false }

        // 양쪽 행선지(종점)가 모두 있으면 서로 같아야 같은 방향 노선으로 봅니다.
        let favDest = favorite.destination.trimmingCharacters(in: .whitespacesAndNewlines)
        let arrDest = arrival.destination.trimmingCharacters(in: .whitespacesAndNewlines)
        if !favDest.isEmpty && !arrDest.isEmpty && favDest != arrDest {
            return false
        }

        // 양쪽 다음 정류소 이름이 모두 있으면 일치 여부를 추가로 검사합니다.
        let favNext = favorite.nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let arrNext = arrival.nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !favNext.isEmpty && !arrNext.isEmpty && favNext != arrNext {
            return false
        }

        return true
    }

    // 즐겨찾기 각 정류소별 최신 도착 정보를 App Group 위젯 스냅샷으로 저장하고 위젯을 새로고침합니다.
    private func syncWidgetSnapshots(
        favorites: [FavoriteBus],
        arrivalCache: [String: UnifiedBusArrival]
    ) {
        let groups = buildFavoriteStationGroups(from: favorites)
        let now = Date()
        var snapshots: [String: WidgetStationSnapshot] = [:]

        // 정류소 그룹마다 위젯에서 바로 렌더링할 수 있는 스냅샷 객체를 생성합니다.
        for group in groups {
            var regions: [String] = []
            var seenRegions = Set<String>()
            for fav in group.favorites where seenRegions.insert(fav.region).inserted {
                regions.append(fav.region)
            }

            let items: [WidgetRouteArrivalItem] = group.favorites.map { fav in
                let arrival = arrivalCache[fav.id]
                let firstStatus = arrival?.firstStatus ?? ""
                let secondStatus = arrival?.secondStatus ?? ""
                let resolvedDisplayType = arrival?.displayType ?? fav.busType
                let resolvedRegion = arrival?.colorRegion ?? fav.colorRegion
                let resolvedRouteType = (arrival?.routeType.isEmpty == false ? arrival?.routeType : fav.routeType) ?? ""

                // 첫 번째·두 번째 도착 차량의 혼잡도/잔여석 표시 문구를 계산합니다.
                let congestion1 = arrival.flatMap {
                    congestionDisplayInfo(
                        congestion: $0.congestion,
                        busNumber: $0.busNumber,
                        routeType: resolvedRouteType,
                        displayType: resolvedDisplayType,
                        region: resolvedRegion,
                        busRouteId: $0.busRouteId,
                        arrivalStatus: firstStatus
                    )?.text
                } ?? ""

                let congestion2 = arrival.flatMap {
                    congestionDisplayInfo(
                        congestion: $0.congestion2,
                        busNumber: $0.busNumber,
                        routeType: resolvedRouteType,
                        displayType: resolvedDisplayType,
                        region: resolvedRegion,
                        busRouteId: $0.busRouteId,
                        arrivalStatus: secondStatus
                    )?.text
                } ?? ""

                // 위젯 배지에 표시할 특수 차량 유형(예: 저상, 전기 등) 라벨을 구하는 내부 함수입니다.
                @MainActor
                func widgetVehicleLabel(type: String, status: String) -> String {
                    guard isArrivalOperating(status),
                          let label = vehicleTypeLabel(
                              type: type,
                              displayType: resolvedDisplayType,
                              routeType: resolvedRouteType,
                              busNumber: fav.busNumber,
                              region: arrival?.region ?? fav.region,
                              apiSource: arrival?.apiSource ?? fav.apiSource
                          ),
                          label != "일반" else {
                        return ""
                    }
                    return label
                }

                let routeKey = makeWidgetRouteKey(
                    groupKey: group.groupKey,
                    region: fav.region,
                    stationId: fav.stationId,
                    routeId: fav.busRouteId,
                    busNumber: fav.busNumber,
                    nextStationName: fav.nextStationName
                )

                return WidgetRouteArrivalItem(
                    routeKey: routeKey,
                    region: fav.region,
                    stationId: fav.stationId,
                    arsId: fav.stationArsId,
                    routeId: fav.busRouteId,
                    busNumber: fav.busNumber,
                    busType: fav.busType,
                    destination: arrival?.destination.isEmpty == false ? (arrival?.destination ?? fav.destination) : fav.destination,
                    nextStationName: fav.nextStationName,
                    arrmsg1: firstStatus,
                    arrmsg2: secondStatus,
                    congestion1: congestion1,
                    congestion2: congestion2,
                    vehicleType1: arrival.map { widgetVehicleLabel(type: $0.busType1, status: firstStatus) } ?? "",
                    vehicleType2: arrival.map { widgetVehicleLabel(type: $0.busType2, status: secondStatus) } ?? "",
                    firstRemainingSeconds: parseRemainingSeconds(from: firstStatus),
                    updatedAt: now
                )
            }

            snapshots[group.groupKey] = WidgetStationSnapshot(
                groupKey: group.groupKey,
                stationName: group.stationName,
                arsId: group.stationArsId,
                regionLabel: regions.joined(separator: "·"),
                items: items,
                updatedAt: now
            )
        }

        WidgetSharedStore.saveStationSnapshots(snapshots)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

// MARK: - 즐겨찾기 정류소 그룹화 및 남은 시간 파싱 도우미

// 동일 정류소의 즐겨찾기 항목들을 그룹 키별로 묶고, 그룹 내부 노선을 버스 유형/번호 순으로 정렬합니다.
@MainActor
func buildFavoriteStationGroups(from favorites: [FavoriteBus]) -> [FavoriteStationGroup] {
    var orderedKeys: [String] = []
    var groupMap: [String: [FavoriteBus]] = [:]

    // 서로 다른 지역 ID를 가진 동일 정류소들을 하나의 그룹 키로 묶습니다.
    let mergedKeys = mergedStationGroupKeys(favorites)
    for favorite in favorites {
        let key = mergedKeys[favorite.id] ?? favorite.stationGroupKey
        if groupMap[key] == nil {
            orderedKeys.append(key)
        }
        groupMap[key, default: []].append(favorite)
    }

    // 그룹 순서는 유지하되 각 정류소 카드 안의 버스 노선들은 유형 우선순위와 번호 순으로 정렬합니다.
    return orderedKeys.compactMap { key -> FavoriteStationGroup? in
        guard var favs = groupMap[key], let first = favs.first else { return nil }
        favs.sort { bus1, bus2 in
            let p1 = busTypePriority(bus1.busType)
            let p2 = busTypePriority(bus2.busType)
            if p1 != p2 { return p1 < p2 }
            return bus1.busNumber.localizedStandardCompare(bus2.busNumber) == .orderedAscending
        }

        // 카드 제목으로 쓸 정류소명은 괄호 방면 표기가 있거나 가장 상세한 이름을 우선합니다.
        let trimmedNames = favs
            .map { $0.stationName.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let groupStationName = trimmedNames.first(where: { !extractStationDirection($0).isEmpty })
            ?? trimmedNames.max(by: { $0.count < $1.count })
            ?? first.stationName

        // 여러 ARS 번호가 모인 경우 '7'로 시작하는 경계 ARS를 뒤로 보내 깔끔하게 이어 붙입니다.
        let sortedArsTokens = favs
            .sorted { lhs, rhs in
                let ars1 = formatDisplayArsId(lhs.stationArsId)
                let ars2 = formatDisplayArsId(rhs.stationArsId)
                return (ars1.hasPrefix("7") ? 1 : 0) < (ars2.hasPrefix("7") ? 1 : 0)
            }
            .map(\.stationArsId)
            .joined(separator: " · ")
        let formattedArs = formatDisplayArsId(sortedArsTokens)
        let groupArs = formattedArs.isEmpty ? first.stationArsId : formattedArs

        return FavoriteStationGroup(
            groupKey: key,
            stationName: groupStationName,
            stationArsId: groupArs,
            favorites: favs
        )
    }
}

// 즐겨찾기 정류소 카드 내부에서 노선을 정렬할 때 사용하는 버스 유형별 우선순위 숫자입니다.
private func busTypePriority(_ type: String) -> Int {
    switch busTypeLabelBase(type.trimmingCharacters(in: .whitespacesAndNewlines)) {
    case "간선버스": return 1
    case "심야버스": return 2
    case "지선버스": return 3
    case "맞춤버스": return 4
    case "마을버스", "마실버스": return 5
    case "순환버스": return 6
    case "공항버스": return 7
    case "광역버스", "직행좌석", "직행좌석버스", "직행버스",
         "광역급행버스", "급행간선버스", "급행좌석버스", "급행버스", "리무진버스":
        return 8
    case "일반버스", "농어촌버스", "경기시내버스", "경기버스", "외곽버스", "첨단버스":
        return 9
    case "한강버스": return 10
    default: return 99
    }
}

// 도착 메시지에서 "~분" 숫자를 추출하기 위한 정규식입니다.
private nonisolated let remainingMinutesRegex = try? NSRegularExpression(pattern: #"(\d+)\s*분"#)
// 도착 메시지에서 "~초" 숫자를 추출하기 위한 정규식입니다.
private nonisolated let remainingSecondsRegex = try? NSRegularExpression(pattern: #"(\d+)\s*초"#)

// 도착 상태 문자열(`"5분 20초후"`, `"곧 도착"`)에서 남은 도착 예정 초를 파싱합니다.
nonisolated func parseRemainingSeconds(from status: String) -> Int? {
    let trimmed = status.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return nil }
    // "곧 도착" 계열 문구는 위젯 카운트다운 계산을 위해 약 30초로 환산합니다.
    if trimmed.contains("곧 도착") || trimmed.contains("잠시 후 도착") || trimmed.contains("잠시후 도착") {
        return 30
    }
    let nsRange = NSRange(trimmed.startIndex..., in: trimmed)
    var mins: Int?
    var secs: Int?
    // "N분" 패턴이 있으면 분 값을 추출합니다.
    if let m = remainingMinutesRegex?.firstMatch(in: trimmed, range: nsRange),
       let r = Range(m.range(at: 1), in: trimmed) {
        mins = Int(trimmed[r])
    }
    // "N초" 패턴이 있으면 초 값을 추출합니다.
    if let s = remainingSecondsRegex?.firstMatch(in: trimmed, range: nsRange),
       let r = Range(s.range(at: 1), in: trimmed) {
        secs = Int(trimmed[r])
    }
    // 분과 초 어느 쪽도 찾지 못했으면 유효한 시간 정보가 없는 것으로 간주합니다.
    if mins == nil && secs == nil { return nil }
    return (mins ?? 0) * 60 + (secs ?? 0)
}
