import CoreLocation
import MapKit
import Observation
import SwiftUI

// MARK: - 검색 탭 모드 및 네비게이션 목적지 정의

// 검색 화면 상단 세그먼트에서 전환할 검색 모드('정류소' 또는 '노선')를 정의합니다.
private enum SearchTabMode: Int, CaseIterable {
    // 지도와 키워드로 버스 정류소를 찾는 모드입니다.
    case station = 0
    // 버스 노선 번호를 검색해 경유 정류소와 실시간 차량을 찾는 모드입니다.
    case route = 1
}

// 검색 탭 내 내비게이션 스택(푸시 또는 시트 내부 이동)으로 이동할 목적지 종류입니다.
private enum SearchRouteDestination: Hashable {
    // 특정 버스 노선의 상세 타임라인 화면으로 이동하는 목적지입니다.
    case routeDetail(
        arrival: UnifiedBusArrival,
        stationArsId: String,
        nextStationName: String
    )
    // 특정 정류소의 실시간 도착 정보 화면으로 이동하는 목적지입니다.
    case stationDetail(StationSearchResult)
}

// 검색 화면 컨테이너의 현재 너비와 상단 안전 영역(Safe Area) 크기를 측정해 보관하는 구조체입니다.
private nonisolated struct BusSearchContainerMetrics: Equatable, Sendable {
    // 검색 화면 전체 컨테이너의 가로 너비(pt)입니다.
    var width: CGFloat = 0
    // 상단 노치·상태바 여백이 20pt 미만으로 좁은지 여부입니다.
    var hasMinimalTopSafeArea: Bool = false
}

// MARK: - 버스 검색 메인 화면

struct BusSearchView: View {
    // MARK: 환경 및 포커스 상태

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors
    @Environment(\.busOniIsExpandedWorkspace) private var isExpandedWorkspace

    // 현재 기기 화면의 세로 크기 등급입니다.
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    // 상단 검색 입력창에 키보드 포커스가 잡혀 있는지 제어합니다.
    @FocusState private var isSearchFocused: Bool

    // MARK: 레이아웃 및 검색 입력 상태

    // 기기 회전·창 크기 변경에 따라 실시간으로 갱신되는 컨테이너 크기 정보입니다.
    @State private var containerMetrics = BusSearchContainerMetrics()

    // 현재 선택된 검색 탭('정류소' 또는 '노선')입니다.
    @State private var selectedTab: SearchTabMode = .station

    // 정류소 탭 검색창에 입력된 검색어 문자열입니다.
    @State private var stationQuery: String = ""

    // 노선 탭 검색창에 입력된 검색어 문자열입니다.
    @State private var routeQuery: String = ""

    // MARK: 정류소 검색 상태

    // 지도 이동 후 다른 화면에 다녀와도 카메라 위치를 유지하기 위한 뷰포트 상태입니다.
    @State private var stopSearchViewport = StopSearchViewport()

    // 지도에 핀으로 표시하거나 목록으로 보여줄 정류소 검색 결과 배열입니다.
    @State private var stationResults: [StationSearchResult] = []

    // 정류소 키워드 검색이 완료될 때마다 1씩 증가해 지도가 첫 번째 결과로 카메라를 옮기도록 알리는 신호 카운터입니다.
    @State private var keywordSearchCompletionID = 0

    // 정류소 검색 결과 없음, 부분 실패, 위치 확인 불가 등의 안내 문구입니다.
    @State private var stationStatus: String? = nil

    // 정류소(주변 또는 키워드) 데이터를 조회 중인지 여부입니다.
    @State private var isLoadingStations: Bool = false

    // 주변 자동 탐색이 아니라 사용자가 입력한 키워드로 정류소를 검색 중인지 구분하는 플래그입니다.
    @State private var isKeywordSearchingStations: Bool = false

    // MARK: 노선 검색 상태

    // 노선 번호 검색 결과 목록입니다.
    @State private var routeResults: [StationSearchResult] = []

    // 노선 검색 결과 없음 또는 조회 실패 안내 문구입니다.
    @State private var routeStatus: String? = nil

    // 노선 번호 검색 API를 호출 중인지 여부입니다.
    @State private var isLoadingRoutes: Bool = false

    // MARK: 네비게이션 및 시트 상태

    // 노선 상세 등으로 푸시 이동할 때 사용하는 경로입니다.
    @State private var searchPath: [SearchRouteDestination] = []

    // 정류소 지도에서 핀을 눌렀을 때 바텀 시트로 띄울 선택된 정류소입니다.
    @State private var sheetStation: StationSearchResult? = nil

    // 정류소 상세 시트 내부에서 노선 상세/다른 정류소로 더 깊이 들어갈 때 사용하는 경로입니다.
    @State private var sheetPath: [SearchRouteDestination] = []

    // 정류소 상세 시트의 현재 높이 단계(.medium 중간 또는 .large 전체)입니다.
    @State private var sheetDetent: PresentationDetent = .medium

    // 정류소 상세 시트의 실제 렌더링 크기(pt)를 측정해 하위 자식 시트에 전달합니다.
    @State private var sheetContainerSize: CGSize = .zero

    // iPhone Duo 펼침 검색 분할 뷰의 사이드바 표시 상태입니다.
    @State private var routeSplitVisibility: NavigationSplitViewVisibility = .all

    // iPhone Duo 펼침 검색 사이드바 NavigationStack의 푸시 경로입니다.
    @State private var expandedSidebarPath: [SearchRouteDestination] = []

    // iPhone Duo 펼침 검색에서 우측 지도 열에 표시할 선택 노선 상태 스냅샷입니다.
    @State private var activeSplitRouteMap: RouteMapSplitSnapshot? = nil

    // 펼침 화면 노선 검색에서 지역별 섹션의 펼침/접힘 상태를 저장합니다(기본값: 펼침 true).
    @State private var expandedRouteRegions: [String: Bool] = [:]

    // MARK: 지역 변경 추적

    // 마지막으로 검색 상태에 반영한 선택 지역 키 문자열(변경 감지용)입니다.
    @State private var lastAppliedRegionKey: String = ""

    // MARK: 서비스 및 비동기 작업 참조

    // 사용자 선택 지역 등 앱 전역 설정 싱글톤입니다.
    private let settings = AppSettings.shared

    // 탭 재선택 시 네비게이션 초기화 이벤트를 전달하는 탭 관리자입니다.
    private let navManager = TabNavigationManager.shared

    // 다국어 검색어 변환 및 노선/정류소명 번역기입니다.
    private let translator = OnDeviceBusTranslator.shared

    // 현재 GPS 좌표를 조회하는 위치 관리자입니다.
    @State private var locationManager = LocationManager()

    // 진행 중인 정류소 검색 비동기 작업입니다(새 검색 시 이전 작업 취소용).
    @State private var stationSearchTask: Task<Void, Never>? = nil

    // 진행 중인 노선 검색 비동기 작업입니다(새 검색 시 이전 작업 취소용).
    @State private var routeSearchTask: Task<Void, Never>? = nil

    // 현재 활성 탭(정류소 또는 노선)에 맞는 검색어 문자열을 읽고 쓸 수 있는 바인딩입니다.
    private var activeQueryBinding: Binding<String> {
        Binding(
            get: { selectedTab == .station ? stationQuery : routeQuery },
            set: { newValue in
                if selectedTab == .station {
                    stationQuery = newValue
                } else {
                    routeQuery = newValue
                }
            }
        )
    }

    // 확장 화면(듀오 펼침)에서는 정류소 상세를 사이드바에 표시하므로,
    // 컴팩트(기본 아이폰·접힘) 상태에서만 바텀 시트를 띄우는 바인딩입니다.
    private var compactSheetStationBinding: Binding<StationSearchResult?> {
        Binding(
            get: { isExpandedWorkspace ? nil : sheetStation },
            set: { newValue in
                if !isExpandedWorkspace {
                    sheetStation = newValue
                }
            }
        )
    }

    // 노선 분할 화면에서 현재 상세 열에 표시 중인 노선 ID입니다.
    private var selectedExpandedRouteId: String? {
        guard isExpandedWorkspace,
              case .routeDetail(let arrival, _, _) = expandedSidebarPath.first else {
            return nil
        }
        return arrival.busRouteId
    }

    // MARK: 메인 뷰 본문

    var body: some View {
        Group {
            if isExpandedWorkspace {
                expandedSearchLayout()
            } else {
                NavigationStack(path: $searchPath) {
                    searchListPane()
                        .navigationDestination(for: SearchRouteDestination.self) { destination in
                            destinationView(destination)
                        }
                }
            }
        }
        .onGeometryChange(for: BusSearchContainerMetrics.self) { proxy in
            BusSearchContainerMetrics(
                width: proxy.size.width,
                hasMinimalTopSafeArea: proxy.safeAreaInsets.top < 20
            )
        } action: { metrics in
            containerMetrics = metrics
        }
        .onAppear {
            // 최초 진입 시 현재 선택 지역 키를 기록해 둡니다.
            if lastAppliedRegionKey.isEmpty {
                lastAppliedRegionKey = settings.selectedRegionsKey
            }
        }
        .onChange(of: settings.selectedRegionsKey) { _, newKey in
            // 설정에서 검색 지역이 바뀌면 기존 검색 결과와 네비게이션 상태를 초기화합니다.
            guard newKey != lastAppliedRegionKey else { return }
            lastAppliedRegionKey = newKey
            resetSearchResultsForRegionChange()
        }
        .onChange(of: navManager.resetEventCounter) { _, _ in
            // 사용자가 검색 탭 아이콘을 다시 탭해 초기화 이벤트(tab 2)가 오면 열린 시트, 푸시 경로, 키보드 포커스를 모두 닫습니다.
            if navManager.resetEventTab == 2 {
                let needsNonAnimatedPop = (!sheetPath.isEmpty && sheetStation != nil) || !expandedSidebarPath.isEmpty
                let applyReset = {
                    isSearchFocused = false
                    searchPath.removeAll()
                    expandedSidebarPath.removeAll()
                    activeSplitRouteMap = nil
                    sheetStation = nil
                    sheetPath.removeAll()
                    sheetDetent = .medium
                    sheetContainerSize = .zero
                }
                if needsNonAnimatedPop {
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction, applyReset)
                } else {
                    applyReset()
                }
            }
        }
        .onChange(of: selectedTab) { _, newTab in
            // 확장 모드에서는 정류소/노선 세그먼트 전환 시 사이드바 푸시 경로와 우측 노선 지도를 함께 초기화합니다.
            if isExpandedWorkspace {
                expandedSidebarPath.removeAll()
                activeSplitRouteMap = nil
                sheetStation = nil
                sheetPath.removeAll()
                sheetDetent = .medium
                sheetContainerSize = .zero
            } else if newTab == .route {
                // 노선 탭으로 전환하면 열려 있던 정류소 상세 시트를 닫습니다.
                sheetStation = nil
                sheetPath.removeAll()
                sheetDetent = .medium
                sheetContainerSize = .zero
            }
        }
        .onChange(of: expandedSidebarPath) { _, newPath in
            guard isExpandedWorkspace else { return }
            if newPath.isEmpty {
                sheetStation = nil
                activeSplitRouteMap = nil
            } else if case .stationDetail(let station) = newPath.last {
                sheetStation = station
                activeSplitRouteMap = nil
            } else if case .routeDetail(let arrival, _, _) = newPath.last {
                if activeSplitRouteMap?.arrival.busRouteId != arrival.busRouteId {
                    activeSplitRouteMap = nil
                }
            }
        }
        .onChange(of: sheetStation?.id) { _, _ in
            // 다른 정류소 핀을 선택하면 시트/인스펙터 내부 푸시 경로를 비워 새 정류소 첫 화면부터 보여줍니다.
            sheetPath.removeAll()
        }
        .onChange(of: stationQuery) { oldValue, newValue in
            if !oldValue.isEmpty && newValue.isEmpty {
                stationSearchTask?.cancel()
                isLoadingStations = false
                isKeywordSearchingStations = false
                stationStatus = nil
            }
        }
        .onChange(of: routeQuery) { oldValue, newValue in
            if !oldValue.isEmpty && newValue.isEmpty {
                routeSearchTask?.cancel()
                isLoadingRoutes = false
                routeResults = []
                routeStatus = nil
            }
        }
        .sheet(
            item: compactSheetStationBinding,
            onDismiss: {
                sheetDetent = .medium
                sheetContainerSize = .zero
                sheetPath.removeAll()
            }
        ) { station in
            stationDetailSheet(station)
                .presentationDetents([.medium, .large], selection: $sheetDetent)
                .presentationBackground(colors.background)
        }
    }

    // MARK: iPhone Duo 펼침 검색 레이아웃 (네이티브 2단 NavigationSplitView)

    private func expandedSearchLayout() -> some View {
        NavigationSplitView(columnVisibility: $routeSplitVisibility) {
            NavigationStack(path: $expandedSidebarPath) {
                expandedSearchSidebar()
                    .navigationTitle("검색")
                    .navigationBarTitleDisplayMode(.large)
                    .searchable(
                        text: activeQueryBinding,
                        placement: .navigationBarDrawer(displayMode: .always),
                        prompt: selectedTab == .station
                            ? Text("정류소 이름 검색")
                            : Text("노선 번호 검색")
                    )
                    .onSubmit(of: .search) {
                        runSearch()
                    }
                    .navigationDestination(for: SearchRouteDestination.self) { destination in
                        expandedSidebarDestinationView(destination)
                    }
            }
            .navigationSplitViewColumnWidth(min: 320, ideal: 360, max: 420)
        } detail: {
            if case .routeDetail(let arrival, _, _) = expandedSidebarPath.last,
               let snapshot = activeSplitRouteMap,
               snapshot.arrival.busRouteId == arrival.busRouteId,
               !snapshot.stations.isEmpty {
                RouteMapView(
                    arrival: snapshot.arrival,
                    sourceRegion: snapshot.sourceRegion,
                    routeColor: snapshot.routeColor,
                    stations: snapshot.stations,
                    busPositions: snapshot.busPositions,
                    turningIndex: snapshot.turningIndex,
                    selectedIndex: snapshot.selectedIndex,
                    isRefreshingPositions: snapshot.isLoading,
                    onRefreshPositions: {},
                    isEmbeddedInSplit: true,
                    onStationSelected: { station in
                        pushExpandedStation(station)
                    }
                )
                .id("\(snapshot.sourceRegion.rawValue):\(snapshot.arrival.busRouteId)")
            } else {
                BusStopView(
                    searchText: $stationQuery,
                    stations: $stationResults,
                    stationStatus: $stationStatus,
                    isLoadingStations: $isLoadingStations,
                    isKeywordSearching: $isKeywordSearchingStations,
                    viewport: $stopSearchViewport,
                    keywordSearchCompletionID: $keywordSearchCompletionID,
                    selectedMapStation: $sheetStation,
                    locationManager: locationManager,
                    onSearchStations: { keyword in
                        performStationKeywordSearch(keyword)
                    },
                    onSearchNearby: { lat, lng, isManualGps in
                        performNearbyStationSearch(lat: lat, lng: lng, isManualGps: isManualGps)
                    },
                    onStationSelected: { station in
                        openExpandedStationFromRoot(station)
                    }
                )
            }
        }
        .navigationSplitViewStyle(.balanced)
        .containerBackground(colors.background, for: .navigationSplitView)
    }

    // 확장 사이드바 NavigationStack 내부 목적지(정류소 상세·노선 상세)를 네이티브 Back 버튼과 함께 구성합니다.
    @ViewBuilder
    private func expandedSidebarDestinationView(_ destination: SearchRouteDestination) -> some View {
        switch destination {
        case .stationDetail(let station):
            ListDetailView(
                station: station,
                showsHeaderMap: false,
                onBackClick: nil,
                onNavigateToRouteDetail: { arrival, arsID, nextName in
                    expandedSidebarPath.append(.routeDetail(
                        arrival: arrival,
                        stationArsId: arsID ?? station.arsId,
                        nextStationName: nextName ?? arrival.nextStationName
                    ))
                }
            )
        case let .routeDetail(arrival, arsID, nextName):
            RouteDetailView(
                arrival: arrival,
                selectedStationArsId: arsID,
                selectedNextStationName: nextName,
                onStationClick: { station in
                    pushExpandedStation(station)
                },
                showsMapButton: false,
                onMapStateChanged: { snapshot in
                    if case .routeDetail(let topArrival, _, _) = expandedSidebarPath.last,
                       topArrival.busRouteId == snapshot.arrival.busRouteId {
                        activeSplitRouteMap = snapshot
                    }
                }
            )
        }
    }

    // 검색 루트 목록이나 지도 핀에서 정류소를 선택하면 사이드바 경로를 단일 정류소 상세로 교체해 Back이 항상 '< 검색'으로 돌아오게 합니다.
    private func openExpandedStationFromRoot(_ station: StationSearchResult) {
        sheetStation = station
        activeSplitRouteMap = nil
        expandedSidebarPath = [.stationDetail(station)]
    }

    // 노선 타임라인 또는 노선 지도에서 경유 정류소를 탭하면 기존 노선 위로 푸시해 Back이 해당 노선으로 돌아오게 합니다.
    private func pushExpandedStation(_ station: StationSearchResult) {
        sheetStation = station
        activeSplitRouteMap = nil
        expandedSidebarPath.append(.stationDetail(station))
    }

    // 확장 화면 좌측 사이드바의 검색 유형 전환기 및 정류소·노선 네이티브 목록입니다.
    private func expandedSearchSidebar() -> some View {
        let routeSections = groupRoutesByRegion(routeResults)
        let showRegionHeaders = routeSections.count > 1 || currentSelectedRegions().count > 1

        return List {
            Section {
                Picker("검색 유형", selection: $selectedTab) {
                    Text("정류소").tag(SearchTabMode.station)
                    Text("노선").tag(SearchTabMode.route)
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
            }

            if selectedTab == .station {
                if isLoadingStations && stationResults.isEmpty {
                    Section {
                        HStack(spacing: 10) {
                            Spacer()
                            ProgressView()
                                .controlSize(.small)
                            Text(
                                isKeywordSearchingStations
                                    ? String(localized: "정류소 정보를 조회하고 있습니다.")
                                    : String(localized: "주변 정류소를 탐색하는 중...")
                            )
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.vertical, 20)
                        .listRowBackground(Color.clear)
                    }
                } else if stationResults.isEmpty {
                    ContentUnavailableView {
                        Label("정류소 검색", systemImage: "mappin.and.ellipse")
                    } description: {
                        Text(stationStatus ?? String(localized: "지도를 움직이거나 정류소 이름으로 검색해 보세요."))
                    }
                    .listRowBackground(Color.clear)
                } else {
                    if isLoadingStations || stationStatus?.isEmpty == false {
                        Section {
                            HStack(spacing: 8) {
                                if isLoadingStations {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Text(
                                    isLoadingStations
                                        ? (isKeywordSearchingStations
                                            ? String(localized: "정류소 정보를 조회하고 있습니다.")
                                            : String(localized: "주변 정류소를 탐색하는 중..."))
                                        : (stationStatus ?? "")
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            .listRowBackground(colors.cardBackground)
                        }
                    }

                    Section {
                        ForEach(stationResults) { station in
                            let isSelected = sheetStation?.id == station.id
                            StationSearchListCard(
                                station: station,
                                isListRow: true
                            ) {
                                openExpandedStationFromRoot(station)
                            }
                            .listRowBackground(
                                isSelected
                                    ? colors.primary.opacity(colors.isDark ? 0.18 : 0.1)
                                    : colors.cardBackground
                            )
                        }
                    } header: {
                        HStack {
                            Text(
                                stationQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? String(localized: "주변 정류소")
                                    : String(localized: "검색 결과")
                            )
                            Spacer()
                            Text("\(stationResults.count)개")
                                .monospacedDigit()
                        }
                        .textCase(nil)
                    }
                }
            } else {
                if isLoadingRoutes && routeResults.isEmpty {
                    Section {
                        HStack(spacing: 10) {
                            Spacer()
                            ProgressView()
                                .controlSize(.small)
                            Text("노선 정보를 조회하고 있습니다.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.vertical, 20)
                        .listRowBackground(Color.clear)
                    }
                } else if routeResults.isEmpty {
                    ContentUnavailableView {
                        Label("노선 검색", systemImage: "bus.fill")
                    } description: {
                        Text(routeStatus ?? String(localized: "노선 번호로 검색해 보세요."))
                    }
                    .listRowBackground(Color.clear)
                } else {
                    if let status = routeStatus, !status.isEmpty {
                        Section {
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .listRowBackground(colors.cardBackground)
                        }
                    }

                    if showRegionHeaders {
                        ForEach(routeSections) { section in
                            let isRegionExpanded = expandedRouteRegions[section.providerKey] ?? true
                            Section {
                                if isRegionExpanded {
                                    ForEach(section.routes) { route in
                                        expandedRouteRow(route)
                                    }
                                }
                            } header: {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        expandedRouteRegions[section.providerKey] = !isRegionExpanded
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(localizedBusSectionTitle(section.title))
                                        Spacer()
                                        Text("\(section.routes.count)")
                                            .monospacedDigit()
                                        Image(systemName: "chevron.down")
                                            .font(.caption.weight(.semibold))
                                            .rotationEffect(.degrees(isRegionExpanded ? 180 : 0))
                                    }
                                    .foregroundStyle(.secondary)
                                    .padding(.vertical, 2)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .textCase(nil)
                                .accessibilityLabel(isRegionExpanded ? String(localized: "노선 접기") : String(localized: "노선 펼치기"))
                            }
                        }
                    } else {
                        Section {
                            ForEach(routeResults) { route in
                                expandedRouteRow(route)
                            }
                        } header: {
                            HStack {
                                Text("검색 결과")
                                Spacer()
                                Text("\(routeResults.count)개")
                                    .monospacedDigit()
                            }
                            .textCase(nil)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .containerBackground(.thinMaterial, for: .navigation)
    }

    // 확장 사이드바 노선 목록의 네이티브 행입니다.
    private func expandedRouteRow(_ route: StationSearchResult) -> some View {
        let routeProviderRegion = routeProvider(apiSource: route.apiSource, region: route.region)
        let regionName = routeProviderRegion?.regionName ?? (route.region.isEmpty ? settings.searchRegion.regionName : route.region)
        let arrival = UnifiedBusArrival(
            busRouteId: route.stationId,
            busNumber: route.stationName,
            destination: "",
            firstStatus: "",
            secondStatus: "",
            congestion: "",
            region: regionName,
            routeType: route.routeType,
            cityCode: route.cityCode,
            apiSource: route.apiSource
        )
        let busColor = getBusTypeColor(arrival.displayType, region: arrival.colorRegion, colors: colors)
        let isSelected = selectedExpandedRouteId == route.stationId

        return Button {
            sheetStation = nil
            activeSplitRouteMap = nil
            expandedSidebarPath = [
                .routeDetail(
                    arrival: arrival,
                    stationArsId: "",
                    nextStationName: ""
                )
            ]
        } label: {
            HStack(spacing: 12) {
                Text(translator.displayRouteName(route.stationName))
                    .font(.headline.bold())
                    .foregroundStyle(busColor)
                    .lineLimit(1)
                    .frame(minWidth: 56, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text(localizedBusTypeName(arrival.displayType))
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                    if !route.routeDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(translator.displayRouteDescription(route.routeDescription))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .listRowBackground(
            isSelected
                ? colors.primary.opacity(colors.isDark ? 0.18 : 0.1)
                : colors.cardBackground
        )
    }

    // MARK: 검색 목록 및 지도 영역

    // 선택된 탭('정류소' 지도 vs '노선' 목록)과 상단 플로팅 Liquid Glass 검색 바를 조합해 반환합니다.
    private func searchListPane() -> some View {
        // 탭 상태에 따라 정류소 지도 뷰 또는 노선 검색 목록 뷰를 만듭니다.
        let searchResults = Group {
            if selectedTab == .station {
                BusStopView(
                    searchText: $stationQuery,
                    stations: $stationResults,
                    stationStatus: $stationStatus,
                    isLoadingStations: $isLoadingStations,
                    isKeywordSearching: $isKeywordSearchingStations,
                    viewport: $stopSearchViewport,
                    keywordSearchCompletionID: $keywordSearchCompletionID,
                    selectedMapStation: $sheetStation,
                    locationManager: locationManager,
                    onSearchStations: { keyword in
                        performStationKeywordSearch(keyword)
                    },
                    onSearchNearby: { lat, lng, isManualGps in
                        performNearbyStationSearch(lat: lat, lng: lng, isManualGps: isManualGps)
                    },
                    onStationSelected: { station in
                        if sheetStation == nil {
                            sheetDetent = .medium
                        }
                        if sheetStation?.id != station.id {
                            sheetPath.removeAll()
                        }
                        sheetStation = station
                    }
                )
            } else {
                BusNumberView(
                    keyword: $routeQuery,
                    results: $routeResults,
                    routeStatus: $routeStatus,
                    isLoading: $isLoadingRoutes,
                    onSearchRoutes: { keyword in
                        performRouteKeywordSearch(keyword)
                    },
                    onRouteSelected: { route in
                        // 선택한 노선 검색 결과를 노선 상세 화면용 UnifiedBusArrival 모델로 변환합니다.
                        let routeProviderRegion = routeProvider(apiSource: route.apiSource, region: route.region)
                        let regionName = routeProviderRegion?.regionName ?? (route.region.isEmpty ? settings.searchRegion.regionName : route.region)
                        let arrival = UnifiedBusArrival(
                            busRouteId: route.stationId,
                            busNumber: route.stationName,
                            destination: "",
                            firstStatus: "",
                            secondStatus: "",
                            congestion: "",
                            region: regionName,
                            routeType: route.routeType,
                            cityCode: route.cityCode,
                            apiSource: route.apiSource
                        )
                        searchPath.append(
                            .routeDetail(
                                arrival: arrival,
                                stationArsId: "",
                                nextStationName: ""
                            )
                        )
                    }
                )
            }
        }

        let compactHeader = verticalSizeClass == .compact || containerMetrics.hasMinimalTopSafeArea
        let horizontalInset: CGFloat = compactHeader ? 18 : 16
        let topInset: CGFloat = compactHeader ? 18 : 8
        let headerMaxWidth = AppLayoutMetrics.maxContentWidth
        let availableHeaderWidth: CGFloat = containerMetrics.width > 0
            ? max(200, containerMetrics.width - horizontalInset * 2)
            : headerMaxWidth
        let headerIdealWidth = min(headerMaxWidth, availableHeaderWidth)

        return Group {
            if selectedTab == .station {
                // 정류소 탭: 지도 위에 검색 바와 상태 배지를 겹쳐(ZStack) 띄웁니다.
                ZStack(alignment: .top) {
                    searchResults
                    // 상단 검색 바와 상태 배지를 하나의 Liquid Glass 컨테이너로 묶어 자연스러운 블러·굴절을 적용합니다.
                    GlassEffectContainer(spacing: 6) {
                        VStack(spacing: 10) {
                            searchHeaderBar(maxWidth: headerMaxWidth, idealWidth: headerIdealWidth)
                            // 정류소를 탐색 중이거나 안내 문구가 있을 때만 아래쪽 캡슐 상태 배지를 표시합니다.
                            if isLoadingStations || stationStatus?.isEmpty == false {
                                stationMapStatusPill(maxWidth: headerMaxWidth)
                            }
                        }
                        .padding(.horizontal, horizontalInset)
                        .frame(maxWidth: .infinity)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, topInset)
                    .animation(.easeInOut(duration: 0.2), value: sheetStation != nil)
                }
            } else {
                // 노선 탭: 스크롤 영역 상단 safeAreaBar에 검색 바를 고정합니다.
                searchResults
                    .safeAreaBar(edge: .top) {
                        searchHeaderBar(maxWidth: headerMaxWidth, idealWidth: headerIdealWidth)
                            .padding(.horizontal, horizontalInset)
                            .padding(.top, topInset)
                            .padding(.bottom, 4)
                    }
            }
        }
        .busOniPanelBackground()
        .containerBackground(colors.background, for: .navigation)
        .navigationTitle("검색")
        .toolbar(.hidden, for: .navigationBar)
    }

    @ViewBuilder
    private func destinationView(_ destination: SearchRouteDestination) -> some View {
        switch destination {
        case let .routeDetail(arrival, arsID, nextName):
            RouteDetailView(
                arrival: arrival,
                selectedStationArsId: arsID,
                selectedNextStationName: nextName,
                onStationClick: { station in
                    searchPath.append(.stationDetail(station))
                }
            )
        case .stationDetail(let station):
            stationDetail(station)
        }
    }

    // 정류소 실시간 도착 정보 화면(ListDetailView)을 만들고, 노선 탭 시 다음 화면 이동 콜백을 연결합니다.
    private func stationDetail(_ station: StationSearchResult) -> some View {
        ListDetailView(
            station: station,
            onNavigateToRouteDetail: { arrival, arsID, nextName in
                searchPath.append(.routeDetail(
                    arrival: arrival,
                    stationArsId: arsID ?? station.arsId,
                    nextStationName: nextName ?? arrival.nextStationName
                ))
            }
        )
    }

    private func stationDetailSheet(_ station: StationSearchResult) -> some View {
        NavigationStack(path: $sheetPath) {
            ListDetailView(
                station: station,
                onBackClick: {
                    sheetStation = nil
                },
                onNavigateToRouteDetail: { arrival, arsID, nextName in
                    sheetPath.append(.routeDetail(
                        arrival: arrival,
                        stationArsId: arsID ?? station.arsId,
                        nextStationName: nextName ?? arrival.nextStationName
                    ))
                }
            )
            .id(station.id)
            .navigationDestination(for: SearchRouteDestination.self) { destination in
                sheetDestinationView(destination)
            }
        }
        .background {
            Color.clear
                .allowsHitTesting(false)
                .onGeometryChange(for: CGSize.self) { proxy in
                    CGSize(
                        width: proxy.size.width.rounded(),
                        height: proxy.size.height.rounded()
                    )
                } action: { newSize in
                    sheetContainerSize = newSize
                }
        }
        .busOniPanelBackground()
        .environment(\.busOniIsInsideSheet, true)
        .environment(\.busOniParentSheetDetent, sheetDetent)
        .environment(\.busOniParentSheetSize, sheetContainerSize)
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled)
    }

    // 시트 내 푸시 스택 목적지(노선 상세 또는 경유 정류소 상세) 뷰를 생성합니다.
    @ViewBuilder
    private func sheetDestinationView(_ destination: SearchRouteDestination) -> some View {
        switch destination {
        case let .routeDetail(arrival, arsID, nextName):
            RouteDetailView(
                arrival: arrival,
                selectedStationArsId: arsID,
                selectedNextStationName: nextName,
                onStationClick: { station in
                    sheetPath.append(.stationDetail(station))
                }
            )
        case .stationDetail(let station):
            ListDetailView(
                station: station,
                onNavigateToRouteDetail: { arrival, arsID, nextName in
                    sheetPath.append(.routeDetail(
                        arrival: arrival,
                        stationArsId: arsID ?? station.arsId,
                        nextStationName: nextName ?? arrival.nextStationName
                    ))
                }
            )
        }
    }

    // MARK: 상단 검색 헤더 바 및 상태 배지

    // 정류소/노선 세그먼트 전환기와 검색 입력 필드, 지우기/검색 버튼을 포함하는 상단 플로팅 Liquid Glass 헤더입니다.
    private func searchHeaderBar(
        maxWidth: CGFloat,
        idealWidth: CGFloat
    ) -> some View {
        let isSearching = selectedTab == .station ? isKeywordSearchingStations : isLoadingRoutes
        let trimmedQuery = activeQueryBinding.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(spacing: 10) {
            // 상단 '정류소' / '노선' 탭 전환 세그먼트 컨트롤입니다.
            Picker("검색 유형", selection: $selectedTab) {
                Text("정류소").tag(SearchTabMode.station)
                Text("노선").tag(SearchTabMode.route)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: .infinity)

            // 검색 입력창과 실행 버튼을 가로로 배치합니다.
            HStack(spacing: 8) {
                // 돋보기 아이콘, 텍스트 입력 필드, 입력값 일괄 삭제 버튼이 들어가는 캡슐 입력 박스입니다.
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                        .onTapGesture {
                            isSearchFocused = true
                        }

                    TextField(
                        selectedTab == .station
                            ? String(localized: "정류소 이름으로 검색")
                            : String(localized: "노선 번호로 검색"),
                        text: activeQueryBinding
                    )
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($isSearchFocused)
                    .submitLabel(.search)
                    .onSubmit(runSearch)
                    .frame(minWidth: 80, maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    .contentShape(Rectangle())
                    .layoutPriority(1)

                    // 검색어가 한 글자라도 있으면 즉시 비우는 X 버튼을 보여줍니다.
                    if !activeQueryBinding.wrappedValue.isEmpty {
                        Button {
                            if selectedTab == .station {
                                stationQuery = ""
                                stationSearchTask?.cancel()
                                isLoadingStations = false
                                isKeywordSearchingStations = false
                                stationResults = []
                                stationStatus = nil
                            } else {
                                routeQuery = ""
                                routeSearchTask?.cancel()
                                isLoadingRoutes = false
                                routeResults = []
                                routeStatus = nil
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 32, minHeight: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("검색어 지우기")
                    }
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(.quaternary.opacity(0.6), in: Capsule())
                .layoutPriority(1)

                // 검색 실행 버튼(검색 중일 때는 작은 스피너로 바뀝니다).
                Button(action: runSearch) {
                    Text("검색")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .opacity(isSearching ? 0 : 1)
                        .overlay {
                            if isSearching {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(colors.onPrimary)
                            }
                        }
                    .foregroundStyle(trimmedQuery.isEmpty ? colors.onSurfaceVariant : colors.onPrimary)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 40)
                    .background(
                        trimmedQuery.isEmpty ? colors.surfaceContainerHighest : colors.primary,
                        in: Capsule()
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(trimmedQuery.isEmpty || isSearching)
                .accessibilityLabel("검색")
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .frame(idealWidth: idealWidth, maxWidth: maxWidth)
    }

    // 지도 검색 진행 중이거나 상태 메시지(결과 없음/일부 실패 등)가 있을 때 표시하는 플로팅 캡슐 배지입니다.
    private func stationMapStatusPill(maxWidth: CGFloat) -> some View {
        HStack(spacing: 8) {
            // 정류소 조회 중이면 왼쪽에 작은 회전 인디케이터를 붙입니다.
            if isLoadingStations {
                ProgressView()
                    .controlSize(.small)
                    .tint(colors.primary)
            }
            Text(
                isLoadingStations
                    ? (isKeywordSearchingStations
                        ? String(localized: "정류소 정보를 조회하고 있습니다.")
                        : String(localized: "주변 정류소를 탐색하는 중..."))
                    : (stationStatus ?? "")
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(2)
            .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: Capsule())
        .frame(maxWidth: maxWidth)
        .allowsHitTesting(false)
    }

    // MARK: 검색 실행 액션

    // 키보드 검색 제출이나 검색 버튼 탭 시 키보드를 내리고 현재 활성 탭에 맞는 키워드 검색을 실행합니다.
    private func runSearch() {
        isSearchFocused = false
        if selectedTab == .station {
            if !stationQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                performStationKeywordSearch(stationQuery)
            }
        } else {
            performRouteKeywordSearch(routeQuery)
        }
    }

    // 설정의 검색 지역이 변경되었을 때 기존 검색 결과·태스크·네비게이션 상태를 일괄 초기화합니다.
    private func resetSearchResultsForRegionChange() {
        stopSearchViewport = StopSearchViewport()
        stationSearchTask?.cancel()
        routeSearchTask?.cancel()
        stationResults = []
        stationStatus = nil
        routeResults = []
        routeStatus = nil
        isLoadingStations = false
        isKeywordSearchingStations = false
        isLoadingRoutes = false
        searchPath.removeAll()
        expandedSidebarPath.removeAll()
        activeSplitRouteMap = nil
        sheetStation = nil
        sheetPath.removeAll()
        sheetDetent = .medium
    }

    // 입력 키워드로 선택 지역 정류소를 검색하고, 부분 실패 여부와 지도 이동 완료 카운터를 갱신합니다.
    private func performStationKeywordSearch(_ rawKeyword: String) {
        let trimmed = rawKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        // 공백만 입력된 경우 결과를 비우고 조기 종료합니다.
        guard !trimmed.isEmpty else {
            stationResults = []
            stationStatus = nil
            return
        }

        // 이전 정류소 검색이 남아 있으면 취소하고 새로 로딩 상태를 켭니다.
        stationSearchTask?.cancel()
        isLoadingStations = true
        isKeywordSearchingStations = true
        stationStatus = nil
        stationSearchTask = Task {
            defer {
                if !Task.isCancelled {
                    isLoadingStations = false
                    isKeywordSearchingStations = false
                }
            }

            let selected = settings.selectedRegions
            let coordinator = BusSearchCoordinator(regions: selected)
            let fallbackCoord = getDefaultMapLocation()
            // 영어/일본어/중국어 입력 시 한국어 정류소 검색어 후보를 최대 3개까지 생성해 함께 검색합니다.
            let koQueries = await translator.koreanSearchQueries(for: trimmed)
            var keywordsToSearch: [String] = []
            for candidate in koQueries + [trimmed] where !candidate.isEmpty && !keywordsToSearch.contains(candidate) {
                keywordsToSearch.append(candidate)
                if keywordsToSearch.count >= 3 { break }
            }
            if keywordsToSearch.isEmpty {
                keywordsToSearch = [trimmed]
            }

            do {
                let fetched: [StationSearchResult]
                let hasPartialFailures: Bool
                // 검색어 후보가 1개면 바로 검색하고, 여러 개면 병렬 검색 후 수도권 정류소를 하나로 병합합니다.
                if keywordsToSearch.count == 1 {
                    fetched = try await coordinator.stations(
                        keyword: keywordsToSearch[0],
                        lat: fallbackCoord.latitude,
                        lng: fallbackCoord.longitude
                    )
                    hasPartialFailures = !coordinator.partialFailures.isEmpty
                } else {
                    let results = await withTaskGroup(of: Result<[StationSearchResult], Error>.self) { group in
                        for kw in keywordsToSearch {
                            group.addTask {
                                do {
                                    let subCoordinator = BusSearchCoordinator(regions: selected)
                                    let items = try await subCoordinator.stations(
                                        keyword: kw,
                                        lat: fallbackCoord.latitude,
                                        lng: fallbackCoord.longitude
                                    )
                                    return .success(items)
                                } catch {
                                    return .failure(error)
                                }
                            }
                        }
                        var collected: [Result<[StationSearchResult], Error>] = []
                        for await outcome in group {
                            collected.append(outcome)
                        }
                        return collected
                    }
                    try Task.checkCancellation()
                    var combined: [StationSearchResult] = []
                    var firstError: Error? = nil
                    var successCount = 0
                    for outcome in results {
                        switch outcome {
                        case .success(let items):
                            successCount += 1
                            combined.append(contentsOf: items)
                        case .failure(let err):
                            if firstError == nil { firstError = err }
                        }
                    }
                    if successCount == 0, let firstError {
                        throw firstError
                    }
                    fetched = mergeMetroStations(combined, keepFirstLocation: true)
                    hasPartialFailures = successCount < results.count
                }

                guard !Task.isCancelled else { return }
                stationResults = fetched
                // 결과 유무 및 부분 실패 여부에 따라 상태 안내 문구를 설정합니다.
                if fetched.isEmpty {
                    stationStatus = String(localized: "검색된 정류소가 없습니다.")
                } else if hasPartialFailures {
                    stationStatus = String(localized: "일부 정류소를 조회하지 못했습니다.")
                } else {
                    stationStatus = nil
                }
                // 지도 뷰가 첫 번째 검색 결과 정류소 위치로 카메라를 이동하도록 완료 카운터를 올립니다.
                keywordSearchCompletionID += 1
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                stationResults = []
                stationStatus = String(localized: "정류소를 조회하지 못했습니다.")
            }
        }
    }

    // 지정 좌표(GPS 또는 지도 중심) 주변 정류소를 비동기로 탐색해 결과 목록과 상태 문구를 갱신합니다.
    private func performNearbyStationSearch(lat: Double, lng: Double, isManualGps: Bool) {
        stationSearchTask?.cancel()
        stationSearchTask = Task {
            isLoadingStations = true
            isKeywordSearchingStations = false
            stationStatus = nil
            defer {
                if !Task.isCancelled {
                    isLoadingStations = false
                }
            }

            let selected = settings.selectedRegions
            let coordinator = BusSearchCoordinator(regions: selected)

            do {
                let fetched = try await coordinator.nearby(
                    lat: lat,
                    lng: lng
                )
                guard !Task.isCancelled else { return }
                stationResults = fetched
                let failed = coordinator.partialFailures
                // 직접 GPS 버튼을 눌렀을 때만 결과 없음 문구를 보여주고, 지도 드래그 시에는 조용히 처리합니다.
                if fetched.isEmpty {
                    stationStatus = isManualGps
                        ? String(localized: "검색된 정류소가 없습니다.")
                        : nil
                } else if !failed.isEmpty {
                    stationStatus = String(localized: "일부 정류소를 조회하지 못했습니다.")
                } else {
                    stationStatus = nil
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                if isManualGps {
                    stationStatus = String(localized: "정류소를 조회하지 못했습니다.")
                }
            }
        }
    }

    // 입력 키워드로 선택 지역 버스 노선을 검색하고 결과 목록과 오류 안내 문구를 업데이트합니다.
    private func performRouteKeywordSearch(_ rawKeyword: String) {
        let trimmed = rawKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            routeResults = []
            routeStatus = nil
            return
        }

        routeSearchTask?.cancel()
        routeSearchTask = Task {
            isLoadingRoutes = true
            routeStatus = nil
            defer {
                if !Task.isCancelled {
                    isLoadingRoutes = false
                }
            }

            let selected = settings.selectedRegions
            let coordinator = BusSearchCoordinator(regions: selected)
            // 숫자로만 구성된 노선 번호가 아니면 한국어 노선명 후보도 함께 조회합니다.
            let koQueries = trimmed.allSatisfy(\.isNumber)
                ? []
                : await translator.koreanSearchQueries(for: trimmed)
            var keywordsToSearch: [String] = []
            for candidate in koQueries + [trimmed] where !candidate.isEmpty && !keywordsToSearch.contains(candidate) {
                keywordsToSearch.append(candidate)
                if keywordsToSearch.count >= 3 { break }
            }
            if keywordsToSearch.isEmpty {
                keywordsToSearch = [trimmed]
            }

            do {
                let fetched: [StationSearchResult]
                let hasPartialFailures: Bool
                // 검색어 후보가 1개면 직접 조회하고, 여러 개면 병렬 조회 후 중복 노선을 제거합니다.
                if keywordsToSearch.count == 1 {
                    fetched = try await coordinator.routes(keyword: keywordsToSearch[0])
                    hasPartialFailures = !coordinator.partialFailures.isEmpty
                } else {
                    let results = await withTaskGroup(of: Result<[StationSearchResult], Error>.self) { group in
                        for kw in keywordsToSearch {
                            group.addTask {
                                do {
                                    let subCoordinator = BusSearchCoordinator(regions: selected)
                                    let items = try await subCoordinator.routes(keyword: kw)
                                    return .success(items)
                                } catch {
                                    return .failure(error)
                                }
                            }
                        }
                        var collected: [Result<[StationSearchResult], Error>] = []
                        for await outcome in group {
                            collected.append(outcome)
                        }
                        return collected
                    }
                    try Task.checkCancellation()
                    var combined: [StationSearchResult] = []
                    var firstError: Error? = nil
                    var successCount = 0
                    for outcome in results {
                        switch outcome {
                        case .success(let items):
                            successCount += 1
                            combined.append(contentsOf: items)
                        case .failure(let err):
                            if firstError == nil { firstError = err }
                        }
                    }
                    if successCount == 0, let firstError {
                        throw firstError
                    }
                    fetched = deduplicateRouteSearchResults(combined)
                    hasPartialFailures = successCount < results.count
                }

                guard !Task.isCancelled else { return }
                routeResults = fetched
                // 결과 유무와 부분 실패 여부에 따라 상태 안내 문구를 설정합니다.
                if fetched.isEmpty {
                    routeStatus = String(localized: "검색된 노선이 없습니다.")
                } else if hasPartialFailures {
                    routeStatus = String(localized: "일부 노선을 조회하지 못했습니다.")
                } else {
                    routeStatus = nil
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                routeResults = []
                routeStatus = String(localized: "노선을 조회하지 못했습니다. 다시 검색해 주세요.")
            }
        }
    }
}

// MARK: - 정류소 지도/목록 뷰 및 뷰포트 상태

// 내비게이션 이동 후 복귀했을 때도 지도 카메라 위치와 줌 거리가 유지되도록 검색 화면이 보관하는 뷰포트 상태입니다.
struct StopSearchViewport {
    // 마지막으로 사용자가 보고 있던 지도의 카메라 상태입니다.
    var lastCamera: MapCamera?
}

// 정류소를 지도 위 핀으로 탐색하고 주변 GPS 검색 및 키워드 결과 카메라 이동을 처리하는 뷰입니다.
struct BusStopView: View {
    // MARK: 외부 바인딩 및 콜백

    // 상단 검색창과 공유하는 정류소 검색어입니다.
    @Binding var searchText: String

    // 지도에 핀으로 찍을 정류소 검색 결과 배열입니다.
    @Binding var stations: [StationSearchResult]

    // 검색 상태 또는 에러 안내 메시지입니다.
    @Binding var stationStatus: String?

    // 정류소 데이터를 불러오는 중인지 여부입니다.
    @Binding var isLoadingStations: Bool

    // 사용자가 입력한 키워드 검색이 진행 중인지 여부입니다.
    @Binding var isKeywordSearching: Bool

    // 지도의 마지막 카메라 위치를 유지하기 위한 뷰포트 상태입니다.
    @Binding var viewport: StopSearchViewport

    // 키워드 검색 완료 시 첫 결과 좌표로 카메라를 옮기기 위한 트리거 ID입니다.
    @Binding var keywordSearchCompletionID: Int

    // 현재 지도에서 선택되어 강조 표시할 정류소입니다.
    @Binding var selectedMapStation: StationSearchResult?

    // 현재 GPS 좌표를 가져오는 위치 관리자입니다.
    let locationManager: LocationManager

    // 키워드 정류소 검색을 부모 뷰에 요청하는 콜백입니다.
    let onSearchStations: (String) -> Void

    // 특정 좌표 주변 정류소 검색을 부모 뷰에 요청하는 콜백입니다.
    let onSearchNearby: (Double, Double, Bool) -> Void

    // 정류소 핀 또는 카드를 눌렀을 때 상세 화면을 여는 콜백입니다.
    let onStationSelected: (StationSearchResult) -> Void

    // MARK: 환경 및 서비스 객체

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors
    @Environment(\.busOniIsExpandedWorkspace) private var isExpandedWorkspace

    // 앱 설정 싱글톤입니다.
    private let settings = AppSettings.shared

    // 정류소명 번역기입니다.
    private let translator = OnDeviceBusTranslator.shared

    // MARK: 지도 및 화면 내부 상태

    // MapKit 지도가 현재 바라보고 있는 카메라 위치입니다.
    @State private var mapPosition: MapCameraPosition = .region(
        MKCoordinateRegion(
            center: getDefaultMapLocation(),
            span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008)
        )
    )

    // 지도가 멈춘 시점의 중심 위·경도 좌표입니다.
    @State private var currentMapCenter: CLLocationCoordinate2D = getDefaultMapLocation()

    // 지도 드래그 종료 후 0.45초 기다렸다가 주변 정류소를 검색하는 디바운스 태스크입니다.
    @State private var mapDebounceTask: Task<Void, Never>? = nil

    // 지도 초기 진입 세팅(이전 카메라 복원 또는 초기 GPS 탐색)이 끝났는지 여부입니다.
    @State private var didInitializeMap = false

    // 사용자가 손가락으로 지도를 움직이는 중인지 나타냅니다(드래그 중 핀 재계산으로 끊기는 현상 방지).
    @State private var isMovingMap = false

    // 마지막으로 주변 정류소를 조회했던 지도 중심 좌표입니다(120m 이내 미세 이동 재검색 방지용).
    @State private var lastNearbyCenter: CLLocationCoordinate2D?

    // 지도에 실제로 그려지는 정류소 어노테이션 핀 모델 배열입니다.
    @State private var mapPins: [StationMapPin] = []

    // 지도를 움직이는 도중 새 정류소 목록이 도착해, 지도가 멈춘 뒤 핀을 갱신해야 함을 표시하는 플래그입니다.
    @State private var needsMapPinUpdate = false

    // 지도에 핀을 꽂기 위해 정류소와 유효 좌표를 묶어둔 경량 어노테이션 모델입니다.
    private struct StationMapPin: Identifiable {
        // 정류소 고유 식별자입니다.
        let id: String
        // 핀에 연결된 정류소 데이터입니다.
        let station: StationSearchResult
        // 지도에 표시할 유효 위·경도 좌표입니다.
        let coordinate: CLLocationCoordinate2D
    }

    // MARK: 지도 핀 및 선택 상태 헬퍼

    // 현재 정류소 결과 목록에서 유효 좌표를 가진 항목만 추려 지도 어노테이션 핀 배열을 재구성합니다.
    private func updateMapPins() {
        needsMapPinUpdate = false
        mapPins = stations.compactMap { station in
            let coordinate = CLLocationCoordinate2D(
                latitude: station.getValidLat(),
                longitude: station.getValidLng()
            )
            // 좌표가 0이거나 유효하지 않은 정류소는 지도 핀에서 제외합니다.
            guard coordinate.latitude != 0, coordinate.longitude != 0,
                  CLLocationCoordinate2DIsValid(coordinate) else { return nil }
            return StationMapPin(id: station.id, station: station, coordinate: coordinate)
        }
    }

    // 지도 핀이 현재 선택된 정류소(또는 동일 제공처/ID로 병합된 정류소)인지 판별합니다.
    private func isStationSelected(_ station: StationSearchResult) -> Bool {
        guard let selected = selectedMapStation else { return false }
        if selected.id == station.id { return true }
        return station.providerSources.contains { src in
            selected.providerSources.contains {
                $0.apiSource == src.apiSource && $0.stationId == src.stationId
            }
        }
    }

    // MARK: 메인 뷰 본문

    // 지도 화면 본체를 표시하고, 주기적 자동 새로고침·키워드 이동·핀 동기화·지역 변경 초기화를 연결합니다.
    var body: some View {
        mapModeContent
        .busAutoRefresh(
            isRefreshing: isLoadingStations,
            enabled: searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ) {
            refreshNearbyStations()
        }
        .onChange(of: keywordSearchCompletionID) { _, _ in
            // 키워드 검색이 완료되면 첫 번째 검색 결과 정류소 좌표로 지도 카메라를 옮깁니다.
            guard !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            if needsMapPinUpdate { updateMapPins() }
            guard let first = mapPins.first else { return }
            moveCamera(to: first.coordinate)
        }
        .onChange(of: stations, initial: true) { _, _ in
            // 지도를 드래그 중일 때는 멈춘 뒤에 핀을 갱신해 지도 스크롤이 버벅이지 않도록 합니다.
            if isMovingMap {
                needsMapPinUpdate = true
            } else {
                updateMapPins()
            }
        }
        .onChange(of: isKeywordSearching) { _, isSearching in
            // 키워드 검색이 시작되면 대기 중이던 지도 드래그 주변 검색 예약을 취소합니다.
            if isSearching {
                cancelNearbySearch()
            }
        }
        .onChange(of: settings.selectedRegionsKey) { _, _ in
            // 검색 지역 설정이 바뀌면 선택 핀을 해제하고 새 지역의 기본 중심 좌표로 카메라를 이동합니다.
            selectedMapStation = nil
            lastNearbyCenter = nil
            let defaultCoord = getDefaultMapLocation()
            moveCamera(to: defaultCoord)
        }
        .onChange(of: selectedMapStation?.id) { _, _ in
            // 확장 화면 사이드바에서 정류소를 선택하면 해당 정류소 좌표로 지도 카메라를 부드럽게 이동합니다.
            guard isExpandedWorkspace, let station = selectedMapStation else { return }
            let coord = CLLocationCoordinate2D(latitude: station.getValidLat(), longitude: station.getValidLng())
            guard coord.latitude != 0, coord.longitude != 0, CLLocationCoordinate2DIsValid(coord) else { return }
            moveCamera(to: coord)
        }
    }

    // MARK: 목록 모드

    // 정류소 목록 형태로 로딩·빈 상태·검색 결과 카드 리스트와 '내 주변 찾기' 플로팅 버튼을 구성합니다.
    private var listModeContent: some View {
        ZStack(alignment: .bottomTrailing) {
            // 아직 결과가 없고 로딩 중일 때 중앙 로딩 뷰를 보여줍니다.
            if isLoadingStations && stations.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    ProgressView()
                        .tint(colors.primary)
                    Text(
                        isKeywordSearching
                            ? String(localized: "정류소 정보를 조회하고 있습니다.")
                            : String(localized: "주변 정류소를 탐색하는 중...")
                    )
                        .font(.subheadline)
                        .foregroundStyle(colors.onSurfaceVariant)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if stations.isEmpty {
                // 정류소 결과가 비어 있으면 안내 문구와 빈 상태 화면을 표시합니다.
                ScrollView {
                    BusOniEmptyState(
                        systemImage: "mappin.and.ellipse",
                        title: stationStatus ?? String(localized: "정류소 이름이나 번호로 검색해 보세요")
                    )
                    .padding(.top, 36)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // 정류소 결과 카드 목록을 세로로 나열합니다.
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if let status = stationStatus, !status.isEmpty {
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(colors.onSurfaceVariant)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 4)
                        }

                        ForEach(stations) { station in
                            StationSearchListCard(station: station) {
                                onStationSelected(station)
                            }
                        }
                    }
                    .frame(maxWidth: AppLayoutMetrics.maxContentWidth)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 84)
                }
                .frame(maxWidth: .infinity)
            }

            // 기존 목록이 있는 상태에서 백그라운드로 새로 조회 중이면 상단에 작은 로딩 배지를 띄웁니다.
            if isLoadingStations && !stations.isEmpty {
                VStack {
                    loadingFloatingPill(text: String(localized: "주변 정류소를 탐색하는 중..."))
                        .padding(.top, 10)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false)
            }

            // 우측 하단 '내 주변 찾기' GPS 검색 버튼입니다.
            nearbyFabButton(
                title: String(localized: "내 주변 찾기"),
                bottomPadding: 16
            ) {
                requestGpsAndSearchStations()
            }
            .padding(.trailing, 16)
        }
    }

    // MARK: 지도 모드

    // MapKit 지도 위에 정류소 핀 어노테이션, 사용자 위치, 카메라 이동 감지 및 '내 주변 찾기' 버튼을 배치합니다.
    private var mapModeContent: some View {

        return ZStack {
            // 정류소 핀들과 사용자 현재 위치 파란 점(UserAnnotation)을 그리는 지도 뷰입니다.
            Map(position: $mapPosition) {
                UserAnnotation()
                ForEach(mapPins) { pin in
                    let station = pin.station
                    let isSelected = isStationSelected(station)
                    let displayName = translator.displayStationName(station.stationName)
                    Annotation(displayName, coordinate: pin.coordinate) {
                        Button {
                            onStationSelected(station)
                        } label: {
                            VStack(spacing: 0) {
                                // 원형 버스 아이콘 본체(선택 시 더 크고 강조된 색상으로 표시)입니다.
                                Image(systemName: "bus.fill")
                                    .font(.system(size: isSelected ? 12 : 10, weight: .bold))
                                    .foregroundStyle(colors.onPrimary)
                                    .frame(width: isSelected ? 28 : 22, height: isSelected ? 28 : 22)
                                    .background(isSelected ? colors.tertiary : colors.primary)
                                    .clipShape(Circle())
                                    .overlay(
                                        Circle()
                                            .stroke(colors.surface, lineWidth: 2)
                                    )

                                // 원형 핀 아래에 붙는 역삼각형 꼬리입니다.
                                MapPinTriangle()
                                    .fill(isSelected ? colors.tertiary : colors.primary)
                                    .frame(width: 10, height: 6)
                                    .offset(y: -1)
                            }
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "\(displayName) 정류소"))
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat))
            .ignoresSafeArea()
            .onTapGesture {
                // 지도의 빈 배경을 탭하면 현재 선택된 정류소 강조를 해제합니다.
                selectedMapStation = nil
            }
            .onMapCameraChange(frequency: .continuous) { _ in
                // 사용자가 지도를 손으로 움직이기 시작하면 디바운스된 이전 주변 검색을 취소합니다.
                guard didInitializeMap, mapPosition.positionedByUser, !isMovingMap else { return }
                isMovingMap = true
                cancelNearbySearch()
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                // 지도 이동이 멈추면 카메라 위치를 저장하고, 대기 중이던 핀 갱신 및 새 중심 좌표 주변 검색을 예약합니다.
                guard didInitializeMap else { return }
                viewport.lastCamera = context.camera
                currentMapCenter = context.camera.centerCoordinate
                isMovingMap = false
                if needsMapPinUpdate { updateMapPins() }
                guard mapPosition.positionedByUser else { return }
                scheduleNearbySearch(at: context.camera.centerCoordinate)
            }
            .task {
                // 이전에 보던 지도 카메라가 저장되어 있으면 그 위치를 복원하고 종료합니다.
                if let camera = viewport.lastCamera {
                    currentMapCenter = camera.centerCoordinate
                    mapPosition = .camera(camera)
                    didInitializeMap = true
                    return
                }

                // 최초 실행 시 기본 지역 좌표로 먼저 이동한 뒤, GPS를 얻으면 해당 위치 주변 정류소를 탐색합니다.
                didInitializeMap = true
                let defaultCoord = getDefaultMapLocation()
                moveCamera(to: defaultCoord)
                guard stations.isEmpty,
                      searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

                let coord = await locationManager.requestCurrentLocation()
                guard !Task.isCancelled, !mapPosition.positionedByUser,
                      searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                if let coord,
                   isCoordNearSelectedRegions(lat: coord.latitude, lng: coord.longitude, selected: settings.selectedRegions) {
                    moveCamera(to: coord)
                    searchNearby(at: coord)
                } else {
                    searchNearby(at: defaultCoord)
                }
            }
            .onDisappear {
                cancelNearbySearch()
                isMovingMap = false
                if needsMapPinUpdate { updateMapPins() }
            }

            VStack {
                Spacer()
                HStack {
                    if isExpandedWorkspace {
                        Spacer()
                    }
                    nearbyFabButton(
                        title: String(localized: "내 주변 찾기"),
                        bottomPadding: isExpandedWorkspace ? 20 : 24
                    ) {
                        requestGpsAndSearchStations()
                    }
                    .padding(.trailing, isExpandedWorkspace ? 20 : 0)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // 목록 모드에서 백그라운드 로딩 시 상단에 띄우는 유리 캡슐 안내 배지입니다.
    private func loadingFloatingPill(text: String) -> some View {
        HStack(spacing: 8) {
            if isLoadingStations {
                ProgressView()
                    .controlSize(.small)
                    .tint(colors.primary)
            }
            Text(text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: Capsule())
    }

    // 하단에 띄우는 텍스트+아이콘 형태의 '내 주변 찾기' Liquid Glass 플로팅 버튼입니다.
    private func nearbyFabButton(title: String, bottomPadding: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: "location.fill")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 4)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .disabled(isLoadingStations)
        .padding(.bottom, bottomPadding)
    }

    // MARK: 카메라 및 주변 검색 제어

    // 지정된 좌표로 지도 카메라를 부드럽게 이동시키고 대기 중인 주변 검색을 초기화합니다.
    private func moveCamera(to coordinate: CLLocationCoordinate2D) {
        let currentCamera = viewport.lastCamera
        let camera = MapCamera(
            centerCoordinate: coordinate,
            distance: currentCamera?.distance ?? 1_000,
            heading: currentCamera?.heading ?? 0,
            pitch: currentCamera?.pitch ?? 0
        )
        cancelNearbySearch()
        currentMapCenter = coordinate
        viewport.lastCamera = camera
        withAnimation(.easeInOut(duration: 0.25)) {
            mapPosition = .camera(camera)
        }
    }

    // 지도 이동 종료 후 120m 이상 벗어난 경우 450ms 디바운스를 거쳐 주변 정류소 검색을 예약합니다.
    private func scheduleNearbySearch(at center: CLLocationCoordinate2D) {
        cancelNearbySearch()
        // 키워드 검색 중이거나 선택한 검색 권역을 크게 벗어난 지역이면 자동 재검색하지 않습니다.
        guard searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              isCoordNearSelectedRegions(lat: center.latitude, lng: center.longitude, selected: settings.selectedRegions)
        else { return }

        // 직전 조회 위치에서 120m 이내의 작은 이동은 불필요한 API 호출을 줄이기 위해 건너뜁니다.
        if let lastNearbyCenter,
           MKMapPoint(lastNearbyCenter).distance(to: MKMapPoint(center)) < 120 {
            return
        }

        // 0.45초 동안 추가 이동이 없으면 지도가 정지한 것으로 보고 주변 정류소를 검색합니다.
        mapDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            mapDebounceTask = nil
            guard !isMovingMap, searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            searchNearby(at: center)
        }
    }

    // 예약된 지도 디바운스 주변 정류소 검색 태스크를 취소합니다.
    private func cancelNearbySearch() {
        mapDebounceTask?.cancel()
        mapDebounceTask = nil
    }

    // 중심 좌표를 마지막 조회 위치로 기록한 뒤 주변 정류소 검색 콜백을 호출합니다.
    private func searchNearby(at center: CLLocationCoordinate2D, isManualGps: Bool = false) {
        lastNearbyCenter = center
        onSearchNearby(center.latitude, center.longitude, isManualGps)
    }

    // 지도가 정지 상태일 때 현재 지도 중심 좌표를 기준으로 주변 정류소를 새로고침합니다.
    private func refreshNearbyStations() {
        guard !isMovingMap, mapDebounceTask == nil else { return }
        searchNearby(at: currentMapCenter)
    }

    // 현재 GPS 위치를 요청해 지도 카메라를 이동하고 주변 정류소를 즉시 검색합니다.
    private func requestGpsAndSearchStations() {
        searchText = ""
        selectedMapStation = nil
        Task {
            isLoadingStations = true
            guard let coord = await locationManager.requestCurrentLocation() else {
                isLoadingStations = false
                stationStatus = String(localized: "현재 위치를 확인할 수 없습니다.")
                return
            }
            moveCamera(to: coord)
            searchNearby(at: coord, isManualGps: true)
        }
    }
}

// MARK: - 정류소 방면 캐시 및 목록 카드

// 정류소 검색 결과 카드에 표시할 '다음 정류장' 방면 힌트를 메모리(최대 512건)에 캐시하는 액터입니다.
private actor StationDirectionCache {
    // 앱 전역에서 공유해 쓰는 싱글톤 캐시입니다.
    static let shared = StationDirectionCache()

    // 정류소 통합 키별로 조회된 다음 정류장/방면 힌트 결과를 보관하는 딕셔너리입니다.
    private var storage: [String: StationDirectionResult] = [:]

    // 캐시 키에 저장된 방면 힌트가 있으면 반환합니다.
    func get(_ key: String) -> StationDirectionResult? {
        storage[key]
    }

    // 방면 힌트를 캐시에 저장하며, 512건을 넘으면 메모리 보호를 위해 캐시를 비웁니다.
    func set(_ value: StationDirectionResult, for key: String) {
        if storage.count > 512 {
            storage.removeAll()
        }
        storage[key] = value
    }
}

// 정류소 키워드 검색 목록에서 단일 정류소 카드(이름, 지역 배지, 다음 정류장 방면 힌트, ARS/거리)를 그리는 뷰입니다.
private struct StationSearchListCard: View {
    // MARK: 프로퍼티

    // 카드에 표시할 정류소 검색 결과 모델입니다.
    let station: StationSearchResult

    // List 내부 네이티브 행으로 렌더링할지 여부입니다.
    var isListRow: Bool = false

    // 카드를 탭했을 때 실행할 선택 콜백입니다.
    let onTap: () -> Void

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors

    // API에서 비동기로 조회해 채운 방면(다음 정류장) 힌트 상태입니다.
    @State private var resolvedHint: StationDirectionResult? = nil

    // 정류소명·방면명 번역 및 표시 변환기입니다.
    private let translator = OnDeviceBusTranslator.shared

    // MARK: 계산 프로퍼티

    // 병합된 제공처(서울·경기·인천) 조합을 기준으로 방면 힌트를 캐시할 고유 키입니다.
    private var cacheKey: String {
        station.providerSources.map {
            "\(metroProviderKey($0.apiSource, station.region)):\($0.stationId):\($0.arsId)"
        }.joined(separator: "|")
    }

    // 기본 정류소 정보와 비동기 방면 힌트를 합쳐 카드 표시용 데이터 구조로 포맷팅합니다.
    private var display: StationListDisplay {
        formatStationListDisplay(
            station: station,
            resolvedDirection: resolvedHint?.stopName ?? "",
            isNextStation: resolvedHint?.isNextStation == true
        )
    }

    // 지역 배지 문자열(예: "서울·경기")의 각 지역명을 현재 앱 언어에 맞게 현지화합니다.
    private var localizedRegionBadgeText: String {
        display.regionLabel
            .components(separatedBy: "·")
            .map { localizedRegionName($0) }
            .filter { !$0.isEmpty }
            .joined(separator: "·")
    }

    // "다음: OO역" 또는 일반 방면 설명 텍스트를 현재 언어에 맞게 번역·포맷팅합니다.
    private var localizedDirectionDisplayText: String {
        let raw = display.directionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "" }
        if raw.hasPrefix("다음: ") {
            let nextName = String(raw.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            return String(localized: "다음: \(translator.displayStationName(nextName))")
        }
        return translator.displayDirection(raw)
    }

    // "중앙차로 · ARS 12345 · 120m" 같은 부가 메타데이터 각 조각을 현지화해 다시 점(·)으로 이어 붙입니다.
    private var localizedMetadataDisplayText: String {
        display.metadata
            .components(separatedBy: " · ")
            .map { part -> String in
                let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                switch trimmed {
                case "중앙차로": return String(localized: "중앙차로")
                case "가변차로": return String(localized: "가변차로")
                default:
                    if trimmed.hasPrefix("ARS ") || trimmed.hasSuffix("m") || trimmed.hasSuffix("km") {
                        return trimmed
                    }
                    return translator.displayRouteDescription(trimmed)
                }
            }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    // MARK: 뷰 본문

    // 정류소 이름·지역 배지·방면 힌트·메타데이터를 카드에 표시하고, 방면 힌트가 비어 있으면 비동기로 조회합니다.
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    // 상단 줄: 정류소 이름과 지역 배지입니다.
                    HStack(spacing: 6) {
                        Text(translator.displayStationName(display.name))
                            .font(.body.weight(.bold))
                            .foregroundStyle(colors.onSurface)
                            .lineLimit(2)

                        if !localizedRegionBadgeText.isEmpty {
                            Text(localizedRegionBadgeText)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(colors.onSecondaryContainer)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(colors.secondaryContainer)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }

                    // 중간 줄: 다음 정류장 또는 방면 힌트입니다.
                    if !localizedDirectionDisplayText.isEmpty {
                        Text(localizedDirectionDisplayText)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(colors.primary)
                            .lineLimit(1)
                    }

                    // 하단 줄: 차로 구분, ARS 번호, 거리, 노선 설명 등 메타데이터입니다.
                    if !localizedMetadataDisplayText.isEmpty {
                        Text(localizedMetadataDisplayText)
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(colors.onSurfaceVariant)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(colors.onSurfaceVariant)
            }
            .padding(.horizontal, isListRow ? 0 : 18)
            .padding(.vertical, isListRow ? 4 : 14)
            .background {
                if !isListRow {
                    RoundedRectangle(cornerRadius: AppLayoutMetrics.cardCornerRadius, style: .continuous)
                        .fill(colors.cardBackground)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .task(id: cacheKey) {
            // 기본 방면 텍스트가 이미 있으면 추가 조회하지 않습니다.
            let base = formatStationListDisplay(station: station)
            guard base.directionText.isEmpty else { return }
            // 캐시에 방면 힌트가 있으면 즉시 복원합니다.
            if let cached = await StationDirectionCache.shared.get(cacheKey) {
                resolvedHint = cached
                return
            }
            // 캐시가 없으면 API로 방면 힌트를 조회해 캐시에 저장하고 화면을 갱신합니다.
            if let fetched = await resolveStationDirectionHint(station: station),
               !fetched.stopName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                await StationDirectionCache.shared.set(fetched, for: cacheKey)
                resolvedHint = fetched
            }
        }
    }

    // 병합된 정류소의 제공처별(서울 → 경기 → 인천 우선순위) 방면 힌트를 병렬 조회해 가장 명확한 다음 정류장 힌트를 선택합니다.
    private func resolveStationDirectionHint(station: StationSearchResult) async -> StationDirectionResult? {
        // 제공처를 서울 → 경기 → 인천 순으로 우선 정렬합니다.
        let sortedSources = station.providerSources.sorted { lhs, rhs in
            // 제공처 키를 정렬 우선순위 숫자로 바꾸는 내부 보조 함수입니다.
            func rank(_ src: StationSource) -> Int {
                switch metroProviderKey(src.apiSource, station.region) {
                case metroSeoul: return 0
                case metroGyeonggi: return 1
                case metroIncheon: return 2
                default: return 3
                }
            }
            return rank(lhs) < rank(rhs)
        }
        guard !sortedSources.isEmpty else { return nil }

        // 모든 연결된 제공처 API에서 방면/다음 정류장 힌트를 동시에 조회합니다.
        let results: [StationDirectionResult] = await withTaskGroup(of: StationDirectionResult?.self) { group in
            for source in sortedSources {
                group.addTask {
                    let provider = metroProviderKey(source.apiSource, station.region)
                    let resolvedId = station.isMergedStation
                        ? source.stationId
                        : (source.stationId.isEmpty ? station.stationId : source.stationId)
                    let resolvedArs = station.isMergedStation
                        ? source.arsId
                        : (source.arsId.isEmpty ? station.arsId : source.arsId)

                    switch provider {
                    case metroSeoul:
                        return await SeoulBusService.shared.fetchStationDirectionResult(
                            arsId: resolvedArs,
                            stationId: resolvedId
                        )
                    case metroGyeonggi:
                        return await GyeonggiBusService.shared.fetchStationDirectionResult(
                            stationId: resolvedId
                        )
                    case metroIncheon:
                        return await IncheonBusService.shared.fetchStationDirectionResult(
                            bstopId: resolvedId
                        )
                    default:
                        return nil
                    }
                }
            }

            var items: [StationDirectionResult] = []
            for await item in group {
                if let item { items.append(item) }
            }
            return items
        }

        // '다음 정류장'으로 확정된 힌트를 최우선으로 고르고, 없으면 일반 방면 문자열이 있는 첫 결과를 반환합니다.
        return results.first { $0.isNextStation && !$0.stopName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            ?? results.first { !$0.stopName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

// MARK: - 노선 번호 검색 뷰

// 노선 번호 키워드 검색 결과 목록을 지역별 접기/펼치기 섹션과 함께 표시하는 뷰입니다.
struct BusNumberView: View {
    // MARK: 외부 바인딩 및 콜백

    // 노선 검색 입력어 바인딩입니다.
    @Binding var keyword: String

    // 검색된 노선 목록 바인딩입니다.
    @Binding var results: [StationSearchResult]

    // 결과 없음/부분 실패 안내 메시지입니다.
    @Binding var routeStatus: String?

    // 노선 검색 API 로딩 중 여부입니다.
    @Binding var isLoading: Bool

    // 확장 분할 화면에서 현재 상세 열에 선택되어 있는 노선 ID입니다.
    var selectedRouteId: String? = nil

    // 노선 검색을 실행하는 콜백입니다.
    let onSearchRoutes: (String) -> Void

    // 노선 카드를 눌렀을 때 노선 상세로 이동하는 콜백입니다.
    let onRouteSelected: (StationSearchResult) -> Void

    // MARK: 환경 및 상태 프로퍼티

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors

    // 지역 섹션별 펼침/접힘 상태를 저장하는 딕셔너리입니다(기본값: 펼침 true).
    @State private var expandedRegions: [String: Bool] = [:]

    // 노선명·노선 설명 번역기입니다.
    private let translator = OnDeviceBusTranslator.shared

    // MARK: 계산 프로퍼티

    // 검색된 노선 목록을 지역(서울·경기·인천 등)별 섹션으로 그룹화합니다.
    private var routeSections: [RegionRouteSection] {
        groupRoutesByRegion(results)
    }

    // 결과가 2개 이상 지역에서 나왔거나 사용자가 복수 지역을 선택했을 때 지역별 구분 헤더를 보여줍니다.
    private var showRegionHeaders: Bool {
        routeSections.count > 1 || currentSelectedRegions().count > 1
    }

    // MARK: 뷰 본문

    // 로딩 중, 빈 결과 안내, 지역별 그룹 리스트 중 현재 상태에 맞는 화면을 그립니다.
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            // 검색 중이고 아직 결과가 없으면 중앙 로딩 스피너를 표시합니다.
            if isLoading && results.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    ProgressView()
                        .tint(colors.primary)
                    Text("노선 정보를 조회하고 있습니다.")
                        .font(.subheadline)
                        .foregroundStyle(colors.onSurfaceVariant)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.isEmpty {
                ScrollView {
                    BusOniEmptyState(
                        systemImage: "bus.fill",
                        title: routeStatus ?? String(localized: "노선 번호로 검색해 보세요.")
                    )
                    .padding(.top, 36)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // 검색된 노선 카드들을 스크롤 목록으로 표시합니다.
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if let status = routeStatus, !status.isEmpty {
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(colors.onSurfaceVariant)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 4)
                        }

                        // 다중 지역 검색 시 지역 헤더(접기/펼치기 가능) 아래에 노선 카드를 나열하고, 단일 지역이면 바로 나열합니다.
                        if showRegionHeaders {
                            ForEach(routeSections) { section in
                                let isExpanded = expandedRegions[section.providerKey] ?? true
                                RouteRegionSectionHeader(
                                    title: section.title,
                                    count: section.routes.count,
                                    expanded: isExpanded
                                ) {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        expandedRegions[section.providerKey] = !isExpanded
                                    }
                                }
                                .padding(.top, 4)

                                if isExpanded {
                                    ForEach(section.routes) { route in
                                        routeCard(route)
                                    }
                                }
                            }
                        } else {
                            ForEach(results) { route in
                                routeCard(route)
                            }
                        }
                    }
                    .frame(maxWidth: AppLayoutMetrics.maxContentWidth)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 84)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func routeCard(_ route: StationSearchResult) -> some View {
        let regionName = route.region.isEmpty ? AppSettings.shared.searchRegion.regionName : route.region
        let arrival = UnifiedBusArrival(
            busRouteId: route.stationId,
            busNumber: route.stationName,
            destination: "",
            firstStatus: "",
            secondStatus: "",
            congestion: "",
            region: regionName,
            routeType: route.routeType,
            cityCode: route.cityCode,
            apiSource: route.apiSource
        )
        let busColor = getBusTypeColor(arrival.displayType, region: arrival.colorRegion, colors: colors)

        return Button {
            onRouteSelected(route)
        } label: {
            HStack(spacing: 12) {
                // 좌측: 노선 유형 색상이 적용된 굵은 노선 번호입니다.
                Text(translator.displayRouteName(route.stationName))
                    .font(.title3.bold())
                    .foregroundStyle(busColor)
                    .lineLimit(1)
                    .frame(minWidth: 60, alignment: .leading)

                // 중앙: 노선 유형명과 기·종점 설명입니다.
                VStack(alignment: .leading, spacing: 3) {
                    Text(localizedBusTypeName(arrival.displayType))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if !route.routeDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(translator.displayRouteDescription(route.routeDescription))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // 우측: 상세 화면 진입 화살표 아이콘입니다.
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(colors.onSurfaceVariant)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(
                colors.cardBackground,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                if selectedRouteId == route.stationId {
                    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                    shape
                        .fill(colors.primary.opacity(colors.isDark ? 0.14 : 0.07))
                        .overlay {
                            shape.strokeBorder(colors.primary.opacity(0.35), lineWidth: 0.5)
                        }
                        .allowsHitTesting(false)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
    }
}

// MARK: - 공용 지역 섹션 헤더 컨트롤

// 노선 검색 결과 및 즐겨찾기 등에서 지역별 노선 개수 배지, 구분선, 접기/펼치기 화살표 버튼을 표시하는 헤더 뷰입니다.
struct RouteRegionSectionHeader: View {
    // MARK: 전달 프로퍼티

    // 섹션 제목(예: "서울 버스", "경기 버스")입니다.
    let title: String

    // 해당 지역 섹션에 포함된 항목 개수입니다.
    let count: Int

    // 현재 섹션이 펼쳐져 있는지 여부입니다.
    var expanded: Bool = true

    // 헤더를 눌렀을 때 접기/펼치기를 전환하는 선택적 콜백입니다. nil이면 단순 구분 헤더로만 동작합니다.
    var onToggle: (() -> Void)? = nil

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors

    // MARK: 뷰 본문

    // 좌측 캡슐 배지, 중앙 가로 구분선, 우측 펼침/접힘 아이콘을 배치하고 onToggle 유무에 따라 버튼으로 감쌉니다.
    var body: some View {
        let content = HStack(spacing: 8) {
            Text("\(localizedBusSectionTitle(title)) · \(count)")
                .font(.caption.weight(.bold))
                .foregroundStyle(colors.onSecondaryContainer)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(colors.secondaryContainer)
                .clipShape(Capsule())

            Rectangle()
                .fill(colors.outlineVariant.opacity(0.45))
                .frame(height: 1)

            if onToggle != nil {
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(colors.onSurfaceVariant)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .contentShape(Rectangle())

        if let onToggle {
            Button(action: onToggle) {
                content
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? String(localized: "노선 접기") : String(localized: "노선 펼치기"))
        } else {
            content
        }
    }
}
