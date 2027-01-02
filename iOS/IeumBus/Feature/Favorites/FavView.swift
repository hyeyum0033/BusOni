import Foundation
import Observation
import SwiftUI
import WidgetKit

// MARK: - 즐겨찾기 메인 화면

// 홈 탭의 루트 화면으로, 서울 TOPIS 공지 요약 배너와 정류소별 즐겨찾기 버스 카드 목록을 표시합니다.
struct PersonalView: View {
    // MARK: 스토어 및 환경 프로퍼티

    // 즐겨찾기 영구 저장소 싱글톤입니다.
    private let store = FavoriteBusStore.shared
    // 선택된 지역 및 표시 옵션을 보관하는 앱 설정 싱글톤입니다.
    private let settings = AppSettings.shared
    // 탭 초기화 및 위젯 딥링크 이동 이벤트를 전달하는 내비게이션 매니저입니다.
    private let tabManager = TabNavigationManager.shared
    // 즐겨찾기 도착 정보와 TOPIS 공지사항을 메모리에 보관하는 캐시 스토어입니다.
    private let cacheStore = FavoriteArrivalsCacheStore.shared

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniIsExpandedWorkspace) private var isExpandedWorkspace
    @Environment(\.busOniColors) private var colors

    // MARK: 상태 및 저장소 프로퍼티

    // iPhone Duo 펼침 분할 뷰의 사이드바 표시 상태입니다.
    @State private var splitColumnVisibility: NavigationSplitViewVisibility = .all

    // 편집 모드(정류소 삭제, 카드 순서 변경) 활성화 여부입니다.
    @State private var isEditMode = false
    // 즐겨찾기 전체 도착 정보 갱신 중인지 여부입니다.
    @State private var isRefreshing = false
    // 툴바의 수동 새로고침 버튼에서 스피너를 보여줄지 여부입니다.
    @State private var isToolbarRefreshing = false
    // 현재 실행 중인 도착·공지 갱신 비동기 작업 핸들입니다.
    @State private var refreshTask: Task<Void, Never>? = nil
    // 정류소 카드를 눌렀을 때 제공처 정보를 조회하며 이동하는 비동기 작업 핸들입니다.
    @State private var openStationTask: Task<Void, Never>? = nil
    @Binding var navigationStack: [PersonalNavigationDestination]
    // 지역 설정 변경을 감지해 내비게이션 스택을 초기화하기 위한 직전 지역 키입니다.
    @State private var lastRegionsKey: String = AppSettings.shared.selectedRegionsKey
    // 즐겨찾기 목록 변화 여부를 감지하기 위한 직전 서명 문자열입니다.
    @State private var lastFavoritesSignature: String = ""
    // 툴바 새로고침 버튼 연타를 막기 위한 쿨다운 컨트롤러입니다.
    @State private var refreshCooldown = CooldownRefreshController()

    // 사용자가 공지사항 필터에서 마지막으로 선택한 카테고리를 기기에 기억합니다.
    @AppStorage("topisNoticeSelectedCategory") private var selectedCategory: String = "전체공지"

    // MARK: 계산 프로퍼티

    // 화면에 표시할 현재 즐겨찾기 버스 목록입니다.
    private var displayedFavorites: [FavoriteBus] {
        store.favorites
    }

    // 즐겨찾기 버스들을 같은 정류소 카드 단위로 묶은 그룹 배열입니다.
    private var stationGroups: [FavoriteStationGroup] {
        buildFavoriteStationGroups(from: displayedFavorites)
    }

    // 즐겨찾기 개정 번호와 항목 ID 목록을 조합해 목록 변경을 감지하는 서명 문자열입니다.
    private var favoritesSignature: String {
        "\(store.revision):" + displayedFavorites.map(\.id).joined(separator: ",")
    }

    // TOPIS 공지 목록을 최신 수정일/작성일 기준 내림차순으로 정렬합니다.
    private var sortedNotices: [TopisNotice] {
        cacheStore.notices.sorted { noticeDate($0) > noticeDate($1) }
    }

    // 상단 공지 요약 배너에 표시할 선택 카테고리의 최신 공지 1건입니다.
    private var displayNotice: TopisNotice? {
        if selectedCategory == "전체공지" {
            return sortedNotices.first
        }
        return sortedNotices.first { $0.category == selectedCategory }
    }

    // 확장 분할 화면(듀오 펼침) 상세 열에서 루트 이후 푸시된 하위 경로 바인딩입니다.
    private var detailPushPathBinding: Binding<[PersonalNavigationDestination]> {
        Binding(
            get: {
                guard navigationStack.count > 1 else { return [] }
                return Array(navigationStack.dropFirst())
            },
            set: { newValue in
                guard let root = navigationStack.first else {
                    navigationStack = newValue
                    return
                }
                navigationStack = [root] + newValue
            }
        )
    }

    // 현재 상세 열에 공지 화면이 선택되어 있는지 여부입니다.
    private var isNoticeSelected: Bool {
        guard isExpandedWorkspace, let first = navigationStack.first else { return false }
        switch first {
        case .notice, .noticeDetail:
            return true
        default:
            return false
        }
    }

    // 현재 상세 열에 표시 중인 정류소 카드가 해당 그룹과 일치하는지 판별합니다.
    private func isStationGroupSelected(_ group: FavoriteStationGroup) -> Bool {
        guard isExpandedWorkspace,
              case .station(let station) = navigationStack.first else {
            return false
        }
        if !group.stationArsId.isEmpty && !station.arsId.isEmpty && group.stationArsId == station.arsId {
            return true
        }
        return station.stationName == group.stationName
    }

    // 현재 상세 열에 표시 중인 버스가 해당 즐겨찾기 행과 일치하는지 판별합니다.
    private func selectedFavoriteBusId(in group: FavoriteStationGroup) -> String? {
        guard isExpandedWorkspace,
              case let .bus(arrival, stationArsId, _) = navigationStack.first else {
            return nil
        }
        return group.favorites.first(where: { fav in
            fav.busRouteId == arrival.busRouteId &&
            (fav.stationArsId == stationArsId || stationArsId.isEmpty)
        })?.id
    }

    // MARK: 본문 뷰

    var body: some View {
        Group {
            if isExpandedWorkspace {
                NavigationSplitView(columnVisibility: $splitColumnVisibility) {
                    listContent()
                        .navigationSplitViewColumnWidth(min: 330, ideal: 380, max: 440)
                } detail: {
                    expandedDetailColumn
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                NavigationStack(path: $navigationStack) {
                    listContent()
                        .navigationDestination(for: PersonalNavigationDestination.self) { destination in
                            destinationView(destination)
                        }
                }
            }
        }
        // 홈 화면이 보이는 동안 주기적으로 즐겨찾기 도착 정보를 자동 갱신합니다.
        .busAutoRefresh(
            isRefreshing: isRefreshing,
            enabled: (isExpandedWorkspace || navigationStack.isEmpty) && !displayedFavorites.isEmpty
        ) {
            refreshFavorites()
        }
        // 최초 진입 시 위젯 딥링크 이동 처리, TOPIS 공지 로드, 초기 즐겨찾기 도착 로드를 수행합니다.
        .task {
            handleInitialExternalRoutes()
            if cacheStore.notices.isEmpty && settings.selectedRegions.contains(.SEOUL) {
                await refreshNotices()
            }
            if cacheStore.stationArrivals.isEmpty && !displayedFavorites.isEmpty {
                refreshFavorites(useCached: true)
            }
        }
        // 검색 지역 설정이 바뀌면 즐겨찾기 저장소를 다시 불러오고 열린 상세 화면을 초기화합니다.
        .onChange(of: settings.selectedRegionsKey) { _, newKey in
            store.reload()
            if lastRegionsKey != newKey {
                lastRegionsKey = newKey
                openStationTask?.cancel()
                navigationStack.removeAll()
                isEditMode = false
            }
            if settings.selectedRegions.contains(.SEOUL) && cacheStore.notices.isEmpty {
                Task { await refreshNotices() }
            }
        }
        // 즐겨찾기 항목이 추가·삭제·정렬되면 변경 여부에 따라 도착 정보를 갱신합니다.
        .onChange(of: favoritesSignature) { _, newSignature in
            let changed = !lastFavoritesSignature.isEmpty && lastFavoritesSignature != newSignature
            lastFavoritesSignature = newSignature
            if changed || cacheStore.stationArrivals.isEmpty {
                refreshFavorites(useCached: !changed)
            }
        }
        // 하단 홈 탭 아이콘을 다시 탭했을 때(resetEventCounter) 열려 있던 상세 화면과 편집 모드를 닫습니다.
        .onChange(of: tabManager.resetEventCounter) { _, _ in
            if tabManager.resetEventTab == 0 {
                openStationTask?.cancel()
                isEditMode = false
                navigationStack.removeAll()
            }
        }
        // 위젯을 탭해 앱이 열렸을 때 지정된 정류소/노선 상세 화면으로 즉시 이동합니다.
        .onChange(of: tabManager.widgetNavigationCounter) { _, _ in
            handlePendingWidgetStop()
        }
        // 승차 알림을 탭해 앱이 열렸을 때 지정된 정류소·노선의 실시간 위치 화면으로 즉시 이동합니다.
        .onChange(of: tabManager.alarmNavigationCounter) { _, _ in
            handlePendingBoardingAlarm()
        }
    }

    @ViewBuilder
    private func listContent() -> some View {
        let horizontalInset: CGFloat = 16
        let baseList = ScrollViewReader { scrollProxy in
            Group {
                if isEditMode {
                    List {
                        if displayedFavorites.isEmpty {
                            BusOniEmptyState(
                                systemImage: "star.fill",
                                title: "즐겨찾기 목록이 없어요.",
                                description: "자주 타는 버스나 정류소를 추가해보세요."
                            )
                            .id("personalListEmptyTop")
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                        } else {
                            // 편집 모드에서는 드래그 순서 변경(.onMove)을 위해 List를 유지합니다.
                            Section {
                                ForEach(Array(stationGroups.enumerated()), id: \.element.id) { index, group in
                                    FavoriteStationCard(
                                        stationName: group.stationName,
                                        stationArsId: group.stationArsId,
                                        favorites: group.favorites,
                                        arrivalCache: cacheStore.arrivalCache,
                                        isEditMode: isEditMode,
                                        groupKey: group.groupKey,
                                        onStationClick: {
                                            guard !isEditMode else { return }
                                            openStationGroup(group)
                                        },
                                        onBusClick: { favorite in
                                            guard !isEditMode else { return }
                                            openFavoriteBus(favorite)
                                        }
                                    )
                                    .id(index == 0 ? "personalListFirstGroup" : group.id)
                                    .listRowInsets(EdgeInsets(top: 6, leading: horizontalInset, bottom: 6, trailing: horizontalInset))
                                    .listRowSeparator(.hidden)
                                    .listRowBackground(Color.clear)
                                }
                                .onMove(perform: store.moveStationGroup(from:to:))
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .environment(\.editMode, Binding(
                        get: { isEditMode ? .active : .inactive },
                        set: { isEditMode = $0.isEditing }
                    ))
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            if settings.selectedRegions.contains(.SEOUL) {
                                Button {
                                    openStationTask?.cancel()
                                    isEditMode = false
                                    navigationStack = [.notice]
                                } label: {
                                    TopisNoticeSummaryCard(
                                        notice: displayNotice,
                                        isLoading: isRefreshing && cacheStore.notices.isEmpty
                                    )
                                    .overlay {
                                        if isNoticeSelected {
                                            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            shape
                                                .fill(colors.primary.opacity(colors.isDark ? 0.14 : 0.07))
                                                .overlay {
                                                    shape.strokeBorder(colors.primary.opacity(0.35), lineWidth: 0.5)
                                                }
                                                .allowsHitTesting(false)
                                        }
                                    }
                                }
                                .id("personalListTop")
                                .buttonStyle(.plain)
                                .hoverEffect(.highlight)
                            }

                            if displayedFavorites.isEmpty {
                                BusOniEmptyState(
                                    systemImage: "star.fill",
                                    title: "즐겨찾기 목록이 없어요.",
                                    description: "자주 타는 버스나 정류소를 추가해보세요."
                                )
                                .id("personalListEmptyTop")
                                .frame(maxWidth: .infinity)
                                .padding(.top, 24)
                            } else {
                                ForEach(Array(stationGroups.enumerated()), id: \.element.id) { index, group in
                                    FavoriteStationCard(
                                        stationName: group.stationName,
                                        stationArsId: group.stationArsId,
                                        favorites: group.favorites,
                                        arrivalCache: cacheStore.arrivalCache,
                                        isEditMode: false,
                                        groupKey: group.groupKey,
                                        isStationSelected: isStationGroupSelected(group),
                                        selectedBusId: selectedFavoriteBusId(in: group),
                                        onStationClick: {
                                            openStationGroup(group)
                                        },
                                        onBusClick: { favorite in
                                            openFavoriteBus(favorite)
                                        }
                                    )
                                    .id(index == 0 ? "personalListFirstGroup" : group.id)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, horizontalInset)
                        .padding(.top, 6)
                        .padding(.bottom, 16)
                    }
                    .refreshable {
                        await refreshAllDataAsync(restart: true)
                    }
                }
            }
            .onChange(of: tabManager.resetEventCounter) { _, _ in
                if tabManager.resetEventTab == 0 {
                    let topId: String
                    if !isEditMode && settings.selectedRegions.contains(.SEOUL) {
                        topId = "personalListTop"
                    } else if !displayedFavorites.isEmpty {
                        topId = "personalListFirstGroup"
                    } else {
                        topId = "personalListEmptyTop"
                    }
                    withAnimation(.easeInOut(duration: 0.25)) {
                        scrollProxy.scrollTo(topId, anchor: .top)
                    }
                }
            }
        }

        baseList
            .busOniPanelBackground()
            .containerBackground(colors.background, for: .navigation)
            .navigationTitle("홈")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                favoritesToolbarContent
            }
    }

    // 상단 우측 툴바에 편집/완료 버튼과 정보 갱신 버튼을 배치합니다.
    @ToolbarContentBuilder
    private var favoritesToolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            // 즐겨찾기가 있거나 이미 편집 중인 경우에만 편집 토글 버튼을 표시합니다.
            if !displayedFavorites.isEmpty || isEditMode {
                Button {
                    withAnimation { isEditMode.toggle() }
                } label: {
                    Label(
                        isEditMode ? String(localized: "완료") : String(localized: "편집"),
                        systemImage: isEditMode ? "checkmark" : "pencil"
                    )
                }
            }
            refreshToolbarButton
        }
    }

    // 쿨다운 보호가 적용된 수동 도착·공지 새로고침 툴바 버튼입니다.
    private var refreshToolbarButton: some View {
        Button {
            refreshCooldown.trigger {
                refreshCooldown.startCooldown()
                refreshAllData(restart: true, showsToolbarProgress: true)
            }
        } label: {
            Label {
                Text("정보 갱신")
            } icon: {
                Image(systemName: "arrow.clockwise")
                    .symbolEffect(.rotate, options: .repeating, isActive: isToolbarRefreshing)
            }
        }
        .disabled(refreshCooldown.isCooldown || isRefreshing)
    }

    // iPhone Duo 펼침 분할 뷰의 우측 상세 열입니다.
    @ViewBuilder
    private var expandedDetailColumn: some View {
        if let rootDestination = navigationStack.first {
            NavigationStack(path: detailPushPathBinding) {
                destinationView(rootDestination)
                    .id(rootDestination)
                    .navigationDestination(for: PersonalNavigationDestination.self) { destination in
                        destinationView(destination)
                    }
            }
        } else {
            NavigationStack {
                ZStack {
                    colors.background
                        .ignoresSafeArea()

                    ContentUnavailableView {
                        Label(
                            displayedFavorites.isEmpty
                                ? String(localized: "즐겨찾기 버스를 추가해 보세요")
                                : String(localized: "정류소 또는 버스를 선택하세요"),
                            systemImage: displayedFavorites.isEmpty ? "star.fill" : "bus.doubledecker.fill"
                        )
                    } description: {
                        Text(
                            displayedFavorites.isEmpty
                                ? "검색 탭에서 자주 타는 정류소와 버스 노선을 즐겨찾기에 추가하면 이곳에서 실시간 도착 정보를 바로 확인할 수 있어요."
                                : "왼쪽 목록에서 정류소나 버스 노선을 선택하면 실시간 도착 정보와 운행 경로가 여기에 표시됩니다."
                        )
                    } actions: {
                        if let firstGroup = stationGroups.first {
                            Button {
                                openStationGroup(firstGroup)
                            } label: {
                                Label(
                                    String(localized: "\(OnDeviceBusTranslator.shared.displayStationName(firstGroup.stationName)) 보기"),
                                    systemImage: "arrow.right.circle.fill"
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(colors.primary)
                        } else {
                            Button {
                                tabManager.selectedTabIndex = 2
                            } label: {
                                Label("정류소·노선 검색하기", systemImage: "magnifyingglass")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(colors.primary)
                        }
                    }
                    .padding(24)
                }
            }
        }
    }

    @ViewBuilder
    private func destinationView(_ destination: PersonalNavigationDestination) -> some View {
        switch destination {
        case .station(let station):
            ListDetailView(
                station: station,
                showsHeaderMap: true,
                onNavigateToRouteDetail: { arrival, arsId, nextName in
                    let next = PersonalNavigationDestination.bus(
                        arrival: arrival,
                        stationArsId: arsId ?? station.arsId,
                        nextStationName: nextName ?? arrival.nextStationName
                    )
                    navigationStack.append(next)
                }
            )
        case .bus(let arrival, let stationArsId, let nextStationName):
            RouteDetailView(
                arrival: arrival,
                selectedStationArsId: stationArsId,
                selectedNextStationName: nextStationName,
                onStationClick: { station in
                    let next = PersonalNavigationDestination.station(station)
                    navigationStack.append(next)
                }
            )
        case .notice:
            TopisNoticeListView(
                initialNotices: sortedNotices,
                onSelectNotice: { notice in
                    let next = PersonalNavigationDestination.noticeDetail(notice)
                    navigationStack.append(next)
                }
            )
        case .noticeDetail(let notice):
            TopisNoticeDetailView(notice: notice)
        case .widgets:
            FavoriteWidgetGuideView()
        }
    }
    // 정류소 카드를 탭했을 때 소속 즐겨찾기 노선들의 API 제공처를 모아 정류소 상세 화면으로 이동합니다.
    private func openStationGroup(_ group: FavoriteStationGroup) {
        guard let first = group.favorites.first else { return }
        openStationTask?.cancel()
        openStationTask = Task {
            // 카드에 포함된 모든 노선의 제공처별 정류소 ID/ARS 소스를 중복 없이 수집합니다.
            var sources: [StationSource] = []
            for favorite in group.favorites {
                let provider = FavoriteArrivalsCacheStore.resolvedApiSource(for: favorite)
                let source: StationSource
                if routeProvider(apiSource: provider, region: favorite.region) == .SEOUL {
                    source = await SeoulBusService.shared.arrivalSource(
                        stationId: favorite.stationId,
                        arsId: favorite.stationArsId,
                        routeId: favorite.busRouteId
                    )
                } else {
                    source = StationSource(
                        apiSource: provider,
                        stationId: await resolveStationId(for: favorite),
                        arsId: favorite.stationArsId
                    )
                }
                if !sources.contains(source) {
                    sources.append(source)
                }
            }
            guard !Task.isCancelled, let primary = sources.first else { return }
            let station = StationSearchResult(
                stationId: primary.stationId,
                arsId: group.stationArsId,
                stationName: group.stationName,
                distance: "0m",
                region: first.region,
                gpsX: "",
                gpsY: "",
                cityCode: first.cityCode,
                apiSource: primary.apiSource,
                sources: sources
            )
            navigationStack = [.station(station)]
        }
    }

    // 즐겨찾기 버스 행을 탭했을 때 캐시된 도착 정보(또는 기본 객체)로 노선 상세 화면에 진입합니다.
    private func openFavoriteBus(_ favorite: FavoriteBus) {
        openStationTask?.cancel()
        let apiSource = FavoriteArrivalsCacheStore.resolvedApiSource(for: favorite)
        let routeType = favorite.routeType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? favorite.busType
            : favorite.routeType
        let arrival = cacheStore.arrivalCache[favorite.id] ?? UnifiedBusArrival(
            busRouteId: favorite.busRouteId,
            busNumber: favorite.busNumber,
            destination: favorite.destination,
            firstStatus: "",
            secondStatus: "",
            congestion: "",
            region: favorite.region,
            nextStationName: favorite.nextStationName,
            routeType: routeType,
            cityCode: favorite.cityCode,
            apiSource: apiSource
        )
        navigationStack = [
            .bus(
                arrival: arrival,
                stationArsId: favorite.stationArsId,
                nextStationName: favorite.nextStationName
            )
        ]
    }

    // 즐겨찾기 항목에 저장된 정류소 ID가 비어 있을 때 지역 노선 경유 정류장 목록에서 역조회합니다.
    private func resolveStationId(for first: FavoriteBus) async -> String {
        let existingId = first.stationId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !existingId.isEmpty {
            return existingId
        }

        guard routeProvider(apiSource: first.apiSource, region: first.region)?.isEnabled != false else { return "" }
        let targetArs = first.stationArsId.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            // 인천 노선이면 인천 노선 경유 정류소 목록에서 ARS/ID 매칭을 시도합니다.
            if first.region == "인천" || first.busRouteId.hasPrefix("ICB") {
                let stations = await IncheonBusService.shared.fetchRouteStations(routeId: first.busRouteId)
                return stations.first {
                    $0.arsId.trimmingCharacters(in: .whitespacesAndNewlines) == targetArs ||
                    $0.stationId.trimmingCharacters(in: .whitespacesAndNewlines) == existingId
                }?.stationId ?? first.stationArsId
            }

            // 경기 노선이면 경기 노선 경유 정류소 목록에서 정류소 ID를 찾습니다.
            if first.apiSource == "GBIS" || first.region == "경기" {
                let stations = try await GyeonggiBusService.shared.fetchRouteStations(routeId: first.busRouteId)
                return stations.first {
                    $0.arsId.trimmingCharacters(in: .whitespacesAndNewlines) == targetArs ||
                    $0.stationId.trimmingCharacters(in: .whitespacesAndNewlines) == existingId
                }?.stationId ?? first.stationArsId
            }

            // 서울 노선이면 서울 노선 경유 정류소 목록에서 ARS 번호와 일치하는 정류소 ID를 찾습니다.
            let stations = await SeoulBusService.shared.fetchRouteStations(busRouteId: first.busRouteId)
            return stations.first {
                $0.arsId.trimmingCharacters(in: .whitespacesAndNewlines) == targetArs
            }?.stationId ?? ""
        } catch {
            return ""
        }
    }

    // 즐겨찾기 도착 정보만 새로고침합니다. (`restart`가 true이면 진행 중인 갱신을 취소하고 재시작)
    private func refreshFavorites(useCached: Bool = false, restart: Bool = false) {
        if isRefreshing && !restart { return }
        refreshTask?.cancel()
        isToolbarRefreshing = false
        isRefreshing = true
        let favorites = displayedFavorites
        refreshTask = Task {
            await cacheStore.loadArrivals(favorites: favorites, useCached: useCached)
            if !Task.isCancelled {
                isRefreshing = false
            }
        }
    }

    // TOPIS 공지사항(서울 선택 시)과 즐겨찾기 실시간 도착 정보를 백그라운드 태스크로 모두 갱신합니다.
    private func refreshAllData(restart: Bool = false, showsToolbarProgress: Bool = false) {
        if isRefreshing && !restart { return }
        refreshTask?.cancel()
        isToolbarRefreshing = showsToolbarProgress
        isRefreshing = true
        let favorites = displayedFavorites
        let loadNotices = settings.selectedRegions.contains(.SEOUL)
        refreshTask = Task {
            if loadNotices {
                await refreshNotices()
            }
            await cacheStore.loadArrivals(favorites: favorites, useCached: false)
            if !Task.isCancelled {
                isRefreshing = false
                isToolbarRefreshing = false
            }
        }
    }

    // Pull-to-Refresh(`.refreshable`)에서 호출하는 비동기 전체 데이터 새로고침 함수입니다.
    private func refreshAllDataAsync(restart: Bool = false) async {
        if isRefreshing && !restart { return }
        refreshTask?.cancel()
        isToolbarRefreshing = false
        isRefreshing = true
        let favorites = displayedFavorites
        if settings.selectedRegions.contains(.SEOUL) {
            await refreshNotices()
        }
        await cacheStore.loadArrivals(favorites: favorites, useCached: false)
        isRefreshing = false
    }

    // 서울 TOPIS 공지사항을 가져와 최신 작성/수정일 순으로 캐시에 저장합니다.
    private func refreshNotices() async {
        let fetched = await SeoulBusService.shared.fetchNotices()
        guard !fetched.isEmpty else { return }
        cacheStore.notices = fetched.sorted { noticeDate($0) > noticeDate($1) }
    }

    // MARK: 외부 진입(위젯 딥링크·승차 알람) 처리

    // 앱 실행 직후 대기 중인 위젯 딥링크나 승차 알람 이동 상태가 있는지 확인해 화면을 이동합니다.
    private func handleInitialExternalRoutes() {
        handlePendingWidgetStop()
        handlePendingBoardingAlarm()
    }

    // 승차 알람 로컬 알림을 탭해 앱으로 진입한 경우 설정된 정류소·노선의 실시간 버스 위치 화면으로 이동합니다.
    private func handlePendingBoardingAlarm() {
        guard let alarm = tabManager.pendingAlarmRoute else { return }
        tabManager.pendingAlarmRoute = nil

        openStationTask?.cancel()
        isEditMode = false

        let arrival = cacheStore.arrivalCache[alarm.favoriteId] ?? alarm.toUnifiedBusArrival()
        let destination = PersonalNavigationDestination.bus(
            arrival: arrival,
            stationArsId: alarm.structuredStationKey,
            nextStationName: alarm.nextStationName
        )

        navigationStack = [destination]
    }

    // 위젯에서 전달한 정류소·노선 키와 일치하는 즐겨찾기 대상을 찾아 해당 상세 화면으로 이동합니다.
    private func handlePendingWidgetStop() {
        guard let stopKey = tabManager.widgetSelectedStopKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !stopKey.isEmpty else {
            return
        }
        let routeKey = tabManager.widgetSelectedRouteKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        // 처리 완료 후 중복 이동을 막기 위해 대기 중이던 위젯 키를 비웁니다.
        defer {
            tabManager.widgetSelectedStopKey = nil
            tabManager.widgetSelectedRouteKey = nil
        }

        // 그룹 키, ARS 번호, 또는 개별 항목의 정류소 ID가 일치하는 즐겨찾기 정류소 그룹을 찾습니다.
        let targetGroup = stationGroups.first { group in
            group.groupKey == stopKey ||
            group.stationArsId == stopKey ||
            group.favorites.contains(where: { $0.stationId == stopKey || $0.stationArsId == stopKey })
        }

        if let targetGroup {
            isEditMode = false
            // 특정 버스 노선까지 지정된 위젯 딥링크라면 노선 상세로, 정류소 단위면 정류소 상세로 이동합니다.
            if let routeKey, !routeKey.isEmpty,
               let matchedBus = targetGroup.favorites.first(where: { fav in
                   makeWidgetRouteKey(
                       groupKey: targetGroup.groupKey,
                       region: fav.region,
                       stationId: fav.stationId,
                       routeId: fav.busRouteId,
                       busNumber: fav.busNumber,
                       nextStationName: fav.nextStationName
                   ) == routeKey
               }) {
                openFavoriteBus(matchedBus)
            } else {
                openStationGroup(targetGroup)
            }
            refreshFavorites()
        }
    }
}

// TOPIS 공지사항의 수정일/등록일 문자열을 파싱해 최신순 정렬에 사용할 `Date`로 변환합니다.
private func noticeDate(_ notice: TopisNotice) -> Date {
    let rawDate = notice.updateDate.isEmpty ? notice.createDate : notice.updateDate
    let formats = [
        "yyyy-MM-dd HH:mm:ss",
        "yyyy.MM.dd HH:mm:ss",
        "yyyy-MM-dd",
        "yyyy.MM.dd",
        "yyyyMMddHHmmss",
        "yyyyMMdd"
    ]
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ko_KR")
    // 여러 가능한 날짜 포맷을 순서대로 시도해 파싱에 성공한 날짜를 반환합니다.
    for format in formats {
        formatter.dateFormat = format
        if let date = formatter.date(from: rawDate) {
            return date
        }
    }
    return .distantPast
}

// MARK: - 즐겨찾기 정류소 카드 및 버스 행

// 동일 정류소에 속한 즐겨찾기 버스들을 하나의 카드 UI로 묶어 표시합니다.
struct FavoriteStationCard: View {
    // MARK: 프로퍼티

    // 카드 상단에 표시할 정류소 이름입니다.
    let stationName: String
    // 카드 부제목에 표시할 정류소 ARS 번호입니다.
    let stationArsId: String
    // 이 정류소 카드에 포함된 즐겨찾기 버스 목록입니다.
    let favorites: [FavoriteBus]
    // 즐겨찾기 항목 ID별 실시간 도착 정보 캐시입니다.
    let arrivalCache: [String: UnifiedBusArrival]
    // 현재 목록이 편집 모드인지 여부입니다.
    let isEditMode: Bool
    // 정류소 그룹 일괄 삭제 시 사용할 고유 키입니다.
    let groupKey: String
    // 확장 분할 화면에서 이 정류소 카드가 현재 선택되어 있는지 여부입니다.
    var isStationSelected: Bool = false
    // 확장 분할 화면에서 이 카드 내 현재 선택된 즐겨찾기 버스 ID입니다.
    var selectedBusId: String? = nil
    // 정류소 헤더를 탭했을 때 실행할 콜백입니다.
    let onStationClick: () -> Void
    // 카드 내부의 특정 버스 행을 탭했을 때 실행할 콜백입니다.
    let onBusClick: (FavoriteBus) -> Void

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors
    // 정류소 그룹 전체 삭제 확인 대화상자 표시 여부입니다.
    @State private var showGroupDeleteDialog = false
    // 즐겨찾기 삭제 액션을 수행할 저장소 싱글톤입니다.
    private let store = FavoriteBusStore.shared
    // 정류소명과 방면 문구를 다국어 설정에 맞게 변환하는 번역기입니다.
    private let translator = OnDeviceBusTranslator.shared

    // MARK: 계산 프로퍼티

    // 카드에 묶인 버스들의 다음 정류장 이름 중 가장 빈도가 높은 대표 방면 문구를 계산합니다.
    private var directionText: String {
        let directions = favorites
            .map { $0.nextStationName.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !directions.isEmpty else { return "" }
        let counts = Dictionary(grouping: directions, by: { $0 }).mapValues(\.count)
        guard let top = counts.max(by: { $0.value < $1.value })?.key else { return "" }
        return translator.displayDirection("\(top) 방면")
    }

    // MARK: 본문 뷰

    // 정류소 카드 외곽, 편집 모드 삭제 버튼, 정류소 헤더, 버스 행 목록과 삭제 확인 알럿을 그립니다.
    var body: some View {
        let cardCornerRadius: CGFloat = 16

        HStack(alignment: .center, spacing: 6) {
            // 편집 모드일 때는 카드 왼쪽에 정류소 그룹 일괄 삭제(-) 버튼을 애니메이션과 함께 표시합니다.
            if isEditMode {
                Button {
                    showGroupDeleteDialog = true
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.red)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("그룹 삭제")
                .transition(.move(edge: .leading).combined(with: .opacity))
            }

            VStack(alignment: .leading, spacing: 0) {
                // 정류소 헤더 버튼: 탭하면 정류소 전체 도착 상세 화면으로 이동합니다.
                Button {
                    onStationClick()
                } label: {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: "bus.fill")
                            .font(.title3)
                            .foregroundStyle(colors.primary)
                            .frame(width: 40, height: 40)
                            .background(
                                colors.primaryContainer,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(translator.displayStationName(stationName))
                                .font(.headline.bold())
                                .foregroundStyle(colors.onSurface)

                            let subtitle = [
                                stationArsId.isEmpty || stationArsId == "0" ? "" : "ARS \(stationArsId)",
                                directionText
                            ].filter { !$0.isEmpty }.joined(separator: " · ")
                            if !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if !isEditMode {
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(colors.onSurfaceVariant)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .disabled(isEditMode)

                // 헤더와 버스 행 목록 사이의 얇은 구분선입니다.
                Rectangle()
                    .fill(colors.outline)
                    .frame(height: 0.5)
                    .padding(.vertical, 10)

                // 정류소에 속한 각 즐겨찾기 버스 행을 구분선과 함께 나열합니다.
                VStack(spacing: 6) {
                    ForEach(Array(favorites.enumerated()), id: \.element.id) { index, favorite in
                        if index > 0 {
                            Rectangle()
                                .fill(colors.outline)
                                .frame(height: 0.5)
                        }

                        FavoriteBusRow(
                            favorite: favorite,
                            arrival: arrivalCache[favorite.id],
                            isEditMode: isEditMode,
                            onTap: { onBusClick(favorite) },
                            onDelete: {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    store.removeFavorite(favorite)
                                }
                            }
                        )
                        .background {
                            if selectedBusId == favorite.id {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(colors.primary.opacity(colors.isDark ? 0.2 : 0.1))
                                    .padding(.horizontal, -8)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .background(
                colors.cardBackground,
                in: RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
            )
            .overlay {
                if isStationSelected {
                    let shape = RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                    shape
                        .fill(colors.primary.opacity(colors.isDark ? 0.14 : 0.07))
                        .overlay {
                            shape.strokeBorder(colors.primary.opacity(0.35), lineWidth: 0.5)
                        }
                        .allowsHitTesting(false)
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isEditMode)
        // 그룹 삭제 버튼 탭 시 실수로 정류소 전체를 지우지 않도록 확인 창을 띄웁니다.
        .alert("즐겨찾기 정류소 삭제", isPresented: $showGroupDeleteDialog) {
            Button("삭제", role: .destructive) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    store.removeStationGroup(groupKey: groupKey)
                }
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("\(translator.displayStationName(stationName)) 정류소의 모든 즐겨찾기를 삭제할까요?")
        }
    }
}

// 즐겨찾기 정류소 카드 내부의 개별 버스 노선 행(번호, 방면, 이번/다음 버스 도착 배지)을 표시합니다.
struct FavoriteBusRow: View {
    // MARK: 프로퍼티

    // 이 행이 나타내는 즐겨찾기 버스 모델입니다.
    let favorite: FavoriteBus
    // 캐시에서 가져온 해당 노선의 실시간 도착 정보(아직 로드 전이면 nil)입니다.
    let arrival: UnifiedBusArrival?
    // 현재 편집 모드인지 여부입니다.
    let isEditMode: Bool
    // 버스 행을 탭했을 때 노선 상세 화면으로 이동하는 콜백입니다.
    let onTap: () -> Void
    // 편집 모드에서 삭제(-) 버튼을 눌렀을 때 실행되는 콜백입니다.
    let onDelete: () -> Void

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors
    // 노선명과 방면 텍스트를 번역하는 번역기입니다.
    private let translator = OnDeviceBusTranslator.shared

    // MARK: 본문 뷰

    // 편집 삭제 버튼, 노선 번호/방면 텍스트, 그리고 이번·다음 버스 도착 배지를 구성합니다.
    var body: some View {
        let busColor = getBusTypeColor(favorite.busType, region: favorite.colorRegion, colors: colors)

        HStack(alignment: .center, spacing: 8) {
            // 편집 모드일 때는 개별 노선 삭제 버튼을 노출합니다.
            if isEditMode {
                Button {
                    onDelete()
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("즐겨찾기 삭제")
                .transition(.scale.combined(with: .opacity))
            }

            Button {
                onTap()
            } label: {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(translator.displayRouteName(favorite.busNumber))
                                .font(.headline.bold())
                                .foregroundStyle(busColor)
                                .lineLimit(1)
                            if !favorite.destination.isEmpty {
                                Text(translator.displayDirection("\(favorite.destination) 방면"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        if !favorite.nextStationName.isEmpty {
                            Text(translator.displayDirection("\(favorite.nextStationName) 방면"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    // 일반 모드일 때만 우측에 실시간 도착 시간 배지를 표시합니다.
                    if !isEditMode {
                        arrivalBadgesView
                            .layoutPriority(1)
                    }
                }
                .frame(minHeight: 48)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .disabled(isEditMode)
        }
    }

    // 가용 가로 폭에 따라 이번·다음 버스 도착 열을 가로 또는 세로로 자동 배치합니다.
    private var arrivalBadgesView: some View {
        let first = parseListArrivalStatus(arrival?.firstStatus ?? "")
        let second = parseListArrivalStatus(arrival?.secondStatus ?? "")

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                arrivalColumn(first, primary: true)
                arrivalColumn(second, primary: false)
            }
            VStack(alignment: .trailing, spacing: 6) {
                arrivalColumn(first, primary: true)
                arrivalColumn(second, primary: false)
            }
        }
    }

    // 단일 도착 차량의 남은 시간과 세부 상태(정류장 수·혼잡도·저상 등)를 세로로 표시합니다.
    private func arrivalColumn(_ status: (time: String, detail: String), primary: Bool) -> some View {
        let displayTime = status.time.isEmpty ? String(localized: "정보 없음") : localizedArrivalTimeText(status.time)
        let displayDetail = localizedArrivalDetailText(status.detail)
        return VStack(spacing: 2) {
            Text(displayTime)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(primary ? .primary : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            if !displayDetail.isEmpty {
                Text(displayDetail)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(minWidth: 52)
    }
}

// MARK: - TOPIS 공지사항 요약 배너, 목록 및 상세 화면

// TOPIS 공지 카테고리 원시 문자열을 앱 언어 설정에 맞는 현지화 문자열로 변환합니다.
private func localizedNoticeCategory(_ category: String) -> String {
    switch category {
    case "전체공지": return String(localized: "전체공지")
    case "버스안내": return String(localized: "버스안내")
    case "통제안내": return String(localized: "통제안내")
    case "기상안내": return String(localized: "기상안내")
    case "정책안내": return String(localized: "정책안내")
    case "기타안내": return String(localized: "기타안내")
    default: return category
    }
}

// 즐겨찾기 화면 상단에 표시되는 최신 서울 TOPIS 공지 요약 카드입니다.
struct TopisNoticeSummaryCard: View {
    // MARK: 프로퍼티

    // 요약 카드에 표시할 최신 공지사항 데이터(없으면 nil)입니다.
    let notice: TopisNotice?
    // 공지사항을 아직 서버에서 불러오는 중인지 여부입니다.
    let isLoading: Bool

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors
    // 공지 제목을 번역해 표시할 번역기입니다.
    private let translator = OnDeviceBusTranslator.shared

    // MARK: 본문 뷰

    // 확성기 아이콘 헤더와 로딩 중·최신 공지·공지 없음 상태별 본문을 카드 형태로 표시합니다.
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 상단 배너 제목 줄: 아이콘, "TOPIS 공지사항", 우측 화살표
            HStack(spacing: 8) {
                Image(systemName: "megaphone.fill")
                    .font(.body)
                    .foregroundStyle(colors.primary)

                Text("TOPIS 공지사항")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(colors.onSurface)

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(colors.onSurfaceVariant)
            }

            // 로딩 상태, 최신 공지 존재, 공지 없음 세 가지 상태에 따라 한 줄 요약을 분기 표시합니다.
            if isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)

                    Text("공지사항을 불러오는 중...")
                        .font(.subheadline)
                        .foregroundStyle(colors.onSurfaceVariant)
                }
            } else if let notice {
                HStack(spacing: 6) {
                    Text("[\(localizedNoticeCategory(notice.category))]")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(noticeCategoryColor(notice.category))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    Text(translator.displayNoticeText(notice.title))
                        .font(.subheadline)
                        .foregroundStyle(colors.onSurface)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("현재 등록된 공지사항이 없습니다.")
                    .font(.subheadline)
                    .foregroundStyle(colors.onSurfaceVariant)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .contentShape(Rectangle())
    }

    // MARK: 헬퍼

    // 공지 카테고리에 따라 구분하기 쉬운 배지 색상을 반환합니다.
    private func noticeCategoryColor(_ category: String) -> Color {
        switch category {
        case "버스안내": return .orange
        case "통제안내": return .red
        case "기상안내": return .blue
        case "정책안내": return colors.primary
        default: return colors.onSurfaceVariant
        }
    }
}

// 즐겨찾기 버스 단독 상세 화면 (기존 경로 호환용 뷰)입니다.
struct BusOnlyView: View {
    // MARK: 프로퍼티

    // 조회 대상이 되는 즐겨찾기 버스 항목입니다.
    let favorite: FavoriteBus
    // 진입 시점에 이미 알고 있던 초기 도착 정보입니다.
    let initialArrival: UnifiedBusArrival?

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors
    // 화면에 표시할 최신 도착 정보 상태입니다.
    @State private var arrival: UnifiedBusArrival?
    // 도착 정보를 불러오는 중인지 여부입니다.
    @State private var isLoading = false
    // 정류소명·노선명 번역기입니다.
    private let translator = OnDeviceBusTranslator.shared

    // MARK: 본문 뷰

    // 정류소 정보 섹션, 실시간 도착 정보 섹션, 전체 노선 보기 링크를 표시합니다.
    var body: some View {
        ZStack {
            colors.background.ignoresSafeArea()

            List {
                // 정류소 기본 정보(이번·다음 정류소) 섹션입니다.
                Section("정류소 정보") {
                    LabeledContent("이번 정류소", value: translator.displayStationName(favorite.stationName))
                    LabeledContent(
                        "다음 정류소",
                        value: favorite.nextStationName.isEmpty
                            ? String(localized: "종점")
                            : translator.displayStationName(favorite.nextStationName)
                    )
                }

                // 이번·다음 버스 도착 예정 시간과 노선 실시간 위치 이동 버튼을 표시하는 섹션입니다.
                Section("도착 정보") {
                    if isLoading {
                        ProgressView("도착 정보 갱신 중...")
                    } else {
                        LabeledContent(
                            "이번 버스",
                            value: formattedBusStatus(arrival?.firstStatus)
                        )
                        LabeledContent(
                            "다음 버스",
                            value: formattedBusStatus(arrival?.secondStatus)
                        )
                    }

                    NavigationLink {
                        RouteDetailView(
                            arrival: arrival ?? UnifiedBusArrival(
                                busRouteId: favorite.busRouteId,
                                busNumber: favorite.busNumber,
                                destination: favorite.destination,
                                firstStatus: "",
                                secondStatus: "",
                                congestion: "",
                                region: favorite.region,
                                nextStationName: favorite.nextStationName,
                                routeType: favorite.routeType,
                                cityCode: favorite.cityCode,
                                apiSource: favorite.apiSource
                            ),
                            selectedStationArsId: favorite.stationArsId,
                            selectedNextStationName: favorite.nextStationName
                        )
                    } label: {
                        Label(
                            "\(translator.displayRouteName(favorite.busNumber))번 노선 실시간 버스 위치 보기",
                            systemImage: "map"
                        )
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .containerBackground(colors.background, for: .navigation)
        .navigationTitle(translator.displayRouteName(favorite.busNumber))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await refreshSingleBus() }
                } label: {
                    Label("정보 갱신", systemImage: "arrow.clockwise")
                }
                .disabled(isLoading)
            }
        }
        .task {
            arrival = initialArrival
            await refreshSingleBus()
        }
        .refreshable {
            await refreshSingleBus()
        }
    }

    // MARK: 데이터 갱신

    // 도착 상태 문자열이 비어 있거나 정보 없음일 때 "정보 없음"으로 정규화해 반환합니다.
    private func formattedBusStatus(_ raw: String?) -> String {
        guard let raw, hasArrivalInfo(raw) else {
            return String(localized: "정보 없음")
        }
        return localizedArrivalTimeText(raw)
    }

    // 선택된 단일 버스의 최신 정류장 도착 정보를 다시 조회해 갱신합니다.
    private func refreshSingleBus() async {
        isLoading = true
        defer { isLoading = false }

        let arrivals = await SeoulBusService.shared.fetchArrivals(arsId: favorite.stationArsId)
        arrival = arrivals.first {
            $0.busRouteId == favorite.busRouteId
        }
    }
}

// 서울 TOPIS 공지사항을 카테고리별로 필터링하여 탐색할 수 있는 목록 화면입니다.
struct TopisNoticeListView: View {
    // MARK: 프로퍼티

    // 이전 화면(홈 배너)에서 미리 받아와 전달해 준 초기 공지 목록입니다.
    let initialNotices: [TopisNotice]
    // 상위 내비게이션 경로로 공지 상세 이동을 위임할 때 사용하는 선택적 콜백입니다.
    var onSelectNotice: ((TopisNotice) -> Void)? = nil

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors
    // 목록에 표시 중인 전체 TOPIS 공지사항 배열입니다.
    @State private var notices: [TopisNotice] = []
    // 서버에서 공지 목록을 새로 불러오는 중인지 여부입니다.
    @State private var isLoading = false

    // 사용자가 선택한 공지 필터 카테고리를 영구 저장합니다.
    @AppStorage("topisNoticeSelectedCategory") private var selectedCategory: String = "전체공지"
    // 필터 메뉴에 노출할 공지 분류 목록입니다.
    private let categories = ["전체공지", "버스안내", "통제안내", "기상안내", "정책안내", "기타안내"]

    // MARK: 계산 프로퍼티

    // 선택된 카테고리 필터(`전체공지` 또는 개별 분류)에 맞는 공지 목록만 추립니다.
    private var filteredNotices: [TopisNotice] {
        if selectedCategory == "전체공지" {
            return notices
        }
        return notices.filter { $0.category == selectedCategory }
    }

    // MARK: 본문 뷰

    // 로딩·빈 상태·필터된 공지 목록과 상단 카테고리 필터/새로고침 툴바를 구성합니다.
    var body: some View {
        List {
            // 최초 로딩 중일 때 스피너를, 결과가 없을 때 안내 뷰를, 있을 때 공지 행을 표시합니다.
            if isLoading && notices.isEmpty {
                Section {
                    HStack {
                        Spacer()
                        ProgressView("공지사항을 불러오는 중...")
                        Spacer()
                    }
                    .padding(.vertical, 24)
                }
            } else if filteredNotices.isEmpty {
                let categoryTitle = localizedNoticeCategory(selectedCategory)
                ContentUnavailableView(
                    selectedCategory == "전체공지"
                        ? String(localized: "공지사항 없음")
                        : String(localized: "\(categoryTitle) 없음"),
                    systemImage: "megaphone",
                    description: Text(
                        selectedCategory == "전체공지"
                        ? String(localized: "현재 등록된 TOPIS 공지사항이 없습니다.")
                        : String(localized: "해당 카테고리의 공지사항이 없습니다.")
                    )
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(filteredNotices) { notice in
                    if let onSelectNotice {
                        Button {
                            onSelectNotice(notice)
                        } label: {
                            HStack(spacing: 8) {
                                TopisNoticeRow(notice: notice)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(colors.onSurfaceVariant.opacity(0.65))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        NavigationLink {
                            TopisNoticeDetailView(notice: notice)
                        } label: {
                            TopisNoticeRow(notice: notice)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .busOniPanelBackground()
        .containerBackground(colors.background, for: .navigation)
        .navigationTitle("TOPIS 공지사항")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                // 공지 카테고리 선택 메뉴입니다.
                Menu {
                    Picker("카테고리 선택", selection: $selectedCategory) {
                        ForEach(categories, id: \.self) { category in
                            Text(localizedNoticeCategory(category)).tag(category)
                        }
                    }
                } label: {
                    Label(
                        "카테고리 필터",
                        systemImage: selectedCategory == "전체공지"
                            ? "line.3.horizontal.decrease.circle"
                            : "line.3.horizontal.decrease.circle.fill"
                    )
                }

                // 공지 목록 수동 새로고침 버튼입니다.
                Button {
                    Task {
                        await loadNotices()
                    }
                } label: {
                    Label {
                        Text("공지 새로고침")
                    } icon: {
                        Image(systemName: "arrow.clockwise")
                            .symbolEffect(.rotate, options: .repeating, isActive: isLoading)
                    }
                }
                .disabled(isLoading)
            }
        }
        .refreshable {
            await loadNotices()
        }
        .task {
            if notices.isEmpty {
                notices = initialNotices
            }
            await loadNotices()
        }
    }

    // MARK: 데이터 로딩 및 날짜 파싱

    // 서울 TOPIS 공지 목록을 조회하고 최신 작성/수정일 내림차순으로 정렬합니다.
    @MainActor
    private func loadNotices() async {
        guard !isLoading else { return }
        isLoading = true
        let fetched = await SeoulBusService.shared.fetchNotices()
        if !fetched.isEmpty {
            notices = fetched.sorted {
                noticeDate($0) > noticeDate($1)
            }
        }
        isLoading = false
    }

    // 공지 날짜 문자열을 다양한 날짜 포맷으로 파싱해 정렬 기준 시각을 반환합니다.
    private func noticeDate(_ notice: TopisNotice) -> Date {
        let rawDate = notice.updateDate.isEmpty ? notice.createDate : notice.updateDate
        let formats = [
            "yyyy-MM-dd HH:mm:ss",
            "yyyy.MM.dd HH:mm:ss",
            "yyyy-MM-dd",
            "yyyy.MM.dd",
            "yyyyMMddHHmmss",
            "yyyyMMdd"
        ]
        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "ko_KR")
            formatter.dateFormat = format
            if let date = formatter.date(from: rawDate) {
                return date
            }
        }
        return .distantPast
    }
}

// TOPIS 공지사항 목록에서 단일 공지 항목(분류, 날짜, 제목, 본문 미리보기)을 표시하는 행 뷰입니다.
struct TopisNoticeRow: View {
    // MARK: 프로퍼티

    // 이 행에 표시할 TOPIS 공지사항 데이터입니다.
    let notice: TopisNotice
    // 공지 제목·본문을 다국어 설정에 맞게 변환하는 번역기입니다.
    private let translator = OnDeviceBusTranslator.shared

    // MARK: 본문 뷰

    // 카테고리, 게시일, 제목(최대 2줄), HTML 태그를 벗긴 본문 미리보기를 세로로 배치합니다.
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(localizedNoticeCategory(notice.category))
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(categoryColor)

                Spacer()

                Text(displayDate)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Text(translator.displayNoticeText(notice.title))
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(2)

            if !cleanedContent.isEmpty {
                Text(translator.displayNoticeText(cleanedContent))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: 계산 프로퍼티 및 헬퍼

    // HTML 태그를 제거한 본문 미리보기 문자열입니다.
    private var cleanedContent: String {
        cleanHTML(notice.content)
    }

    // 수정일이 있으면 수정일을, 없으면 등록일을 우선 표시합니다.
    private var displayDate: String {
        notice.updateDate.isEmpty ? notice.createDate : notice.updateDate
    }

    // 공지 카테고리별 강조 색상을 반환합니다.
    private var categoryColor: Color {
        switch notice.category {
        case "버스안내": return .orange
        case "통제안내": return .red
        case "기상안내": return .blue
        case "정책안내": return .green
        default: return .secondary
        }
    }

    // HTML 줄바꿈·엔티티·태그를 일반 텍스트로 정리합니다.
    private func cleanHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "<br>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<br/>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<br />", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "</p>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// 선택한 TOPIS 공지사항의 등록 정보, 전체 본문 및 원문 링크를 표시하는 상세 화면입니다.
struct TopisNoticeDetailView: View {
    // MARK: 프로퍼티

    // 상세 내용을 표시할 TOPIS 공지사항 모델입니다.
    let notice: TopisNotice
    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors
    // 공지 제목과 본문을 번역하는 번역기입니다.
    private let translator = OnDeviceBusTranslator.shared

    // MARK: 본문 뷰

    // 공지 제목, 등록/수정일, 선택 가능한 전체 본문, 원문 웹 링크를 인셋 그룹 리스트로 표시합니다.
    var body: some View {
        List {
            // 카테고리 배지와 전체 제목을 표시하는 상단 헤더 섹션입니다.
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(localizedNoticeCategory(notice.category))
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(categoryColor)

                    Text(translator.displayNoticeText(notice.title))
                        .font(.title3)
                        .fontWeight(.bold)
                        .foregroundStyle(.primary)
                }
                .padding(.vertical, 4)
            }

            // 등록일과 수정일이 존재하는 경우 날짜 메타데이터를 표시합니다.
            Section("등록 정보") {
                if !notice.createDate.isEmpty {
                    LabeledContent("등록일", value: notice.createDate)
                }
                if !notice.updateDate.isEmpty {
                    LabeledContent("수정일", value: notice.updateDate)
                }
            }

            // HTML 태그를 제거한 전체 본문을 복사 가능(`.textSelection(.enabled)`) 형태로 표시합니다.
            Section("공지 내용") {
                if cleanedContent.isEmpty {
                    Text("공지 내용을 확인할 수 없습니다.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                } else {
                    Text(translator.displayNoticeText(cleanedContent))
                        .font(.body)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // 원문 URL이 유효할 때 사파리로 열어볼 수 있는 링크 섹션을 추가합니다.
            if let url = validURL {
                Section {
                    Link(destination: url) {
                        Label("TOPIS 홈페이지에서 보기", systemImage: "safari")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .busOniPanelBackground()
        .containerBackground(colors.background, for: .navigation)
        .navigationTitle("공지사항")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: 계산 프로퍼티 및 헬퍼

    // HTML 태그를 제거한 전체 공지 본문 문자열입니다.
    private var cleanedContent: String {
        cleanHTML(notice.content)
    }

    // 공지 원문 링크가 유효한 경우 `URL`로 변환합니다.
    private var validURL: URL? {
        let trimmed = notice.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(string: trimmed)
    }

    // 공지 카테고리별 강조 색상을 반환합니다.
    private var categoryColor: Color {
        switch notice.category {
        case "버스안내": return .orange
        case "통제안내": return .red
        case "기상안내": return .blue
        case "정책안내": return .green
        default: return .secondary
        }
    }

    // HTML 줄바꿈·엔티티·태그를 일반 텍스트로 정리합니다.
    private func cleanHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "<br>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<br/>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "<br />", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "</p>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
