import CoreLocation
import MapKit
import SwiftUI

// MARK: - 정류소 도착 정보 인메모리 캐시

// 정류소별 도착 정보와 병합된 정류소 메타데이터를 메모리에 보관하여 재진입 시 즉시 표시합니다.
@MainActor
private final class StopArrivalCache {
    // MARK: 프로퍼티

    // 앱 실행 중 메모리에서 공유하는 캐시 싱글톤 인스턴스입니다.
    static let shared = StopArrivalCache()
    // 정류소 캐시 키별로 저장한 버스 도착 목록 딕셔너리입니다.
    var arrivals: [String: [UnifiedBusArrival]] = [:]
    // 정류소 캐시 키별로 저장한 병합 정류소 메타데이터 딕셔너리입니다.
    var stations: [String: StationSearchResult] = [:]

    // MARK: 초기화

    // 외부 인스턴스화를 막기 위한 private 생성자입니다.
    private init() {}
}

// MARK: - 정류소 도착 상세 화면

// 선택한 정류소에 도착 예정인 버스 목록을 노선 유형별 섹션으로 표시하고 실시간 갱신·즐겨찾기 등록을 제공합니다.
struct ListDetailView: View {
    // MARK: 프로퍼티

    // 진입 시 전달받은 정류소 검색 결과 모델입니다.
    let station: StationSearchResult
    // 즐겨찾기 등에서 진입 시 노선 목록 상단에 정류소 위치 지도를 표시할지 여부입니다.
    let showsHeaderMap: Bool
    // 모달/커스텀 백 버튼 사용 시 닫기 동작을 처리하는 선택적 콜백입니다.
    let onBackClick: (() -> Void)?
    let onNavigateToRouteDetail: ((UnifiedBusArrival, String?, String?) -> Void)?

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniIsExpandedWorkspace) private var isExpandedWorkspace
    @Environment(\.busOniColors) private var colors

    // 선택 지역 및 표시 옵션을 보관하는 앱 설정 싱글톤입니다.
    private let settings = AppSettings.shared
    // 즐겨찾기 별표 토글 상태를 읽고 쓰는 즐겨찾기 저장소입니다.
    private let favoriteStore = FavoriteBusStore.shared
    // 정류소명과 노선명을 사용자 설정 언어로 변환하는 번역기입니다.
    private let translator = OnDeviceBusTranslator.shared

    // 좌표·ARS·병합 제공자 정보가 추가로 보강된 최신 정류소 정보 상태입니다.
    @State private var resolvedStation: StationSearchResult
    // 서버에서 받아온 정류소 도착 버스 목록입니다.
    @State private var arrivals: [UnifiedBusArrival] = []
    // 현재 실시간 도착 정보를 불러오는 중인지 여부입니다.
    @State private var isLoading: Bool = false
    // 상단 지도 표시를 위해 정류소 좌표를 보강 조회 중인지 여부입니다.
    @State private var isResolvingStationLocation: Bool = false
    // 최초 로딩이 시작되었는지 추적하는 상태 플래그입니다.
    @State private var didInitialLoad: Bool = false
    // 새로고침 버튼 연타를 막기 위한 3초 쿨다운 컨트롤러입니다.
    @State private var refreshCooldown = CooldownRefreshController(cooldownSeconds: 3.0)
    // 현재 실행 중인 도착 정보 조회 비동기 작업 핸들입니다.
    @State private var loadTask: Task<Void, Never>? = nil
    // 비어 있는 '다음 정류장' 이름을 보강하는 후속 비동기 작업 핸들입니다.
    @State private var enrichNextTask: Task<Void, Never>? = nil
    // 비동기 응답 경합(race condition) 시 오래된 작업 결과를 무시하기 위한 세대 카운터입니다.
    @State private var loadGeneration: Int = 0

    // MARK: 초기화

    // 정류소 정보와 지도 표시 여부, 내비게이션 콜백들을 받아 초기 상태를 구성합니다.
    init(
        station: StationSearchResult,
        showsHeaderMap: Bool = false,
        onBackClick: (() -> Void)? = nil,
        onNavigateToRouteDetail: ((UnifiedBusArrival, String?, String?) -> Void)? = nil
    ) {
        self.station = station
        self.showsHeaderMap = showsHeaderMap
        self.onBackClick = onBackClick
        self.onNavigateToRouteDetail = onNavigateToRouteDetail
        _resolvedStation = State(initialValue: station)
    }

    // MARK: 계산 프로퍼티

    // 전달받은 정류소의 API 소스와 지역명으로 기본 제공 지역을 판별합니다.
    private var sourceRegion: SearchRegion {
        routeProvider(apiSource: station.apiSource, region: station.region) ?? settings.searchRegion
    }

    // 현재 정류소가 포함된 병합 제공자 및 사용자 선택 지역을 합쳐 조회 대상 지역 목록을 구성합니다.
    private var targetRegions: [SearchRegion] {
        var selected = settings.selectedRegions
        if station.isMergedStation {
            for src in station.providerSources {
                if let r = routeProvider(apiSource: src.apiSource, region: station.region) {
                    selected.insert(r)
                }
            }
        }
        if selected.contains(sourceRegion) {
            return SearchRegion.allCases.filter { selected.contains($0) }
        }
        return [sourceRegion]
    }

    // 조회 대상 지역 목록을 캐시 키 조합용 문자열로 직렬화합니다.
    private var regionsKey: String {
        targetRegions.map(\.rawValue).joined(separator: ",")
    }

    // 정류장 도착 정보 캐시와 화면 갱신 식별에 사용할 고유 키를 조합합니다.
    private var cacheKey: String {
        if let sources = station.sources, !sources.isEmpty {
            let srcs = sources.map { "\($0.apiSource):\($0.stationId):\($0.arsId)" }.sorted().joined(separator: "+")
            return "METRO:\(regionsKey):\(station.cityCode):\(srcs)"
        }
        if targetRegions.count > 1 {
            return "METRO_RAW:\(regionsKey):\(sourceRegion.rawValue):\(station.cityCode):\(station.stationId)_\(station.arsId)"
        }
        return "SEL:\(regionsKey):\(sourceRegion.rawValue):\(station.cityCode):\(station.stationId)_\(station.arsId)"
    }

    // 내비게이션 부제목에 표시할 정리된 5자리 ARS 번호 문자열입니다.
    private var displayArsId: String {
        formatDisplayArsId(resolvedStation.arsId)
    }

    // 선택된 지역 필터에 맞춰 실제로 화면에 노출할 도착 노선 목록을 걸러냅니다.
    private var visibleArrivals: [UnifiedBusArrival] {
        if resolvedStation.isMergedStation || targetRegions.count > 1 {
            return arrivals
        }
        return arrivals.filter {
            matchesBusDisplayRegion(selectedRegion: sourceRegion, busRegion: $0.region, apiSource: $0.apiSource)
        }
    }

    // 화면에 노출할 도착 노선들을 버스 유형(간선, 지선 등)별 섹션으로 그룹화합니다.
    private var typeSections: [ArrivalCategoryGroup] {
        groupArrivalsByType(visibleArrivals)
    }

    // 상단 지도에 포커스·하이라이트 표시할 현재 정류소의 유효한 위·경도 좌표입니다.
    private var stationCoordinate: CLLocationCoordinate2D? {
        let lat = resolvedStation.getValidLat()
        let lng = resolvedStation.getValidLng()
        guard lat != 0.0, lng != 0.0,
              (-90.0...90.0).contains(lat),
              (-180.0...180.0).contains(lng) else {
            return nil
        }
        let coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lng)
        return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
    }

    // MARK: 본문 뷰

    // 정류소 목록 본문을 표시하고 자동 새로고침, 캐시 복원·로딩, 화면 이탈 시 작업 취소를 연결합니다.
    var body: some View {
        standardListBody
        // 화면이 열려 있는 동안 주기적으로 실시간 도착 정보를 자동 갱신합니다.
        .busAutoRefresh(isRefreshing: isLoading) {
            triggerLoadArrivals(forceRefresh: true)
        }
        // 정류소(cacheKey)가 바뀌거나 최초 진입할 때 캐시를 즉시 반영하고 부족한 제공처 정보를 조회합니다.
        .task(id: cacheKey) {
            loadGeneration += 1
            loadTask?.cancel()
            loadTask = nil
            enrichNextTask?.cancel()
            enrichNextTask = nil
            isLoading = false
            isResolvingStationLocation = false
            didInitialLoad = true
            resolvedStation = station
            arrivals = []
            // 메모리에 저장된 정류소·도착 캐시가 있으면 먼저 화면에 그려 대기 시간을 줄입니다.
            if let cachedStation = StopArrivalCache.shared.stations[cacheKey] {
                resolvedStation = cachedStation
            }
            if let cachedArrivals = StopArrivalCache.shared.arrivals[cacheKey] {
                arrivals = cachedArrivals
            }
            let cachedNeedsCoords = showsHeaderMap &&
                (resolvedStation.getValidLat() == 0.0 || resolvedStation.getValidLng() == 0.0)
            // 캐시가 없거나 좌표/수도권 다른 지역 병합 소스가 빠져 있으면 네트워크 로딩을 시작하고, 충분하면 다음 정류소만 보강합니다.
            if StopArrivalCache.shared.arrivals[cacheKey] == nil ||
                cachedNeedsCoords ||
                hasMissingRequestedSources(resolvedStation, regions: targetRegions) {
                triggerLoadArrivals(forceRefresh: false)
            } else {
                triggerEnrichNextStations()
            }
        }
        // 화면에서 벗어날 때 실행 중인 네트워크 태스크를 취소해 불필요한 백그라운드 작업을 막습니다.
        .onDisappear {
            loadTask?.cancel()
            enrichNextTask?.cancel()
        }
    }

    // MARK: 본문 레이아웃 및 툴바

    private var standardListBody: some View {
        listSurface
            .navigationTitle(translator.displayStationName(resolvedStation.stationName))
            .navigationSubtitle(
                (displayArsId.isEmpty || displayArsId == "0") ? "" : "ARS \(displayArsId)"
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let onBackClick {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close, action: onBackClick)
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        refreshArrivals()
                    } label: {
                        Label {
                            Text("정보 갱신")
                        } icon: {
                            Image(systemName: "arrow.clockwise")
                                .symbolEffect(.rotate, options: .repeating, isActive: isLoading)
                        }
                    }
                    .disabled(refreshCooldown.isCooldown || isLoading)
                }
            }
    }

    private var listSurface: some View {
        insetGroupedListBody
            .scrollContentBackground(.hidden)
            .busOniPanelBackground()
            .containerBackground(colors.background, for: .navigation)
            .refreshable {
                await loadArrivalsAsync(forceRefresh: true)
            }
    }

    private func refreshArrivals() {
        refreshCooldown.trigger {
            refreshCooldown.startCooldown()
            triggerLoadArrivals(forceRefresh: true)
        }
    }

    // 상단 정류소 위치 지도 카드(옵션)와 로딩·도착 없음·버스 유형별 노선 섹션 리스트를 렌더링합니다.
    private var insetGroupedListBody: some View {
        List {
            if showsHeaderMap, (stationCoordinate != nil || isResolvingStationLocation) {
                Section {
                    StopHeaderMapCard(
                        stationName: translator.displayStationName(resolvedStation.stationName),
                        coordinate: stationCoordinate,
                        isLoading: isResolvingStationLocation,
                        height: isExpandedWorkspace ? 236 : 196
                    )
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            }

            if isLoading && arrivals.isEmpty {
                ProgressView("실시간 도착 정보를 수신 중...")
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else if !isLoading && visibleArrivals.isEmpty {
                BusOniEmptyState(
                    systemImage: "bus.fill",
                    title: "도착 정보가 없습니다.",
                    description: "현재 운행 중인 버스의 도착 정보가 없어요."
                )
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            } else {
                ForEach(typeSections) { category in
                    Section {
                        arrivalRows(category.arrivals)
                    } header: {
                        Text(localizedBusTypeName(category.title))
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
    }

    // 하나의 버스 유형 섹션 내부에 각 도착 노선 행을 나열합니다.
    private func arrivalRows(_ arrivals: [UnifiedBusArrival]) -> some View {
        ForEach(arrivals) { arrival in
            arrivalRowView(arrival)
                .listRowInsets(EdgeInsets(top: 2, leading: 14, bottom: 2, trailing: 14))
                .listRowBackground(colors.cardBackground)
        }
    }

    // MARK: 도착 노선 행 빌더

    // 도착 버스의 제공처에 맞는 정류소 메타데이터를 매칭하고 탭 시 노선 상세로 이동하는 행 뷰를 만듭니다.
    @ViewBuilder
    private func arrivalRowView(_ arrival: UnifiedBusArrival) -> some View {
        // 통합 정류소인 경우 해당 버스 노선을 제공하는 지역(서울·인천·경기)의 정류소 ID 정보를 우선 선택합니다.
        let providerKey = metroProviderKey(arrival.apiSource, arrival.region)
        let providerStation = resolvedStation.forProvider(providerKey.isEmpty ? nil : providerKey)
        let rowStation: StationSearchResult = resolvedStation.isMergedStation
            ? providerStation.copy(
                arsId: resolvedStation.arsId.isEmpty ? providerStation.arsId : resolvedStation.arsId,
                stationName: resolvedStation.stationName.isEmpty ? providerStation.stationName : resolvedStation.stationName
            )
            : providerStation

        let navKey = "\(rowStation.stationName)|\(rowStation.arsId)|\(rowStation.stationId)"
        let displayBusNumber = translator.displayRouteName(arrival.busNumber)
        let busColor = getBusTypeColor(arrival.displayType, region: arrival.colorRegion, colors: colors)
        if let onNavigateToRouteDetail {
            BusArrivalRow(
                station: rowStation,
                arrival: arrival,
                displayBusNumber: displayBusNumber,
                busColor: busColor,
                busType: arrival.displayType,
                favoriteStore: favoriteStore,
                onTap: {
                    onNavigateToRouteDetail(arrival, navKey, arrival.nextStationName)
                }
            )
        } else {
            NavigationLink {
                RouteDetailView(
                    arrival: arrival,
                    selectedStationArsId: navKey,
                    selectedNextStationName: arrival.nextStationName
                )
            } label: {
                BusArrivalRow(
                    station: rowStation,
                    arrival: arrival,
                    displayBusNumber: displayBusNumber,
                    busColor: busColor,
                    busType: arrival.displayType,
                    favoriteStore: favoriteStore
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: 도착 정보 비동기 로딩 및 다음 정류소 보강

    // 기존 로딩 작업을 취소하고 새로운 도착 정보 비동기 로딩 태스크를 시작합니다.
    private func triggerLoadArrivals(forceRefresh: Bool) {
        loadTask?.cancel()
        loadTask = Task {
            await loadArrivalsAsync(forceRefresh: forceRefresh)
        }
    }

    // 캐시 확인 후 선택 지역 및 병합 제공처별로 정류소 실시간 도착 정보를 비동기로 수집합니다.
    private func loadArrivalsAsync(forceRefresh: Bool) async {
        guard !isLoading else { return }

        // 강제 새로고침이 아니고 유효한 캐시가 있으며 누락된 좌표·지역 소스도 없다면 즉시 캐시로 마무리합니다.
        if !forceRefresh, let cached = StopArrivalCache.shared.arrivals[cacheKey] {
            if let cachedStation = StopArrivalCache.shared.stations[cacheKey] {
                resolvedStation = cachedStation
            }
            arrivals = cached
            let cachedNeedsCoords = showsHeaderMap &&
                (resolvedStation.getValidLat() == 0.0 || resolvedStation.getValidLng() == 0.0)
            if !cachedNeedsCoords && !hasMissingRequestedSources(resolvedStation, regions: targetRegions) {
                triggerEnrichNextStations()
                return
            }
        }

        // 세대 번호를 올려 이전에 시작된 오래된 로딩 결과가 상태를 덮어쓰지 않도록 보호합니다.
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        defer {
            if self.loadGeneration == generation {
                isLoading = false
                isResolvingStationLocation = false
            }
        }

        // 좌표나 ARS 등 정류소 기본 메타데이터가 비어 있어 먼저 상세 조회가 필요한지 판단합니다.
        let seed = resolvedStation
        let hasValidCoords = seed.getValidLat() != 0.0 && seed.getValidLng() != 0.0
        let needsSeedDetails =
            seed.stationId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            (showsHeaderMap && !hasValidCoords) ||
            (seed.sources == nil &&
             ((sourceRegion == .SEOUL || sourceRegion == .GYEONGGI) &&
              (!hasValidCoords || displayArsId.isEmpty)))
        let canFetchInitialSources = seed.providerSources.contains { src in
            let provider = routeProvider(apiSource: src.apiSource, region: seed.region) ?? sourceRegion
            return !src.stationId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                (provider == .SEOUL && !src.arsId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }

        var combined: [UnifiedBusArrival] = []
        var requested = Set<String>()
        let publishPartial = settings.displayRegionsAsLoaded && arrivals.isEmpty

        // 정류소 후보가 보유한 제공처 목록 중 아직 요청하지 않은 소스들의 도착 정보를 병렬로 수집하는 내부 함수입니다.
        func collectNewSources(from candidate: StationSearchResult) async {
            var pending: [(SearchRegion, StationSource, String)] = []
            for src in candidate.providerSources {
                let provider = routeProvider(apiSource: src.apiSource, region: candidate.region) ?? sourceRegion
                guard targetRegions.contains(provider),
                      !src.stationId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        (provider == .SEOUL && !src.arsId.isEmpty) else {
                    continue
                }
                let dedupeKey = "\(provider.rawValue)|\(src.stationId)|\(provider == .SEOUL ? src.arsId : "")"
                if requested.insert(dedupeKey).inserted {
                    pending.append((provider, src, candidate.cityCode))
                }
            }
            guard !pending.isEmpty else { return }

            // 아직 요청하지 않은 지역 제공처 API를 TaskGroup으로 동시에 호출합니다.
            await withTaskGroup(of: (SearchRegion, [UnifiedBusArrival]).self) { group in
                for (provider, src, cityCode) in pending {
                    group.addTask {
                        let rows = (try? await Self.fetchProviderArrivals(
                            provider: provider,
                            source: src,
                            cityCode: cityCode
                        )) ?? []
                        let filtered = rows.filter {
                            matchesBusDisplayRegion(selectedRegion: provider, busRegion: $0.region, apiSource: $0.apiSource)
                        }
                        return (provider, filtered)
                    }
                }

                // 도착 응답이 돌아오는 대로 인천/타 지역 중복 제거 규칙에 맞춰 누적합니다.
                for await (provider, rows) in group {
                    if provider == .INCHEON {
                        combined = mergeIncheonArrivals(combined + rows)
                    } else {
                        combined.append(contentsOf: deduplicateBusArrivals(rows))
                    }
                    // 점진적 표시 옵션이 켜져 있으면 먼저 도착한 지역 결과부터 즉시 화면에 반영합니다.
                    if publishPartial && !combined.isEmpty {
                        arrivals = deduplicateMetroArrivals(combined)
                    }
                }
            }
        }

        // 상세 좌표나 다중 지역 병합 소스가 부족한 정류소는 백그라운드에서 추가 탐색하여 통합합니다.
        let needsResolve = needsSeedDetails || hasMissingRequestedSources(seed, regions: targetRegions)
        let completed: StationSearchResult
        if needsResolve {
            if showsHeaderMap && !hasValidCoords {
                isResolvingStationLocation = true
            }
            async let resolvedTask = Self.resolveMetroStation(
                station: seed,
                targetRegions: targetRegions
            ) { @MainActor discovered in
                guard !Task.isCancelled, self.loadGeneration == generation else { return }
                resolvedStation = discovered
            }
            // 기존 제공처 소스가 이미 확보되어 있으면 좌표·병합 탐색과 동시에 도착 정보부터 즉시 조회합니다.
            if canFetchInitialSources {
                await collectNewSources(from: seed)
            }
            completed = await resolvedTask
            if self.loadGeneration == generation {
                isResolvingStationLocation = false
            }
        } else {
            if canFetchInitialSources {
                await collectNewSources(from: seed)
            }
            completed = seed
        }

        let targetCacheKey = cacheKey
        guard !Task.isCancelled, self.loadGeneration == generation else { return }
        resolvedStation = completed
        StopArrivalCache.shared.stations[targetCacheKey] = completed
        // 교차 탐색으로 새롭게 합쳐진 다른 지역 소스가 있다면 그 도착 정보까지 마저 수집합니다.
        await collectNewSources(from: completed)

        guard !Task.isCancelled, self.loadGeneration == generation else { return }
        let distinctArrivals = targetRegions.count > 1
            ? deduplicateMetroArrivals(combined)
            : combined
        arrivals = distinctArrivals
        StopArrivalCache.shared.arrivals[targetCacheKey] = distinctArrivals

        triggerEnrichNextStations()
    }

    // 경기/인천 버스처럼 다음 정류장 정보가 비어 있는 도착 항목에 대해 후속 정류소명을 비동기로 보강합니다.
    private func triggerEnrichNextStations() {
        enrichNextTask?.cancel()
        let currentVisible = visibleArrivals
        guard !currentVisible.isEmpty else { return }

        // 동일한 정류소·노선·순번 조회를 중복 실행하지 않기 위한 내부 조회 키 구조체입니다.
        struct LookupKey: Hashable, Sendable {
            // API 제공 지역(경기 또는 인천)입니다.
            let provider: SearchRegion
            // 해당 지역 기준 정류소 ID입니다.
            let stationId: String
            // 노선 고유 ID입니다.
            let routeId: String
            // 노선 내 현재 정류소 순번입니다.
            let stationOrder: String
            // 방향 구분 코드(인천용)입니다.
            let directionCode: String
            // 종점(행선지) 이름입니다.
            let destination: String
        }

        // 현재 도착 예정 정보가 있는 노선을 먼저 보강하도록 우선순위를 정렬합니다.
        let sorted = currentVisible.sorted {
            let lMissing = !hasArrivalInfo($0.firstStatus)
            let rMissing = !hasArrivalInfo($1.firstStatus)
            return !lMissing && rMissing
        }

        // 다음 정류소 이름이 비어 있는 경기/인천 노선들의 고유 조회 키를 수집합니다.
        var keys: [LookupKey] = []
        var seen = Set<LookupKey>()
        for arrival in sorted {
            guard arrival.nextStationName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let provider = routeProvider(apiSource: arrival.apiSource, region: arrival.region),
                  provider == .GYEONGGI || provider == .INCHEON else {
                continue
            }
            let pKey = metroProviderKey(arrival.apiSource, arrival.region)
            let stationId = resolvedStation.forProvider(pKey.isEmpty ? nil : pKey).stationId
            let effectiveStationId = stationId.isEmpty ? resolvedStation.stationId : stationId
            let key = LookupKey(
                provider: provider,
                stationId: effectiveStationId,
                routeId: arrival.busRouteId,
                stationOrder: arrival.stationOrder,
                directionCode: arrival.directionCode,
                destination: arrival.destination
            )
            if seen.insert(key).inserted {
                keys.append(key)
            }
        }
        guard !keys.isEmpty else { return }

        let targetCacheKey = cacheKey
        let stationSnapshot = resolvedStation
        // 상위 16개 노선까지만 병렬로 다음 정류소 이름을 조회해 과도한 API 호출을 방지합니다.
        enrichNextTask = Task {
            let resolvedMap: [LookupKey: String] = await withTaskGroup(of: (LookupKey, String).self) { group in
                for key in keys.prefix(16) {
                    group.addTask {
                        let name: String
                        switch key.provider {
                        case .GYEONGGI:
                            name = await GyeonggiBusService.shared.resolveNextStationName(
                                stationId: key.stationId,
                                routeId: key.routeId,
                                stationOrder: key.stationOrder
                            )
                        case .INCHEON:
                            name = await IncheonBusService.shared.resolveNextStationName(
                                stationId: key.stationId,
                                routeId: key.routeId,
                                stationOrder: key.stationOrder,
                                directionCode: key.directionCode,
                                destination: key.destination
                            )
                        default:
                            name = ""
                        }
                        return (key, name)
                    }
                }
                var map: [LookupKey: String] = [:]
                for await (key, name) in group where !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    map[key] = name
                }
                return map
            }

            guard !Task.isCancelled, !resolvedMap.isEmpty else { return }
            // 조회에 성공한 다음 정류소 이름을 기존 도착 목록과 캐시에 반영합니다.
            let updated = arrivals.map { arrival -> UnifiedBusArrival in
                guard arrival.nextStationName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let provider = routeProvider(apiSource: arrival.apiSource, region: arrival.region) else {
                    return arrival
                }
                let pKey = metroProviderKey(arrival.apiSource, arrival.region)
                let stationId = stationSnapshot.forProvider(pKey.isEmpty ? nil : pKey).stationId
                let effectiveStationId = stationId.isEmpty ? stationSnapshot.stationId : stationId
                let key = LookupKey(
                    provider: provider,
                    stationId: effectiveStationId,
                    routeId: arrival.busRouteId,
                    stationOrder: arrival.stationOrder,
                    directionCode: arrival.directionCode,
                    destination: arrival.destination
                )
                if let nextName = resolvedMap[key], !nextName.isEmpty {
                    return arrival.copy(nextStationName: nextName)
                }
                return arrival
            }
            if updated != arrivals {
                arrivals = updated
                StopArrivalCache.shared.arrivals[targetCacheKey] = updated
            }
        }
    }

    // MARK: 제공자 조회 및 수도권 정류소 교차 병합 헬퍼

    // 요청된 수도권 지역들 중 정류소에 아직 병합되지 않은 제공처 소스가 있는지 확인합니다.
    private func hasMissingRequestedSources(_ candidate: StationSearchResult, regions: [SearchRegion]) -> Bool {
        guard regions.count > 1 else { return false }
        let known = Set(candidate.providerSources.compactMap {
            routeProvider(apiSource: $0.apiSource, region: candidate.region)
        })
        return !Set(regions).isSubset(of: known) || hasMissingLinkedStationMember(candidate)
    }

    // 지정된 지역 제공처 API를 호출해 해당 정류소의 실시간 도착 버스 배열을 가져옵니다.
    nonisolated private static func fetchProviderArrivals(
        provider: SearchRegion,
        source: StationSource,
        cityCode: String
    ) async throws -> [UnifiedBusArrival] {
        switch provider {
        case .GYEONGGI:
            return try await GyeonggiBusService.shared.fetchArrivals(stationId: source.stationId)
        case .INCHEON:
            return await IncheonBusService.shared.fetchArrivals(bstopId: source.stationId)
        case .SEOUL:
            return await SeoulBusService.shared.fetchStationArrivals(
                stationId: source.stationId,
                arsId: source.arsId
            )
        }
    }

    // 단일 지역 정류소에서 수도권 다른 지역(서울·인천·경기)의 동일 정류소를 좌표·이름 기반으로 탐색해 병합합니다.
    @MainActor
    private static func resolveMetroStation(
        station: StationSearchResult,
        targetRegions: [SearchRegion],
        onDiscovered: @escaping @MainActor @Sendable (StationSearchResult) -> Void
    ) async -> StationSearchResult {
        let baseProvider = metroProviderKey(station.apiSource, station.region)
        let resolvedProvider = baseProvider.isEmpty ? AppSettings.shared.searchRegion.capitalApiSource : baseProvider
        let seedStation = station.copy(apiSource: resolvedProvider)
        let queryName = primaryStationQuery(seedStation.stationName)
        let arsTokens = seedStation.arsId
            .components(separatedBy: CharacterSet(charactersIn: "·,/|"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "0" && $0 != "00000" && $0 != "-" }
        let firstValidArs = arsTokens.first { $0.count == 5 && $0.allSatisfy(\.isNumber) }

        // 1단계: 좌표나 ARS 번호가 비어 있으면 보유한 제공처(서울·경기·인천) 소스 순서대로 정류소 기본 정보를 보강합니다.
        let hasCoords = seedStation.getValidLat() != 0.0 && seedStation.getValidLng() != 0.0
        var baseMatch: StationSearchResult? = nil
        if !hasCoords || arsTokens.isEmpty {
            var candidateSources: [(provider: String, stationId: String, arsId: String)] = []
            var seenCandidates = Set<String>()
            for src in seedStation.providerSources {
                let p = metroProviderKey(src.apiSource, seedStation.region)
                let resolvedKey = p.isEmpty ? resolvedProvider : p
                guard !resolvedKey.isEmpty else { continue }
                let dedupeKey = "\(resolvedKey)|\(src.stationId)|\(src.arsId)"
                if seenCandidates.insert(dedupeKey).inserted {
                    candidateSources.append((resolvedKey, src.stationId, src.arsId))
                }
            }

            for candidate in candidateSources {
                let candTokens = candidate.arsId
                    .components(separatedBy: CharacterSet(charactersIn: "·,/|"))
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && $0 != "0" && $0 != "00000" && $0 != "-" }
                let candArs = candTokens.first { $0.count == 5 && $0.allSatisfy(\.isNumber) }
                    ?? (seedStation.providerSources.count <= 1 ? firstValidArs : nil)

                var candidateMatch: StationSearchResult? = nil
                switch candidate.provider {
                case metroGyeonggi:
                    let rawId = candidate.stationId.hasPrefix("GGB")
                        ? String(candidate.stationId.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
                        : candidate.stationId.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !rawId.isEmpty {
                        candidateMatch = try? await GyeonggiBusService.shared.fetchStationInfo(stationId: rawId)
                    }
                    if candidateMatch == nil && !queryName.isEmpty {
                        let list = (try? await GyeonggiBusService.shared.searchStations(keyword: queryName)) ?? []
                        candidateMatch = list.first {
                            let candId = $0.stationId.hasPrefix("GGB") ? String($0.stationId.dropFirst(3)) : $0.stationId
                            return (!rawId.isEmpty && candId == rawId) || (candArs != nil && $0.arsId == candArs)
                        }
                    }
                case metroSeoul:
                    if let ars = candArs {
                        candidateMatch = await SeoulBusService.shared.searchStations(keyword: ars).first
                    }
                    if (candidateMatch == nil || (candidateMatch?.getValidLat() ?? 0.0) == 0.0), !queryName.isEmpty {
                        let list = await SeoulBusService.shared.searchStations(keyword: queryName)
                        let cleanSid = candidate.stationId.trimmingCharacters(in: .whitespacesAndNewlines)
                        candidateMatch = list.first {
                            (!cleanSid.isEmpty && $0.stationId == cleanSid) || (candArs != nil && $0.arsId == candArs)
                        } ?? candidateMatch
                    }
                case metroIncheon:
                    if let firstId = incheonStationIds(candidate.stationId).first {
                        candidateMatch = await IncheonBusService.shared.searchStations(keyword: firstId).first
                    }
                    if (candidateMatch == nil || (candidateMatch?.getValidLat() ?? 0.0) == 0.0), !queryName.isEmpty {
                        let targetIds = Set(incheonStationIds(candidate.stationId))
                        let list = await IncheonBusService.shared.searchStations(keyword: queryName)
                        candidateMatch = list.first { cand in
                            incheonStationIds(cand.stationId).contains(where: { targetIds.contains($0) }) ||
                            (candArs != nil && cand.arsId == candArs)
                        } ?? candidateMatch
                    }
                default:
                    break
                }

                if let candidateMatch {
                    if baseMatch == nil {
                        baseMatch = candidateMatch
                    } else if (baseMatch?.getValidLat() ?? 0.0) == 0.0 &&
                              candidateMatch.getValidLat() != 0.0 &&
                              candidateMatch.getValidLng() != 0.0 {
                        baseMatch = baseMatch?.copy(
                            gpsX: candidateMatch.gpsX,
                            gpsY: candidateMatch.gpsY
                        )
                    }
                    let hasResolvedCoords = (baseMatch?.getValidLat() ?? 0.0) != 0.0 &&
                        (baseMatch?.getValidLng() ?? 0.0) != 0.0
                    let hasResolvedArs = !arsTokens.isEmpty ||
                        !(baseMatch?.arsId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                    if hasResolvedCoords && hasResolvedArs {
                        break
                    }
                }
            }
        }

        // 찾은 기본 정류소 정보에서 누락된 ARS 번호와 위·경도 좌표를 채워 넣습니다.
        let enrichedSeed: StationSearchResult
        if let baseMatch {
            var uniqueArs: [String] = []
            for raw in [seedStation.arsId, baseMatch.arsId] {
                for token in raw.components(separatedBy: CharacterSet(charactersIn: "·,/|")) {
                    let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty && t != "0" && t != "00000" && t != "-" && !uniqueArs.contains(t) {
                        uniqueArs.append(t)
                    }
                }
            }
            let mergedArs = uniqueArs.joined(separator: " · ")
            enrichedSeed = seedStation.copy(
                stationId: seedStation.stationId.isEmpty ? baseMatch.stationId : seedStation.stationId,
                arsId: mergedArs.isEmpty ? seedStation.arsId : mergedArs,
                gpsX: seedStation.getValidLng() != 0.0 ? seedStation.gpsX : baseMatch.gpsX,
                gpsY: seedStation.getValidLat() != 0.0 ? seedStation.gpsY : baseMatch.gpsY
            )
        } else {
            enrichedSeed = seedStation
        }

        onDiscovered(enrichedSeed)
        let known = Set(enrichedSeed.providerSources.compactMap {
            routeProvider(apiSource: $0.apiSource, region: enrichedSeed.region)
        })
        let targets = targetRegions.filter { !known.contains($0) || hasMissingLinkedStationMember(enrichedSeed) }
        guard !targets.isEmpty else { return enrichedSeed }

        let lat = enrichedSeed.getValidLat()
        let lng = enrichedSeed.getValidLng()

        // 2단계: 아직 없는 나머지 수도권 지역들을 대상으로 좌표 주변 검색(300m) 및 이름 검색을 병렬 수행해 동일 정류소를 병합합니다.
        var collected: [StationSearchResult] = []
        var current = enrichedSeed
        await withTaskGroup(of: (SearchRegion, [StationSearchResult]).self) { group in
            for target in targets {
                group.addTask {
                    let nearby: [StationSearchResult]
                    if lat != 0.0 && lng != 0.0 {
                        switch target {
                        case .SEOUL:
                            nearby = await SeoulBusService.shared.fetchNearbyStations(latitude: lat, longitude: lng, radius: 300)
                        case .INCHEON:
                            nearby = await IncheonBusService.shared.fetchNearbyStations(latitude: lat, longitude: lng)
                        case .GYEONGGI:
                            nearby = (try? await GyeonggiBusService.shared.fetchNearbyStations(latitude: lat, longitude: lng)) ?? []
                        }
                    } else {
                        nearby = []
                    }

                    let mergedNearby = mergeMetroStations([enrichedSeed] + nearby, keepFirstLocation: true)
                    let matched = mergedNearby
                        .first { item in
                            item.providerSources.contains {
                                $0.apiSource == resolvedProvider && $0.stationId == enrichedSeed.stationId
                            }
                        }?
                        .providerSources.contains {
                            routeProvider(apiSource: $0.apiSource, region: enrichedSeed.region) == target
                        } ?? false
                    if matched || queryName.isEmpty {
                        return (target, nearby)
                    }
                    // 반경 검색에서 짝을 못 찾았을 때는 정류소 이름 키워드 검색을 한 번 더 시도합니다.
                    let byName: [StationSearchResult]
                    switch target {
                    case .SEOUL:
                        byName = await SeoulBusService.shared.searchStations(keyword: queryName)
                    case .INCHEON:
                        byName = await IncheonBusService.shared.searchStations(keyword: queryName)
                    case .GYEONGGI:
                        byName = (try? await GyeonggiBusService.shared.searchStations(keyword: queryName)) ?? []
                    }
                    return (target, nearby + byName)
                }
            }

            // 다른 지역 후보가 발견될 때마다 `mergeMetroStations`로 합치고 화면 상단 정보도 즉시 업데이트합니다.
            for await (_, candidates) in group {
                collected.append(contentsOf: candidates)
                current = mergeMetroStations([enrichedSeed] + collected, keepFirstLocation: true)
                    .first { item in
                        item.providerSources.contains {
                            $0.apiSource == resolvedProvider && $0.stationId == enrichedSeed.stationId
                        }
                    } ?? enrichedSeed
                onDiscovered(current)
            }
        }
        return current
    }

    // 정류소 이름에서 구분자 뒷부분을 떼어내 교차 지역 검색 키워드로 사용할 대표 정류소명을 추출합니다.
    nonisolated private static func primaryStationQuery(_ name: String) -> String {
        let cleaned = cleanStationBaseName(name)
        let firstPart = name
            .components(separatedBy: CharacterSet(charactersIn: ".·/,"))
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return firstPart.isEmpty ? (cleaned.isEmpty ? name.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned) : firstPart
    }
}

// MARK: - 도착 노선 행 및 시간 배지 컴포넌트

// 정류소 도착 목록에서 개별 버스 노선 번호, 방면, 도착 예정 시간 및 즐겨찾기 버튼을 표시하는 행 뷰입니다.
struct BusArrivalRow: View {
    // MARK: 프로퍼티

    // 이 노선이 속한 정류소 정보입니다(즐겨찾기 저장 시 정류소 식별자로 사용).
    let station: StationSearchResult
    // 표시할 실시간 버스 도착 정보 모델입니다.
    let arrival: UnifiedBusArrival
    // 번역 및 축약 해제가 끝난 화면 표시용 버스 번호입니다.
    let displayBusNumber: String
    // 버스 유형(간선·지선·광역 등)에 맞는 테마 색상입니다.
    let busColor: Color
    // 즐겨찾기 저장 시 기록할 버스 유형 문자열입니다.
    let busType: String
    // 별표 버튼 상태를 조회하고 토글할 즐겨찾기 저장소입니다.
    let favoriteStore: FavoriteBusStore
    // 행을 눌렀을 때 실행할 선택적 탭 콜백입니다.
    var onTap: (() -> Void)? = nil

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors
    // 방면·정류소명을 사용자 언어에 맞게 변환하는 번역기입니다.
    private let translator = OnDeviceBusTranslator.shared

    // MARK: 계산 프로퍼티

    // 현재 정류소·노선·방면 조합이 즐겨찾기에 등록되어 있는지 실시간으로 확인합니다.
    private var isFavorite: Bool {
        favoriteStore.isFavorite(
            stationArsId: station.arsId,
            busRouteId: arrival.busRouteId,
            destination: arrival.destination,
            nextStationName: arrival.nextStationName,
            stationId: station.stationId
        )
    }

    // MARK: 본문 뷰

    // 좌측 버스 번호/행선지/다음 정류장 안내와 우측 도착 배지/즐겨찾기 별표 버튼을 배치합니다.
    var body: some View {
        let cardContent = HStack(spacing: 8) {
            // 좌측 영역: 버스 번호, 방면(종점), 다음 정류장 안내
            VStack(alignment: .leading, spacing: 4) {
                Text(displayBusNumber)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(busColor)
                    .lineLimit(1)

                let rawNext = arrival.nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)
                let isIncheon = routeProvider(apiSource: arrival.apiSource, region: arrival.region) == .INCHEON
                // 행선지(종점)가 있으면 "~ 방면"을 우선 표시하고, 없으면 다음 정류장을 방면 문구로 사용합니다.
                let displayDirection: String = {
                    if !arrival.destination.isEmpty {
                        return translator.displayDirection("\(arrival.destination) 방면")
                    } else if !rawNext.isEmpty && !isIncheon {
                        return rawNext.contains("종점")
                            ? translator.displayDirection("종점 방면")
                            : translator.displayDirection("\(rawNext) 방면")
                    }
                    return ""
                }()

                if !displayDirection.isEmpty {
                    HStack(alignment: .top, spacing: 4) {
                        Image(systemName: "arrow.right.circle")
                            .font(.caption2)
                        Text(displayDirection)
                            .font(.caption)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(.secondary)
                }

                // 인천 버스이거나 종점과 다음 정류장 이름이 다른 경우에는 "다음: 정류소명" 보조 줄을 함께 보여줍니다.
                if !rawNext.isEmpty && (isIncheon || (!arrival.destination.isEmpty && !arrival.destination.contains(rawNext))) {
                    HStack(alignment: .top, spacing: 4) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.caption2)
                        Text("다음: \(translator.displayStationName(rawNext))")
                            .font(.caption2)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // 우측 영역: 이번/다음 버스 도착 시간 배지와 즐겨찾기 토글 버튼
            HStack(spacing: 4) {
                ArrivalTimeBadgesView(arrival: arrival)

                Button {
                    favoriteStore.toggle(
                        station: station,
                        arrival: arrival,
                        busType: busType,
                        nextStationName: arrival.nextStationName
                    )
                } label: {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(.title3)
                        .foregroundStyle(isFavorite ? colors.primary : colors.onSurfaceVariant)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("즐겨찾기 토글")
                .accessibilityValue(isFavorite ? String(localized: "즐겨찾기됨") : String(localized: "즐겨찾기 안 됨"))
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())

        if let onTap {
            Button(action: onTap) {
                cardContent
            }
            .buttonStyle(.plain)
        } else {
            cardContent
        }
    }
}

// 정류소 목록 행 우측에서 이번 버스와 다음 버스의 도착 예정 시간·남은 정류장 정보를 묶어 보여주는 배지 뷰입니다.
private struct ArrivalTimeBadgesView: View {
    // MARK: 프로퍼티

    // 첫 번째·두 번째 도착 시간 문자열을 담은 도착 모델입니다.
    let arrival: UnifiedBusArrival

    // MARK: 본문 뷰

    // 이번 버스 시간과 다음 버스 시간을 오른쪽 정렬로 세로 배치합니다. (다음 버스가 없으면 정보 없음 표시)
    var body: some View {
        let first = parseListArrivalStatus(arrival.firstStatus)
        let second = parseListArrivalStatus(arrival.secondStatus)

        VStack(alignment: .trailing, spacing: 2) {
            Text(arrivalLabel(first))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(arrivalLabel(second))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
    }

    // MARK: 헬퍼

    // 파싱된 시간과 세부 정보(정류장 수 등)를 `"5분 [3번째전]"` 형태의 한 줄 문자열로 조합합니다.
    private func arrivalLabel(_ status: (time: String, detail: String)) -> String {
        let time = localizedArrivalTimeText(status.time)
        guard !time.isEmpty else { return String(localized: "정보 없음") }
        let detail = localizedArrivalDetailText(status.detail)
        return detail.isEmpty ? time : "\(time) [\(detail)]"
    }
}

// 즐겨찾기 등에서 진입한 정류소 상세 화면 최상단에 현재 정류소를 포커스·하이라이트해 표시하는 미니 지도 카드입니다.
private struct StopHeaderMapCard: View {
    // MARK: 프로퍼티

    // 지도에 표시할 정류소 이름입니다.
    let stationName: String
    // 포커스 및 마커로 표시할 정류소 좌표입니다. (조회 중이면 nil)
    let coordinate: CLLocationCoordinate2D?
    // 정류소 좌표를 비동기로 보강 조회하는 중인지 여부입니다.
    let isLoading: Bool
    // 지도 카드의 고정 높이(pt)입니다.
    let height: CGFloat

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors
    // 미니 지도 카메라 위치 상태입니다.
    @State private var mapPosition: MapCameraPosition = .automatic

    // MARK: 계산 프로퍼티

    // 좌표 변경을 `.onChange`로 감지하기 위한 직렬화 문자열 키입니다.
    private var coordinateKey: String {
        guard let coordinate else { return "" }
        return "\(coordinate.latitude),\(coordinate.longitude)"
    }

    // MARK: 본문 뷰

    // 유효한 좌표가 있으면 정류소에 초점을 맞춘 지도를, 좌표를 불러오는 중이면 안내 플레이스홀더를 표시합니다.
    var body: some View {
        ZStack {
            if let coordinate {
                Map(position: $mapPosition) {
                    UserAnnotation()

                    Annotation(stationName, coordinate: coordinate, anchor: .bottom) {
                        VStack(spacing: 0) {
                            Image(systemName: "bus.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(colors.onPrimary)
                                .frame(width: 32, height: 32)
                                .background(colors.primary)
                                .clipShape(Circle())
                                .overlay(
                                    Circle()
                                        .stroke(colors.surface, lineWidth: 2.5)
                                )
                                .background {
                                    Circle()
                                        .fill(colors.primary.opacity(0.24))
                                        .frame(width: 52, height: 52)
                                        .overlay(
                                            Circle()
                                                .stroke(colors.primary.opacity(0.55), lineWidth: 1.5)
                                        )
                                }
                                .shadow(color: .black.opacity(0.22), radius: 4, y: 2)

                            MapPinTriangle()
                                .fill(colors.primary)
                                .frame(width: 11, height: 6)
                                .offset(y: -1)
                        }
                    }
                }
                .mapStyle(.standard(elevation: .flat))
                .overlay(alignment: .bottomTrailing) {
                    Button {
                        focusCamera(on: coordinate, animated: true)
                    } label: {
                        Image(systemName: "scope")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(colors.primary)
                            .frame(width: 36, height: 36)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .padding(10)
                    .accessibilityLabel("정류소 위치로 이동")
                }
            } else {
                colors.cardBackground
                VStack(spacing: 8) {
                    if isLoading {
                        ProgressView()
                            .tint(colors.primary)
                    }
                    Text("정류소 위치를 불러오는 중...")
                        .font(.caption)
                        .foregroundStyle(colors.onSurfaceVariant)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .onChange(of: coordinateKey, initial: true) { _, _ in
            guard let coordinate else { return }
            focusCamera(on: coordinate, animated: false)
        }
    }

    // MARK: 헬퍼

    // 지도 카메라를 지정된 정류소 좌표 중심으로 이동해 주변 도로와 정류소가 한눈에 들어오도록 맞춥니다.
    private func focusCamera(on coordinate: CLLocationCoordinate2D, animated: Bool) {
        let camera = MapCamera(
            centerCoordinate: coordinate,
            distance: 420,
            heading: 0,
            pitch: 0
        )
        if animated {
            withAnimation(.easeInOut(duration: 0.25)) {
                mapPosition = .camera(camera)
            }
        } else {
            mapPosition = .camera(camera)
        }
    }
}
