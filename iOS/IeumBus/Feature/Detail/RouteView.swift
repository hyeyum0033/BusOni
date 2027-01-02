import CoreLocation
import MapKit
import SwiftUI

// MARK: - 노선 상세 인메모리 캐시

// 노선별 경유 정류소 목록, 실시간 버스 위치, 노선 기본 정보 및 직전 스크롤 위치를 메모리에 임시 저장하는 캐시 클래스입니다.
// 같은 노선 화면을 다시 열었을 때 서버 재요청 전에 저장된 정보를 즉시 보여주기 위해 사용합니다.
@MainActor
private final class RouteDetailCache {
    // 앱 전체에서 하나만 공유해 사용하는 싱글톤 캐시 인스턴스입니다.
    static let shared = RouteDetailCache()

    // 노선 캐시 키("지역:노선ID")별로 경유 정류소 목록을 저장하는 딕셔너리입니다.
    var stations: [String: [RouteStation]] = [:]

    // 노선 캐시 키별로 실시간 버스 위치 목록을 저장하는 딕셔너리입니다.
    var busPositions: [String: [BusPosition]] = [:]

    // 노선 캐시 키별로 기·종점, 첫·막차, 배차 간격 등 노선 기본 정보를 저장하는 딕셔너리입니다.
    var routeInfo: [String: BusRouteInfo] = [:]

    // 노선 캐시 키별로 지도 폴리라인 경로 좌표 목록을 저장하는 딕셔너리입니다.
    var routePaths: [String: [BusRoutePathPoint]] = [:]

    // 하위 정류소 상세로 이동했다가 돌아왔을 때 스크롤 위치를 복원하기 위해 마지막 정류소 ID를 저장합니다.
    var scrollPositions: [String: String] = [:]

    // 외부에서 새 인스턴스를 만들지 못하도록 비공개 기본 생성자로 막아둡니다.
    private init() {}
}

// MARK: - 노선 상세 타임라인 화면

// 분할 화면(검색 탭 우측 지도 등)으로 전달할 현재 노선 지도 표시용 상태 스냅샷입니다.
struct RouteMapSplitSnapshot {
    let arrival: UnifiedBusArrival
    let sourceRegion: SearchRegion
    let routeColor: Color
    let stations: [RouteStation]
    let busPositions: [BusPosition]
    let turningIndex: Int
    let selectedIndex: Int
    let isLoading: Bool
}

// 특정 버스 노선의 전체 경유 정류소 순서, 실시간 버스 차량 위치, 기·종점·배차·첫·막차 정보를 타임라인 형태로 보여주는 화면입니다.
struct RouteDetailView: View {
    // MARK: 외부 전달 프로퍼티

    // 이전 화면에서 넘겨받은 선택된 버스 도착 정보(노선 ID, 버스 번호, 지역 코드 등 포함)입니다.
    let arrival: UnifiedBusArrival

    // 사용자가 어느 정류소에서 진입했는지 식별하기 위한 정류소 ARS 번호 또는 복합 식별 문자열입니다.
    let selectedStationArsId: String?

    // 왕복 노선에서 같은 정류소가 상·하행으로 2번 나올 때 방향을 구분하기 위한 다음 정류장 이름입니다.
    let selectedNextStationName: String?

    // 타임라인에서 다른 정류소를 눌렀을 때 부모 화면이 내비게이션을 처리하도록 넘겨받은 콜백입니다.
    let onStationClick: ((StationSearchResult) -> Void)?

    // 검색 화면 등에서 지역 API 제공자를 명시적으로 지정해 줄 때 사용하는 선택적 지역 재정의 값입니다.
    let sourceRegionOverride: SearchRegion?

    // 상단 툴바에 '노선 지도' 버튼을 표시할지 여부입니다.
    let showsMapButton: Bool

    // 부모 분할 화면이 우측 지도를 직접 렌더링할 때 상태를 동기화하기 위한 콜백입니다.
    let onMapStateChanged: ((RouteMapSplitSnapshot) -> Void)?

    // MARK: 환경 및 서비스 객체

    // 앱의 라이트/다크 테마 색상 팔레트입니다.
    @Environment(\.busOniIsExpandedWorkspace) private var isExpandedWorkspace
    @Environment(\.busOniColors) private var colors

    @Environment(\.busOniWindowSize) private var windowSize

    // 현재 뷰가 모달 시트(`.sheet`) 내부에서 표시되고 있는지 여부입니다.
    @Environment(\.busOniIsInsideSheet) private var isInsideSheet

    // 상위 `.sheet`의 현재 높이 단계(.medium / .large)입니다.
    @Environment(\.busOniParentSheetDetent) private var parentSheetDetent

    // 상위 `.sheet`의 실제 렌더링 크기(pt)입니다.
    @Environment(\.busOniParentSheetSize) private var parentSheetSize

    // 현재 뷰가 속한 메인 탭 인덱스입니다.
    @Environment(\.busOniTabIndex) private var tabIndex

    // 사용자가 설정한 검색 지역 등의 앱 설정 싱글톤입니다.
    private let settings = AppSettings.shared

    // 노선명·정류소명 번역 및 표시 포맷을 담당하는 온디바이스 번역기입니다.
    private let translator = OnDeviceBusTranslator.shared

    // MARK: 화면 상태 프로퍼티

    // 화면에 그릴 노선의 전체 경유 정류소 목록입니다.
    @State private var stations: [RouteStation] = []

    // 현재 노선 위를 운행 중인 실시간 버스 차량들의 위치 목록입니다.
    @State private var busPositions: [BusPosition] = []

    // 기·종점, 첫차/막차, 배차 간격, 운수회사 등이 담긴 노선 기본 정보입니다.
    @State private var routeInfo: BusRouteInfo? = nil

    // 서버에서 노선 정보를 불러오는 중인지 나타내는 로딩 상태입니다.
    @State private var isLoading: Bool = false

    // 현재 실행 중인 비동기 데이터 조회 작업(Task)을 보관해 중복 호출 시 취소할 수 있게 합니다.
    @State private var loadTask: Task<Void, Never>? = nil

    // 여러 번 요청이 겹칠 때 가장 최신 요청 결과만 화면에 반영하기 위한 세대(버전) 카운터입니다.
    @State private var loadGeneration: Int = 0

    // 화면 진입 후 선택된 정류소 위치로 최초 1회 자동 스크롤을 완료했는지 여부입니다.
    @State private var hasAutoScrolled: Bool = false

    // 타임라인 내 다른 정류소를 탭해 하위 정류소 상세 화면으로 이동 중인지 기록합니다.
    @State private var isNavigatingToSubStation: Bool = false

    // 새로고침 버튼 연타를 방지하기 위해 3초 쿨다운을 관리하는 컨트롤러입니다.
    @State private var refreshCooldown = CooldownRefreshController(cooldownSeconds: 3.0)

    // 상위에서 onStationClick 콜백을 주지 않은 경우 자체 NavigationStack으로 정류소 상세를 띄울 때 사용하는 상태입니다.
    @State private var fallbackSelectedStation: StationSearchResult? = nil

    // 타임라인의 실시간 버스 배지나 다중 차량 시트에서 바로 하차알림 설정 시트를 띄울 때 사용하는 사전 선택 상태입니다.
    @State private var arrivalAlarmPreselection: ArrivalAlarmPreselection? = nil

    // 하차알림 시작 시 알림 권한이 거부되어 있으면 설정 이동 안내 얼럿을 표시합니다.
    @State private var showArrivalPermissionDeniedAlert: Bool = false

    // 이미 등록된 하차알림이 있는 상태에서 추가하려 할 때 경고 팝업을 표시합니다.
    @State private var showDuplicateArrivalAlarmAlert: Bool = false

    // 노선 기본 정보 화면으로 내비게이션할지 여부입니다.
    @State private var showRouteInfoScreen: Bool = false

    // 하차알림 설정 시트의 현재 높이 단계를 부모 시트·화면 크기에 맞춰 동기화합니다.
    @State private var arrivalAlarmSheetDetent: PresentationDetent = .large

    // 우측 상단 지도 버튼을 눌렀을 때 노선 전체 구간과 경유 정류소를 표시하는 지도 화면으로 이동합니다.
    @State private var showRouteMap: Bool = false

    // 현재 노선 상세 컨테이너의 가로·세로 크기(pt)를 측정해 자식 시트 크기 동기화에 사용합니다.
    @State private var detailContainerSize: CGSize = .zero

    // MARK: 초기화

    // 노선 상세 화면에 필요한 도착 정보와 선택 정류소 힌트, 정류소 클릭 콜백을 초기화합니다.
    init(
        arrival: UnifiedBusArrival,
        selectedStationArsId: String? = nil,
        selectedNextStationName: String? = nil,
        onStationClick: ((StationSearchResult) -> Void)? = nil,
        sourceRegion: SearchRegion? = nil,
        showsMapButton: Bool = true,
        onMapStateChanged: ((RouteMapSplitSnapshot) -> Void)? = nil
    ) {
        self.arrival = arrival
        self.selectedStationArsId = selectedStationArsId
        self.selectedNextStationName = selectedNextStationName
        self.onStationClick = onStationClick
        self.sourceRegionOverride = sourceRegion
        self.showsMapButton = showsMapButton
        self.onMapStateChanged = onMapStateChanged
    }

    // MARK: 계산 프로퍼티

    // 이 노선 데이터를 어느 지역 API(서울·인천·경기)에서 조회할지 우선순위에 따라 결정합니다.
    private var sourceRegion: SearchRegion {
        sourceRegionOverride
            ?? routeProvider(apiSource: arrival.apiSource, region: arrival.region)
            ?? settings.searchRegion
    }

    // 노선 데이터(정류소, 차량 위치, 기본 정보)를 인메모리 캐시에 저장할 때 쓰는 고유 키입니다.
    private var routeCacheKey: String {
        return "\(sourceRegion.rawValue):\(arrival.busRouteId)"
    }

    // 진입한 정류소까지 구분해 직전 스크롤 위치를 기억하기 위한 캐시 키입니다.
    private var routeScrollKey: String {
        "\(routeCacheKey)_\(selectedStationArsId ?? "")"
    }

    // 화면 상단 및 방면 추론에 사용할 최종 종점/방면 명칭을 결정합니다.
    private var resolvedDestination: String {
        let dest = arrival.destination.trimmingCharacters(in: .whitespacesAndNewlines)
        // 도착 정보에 유효한 방면명이 있으면 우선 사용합니다.
        if isRouteDestination(dest) {
            return dest
        }
        // 방면명이 없으면 노선 기본 정보의 종점 이름을 대신 사용합니다.
        if let end = routeInfo?.endStation.trimmingCharacters(in: .whitespacesAndNewlines), !end.isEmpty {
            return end
        }
        // 그마저도 없으면 경유 정류소 목록의 마지막 정류소 이름을 반환합니다.
        return stations.last?.stationName ?? ""
    }

    // 기·종점과 운행 거리가 비어 있을 때 경유 정류소 목록을 바탕으로 추정 값을 채워 표시용 노선 정보를 만듭니다.
    private var displayRouteInfo: BusRouteInfo? {
        // 노선 기본 정보가 아직 없으면 nil을 반환합니다.
        guard let info = routeInfo else { return nil }
        // 기점 이름이 비어 있으면 첫 번째 경유 정류소 이름으로 채웁니다.
        let fallbackStart = info.startStation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (stations.first?.stationName ?? "")
            : info.startStation
        // 종점 이름이 비어 있으면 마지막 경유 정류소 이름으로 채웁니다.
        let fallbackEnd = info.endStation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (stations.last?.stationName ?? "")
            : info.endStation
        // 기·종점 보정이 일어났을 때만 복사본을 생성합니다.
        let withEndpoints = (fallbackStart != info.startStation || fallbackEnd != info.endStation)
            ? info.copy(startStation: fallbackStart, endStation: fallbackEnd)
            : info
        // API에서 운행 거리를 이미 제공했다면 그대로 반환합니다.
        if withEndpoints.lengthKm != nil {
            return withEndpoints
        }
        // 운행 거리가 누락된 경우 경유 정류소들의 GPS 좌표를 이어 추정 거리를 계산해 채웁니다.
        if let estimatedKm = calculateStationRouteLengthKm(stations) {
            return withEndpoints.copy(lengthKm: estimatedKm)
        }
        return withEndpoints
    }

    // 버스 유형(간선·지선·광역·마을 등)과 지역에 맞는 대표 테마 색상을 가져옵니다.
    private var routeColor: Color {
        getBusTypeColor(arrival.displayType, region: arrival.colorRegion, colors: colors)
    }

    // 왕복 노선에서 버스가 방향을 돌리는 회차 지점 정류소 인덱스를 추론합니다.
    private var turningIndex: Int {
        guard stations.count > 2 else { return -1 }
        // 방면 문자열에서 '차고지' 단어를 빼고 정류소 이름과 매칭해 봅니다.
        let dest = arrival.destination
            .replacingOccurrences(of: "차고지", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // 방면 이름과 일치하는 중간 정류소가 있으면 회차 지점으로 판단합니다.
        if !dest.isEmpty,
           let destMatch = stations.firstIndex(where: { station in
               station.stationName.contains(dest) ||
               (dest.count >= 2 && dest.contains(station.stationName))
           }),
           destMatch > 0 && destMatch < stations.count - 1 {
            return destMatch
        }
        // API가 명시적으로 회차 정류소 ID를 제공했다면 해당 정류소의 인덱스를 사용합니다.
        if let turnId = routeInfo?.turnStationId.trimmingCharacters(in: .whitespacesAndNewlines),
           !turnId.isEmpty,
           let turnIdx = stations.firstIndex(where: { $0.stationId == turnId }),
           turnIdx > 0 && turnIdx < stations.count - 1 {
            return turnIdx
        }
        // 앞뒤 정류소의 방면/방향 값이 서로 달라지는 경계 지점을 찾아 회차 지점으로 삼습니다.
        for idx in 0..<(stations.count - 1) {
            let curDir = stations[idx].direction
            let nextDir = stations[idx + 1].direction
            if !curDir.isEmpty && !nextDir.isEmpty && curDir != nextDir {
                if idx > 0 && idx < stations.count - 1 {
                    return idx
                }
            }
        }
        // 위 단서가 모두 없으면 전체 노선의 절반 지점을 기본 회차 지점으로 사용합니다.
        return stations.count / 2
    }

    // 전달받은 정류소 ID·ARS 번호·다음 정류장 이름을 바탕으로 상행/하행 중 사용자가 선택한 정확한 정류소 인덱스를 찾습니다.
    private var selectedIndex: Int {
        let rawSelected = (selectedStationArsId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // 정류소 목록이나 선택 정보가 비어 있으면 선택 없음(-1)을 반환합니다.
        guard !stations.isEmpty, !rawSelected.isEmpty else { return -1 }

        // "정류소명|ARS|ID" 형태의 구조화된 문자열인지 파이프(|) 기준으로 분리해 확인합니다.
        let parts = rawSelected.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        let structured = parts.count == 3

        // 여러 구분자(·, /, |, ### 등)로 묶여 있는 복합 식별자를 개별 식별자 배열로 쪼개는 보조 함수입니다.
        func identifiers(_ value: String) -> [String] {
            let seps = CharacterSet(charactersIn: "·,/|")
            return value
                .replacingOccurrences(of: "###", with: "|")
                .components(separatedBy: seps)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0.contains(where: { $0 != "0" }) }
        }
        // 정류소 ID에서 지역 접두어를 제거해 비교 가능한 표준 ID로 만드는 보조 함수입니다.
        func nodeId(_ value: String) -> String { canonicalBusRouteId(value) }
        // ARS 번호에서 하이픈(-)과 앞쪽 '0'을 제거해 숫자 비교가 가능하게 정리하는 보조 함수입니다.
        func ars(_ value: String) -> String? {
            let cleaned = value.replacingOccurrences(of: "-", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            let stripped = String(cleaned.drop(while: { $0 == "0" }))
            guard !stripped.isEmpty, stripped.allSatisfy(\.isNumber) else { return nil }
            return stripped
        }
        // 정류소 이름 비교를 위해 공백과 특수문자를 빼고 소문자 영숫자만 남기는 보조 함수입니다.
        func normName(_ value: String) -> String {
            String(value.lowercased().filter { $0.isLetter || $0.isNumber })
        }

        // 비교에 사용할 정류소 ID 집합과 ARS 번호 집합을 준비합니다.
        let ids = Set(identifiers(structured ? parts[2] : rawSelected).map(nodeId))
        let arsIds = Set(identifiers(structured ? parts[1] : rawSelected).compactMap(ars))

        // 경유 정류소 목록에서 정류소 ID가 일치하는 위치들을 찾습니다.
        let idMatches = stations.indices.filter { ids.contains(nodeId(stations[$0].stationId)) }
        // 경유 정류소 목록에서 ARS 번호가 일치하는 위치들을 찾습니다.
        let arsMatches = stations.indices.filter {
            guard let a = ars(stations[$0].arsId) else { return false }
            return arsIds.contains(a)
        }

        // ID 일치 -> ARS 일치 -> 단일 정류소명 일치 순으로 후보 인덱스를 좁힙니다.
        let matchingIndices: [Int]
        if !idMatches.isEmpty {
            matchingIndices = idMatches
        } else if !arsMatches.isEmpty {
            matchingIndices = arsMatches
        } else if structured && (!ids.isEmpty || !arsIds.isEmpty) {
            matchingIndices = []
        } else {
            let targetName = normName(parts.first ?? "")
            let byName = stations.indices.filter {
                !targetName.isEmpty && normName(stations[$0].stationName) == targetName
            }
            matchingIndices = byName.count == 1 ? byName : []
        }

        // 후보가 0개 또는 1개뿐이면 바로 확정해 반환합니다.
        guard matchingIndices.count > 1 else {
            return matchingIndices.first ?? -1
        }

        // 왕복 노선에서 동일 정류소가 두 번 등장할 경우 다음 정류소 이름 또는 회차 방면으로 상·하행 방향을 구분합니다.
        let targetNext = normName(selectedNextStationName ?? "")
        if !targetNext.isEmpty {
            // 바로 다음 인덱스의 정류소 이름이 일치하면 그 위치를 우선 선택합니다.
            if let nextMatch = matchingIndices.first(where: { index in
                guard index + 1 < stations.count else { return false }
                return normName(stations[index + 1].stationName) == targetNext
            }) {
                return nextMatch
            }
        }

        // 다음 정류소 이름으로 못 찾았으면 방면이 회차 지점을 향하는지 여부로 앞/뒤 구간을 고릅니다.
        let dest = arrival.destination
            .replacingOccurrences(of: "차고지", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if turningIndex >= 0 && !dest.isEmpty {
            let headingToTurn = stations[safe: turningIndex]?.stationName.contains(dest) == true
            if let turnSideMatch = matchingIndices.first(where: { ($0 <= turningIndex) == headingToTurn }) {
                return turnSideMatch
            }
        }
        return matchingIndices.first ?? -1
    }

    // 최초 진입 시 자동 스크롤할 대상 정류소 인덱스입니다.
    private var effectiveScrollIndex: Int {
        if selectedIndex >= 0 {
            return selectedIndex
        }
        return -1
    }

    // 자식 시트 높이를 부모 창/시트와 동일하게 .large로 맞춰야 하는지 여부입니다.
    private var shouldMatchLargeSheetSize: Bool {
        if isInsideSheet {
            let effectiveHeight = parentSheetSize.height > 0 ? parentSheetSize.height : detailContainerSize.height
            return (parentSheetDetent == .large) || (windowSize.height > 0 && effectiveHeight >= windowSize.height * 0.72)
        }
        return false
    }

    // 하차알림 설정 자식 시트에 적용할 초기 높이 단계입니다.
    private var matchedAlarmChildDetent: PresentationDetent {
        if shouldMatchLargeSheetSize {
            return .large
        }
        return isInsideSheet ? .medium : .large
    }

    // 하차알림 설정 자식 시트에 허용할 높이 단계 집합입니다.
    private var matchedAlarmChildDetents: Set<PresentationDetent> {
        if shouldMatchLargeSheetSize {
            return [.large]
        }
        return isInsideSheet ? [.medium, .large] : [.large]
    }

    // MARK: 메인 뷰 본문

    // 내비게이션 바, 자동/수동 새로고침, 데이터 로딩 라이프사이클을 묶어 전체 노선 상세 화면을 구성합니다.
    @ViewBuilder
    var body: some View {
        let baseBody = contentBody
            .busOniPanelBackground()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { newSize in
                detailContainerSize = newSize
            }
            .containerBackground(colors.background, for: .navigation)
            .navigationTitle(translator.displayRouteName(arrival.busNumber))
            .navigationSubtitle(resolvedDestination.isEmpty ? "" : translator.displayDirection("\(resolvedDestination) 방면"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if showsMapButton {
                        Button {
                            showRouteMap = true
                        } label: {
                            Label("노선 지도", systemImage: "map")
                        }
                        .disabled(stations.isEmpty)
                    }

                    // 노선 기본 정보 화면으로 이동하는 정보(i) 버튼입니다.
                    Button {
                        showRouteInfoScreen = true
                    } label: {
                        Label("노선 정보", systemImage: "info.circle")
                    }

                    // 우측 상단 수동 정보 갱신 버튼(3초 쿨다운 적용)입니다.
                    Button {
                        refreshRoute()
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
            .toolbar(.visible, for: .navigationBar)
            .busAutoRefresh(isRefreshing: isLoading) {
                triggerLoadData(forceRefresh: true)
            }
            .task(id: "\(sourceRegion.rawValue):\(arrival.cityCode):\(arrival.busRouteId):\(selectedStationArsId ?? ""):\(selectedNextStationName ?? "")") {
                // 노선이나 진입 정류소가 바뀌면 이전 작업과 화면 상태를 깨끗이 비우고 새로 데이터를 불러옵니다.
                loadGeneration += 1
                loadTask?.cancel()
                loadTask = nil
                isLoading = false
                stations = []
                busPositions = []
                routeInfo = nil
                hasAutoScrolled = false
                fallbackSelectedStation = nil
                showRouteInfoScreen = false
                showRouteMap = false
                restoreCachesAndLoad()
            }
            .onDisappear {
                // 화면을 떠날 때 진행 중인 API 요청을 중단하고, 하위 정류소·지도 이동이 아니면 스크롤 기억을 지웁니다.
                loadTask?.cancel()
                if !isNavigatingToSubStation && !showRouteMap {
                    RouteDetailCache.shared.scrollPositions.removeValue(forKey: routeScrollKey)
                }
            }
            .navigationDestination(isPresented: $showRouteMap) {
                RouteMapView(
                    arrival: arrival,
                    sourceRegion: sourceRegion,
                    routeColor: routeColor,
                    stations: stations,
                    busPositions: busPositions,
                    turningIndex: turningIndex,
                    selectedIndex: selectedIndex,
                    isRefreshingPositions: isLoading,
                    onRefreshPositions: {
                        await loadDataAsync(forceRefresh: true)
                    }
                )
            }
            .navigationDestination(isPresented: $showRouteInfoScreen) {
                RouteInfoContent(
                    info: displayRouteInfo,
                    arrival: arrival,
                    sourceRegion: sourceRegion,
                    routeColor: routeColor,
                    stations: stations,
                    busPositions: busPositions,
                    turningIndex: turningIndex,
                    isLoading: isLoading
                )
            }
            // 타임라인의 실시간 버스 배지 또는 다중 차량 시트를 눌렀을 때 해당 차량으로 하차알림 설정 시트를 띄웁니다.
            .sheet(item: $arrivalAlarmPreselection) { preselection in
                if isExpandedWorkspace && !isInsideSheet {
                    ArrivalAlarmEditorSheet(
                        preselection: preselection,
                        onPermissionDenied: {
                            showArrivalPermissionDeniedAlert = true
                        }
                    )
                    .presentationSizing(.form)
                    .presentationBackground(colors.background)
                } else {
                    ArrivalAlarmEditorSheet(
                        preselection: preselection,
                        onPermissionDenied: {
                            showArrivalPermissionDeniedAlert = true
                        }
                    )
                    .presentationDetents(matchedAlarmChildDetents, selection: $arrivalAlarmSheetDetent)
                    .presentationDragIndicator(.visible)
                    .presentationBackground(colors.background)
                }
            }
            .onChange(of: matchedAlarmChildDetent) { _, newDetent in
                if arrivalAlarmPreselection != nil {
                    arrivalAlarmSheetDetent = newDetent
                }
            }
            .alert("알림 권한이 꺼져 있어요", isPresented: $showArrivalPermissionDeniedAlert) {
                Button("취소", role: .cancel) {}
                Button("설정 열기") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            } message: {
                Text("하차알림을 받으려면 iOS 설정에서 버스오니 알림을 허용해 주세요.")
            }
            // 이미 등록된 하차알림이 있을 때 새 하차알림 추가를 막고 경고 팝업을 표시합니다.
            .alert(
                ArrivalAlarmPresentation.duplicateAlarmWarningTitle,
                isPresented: $showDuplicateArrivalAlarmAlert
            ) {
                Button("확인", role: .cancel) {}
            } message: {
                Text(ArrivalAlarmPresentation.duplicateAlarmWarningMessage(for: ArrivalAlarmStore.shared.activeAlarm))
            }
            // 현재 탭 아이콘을 다시 탭했을 때 열린 시트·알림·지도·자체 푸시 정류소 화면을 모두 정리해 루트 복귀가 막히지 않게 합니다.
            .onChange(of: TabNavigationManager.shared.resetEventCounter) { _, _ in
                let expectedTab = tabIndex ?? TabNavigationManager.shared.selectedTabIndex
                guard TabNavigationManager.shared.resetEventTab == expectedTab else { return }
                showRouteInfoScreen = false
                arrivalAlarmPreselection = nil
                showArrivalPermissionDeniedAlert = false
                showDuplicateArrivalAlarmAlert = false
                showRouteMap = false
                fallbackSelectedStation = nil
            }

        // 부모 화면이 정류소 클릭을 직접 처리하지 않는 경우, 자체 푸시 네비게이션 목적지를 연결합니다.
        if onStationClick == nil {
            baseBody
                .navigationDestination(item: $fallbackSelectedStation) { station in
                    ListDetailView(station: station)
                }
        } else {
            baseBody
        }
    }

    private func refreshRoute() {
        refreshCooldown.trigger {
            refreshCooldown.startCooldown()
            triggerLoadData(forceRefresh: true)
        }
    }

    // MARK: 메인 타임라인 본문

    // 로딩 상태, 빈 상태, 경유 정류소 타임라인 리스트 중 현재 상태에 맞는 본문을 그립니다.
    @ViewBuilder
    private var contentBody: some View {
        // 아직 정류소 데이터가 없고 로딩 중일 때 중앙 스피너를 보여줍니다.
        if isLoading && stations.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                    .tint(routeColor)
                Text("노선 및 실시간 버스 위치 정보를 불러오는 중...")
                    .font(.subheadline)
                    .foregroundStyle(colors.onSurfaceVariant)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if stations.isEmpty {
            // 조회가 끝났는데도 경유 정류소가 비어 있으면 안내 메시지와 다시 시도 버튼을 표시합니다.
            BusOniEmptyState(
                systemImage: "bus.fill",
                title: "경유 정류소 정보를 확인할 수 없습니다."
            ) {
                Button {
                    triggerLoadData(forceRefresh: true)
                } label: {
                    Label("정보 갱신", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(colors.primary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // 경유 정류소가 있으면 ScrollViewReader로 특정 정류소 자동 스크롤이 가능한 리스트를 구성합니다.
            ScrollViewReader { proxy in
                let currentStationIndex = selectedIndex
                let turnaroundIndex = turningIndex

                List {
                    // 전체 경유 정류소 타임라인과 각 정류소에 위치한 실시간 버스 배지를 나열하는 섹션입니다.
                    Section {
                        ForEach(Array(stations.enumerated()), id: \.element.id) { index, station in
                            // 현재 정류소 순번 또는 정류소 ID에 멈춰 있는 실시간 버스 차량들만 걸러냅니다.
                            let busesAtThisStation = busPositions.filter { pos in
                                let sameStop = !pos.stationId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    && pos.stationId == station.stationId
                                return pos.sectionOrder == station.order || sameStop
                            }
                            let isSelected = (index == currentStationIndex)
                            // 정류소를 눌렀을 때 정류소 상세 화면으로 넘길 검색 모델 객체를 미리 구성합니다.
                            let searchStation = StationSearchResult(
                                stationId: station.stationId,
                                arsId: station.arsId,
                                stationName: station.stationName,
                                distance: "",
                                region: arrival.region,
                                gpsX: station.gpsX,
                                gpsY: station.gpsY,
                                cityCode: arrival.cityCode,
                                apiSource: arrival.apiSource
                            )

                            RouteStationRow(
                                station: station,
                                isFirst: index == 0,
                                isLast: index == stations.count - 1,
                                isTurning: index == turnaroundIndex,
                                isSelected: isSelected,
                                buses: busesAtThisStation,
                                busNumber: arrival.busNumber,
                                arrival: arrival,
                                routeColor: routeColor,
                                parentContainerSize: detailContainerSize,
                                onStationClick: {
                                    // 하위 정류소 상세 화면으로 이동하기 전에 현재 스크롤 위치를 캐시에 저장합니다.
                                    isNavigatingToSubStation = true
                                    RouteDetailCache.shared.scrollPositions[routeScrollKey] = station.id
                                    // 부모 콜백이 있으면 위임하고, 없으면 자체 fallback 네비게이션을 실행합니다.
                                    if let onStationClick {
                                        onStationClick(searchStation)
                                    } else {
                                        fallbackSelectedStation = searchStation
                                    }
                                },
                                onSelectBusForArrivalAlarm: { bus in
                                    guard ArrivalAlarmStore.shared.activeAlarm == nil else {
                                        showDuplicateArrivalAlarmAlert = true
                                        return
                                    }
                                    let option = ArrivalRouteOption(arrival: arrival, regionOverride: sourceRegion)
                                    arrivalAlarmSheetDetent = matchedAlarmChildDetent
                                    arrivalAlarmPreselection = ArrivalAlarmPreselection(route: option, bus: bus)
                                }
                            )
                            .id(station.id)
                            .listRowBackground(colors.cardBackground)
                        }
                    } header: {
                        // 섹션 헤더 좌측에 제목, 우측에 현재 운행 중인 총 실시간 차량 대수를 표시합니다.
                        HStack {
                            Text("경유 정류소")
                            Spacer()
                            if !busPositions.isEmpty {
                                Text("실시간 차량 \(busPositions.count)대")
                            }
                        }
                        .textCase(nil)
                    }
                }
                .listStyle(.insetGrouped)
                .listSectionSpacing(.compact)
                .scrollContentBackground(.hidden)
                .refreshable {
                    // 당겨서 새로고침 시 캐시를 무시하고 서버에서 최신 데이터를 다시 받아옵니다.
                    await loadDataAsync(forceRefresh: true)
                }
                .onChange(of: stations.count) { _, _ in
                    scrollToTargetIfNeeded(proxy: proxy)
                }
                .onAppear {
                    scrollToTargetIfNeeded(proxy: proxy)
                }
            }
        }
    }

    // MARK: 노선 데이터 로드

    // 인메모리 캐시가 있으면 즉시 복원해 보여주고, 누락된 항목이 있을 때만 API에서 조회합니다.
    private func restoreCachesAndLoad() {
        if let cachedStations = RouteDetailCache.shared.stations[routeCacheKey], !cachedStations.isEmpty {
            stations = cachedStations
        }
        if let cachedPositions = RouteDetailCache.shared.busPositions[routeCacheKey] {
            busPositions = cachedPositions
        }
        if let cachedInfo = RouteDetailCache.shared.routeInfo[routeCacheKey] {
            routeInfo = cachedInfo
        }
        emitMapSnapshot()
        // 정류소, 버스 위치, 노선 정보 중 하나라도 캐시에 없으면 비동기 조회를 시작합니다.
        if stations.isEmpty || RouteDetailCache.shared.busPositions[routeCacheKey] == nil || routeInfo == nil {
            triggerLoadData(forceRefresh: false)
        }
    }

    // 기존 로딩 작업을 취소하고 새로운 비동기 데이터 로드 작업을 시작합니다.
    private func triggerLoadData(forceRefresh: Bool) {
        loadTask?.cancel()
        loadTask = Task {
            await loadDataAsync(forceRefresh: forceRefresh)
        }
    }

    // 지역 API(서울·인천·경기)별로 노선 기본정보, 경유 정류소, 실시간 차량 위치를 병렬로 조회합니다.
    private func loadDataAsync(forceRefresh: Bool) async {
        // 이미 로딩 중이면 중복 실행하지 않고 돌아갑니다.
        guard !isLoading else { return }
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        defer {
            // 내가 시작한 세대(generation)의 작업이 끝날 때만 로딩 인디케이터를 끕니다.
            if self.loadGeneration == generation {
                isLoading = false
                emitMapSnapshot()
            }
        }

        let cachedStations = RouteDetailCache.shared.stations[routeCacheKey] ?? []
        let cachedPositions = RouteDetailCache.shared.busPositions[routeCacheKey] ?? []
        let routeId = arrival.busRouteId
        let currentRegion = sourceRegion
        let targetCacheKey = routeCacheKey
        // 비활성 지역이면 API를 호출하지 않습니다.
        guard currentRegion.isEnabled else { return }

        let fetchedStations: [RouteStation]
        let fetchedPositions: [BusPosition]
        var fetchedInfo: BusRouteInfo? = nil
        let currentRouteInfo = routeInfo

        // 지역(인천·경기·서울)에 맞는 API 서비스를 선택해 기본정보/정류소/차량위치를 동시에 요청합니다.
        if currentRegion == .INCHEON {
            let incheon = IncheonBusService.shared
            async let infoTask: BusRouteInfo? = (forceRefresh || currentRouteInfo == nil || currentRouteInfo?.lengthKm == nil)
                ? await incheon.fetchRouteInfo(routeId: routeId, includeStationDistanceFallback: true)
                : nil
            async let stationsTask: [RouteStation] = (!forceRefresh && !cachedStations.isEmpty)
                ? cachedStations
                : await incheon.fetchRouteStations(routeId: routeId)
            async let positionsTask: [BusPosition] = await incheon.fetchBusPositions(routeId: routeId)
            fetchedInfo = await infoTask
            let rawStations = await stationsTask
            fetchedStations = rawStations.isEmpty ? cachedStations : rawStations
            let rawPositions = await positionsTask
            fetchedPositions = rawPositions
        } else if currentRegion == .GYEONGGI {
            let gyeonggi = GyeonggiBusService.shared
            async let infoTask: BusRouteInfo? = (forceRefresh || currentRouteInfo == nil)
                ? (try? await gyeonggi.fetchRouteInfo(routeId: routeId))
                : nil
            async let stationsTask: [RouteStation] = (!forceRefresh && !cachedStations.isEmpty)
                ? cachedStations
                : ((try? await gyeonggi.fetchRouteStations(routeId: routeId)) ?? cachedStations)
            async let positionsTask: [BusPosition] = (try? await gyeonggi.fetchBusPositions(routeId: routeId))
                ?? cachedPositions
            fetchedInfo = await infoTask
            fetchedStations = await stationsTask
            fetchedPositions = await positionsTask
        } else {
            let seoul = SeoulBusService.shared
            async let infoTask: BusRouteInfo? = (forceRefresh || currentRouteInfo == nil)
                ? await seoul.fetchRouteInfo(routeId: routeId)
                : nil
            async let stationsTask: [RouteStation] = (!forceRefresh && !cachedStations.isEmpty)
                ? cachedStations
                : await seoul.fetchRouteStations(busRouteId: routeId)
            async let positionsTask: [BusPosition] = await seoul.fetchBusPositions(busRouteId: routeId)
            fetchedInfo = await infoTask
            let rawStations = await stationsTask
            fetchedStations = rawStations.isEmpty ? cachedStations : rawStations
            fetchedPositions = await positionsTask
        }

        // 요청 도중 작업이 취소되었거나 더 최신 요청이 시작되었으면 결과를 버립니다.
        guard !Task.isCancelled, self.loadGeneration == generation else { return }

        // 새로 받은 노선 기본 정보가 있으면 화면 상태와 캐시에 반영합니다.
        if let fetchedInfo {
            routeInfo = fetchedInfo
            RouteDetailCache.shared.routeInfo[targetCacheKey] = fetchedInfo
        }

        // 경유 정류소를 순번(order) 오름차순으로 정렬해 상태와 캐시에 저장합니다.
        let sortedStations = fetchedStations.sorted { $0.order < $1.order }
        stations = sortedStations
        busPositions = fetchedPositions

        if !sortedStations.isEmpty {
            RouteDetailCache.shared.stations[targetCacheKey] = sortedStations
        }
        RouteDetailCache.shared.busPositions[targetCacheKey] = fetchedPositions
        emitMapSnapshot()
    }

    // 분할 화면 부모 뷰로 현재 노선 지도 스냅샷을 전달합니다.
    private func emitMapSnapshot() {
        guard let onMapStateChanged else { return }
        onMapStateChanged(
            RouteMapSplitSnapshot(
                arrival: arrival,
                sourceRegion: sourceRegion,
                routeColor: routeColor,
                stations: stations,
                busPositions: busPositions,
                turningIndex: turningIndex,
                selectedIndex: selectedIndex,
                isLoading: isLoading
            )
        )
    }

    // 직전에 보던 스크롤 위치 또는 진입 시 선택된 정류소 위치로 최초 1회 자동 스크롤합니다.
    private func scrollToTargetIfNeeded(proxy: ScrollViewProxy) {
        // 이미 자동 스크롤을 했거나 정류소 목록이 비어 있으면 실행하지 않습니다.
        guard !hasAutoScrolled, !stations.isEmpty else { return }
        // 하위 화면에 다녀온 경우 직전 스크롤 위치로 즉시 복원합니다.
        if let savedId = RouteDetailCache.shared.scrollPositions[routeScrollKey],
           stations.contains(where: { $0.id == savedId }) {
            hasAutoScrolled = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                proxy.scrollTo(savedId, anchor: .center)
            }
            return
        }
        // 처음 진입한 경우 선택된 정류소 인덱스를 찾아 중앙으로 부드럽게 스크롤합니다.
        let targetIdx = effectiveScrollIndex
        guard targetIdx >= 0, let targetStation = stations[safe: targetIdx] else { return }
        hasAutoScrolled = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            withAnimation(.easeInOut(duration: 0.25)) {
                proxy.scrollTo(targetStation.id, anchor: .center)
            }
        }
    }
}

// MARK: - 노선 경유 정류소 타임라인 행

// 노선 타임라인 목록에서 정류소 1개와 세로 노선 선·원형 점·실시간 버스 배지를 그리는 행 뷰입니다.
private struct RouteStationRow: View {
    // MARK: 전달 프로퍼티

    // 이 행이 표시할 경유 정류소 모델입니다.
    let station: RouteStation

    // 노선의 첫 번째(기점) 정류소인지 여부입니다. 위쪽 연결선을 숨길 때 사용합니다.
    let isFirst: Bool

    // 노선의 마지막(종점) 정류소인지 여부입니다. 아래쪽 연결선을 숨길 때 사용합니다.
    let isLast: Bool

    // 버스가 방향을 바꾸는 회차 정류소인지 여부입니다.
    let isTurning: Bool

    // 사용자가 직전에 선택해 들어온 현재 정류소인지 여부입니다.
    let isSelected: Bool

    // 현재 이 정류소에 위치하거나 통과 중인 실시간 버스 차량 목록입니다.
    let buses: [BusPosition]

    // 노선의 대표 버스 번호(예: "143", "M7106")입니다.
    let busNumber: String

    // 차량 유형/색상/혼잡도 판별에 참고할 상위 도착 정보 객체입니다.
    let arrival: UnifiedBusArrival

    // 타임라인 선과 배지에 공통으로 사용할 노선 대표 색상입니다.
    let routeColor: Color

    // 상위 노선 상세 컨테이너의 현재 크기(pt)로 자식 시트 크기 동기화에 사용합니다.
    var parentContainerSize: CGSize = .zero

    // 정류소 이름을 탭했을 때 해당 정류소 상세로 이동하기 위한 콜백입니다.
    let onStationClick: () -> Void

    // 실시간 버스 배지 또는 차량 목록 시트에서 차량을 선택해 하차알림 설정을 열기 위한 콜백입니다.
    let onSelectBusForArrivalAlarm: (BusPosition) -> Void

    // MARK: 환경 및 상태 프로퍼티

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniIsExpandedWorkspace) private var isExpandedWorkspace
    @Environment(\.busOniColors) private var colors

    @Environment(\.busOniWindowSize) private var windowSize

    // 현재 뷰가 모달 시트(`.sheet`) 내부에서 표시되고 있는지 여부입니다.
    @Environment(\.busOniIsInsideSheet) private var isInsideSheet

    // 상위 `.sheet`의 현재 높이 단계(.medium / .large)입니다.
    @Environment(\.busOniParentSheetDetent) private var parentSheetDetent

    // 상위 `.sheet`의 실제 렌더링 크기(pt)입니다.
    @Environment(\.busOniParentSheetSize) private var parentSheetSize

    // 현재 뷰가 속한 메인 탭 인덱스입니다.
    @Environment(\.busOniTabIndex) private var tabIndex

    // 정류소 이름 번역기 인스턴스입니다.
    private let translator = OnDeviceBusTranslator.shared

    // 동일 정류소에 버스 2대 이상이 겹쳐 있을 때 차량 목록 시트를 띄울지 여부입니다.
    @State private var showBusListSheet: Bool = false

    // 다중 차량 목록 시트의 현재 높이 단계를 부모 시트·화면 크기에 맞춰 동기화합니다.
    @State private var busListSheetDetent: PresentationDetent = .medium

    // 다중 차량 목록 시트에서 선택한 차량을 시트가 닫힌 뒤 하차알림 설정으로 전달하기 위한 임시 상태입니다.
    @State private var pendingArrivalAlarmBus: BusPosition? = nil

    // MARK: 계산 프로퍼티

    // 정류소에 도착 완료된 버스를 먼저, 그다음 차량 번호 오름차순으로 정렬한 목록입니다.
    private var sortedBuses: [BusPosition] {
        buses.sorted { lhs, rhs in
            if lhs.isArrivedAtStop != rhs.isArrivedAtStop {
                return lhs.isArrivedAtStop && !rhs.isArrivedAtStop
            }
            return lhs.plateNumber < rhs.plateNumber
        }
    }

    // 다중 차량 시트를 .large로 맞춰야 하는지 여부입니다.
    private var shouldMatchLargeSheetSize: Bool {
        if isInsideSheet {
            let effectiveHeight = parentSheetSize.height > 0 ? parentSheetSize.height : parentContainerSize.height
            return (parentSheetDetent == .large) || (windowSize.height > 0 && effectiveHeight >= windowSize.height * 0.72)
        }
        return false
    }

    // 다중 차량 시트의 초기 높이 단계입니다.
    private var busListTargetDetent: PresentationDetent {
        if shouldMatchLargeSheetSize {
            return .large
        }
        return .medium
    }

    // 다중 차량 시트에 허용할 높이 단계 집합입니다.
    private var busListTargetDetents: Set<PresentationDetent> {
        if shouldMatchLargeSheetSize {
            return [.large]
        }
        return [.medium, .large]
    }

    // MARK: 뷰 본문

    // 좌측 타임라인 인디케이터, 중앙 정류소명·ARS·회차 태그, 우측 실시간 차량 배지를 배치합니다.
    var body: some View {
        let rowInset: CGFloat = 16

        HStack(spacing: 12) {
            // 정류소 정보(이름, ARS 번호, 첫·막차 시간, 회차 표시)를 누를 수 있는 버튼 영역입니다.
            Button(action: onStationClick) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(translator.displayStationName(station.stationName))
                        .font(.body.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    // ARS 번호와 정류소별 첫·막차 시간 중 비어 있지 않은 값만 골라 점(·)으로 이어 붙입니다.
                    let details = [
                        station.arsId.isEmpty || station.arsId == "0" ? nil : station.arsId,
                        station.timeRangeText.isEmpty ? nil : station.timeRangeText
                    ].compactMap { $0 }

                    if !details.isEmpty {
                        Text(details.joined(separator: " · "))
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }

                    // 회차 지점 정류소라면 작은 '회차' 라벨을 추가로 표시합니다.
                    if isTurning {
                        Text("회차")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            // 우측 실시간 버스 위치 배지 영역입니다.
            routeBusColumn
        }
        .padding(.vertical, 3)
        .padding(.leading, 37)
        .background {
            // 사용자가 선택한 현재 정류소 행이면 연한 노선 색 배경으로 강조합니다.
            if isSelected {
                RoundedRectangle(cornerRadius: 12)
                    .fill(routeColor.opacity(0.12))
                    .padding(.horizontal, -rowInset)
            }
        }
        .background(alignment: .leading) {
            // 행 왼쪽에 수직 타임라인 선과 정류소 점(Circle)을 겹쳐 그립니다.
            timelineIndicator
                .frame(width: 25)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
        .listRowInsets(EdgeInsets(top: 0, leading: rowInset, bottom: 0, trailing: rowInset))
        .listRowSeparator(.hidden)
        .sheet(
            isPresented: $showBusListSheet,
            onDismiss: {
                if let bus = pendingArrivalAlarmBus {
                    pendingArrivalAlarmBus = nil
                    onSelectBusForArrivalAlarm(bus)
                }
            }
        ) {
            // 차량이 2대 이상일 때 탭하면 전체 차량 목록 시트를 띄웁니다.
            if isExpandedWorkspace && !isInsideSheet {
                BusListSheet(
                    buses: sortedBuses,
                    stationName: station.stationName,
                    busNumber: busNumber,
                    arrival: arrival,
                    routeColor: routeColor,
                    onSelectBusForArrivalAlarm: { bus in
                        pendingArrivalAlarmBus = bus
                        showBusListSheet = false
                    }
                )
                .presentationSizing(.form)
                .presentationBackground(colors.background)
            } else {
                BusListSheet(
                    buses: sortedBuses,
                    stationName: station.stationName,
                    busNumber: busNumber,
                    arrival: arrival,
                    routeColor: routeColor,
                    onSelectBusForArrivalAlarm: { bus in
                        pendingArrivalAlarmBus = bus
                        showBusListSheet = false
                    }
                )
                .presentationDetents(busListTargetDetents, selection: $busListSheetDetent)
                .presentationDragIndicator(.visible)
                .presentationBackground(colors.background)
            }
        }
        .onChange(of: busListTargetDetent) { _, newDetent in
            if showBusListSheet {
                busListSheetDetent = newDetent
            }
        }
        // 탭 재선택 시 열려 있던 다중 차량 시트도 함께 닫아 루트 복귀가 막히지 않게 합니다.
        .onChange(of: TabNavigationManager.shared.resetEventCounter) { _, _ in
            let expectedTab = tabIndex ?? TabNavigationManager.shared.selectedTabIndex
            guard TabNavigationManager.shared.resetEventTab == expectedTab else { return }
            pendingArrivalAlarmBus = nil
            showBusListSheet = false
        }
    }

    // MARK: 하위 뷰 빌더

    // 정류소에 버스가 1대면 단일 차량 배지를(탭 시 하차알림 설정), 2대 이상이면 "차량 N대" 버튼을 표시합니다.
    @ViewBuilder
    private var routeBusColumn: some View {
        if sortedBuses.count == 1, let bus = sortedBuses.first {
            Button {
                onSelectBusForArrivalAlarm(bus)
            } label: {
                routeBusBadge(bus)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("탑승 차량 선택 및 하차알림 설정")
        } else if sortedBuses.count > 1 {
            Button {
                busListSheetDetent = busListTargetDetent
                showBusListSheet = true
            } label: {
                Text("차량 \(sortedBuses.count)대")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(routeColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(routeColor.opacity(0.12), in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
        }
    }

    // 버스 1대의 차량 번호판(뒷 4자리 등), 저상/전기 등 차량 유형, 막차 여부, 혼잡도를 캡슐 배지로 렌더링합니다.
    private func routeBusBadge(_ bus: BusPosition) -> some View {
        let displayPlate = vehicleBadgePlate(
            plateNumber: bus.plateNumber,
            displayType: arrival.displayType,
            routeType: arrival.routeType,
            busNumber: busNumber
        )
        let typeSuffix = vehicleTypeLabel(
            type: bus.busType,
            displayType: arrival.displayType,
            routeType: arrival.routeType,
            busNumber: busNumber,
            region: arrival.region,
            apiSource: arrival.apiSource
        ).map { "·\(localizedVehicleTypeLabel($0))" } ?? ""
        let congestionInfo = congestionDisplayInfo(
            congestion: busPositionCongestionValue(bus: bus, displayType: arrival.displayType, region: arrival.colorRegion),
            busNumber: busNumber,
            routeType: arrival.routeType,
            displayType: arrival.displayType,
            region: arrival.colorRegion,
            busRouteId: arrival.busRouteId
        )

        return HStack(spacing: 4) {
            // 차량 번호판과 저상/전기 등 차량 유형 텍스트입니다.
            Text(displayPlate.isEmpty ? String(localized: "차량 번호 미확인") : "\(displayPlate)\(typeSuffix)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(routeColor)
                .lineLimit(1)

            // 막차 차량인 경우 '막차' 태그를 덧붙입니다.
            if bus.isLastBus {
                Text("막차")
                    .font(.caption2)
                    .foregroundStyle(routeColor)
                    .lineLimit(1)
            }

            // 혼잡도/여유좌석 정보가 있으면 대비 색상이 적용된 작은 칩으로 표시합니다.
            if let congestionInfo {
                Text(congestionInfo.text)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(contrastingRouteColor(congestionInfo.color, background: colors.surface))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(colors.surface, in: RoundedRectangle(cornerRadius: 6))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(routeColor.opacity(0.12), in: Capsule())
    }

    // 위·아래를 잇는 세로 노선 선과 정류소 노드 원형 아이콘을 그립니다.
    private var timelineIndicator: some View {
        ZStack {
            // 기점은 위쪽 선을, 종점은 아래쪽 선을 투명 처리해 시작과 끝을 표현합니다.
            VStack(spacing: 0) {
                Rectangle().fill(isFirst ? .clear : routeColor.opacity(0.35))
                Rectangle().fill(isLast ? .clear : routeColor.opacity(0.35))
            }
            .frame(width: 2)

            // 선택된 정류소·기점·종점은 색을 채우고 크게 강조하며, 일반 중간 정류소는 속이 빈 원으로 그립니다.
            Circle()
                .fill(isSelected || isFirst || isLast ? routeColor : colors.surface)
                .overlay { Circle().strokeBorder(routeColor, lineWidth: 2) }
                .frame(width: isSelected ? 13 : 9, height: isSelected ? 13 : 9)
        }
    }
}

// MARK: - 노선 기본 정보 화면 (Apple 공식 앱 스타일 리스트)

// 정보 버튼에서 화면 전환으로 표시하는 Apple 공식 앱 스타일(`.insetGrouped` 리스트) 노선 상세 정보 화면입니다.
private struct RouteInfoContent: View {
    // MARK: 전달 프로퍼티

    // 표시할 노선 기본 정보 모델입니다.
    let info: BusRouteInfo?

    // 노선 번호·유형·방면 등 기본 식별 정보를 담은 도착 모델입니다.
    let arrival: UnifiedBusArrival

    // 이 노선의 조회 권역(서울·인천·경기)입니다.
    let sourceRegion: SearchRegion

    // 노선 유형에 대응하는 대표 강조 색상입니다.
    let routeColor: Color

    // 경유 정류소 목록입니다. (정류소 수, 회차점 보정, 방면별 차량 집계에 사용)
    let stations: [RouteStation]

    // 현재 실시간으로 운행 중인 차량 위치 목록입니다.
    let busPositions: [BusPosition]

    // 왕복 노선의 회차 지점 정류소 인덱스입니다.
    let turningIndex: Int

    // 현재 노선 정보를 불러오는 중인지 여부입니다.
    let isLoading: Bool

    // MARK: 환경 프로퍼티 및 도우미

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors

    // 전화번호 탭 시 시스템 전화 앱을 열기 위한 URL 오픈 환경 값입니다.
    @Environment(\.openURL) private var openURL

    // 정류소명 번역기 인스턴스입니다.
    private let translator = OnDeviceBusTranslator.shared

    // MARK: 내부 표시 항목 모델

    private struct KeyValueRow: Identifiable {
        let id: String
        let label: String
        let value: String
    }

    // MARK: 뷰 본문

    var body: some View {
        Group {
            if let info {
                infoList(for: info)
            } else if isLoading {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("노선 정보를 조회하고 있습니다.")
                        .font(.subheadline)
                        .foregroundStyle(colors.onSurfaceVariant)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "노선 정보 없음",
                    systemImage: "bus",
                    description: Text("노선 정보를 확인할 수 없습니다.")
                )
            }
        }
        .busOniPanelBackground()
        .containerBackground(colors.background, for: .navigation)
        .navigationTitle("노선 정보")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    // MARK: Apple 공식 앱 스타일 섹션 리스트

    @ViewBuilder
    private func infoList(for info: BusRouteInfo) -> some View {
        let schedule = resolvedSchedule(for: info)
        let intervals = resolvedIntervals(for: info)
        let hasOperatorInfo = hasOperatorSection(for: info)

        ScrollViewReader { proxy in
            List {
                // 섹션 1: 노선 헤더 및 노선 개요(권역·기점·회차점·종점·운행거리·정류소 수)
                overviewSection(for: info)

                // 섹션 2: 운행 시간 (첫차·막차 또는 요일·방면별 상세 시간표)
                if schedule.hasContent {
                    scheduleSection(schedule)
                }

                // 섹션 3: 배차 간격 (평일·출퇴근·토요일·일요일/공휴일)
                if !intervals.isEmpty {
                    Section("배차 간격") {
                        ForEach(intervals) { row in
                            LabeledContent(row.label) {
                                Text(row.value)
                                    .monospacedDigit()
                                    .foregroundStyle(colors.onSurface)
                            }
                        }
                    }
                }

                // 섹션 4: 운행 대수 (실시간 운행 현황 + 방면별/저상 + API 제공 시 인가·요일별 운행대수)
                fleetSection(for: info)

                // 섹션 5: 운수사 정보 (운수사명·차고지·전화 연결)
                if hasOperatorInfo {
                    operatorSection(for: info)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .defaultScrollAnchor(.top)
            .onAppear {
                proxy.scrollTo("routeInfoTop", anchor: .top)
            }
        }
    }

    // MARK: 섹션 1 - 노선 개요

    @ViewBuilder
    private func overviewSection(for info: BusRouteInfo) -> some View {
        let displayNumber = info.routeNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? arrival.busNumber
            : info.routeNumber
        let typeText = localizedBusTypeName(arrival.displayType)
        let startName = translator.displayStationName(info.startStation.trimmingCharacters(in: .whitespacesAndNewlines))
        let endName = translator.displayStationName(info.endStation.trimmingCharacters(in: .whitespacesAndNewlines))
        let turnName = resolvedTurnStationName(for: info, startName: startName, endName: endName)
        let regionText = resolvedRegionText(for: info)

        Section {
            // 노선 대표 헤더 행 (아이콘 + 노선 번호 + 노선 유형 + 기·종점 요약)
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(routeColor.opacity(0.14))
                        .frame(width: 44, height: 44)
                    Image(systemName: "bus.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(routeColor)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(displayNumber)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(colors.onSurface)
                            .lineLimit(1)

                        if !typeText.isEmpty {
                            Text(typeText)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(routeColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(routeColor.opacity(0.12), in: Capsule())
                                .lineLimit(1)
                        }
                    }

                    if !startName.isEmpty && !endName.isEmpty {
                        Text("\(startName) ↔ \(endName)")
                            .font(.subheadline)
                            .foregroundStyle(colors.onSurfaceVariant)
                            .lineLimit(2)
                    } else if !regionText.isEmpty {
                        Text(regionText)
                            .font(.subheadline)
                            .foregroundStyle(colors.onSurfaceVariant)
                    }
                }
            }
            .padding(.vertical, 4)
            .id("routeInfoTop")

            if !regionText.isEmpty {
                LabeledContent("운행 지역") {
                    Text(regionText)
                        .foregroundStyle(colors.onSurface)
                        .multilineTextAlignment(.trailing)
                }
            }

            if !startName.isEmpty {
                LabeledContent("기점") {
                    Text(startName)
                        .foregroundStyle(colors.onSurface)
                        .multilineTextAlignment(.trailing)
                }
            }

            if !turnName.isEmpty {
                LabeledContent("회차점") {
                    Text(turnName)
                        .foregroundStyle(colors.onSurface)
                        .multilineTextAlignment(.trailing)
                }
            }

            if !endName.isEmpty {
                LabeledContent("종점") {
                    Text(endName)
                        .foregroundStyle(colors.onSurface)
                        .multilineTextAlignment(.trailing)
                }
            }

            if let km = info.lengthKm {
                LabeledContent("운행 거리") {
                    Text(String(format: "%.1f km", km))
                        .monospacedDigit()
                        .foregroundStyle(colors.onSurface)
                }
            }

            if !stations.isEmpty {
                LabeledContent("경유 정류소") {
                    Text(String(localized: "\(stations.count)개"))
                        .monospacedDigit()
                        .foregroundStyle(colors.onSurface)
                }
            }
        }
    }

    // MARK: 섹션 2 - 운행 시간

    private struct ResolvedSchedule {
        let detailedRows: [KeyValueRow]
        let firstTime: String
        let lastTime: String
        let allDaysIdentical: Bool

        var hasContent: Bool {
            !detailedRows.isEmpty || !firstTime.isEmpty || !lastTime.isEmpty
        }
    }

    private func resolvedSchedule(for info: BusRouteInfo) -> ResolvedSchedule {
        let validHours = info.serviceHours.filter {
            !$0.first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !$0.last.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        if validHours.count >= 2 {
            let uniqueRanges = Set(validHours.map { "\($0.first)|\($0.last)" })
            let isDirectionSplit = validHours.contains { $0.day.contains("기점") || $0.day.contains("종점") }
            if uniqueRanges.count > 1 || isDirectionSplit {
                let rows = validHours.enumerated().map { idx, item in
                    let timeText: String
                    if !item.first.isEmpty && !item.last.isEmpty {
                        timeText = "\(item.first) – \(item.last)"
                    } else {
                        timeText = item.first.isEmpty ? item.last : item.first
                    }
                    return KeyValueRow(
                        id: "\(idx)_\(item.day)",
                        label: localizedScheduleDayLabel(item.day),
                        value: timeText
                    )
                }
                return ResolvedSchedule(detailedRows: rows, firstTime: "", lastTime: "", allDaysIdentical: false)
            }

            // 평일·토요일·공휴일 첫·막차가 모두 동일한 경우 깔끔하게 첫차/막차 2행으로 요약하고 각주로 안내합니다.
            let first = validHours[0].first
            let last = validHours[0].last
            return ResolvedSchedule(detailedRows: [], firstTime: first, lastTime: last, allDaysIdentical: true)
        }

        let first = info.firstBusTime.trimmingCharacters(in: .whitespacesAndNewlines)
        let last = info.lastBusTime.trimmingCharacters(in: .whitespacesAndNewlines)
        if !first.isEmpty || !last.isEmpty {
            return ResolvedSchedule(detailedRows: [], firstTime: first, lastTime: last, allDaysIdentical: false)
        }
        if let only = validHours.first {
            return ResolvedSchedule(detailedRows: [], firstTime: only.first, lastTime: only.last, allDaysIdentical: false)
        }
        return ResolvedSchedule(detailedRows: [], firstTime: "", lastTime: "", allDaysIdentical: false)
    }

    @ViewBuilder
    private func scheduleSection(_ schedule: ResolvedSchedule) -> some View {
        Section {
            if !schedule.detailedRows.isEmpty {
                ForEach(schedule.detailedRows) { row in
                    LabeledContent(row.label) {
                        Text(row.value)
                            .monospacedDigit()
                            .foregroundStyle(colors.onSurface)
                    }
                }
            } else {
                if !schedule.firstTime.isEmpty {
                    LabeledContent("첫차") {
                        Text(schedule.firstTime)
                            .monospacedDigit()
                            .foregroundStyle(colors.onSurface)
                    }
                }
                if !schedule.lastTime.isEmpty {
                    LabeledContent("막차") {
                        Text(schedule.lastTime)
                            .monospacedDigit()
                            .foregroundStyle(colors.onSurface)
                    }
                }
            }
        } header: {
            Text("운행 시간")
        } footer: {
            if schedule.allDaysIdentical {
                Text("평일·토요일·공휴일 첫차 및 막차 시각이 동일합니다.")
            }
        }
    }

    // MARK: 섹션 4 - 운행 대수

    @ViewBuilder
    private func fleetSection(for info: BusRouteInfo) -> some View {
        let directionSplit = resolvedDirectionCounts(for: info)
        let vehicleTypes = resolvedVehicleTypeCounts()
        let hasStaticFleetCounts = info.authorizedVehicleCount != nil
            || info.spareVehicleCount != nil
            || info.weekdayVehicleCount != nil
            || info.saturdayVehicleCount != nil
            || info.holidayVehicleCount != nil

        Section {
            // 실시간 운행 중인 차량 대수
            LabeledContent("현재 운행 중") {
                if busPositions.isEmpty {
                    Text(String(localized: "0대"))
                        .monospacedDigit()
                        .foregroundStyle(colors.onSurfaceVariant)
                } else {
                    Text(String(localized: "\(busPositions.count)대"))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(routeColor)
                }
            }

            // 회차점 기준으로 상·하행 방면별 실시간 운행 대수 표시
            if let split = directionSplit {
                LabeledContent(split.outboundLabel) {
                    Text(String(localized: "\(split.outboundCount)대"))
                        .monospacedDigit()
                        .foregroundStyle(colors.onSurface)
                }
                LabeledContent(split.inboundLabel) {
                    Text(String(localized: "\(split.inboundCount)대"))
                        .monospacedDigit()
                        .foregroundStyle(colors.onSurface)
                }
            }

            // 현재 운행 중인 저상·2층버스 대수
            if vehicleTypes.lowFloor > 0 {
                LabeledContent("저상버스 운행") {
                    Text(String(localized: "\(vehicleTypes.lowFloor)대"))
                        .monospacedDigit()
                        .foregroundStyle(colors.onSurface)
                }
            }
            if vehicleTypes.doubleDecker > 0 {
                LabeledContent("2층버스 운행") {
                    Text(String(localized: "\(vehicleTypes.doubleDecker)대"))
                        .monospacedDigit()
                        .foregroundStyle(colors.onSurface)
                }
            }

            // API·인가 데이터에서 제공하는 인가/예비/요일별 운행 대수
            if let authorized = info.authorizedVehicleCount {
                LabeledContent("인가 대수") {
                    Text(String(localized: "\(authorized)대"))
                        .monospacedDigit()
                        .foregroundStyle(colors.onSurface)
                }
            }
            if let spare = info.spareVehicleCount {
                LabeledContent("예비 대수") {
                    Text(String(localized: "\(spare)대"))
                        .monospacedDigit()
                        .foregroundStyle(colors.onSurface)
                }
            }
            if let weekday = info.weekdayVehicleCount {
                LabeledContent("평일 운행 대수") {
                    Text(String(localized: "\(weekday)대"))
                        .monospacedDigit()
                        .foregroundStyle(colors.onSurface)
                }
            }
            if let saturday = info.saturdayVehicleCount {
                LabeledContent("토요일 운행 대수") {
                    Text(String(localized: "\(saturday)대"))
                        .monospacedDigit()
                        .foregroundStyle(colors.onSurface)
                }
            }
            if let holiday = info.holidayVehicleCount {
                LabeledContent("공휴일 운행 대수") {
                    Text(String(localized: "\(holiday)대"))
                        .monospacedDigit()
                        .foregroundStyle(colors.onSurface)
                }
            }
            if let trips = info.dailyTripCount {
                LabeledContent("일일 운행 횟수") {
                    Text(String(localized: "\(trips)회"))
                        .monospacedDigit()
                        .foregroundStyle(colors.onSurface)
                }
            }
        } header: {
            Text("운행 대수")
        } footer: {
            if hasStaticFleetCounts {
                Text("현재 운행 중 대수는 실시간 위치 정보 기준입니다.")
            } else {
                Text("실시간 위치 정보 기준 운행 대수입니다. 인가대수 및 요일별 운행대수는 공공 API에서 제공되지 않습니다.")
            }
        }
    }

    // MARK: 섹션 5 - 운수사 정보

    private func hasOperatorSection(for info: BusRouteInfo) -> Bool {
        !info.operatorName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !info.operatorPhone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !info.garageName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !info.garagePhone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder
    private func operatorSection(for info: BusRouteInfo) -> some View {
        let company = info.operatorName.trimmingCharacters(in: .whitespacesAndNewlines)
        let phone = info.operatorPhone.trimmingCharacters(in: .whitespacesAndNewlines)
        let garage = info.garageName.trimmingCharacters(in: .whitespacesAndNewlines)
        let garagePhone = info.garagePhone.trimmingCharacters(in: .whitespacesAndNewlines)

        Section("운수사 정보") {
            if !company.isEmpty {
                LabeledContent("운수사") {
                    Text(company)
                        .foregroundStyle(colors.onSurface)
                        .multilineTextAlignment(.trailing)
                }
            }

            if !garage.isEmpty {
                LabeledContent("차고지") {
                    Text(garage)
                        .foregroundStyle(colors.onSurface)
                        .multilineTextAlignment(.trailing)
                }
            }

            if !phone.isEmpty {
                phoneRow(label: "전화번호", phone: phone)
            }

            if !garagePhone.isEmpty && garagePhone != phone {
                phoneRow(label: "차고지 전화", phone: garagePhone)
            }
        }
    }

    @ViewBuilder
    private func phoneRow(label: LocalizedStringKey, phone: String) -> some View {
        let dialDigits = phone.filter { $0.isNumber || $0 == "+" }
        if !dialDigits.isEmpty, let telURL = URL(string: "tel://\(dialDigits)") {
            LabeledContent(label) {
                HStack(spacing: 5) {
                    Image(systemName: "phone.fill")
                        .font(.caption)
                    Text(phone)
                        .monospacedDigit()
                }
                .foregroundStyle(colors.primary)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                openURL(telURL)
            }
            .accessibilityAddTraits(.isButton)
        } else {
            LabeledContent(label) {
                Text(phone)
                    .monospacedDigit()
                    .foregroundStyle(colors.onSurface)
            }
        }
    }

    // MARK: 데이터 해석 및 포맷 헬퍼

    // 권역(서울·인천·경기)과 세부 시·군/관할기관명을 자연스럽게 조합합니다.
    private func resolvedRegionText(for info: BusRouteInfo) -> String {
        let base = sourceRegion.localizedRegionName
        let detail = info.regionName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !detail.isEmpty else { return base }
        if detail == base || detail.contains(base) {
            return detail
        }
        return "\(base) · \(detail)"
    }

    // API 회차 정류소명 -> 회차 정류소 ID 매칭 -> 추정 회차 인덱스 순으로 회차점 이름을 찾습니다.
    private func resolvedTurnStationName(for info: BusRouteInfo, startName: String, endName: String) -> String {
        let rawName = info.turnStationName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawName.isEmpty {
            let translated = translator.displayStationName(rawName)
            if translated != startName && translated != endName {
                return translated
            }
        }

        let turnId = info.turnStationId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !turnId.isEmpty,
           let matched = stations.first(where: {
               $0.stationId == turnId || canonicalBusRouteId($0.stationId) == canonicalBusRouteId(turnId)
           }) {
            let translated = translator.displayStationName(matched.stationName)
            if translated != startName && translated != endName {
                return translated
            }
        }

        if turningIndex > 0 && turningIndex < stations.count - 1 {
            let translated = translator.displayStationName(stations[turningIndex].stationName)
            if translated != startName && translated != endName {
                return translated
            }
        }
        return ""
    }

    // 평일·출퇴근·토요일·일요일/공휴일 배차 간격을 중복 없이 리스트 행으로 정리합니다.
    private func resolvedIntervals(for info: BusRouteInfo) -> [KeyValueRow] {
        let candidates: [(id: String, label: String, value: String)] = [
            ("weekday", info.intervalLabel.isEmpty ? "평일" : info.intervalLabel, info.interval),
            ("peak", "출퇴근", info.peakInterval),
            ("saturday", "토요일", info.saturdayInterval),
            ("sunday", info.sundayIntervalLabel.isEmpty ? "공휴일" : info.sundayIntervalLabel, info.sundayInterval),
            ("holiday", info.holidayIntervalLabel.isEmpty ? "공휴일" : info.holidayIntervalLabel, info.holidayInterval)
        ]

        var result: [KeyValueRow] = []
        var seenLabels: Set<String> = []
        for item in candidates {
            let cleanValue = item.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanValue.isEmpty else { continue }
            let localizedLabel = localizedIntervalDayLabel(item.label)
            guard seenLabels.insert(localizedLabel).inserted else { continue }
            result.append(KeyValueRow(
                id: item.id,
                label: localizedLabel,
                value: localizedIntervalValue(cleanValue)
            ))
        }
        return result
    }

    // 회차 정류소 순번 기준으로 실시간 운행 차량을 상·하행 방면별로 집계합니다.
    private func resolvedDirectionCounts(
        for info: BusRouteInfo
    ) -> (outboundLabel: String, outboundCount: Int, inboundLabel: String, inboundCount: Int)? {
        guard !busPositions.isEmpty,
              turningIndex > 0,
              turningIndex < stations.count - 1 else {
            return nil
        }

        let turnOrder = stations[turningIndex].order
        var outbound = 0
        var inbound = 0
        for bus in busPositions {
            if bus.sectionOrder <= turnOrder {
                outbound += 1
            } else {
                inbound += 1
            }
        }
        guard outbound + inbound == busPositions.count else { return nil }

        let startRaw = info.startStation.trimmingCharacters(in: .whitespacesAndNewlines)
        let endRaw = info.endStation.trimmingCharacters(in: .whitespacesAndNewlines)
        let startDisplay = translator.displayStationName(startRaw.isEmpty ? (stations.first?.stationName ?? "") : startRaw)
        let endDisplay = translator.displayStationName(endRaw.isEmpty ? (stations.last?.stationName ?? "") : endRaw)

        let outboundLabel = endDisplay.isEmpty
            ? String(localized: "상행 방면")
            : String(localized: "\(endDisplay) 방면")
        let inboundLabel = startDisplay.isEmpty
            ? String(localized: "하행 방면")
            : String(localized: "\(startDisplay) 방면")
        return (outboundLabel, outbound, inboundLabel, inbound)
    }

    // 현재 실시간 운행 중인 차량 중 저상버스·2층버스 대수를 집계합니다.
    private func resolvedVehicleTypeCounts() -> (lowFloor: Int, doubleDecker: Int) {
        var lowFloor = 0
        var doubleDecker = 0
        for bus in busPositions {
            let label = vehicleTypeLabel(
                type: bus.busType,
                displayType: arrival.displayType,
                routeType: arrival.routeType,
                busNumber: arrival.busNumber,
                region: arrival.region,
                apiSource: arrival.apiSource
            )
            if label == "저상" {
                lowFloor += 1
            } else if label == "2층" {
                doubleDecker += 1
            }
        }
        return (lowFloor, doubleDecker)
    }

    // 운행 시간표 구분 문자열을 현재 언어에 맞게 현지화합니다.
    private func localizedScheduleDayLabel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed {
        case "평일", "평일(월~금)": return String(localized: "평일")
        case "토요일": return String(localized: "토요일")
        case "일요일": return String(localized: "일요일")
        case "공휴일": return String(localized: "공휴일")
        case "기점 출발": return String(localized: "기점 출발")
        case "종점 출발": return String(localized: "종점 출발")
        default: return trimmed
        }
    }

    // 요일 구분 문자열("평일", "토요일" 등)을 현재 앱 언어에 맞게 현지화합니다.
    private func localizedIntervalDayLabel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed {
        case "평일", "평일(월~금)": return String(localized: "평일")
        case "출퇴근": return String(localized: "출퇴근")
        case "토요일": return String(localized: "토요일")
        case "일요일": return String(localized: "일요일")
        case "공휴일": return String(localized: "공휴일")
        case "주말": return String(localized: "주말")
        case "토/일/공휴일", "토요일/공휴일": return String(localized: "토/일/공휴일")
        default: return trimmed
        }
    }

    // 배차 간격 값에 '분' 단위가 빠졌거나 한국어로 붙어 있는 경우 현지화 형식에 맞게 다듬습니다.
    private func localizedIntervalValue(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.last?.isNumber == true {
            return String(localized: "\(trimmed)분")
        }
        if trimmed.hasSuffix("분") {
            let num = String(trimmed.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            if !num.isEmpty {
                return String(localized: "\(num)분")
            }
        }
        if trimmed.contains("분") {
            return trimmed.replacingOccurrences(of: "분", with: String(localized: "분"))
        }
        return trimmed
    }
}

// MARK: - 동일 정류소 다중 차량 선택 시트

// 한 정류소에 2대 이상의 버스가 동시에 몰려 있을 때 차량별 번호판·차종·혼잡도를 펼쳐 보여주는 시트 화면입니다.
private struct BusListSheet: View {
    // MARK: 전달 프로퍼티

    // 해당 정류소에 있는 실시간 버스 위치 목록입니다.
    let buses: [BusPosition]

    // 시트 상단 제목으로 표시할 정류소 이름입니다.
    let stationName: String

    // 노선 대표 버스 번호입니다.
    let busNumber: String

    // 노선 유형 및 지역 색상 판별용 도착 정보 객체입니다.
    let arrival: UnifiedBusArrival

    // 태그 강조에 사용할 노선 대표 색상입니다.
    let routeColor: Color

    // 선택한 차량으로 하차알림 설정을 시작할 때 호출할 콜백입니다.
    let onSelectBusForArrivalAlarm: (BusPosition) -> Void

    // MARK: 환경 및 서비스 객체

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors

    // 시트 닫기 동작을 수행하는 SwiftUI 환경 액션입니다.
    @Environment(\.dismiss) private var dismiss

    // 정류소명 번역기 인스턴스입니다.

    private let translator = OnDeviceBusTranslator.shared

    // MARK: 뷰 본문

    // 차량 번호판, 저상/전기 등 차량 유형 태그, 막차 태그, 혼잡도 태그를 리스트로 표시합니다.
    var body: some View {
        NavigationStack {
            List {
                Section("실시간 차량") {
                    ForEach(buses) { bus in
                        // 각 차량의 혼잡도/여유좌석 표시 문구와 색상을 계산합니다.
                        let displayInfo = congestionDisplayInfo(
                            congestion: busPositionCongestionValue(
                                bus: bus,
                                displayType: arrival.displayType,
                                region: arrival.colorRegion
                            ),
                            busNumber: busNumber,
                            routeType: arrival.routeType,
                            displayType: arrival.displayType,
                            region: arrival.colorRegion,
                            busRouteId: arrival.busRouteId
                        )

                        Button {
                            onSelectBusForArrivalAlarm(bus)
                        } label: {
                            HStack(spacing: 8) {
                                // 차량 번호판이 비어 있으면 안내 문구로 대체합니다.
                                Text(bus.plateNumber.isEmpty ? String(localized: "차량 번호 미확인") : bus.plateNumber)
                                    .font(.subheadline.weight(.bold))
                                    .monospacedDigit()
                                    .foregroundStyle(colors.onSurface)

                                Spacer()

                                // 저상·전기·굴절 등 차량 유형 라벨이 있으면 태그로 표시합니다.
                                if let label = vehicleTypeLabel(
                                    type: bus.busType,
                                    displayType: arrival.displayType,
                                    routeType: arrival.routeType,
                                    busNumber: busNumber,
                                    region: arrival.region,
                                    apiSource: arrival.apiSource
                                ) {
                                    BusAttributeTag(text: localizedVehicleTypeLabel(label), accentColor: routeColor)
                                }
                                // 막차 차량이면 '막차' 태그를 표시합니다.
                                if bus.isLastBus {
                                    BusAttributeTag(text: String(localized: "막차"), accentColor: routeColor)
                                }
                                // 혼잡도 정보가 있으면 색상 태그로 표시합니다.
                                if let displayInfo {
                                    BusAttributeTag(text: displayInfo.text, accentColor: displayInfo.color)
                                }

                                Text("하차알림")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(colors.primary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(colors.primary.opacity(0.12), in: Capsule())
                            }
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(colors.cardBackground)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .busOniPanelBackground()
            .containerBackground(colors.background, for: .navigation)
            .navigationTitle(translator.displayStationName(stationName))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // 우측 상단 닫기(X) 버튼입니다.
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) {
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - 노선 전체 구간 및 경유 정류소 지도 화면

// 지도에 표시할 경유 정류소 마커 모델입니다.
private struct RouteMapStop: Identifiable, Hashable {
    // MARK: 프로퍼티

    // 정류소 고유 식별자입니다.
    let id: String
    // 원본 경유 정류소 데이터입니다.
    let station: RouteStation
    // 전체 목록 내 0-based 인덱스입니다.
    let index: Int
    // 지도 상의 위·경도 좌표입니다.
    let coordinate: CLLocationCoordinate2D
    // 기점 정류소 여부입니다.
    let isFirst: Bool
    // 종점 정류소 여부입니다.
    let isLast: Bool
    // 회차 정류소 여부입니다.
    let isTurning: Bool
    // 진입 시 사용자가 보고 있던 기준 정류소 여부입니다.
    let isSelected: Bool

    // 동일 좌표 비교용 Hashable 구현입니다.
    static func == (lhs: RouteMapStop, rhs: RouteMapStop) -> Bool {
        lhs.id == rhs.id
    }

    // 동일 좌표 비교용 Hashable 구현입니다.
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// 지도에 표시할 실시간 운행 버스 마커 모델입니다.
private struct RouteMapBus: Identifiable {
    // 차량 고유 식별자입니다.
    let id: String
    // 실시간 차량 위치 데이터입니다.
    let bus: BusPosition
    // 지도 상의 위·경도 좌표입니다.
    let coordinate: CLLocationCoordinate2D
    // 가장 가까운 또는 현재 정차 중인 정류소 이름입니다.
    let stopName: String
}

// 폴리라인 위에 찍는 진행 방향 화살표 어노테이션 모델입니다.
private struct RouteDirectionArrow: Identifiable {
    // 순서 기반 고유 식별자입니다.
    let id: Int
    // 화살표가 위치할 경로 상 좌표입니다.
    let coordinate: CLLocationCoordinate2D
    // 진북 기준 시계 방향 진행 각도(라디안)입니다.
    let bearingRadians: Double
}

// 노선 폴리라인 위에 올리는 위쪽 방향 흰색 화살촉 도형입니다.
private struct RouteDirectionArrowShape: Shape {
    // 사각형 영역 안에 중앙이 살짝 오목한 화살촉 경로를 그립니다.
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.28))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// 실시간 위치 화면에서 지도 버튼을 눌렀을 때 노선의 도로 기반 전체 경로, 모든 경유 정류소, 실시간 차량을 함께 표시하는 지도 화면입니다.
struct RouteMapView: View {
    // MARK: 외부 전달 프로퍼티

    // 선택된 버스 노선 정보입니다.
    let arrival: UnifiedBusArrival
    // 노선 조회 지역(서울·경기·인천)입니다.
    let sourceRegion: SearchRegion
    // 노선 유형에 맞는 대표 강조 색상입니다.
    let routeColor: Color
    // 노선의 전체 경유 정류소 목록입니다.
    let stations: [RouteStation]
    // 노선 상에서 운행 중인 실시간 차량 목록입니다.
    let busPositions: [BusPosition]
    // 회차 정류소 인덱스입니다.
    let turningIndex: Int
    // 진입 시 사용자가 보고 있던 정류소 인덱스입니다.
    let selectedIndex: Int
    // 상위 화면에서 차량 위치를 새로고침 중인지 여부입니다.
    let isRefreshingPositions: Bool
    // 실시간 차량 위치를 다시 불러오는 비동기 새로고침 콜백입니다.
    let onRefreshPositions: () async -> Void
    // 넓은 화면에서 노선 타임라인 우측에 나란히 삽입된 상태인지 여부입니다.
    var isEmbeddedInSplit: Bool = false
    // 상위 분할 화면이 정류소 상세 이동을 직접 처리할 때 전달받는 콜백입니다.
    var onStationSelected: ((StationSearchResult) -> Void)? = nil

    // MARK: 환경 및 서비스 객체

    // 앱 테마 색상 팔레트입니다.
    @Environment(\.busOniColors) private var colors
    // 현재 뷰가 속한 메인 탭 인덱스입니다.
    @Environment(\.busOniTabIndex) private var tabIndex
    // 노선명·정류소명 온디바이스 번역기입니다.
    private let translator = OnDeviceBusTranslator.shared

    // MARK: 화면 상태 프로퍼티

    // 도로를 따라 이어지는 노선 형상 좌표 목록입니다.
    @State private var roadPathPoints: [BusRoutePathPoint] = []
    // 노선 형상 API를 조회 중인지 여부입니다.
    @State private var isLoadingPath: Bool = false
    // 지도 카메라 위치 상태입니다.
    @State private var mapPosition: MapCameraPosition = .automatic
    // 현재 지도 카메라 고도 거리(m)로 정류소·라벨·화살표 밀도를 조절합니다.
    @State private var cameraDistance: Double = 25_000
    // 현재 지도 회전 각도(라디안)로 방향 화살표 각도를 화면 기준으로 보정합니다.
    @State private var cameraHeadingRadians: Double = 0
    // 현재 화면에 보이는 지도 영역으로 방향 화살표 샘플링 범위를 좁힙니다.
    @State private var visibleRegion: MKCoordinateRegion? = nil
    // 현재 화면에 표시할 진행 방향 화살표 목록입니다.
    @State private var directionArrows: [RouteDirectionArrow] = []
    // 지도에서 탭해 선택한 정류소입니다.
    @State private var tappedStop: RouteMapStop? = nil
    // 지도에서 탭해 선택한 실시간 차량입니다.
    @State private var tappedBus: RouteMapBus? = nil
    // 지도 위에 실시간 버스 위치를 함께 표시할지 여부입니다.
    @State private var showLiveBuses: Bool = true
    // 선택한 정류소의 상세 화면으로 이동하기 위한 푸시 상태입니다.
    @State private var pushedStation: StationSearchResult? = nil
    // 수동 새로고침 3초 쿨다운 컨트롤러입니다.
    @State private var refreshCooldown = CooldownRefreshController(cooldownSeconds: 3.0)

    // MARK: 계산 프로퍼티

    // 노선 경로 캐시 키입니다.
    private var routeCacheKey: String {
        "\(sourceRegion.rawValue):\(arrival.busRouteId)"
    }

    // 유효한 위·경도를 가진 모든 경유 정류소 마커 목록입니다. (완전히 겹치는 동일 좌표는 대표 역할 1개로 정리)
    private var mapStops: [RouteMapStop] {
        var result: [RouteMapStop] = []
        for (index, station) in stations.enumerated() {
            guard let coord = validCoordinate(latString: station.gpsY, lngString: station.gpsX) else {
                continue
            }
            let item = RouteMapStop(
                id: station.id,
                station: station,
                index: index,
                coordinate: coord,
                isFirst: index == 0,
                isLast: index == stations.count - 1,
                isTurning: index == turningIndex,
                isSelected: index == selectedIndex
            )
            if let existingIndex = result.firstIndex(where: {
                abs($0.coordinate.latitude - coord.latitude) < 0.00001 &&
                abs($0.coordinate.longitude - coord.longitude) < 0.00001
            }) {
                let existing = result[existingIndex]
                if stopPriority(item) > stopPriority(existing) {
                    result[existingIndex] = item
                }
            } else {
                result.append(item)
            }
        }
        return result
    }

    // 사용자가 진입 전 보고 있던 기준 정류소 마커입니다.
    private var originStop: RouteMapStop? {
        mapStops.first { $0.isSelected }
    }

    // 도로 형상 좌표가 있으면 우선 사용하고, 없으면 경유 정류소 좌표를 순번대로 이은 폴백 경로입니다.
    private var routeCoordinates: [CLLocationCoordinate2D] {
        var coords: [CLLocationCoordinate2D] = []
        for point in roadPathPoints {
            guard let coord = validCoordinate(lat: point.latitude, lng: point.longitude) else { continue }
            if let prev = coords.last,
               abs(prev.latitude - coord.latitude) < 1e-7 &&
               abs(prev.longitude - coord.longitude) < 1e-7 {
                continue
            }
            coords.append(coord)
        }
        if coords.count >= 2 {
            return coords
        }
        var fallback: [CLLocationCoordinate2D] = []
        for station in stations {
            guard let coord = validCoordinate(latString: station.gpsY, lngString: station.gpsX) else { continue }
            if let prev = fallback.last,
               abs(prev.latitude - coord.latitude) < 1e-7 &&
               abs(prev.longitude - coord.longitude) < 1e-7 {
                continue
            }
            fallback.append(coord)
        }
        return fallback
    }

    // 폴리라인 각 꼭짓점까지의 누적 거리(m) 배열입니다.
    private var cumulativeDistances: [Double] {
        let coords = routeCoordinates
        guard !coords.isEmpty else { return [] }
        var totals = [Double](repeating: 0, count: coords.count)
        for idx in 1..<coords.count {
            let step = haversineMeters(
                lat1: coords[idx - 1].latitude,
                lng1: coords[idx - 1].longitude,
                lat2: coords[idx].latitude,
                lng2: coords[idx].longitude
            )
            totals[idx] = totals[idx - 1] + step
        }
        return totals
    }

    // 지도에 표시할 실시간 운행 차량 목록입니다.
    private var mapBuses: [RouteMapBus] {
        guard showLiveBuses else { return [] }
        return busPositions.compactMap { bus in
            let matchedStop = stations.first(where: {
                (!$0.stationId.isEmpty && $0.stationId == bus.stationId) ||
                $0.order == bus.sectionOrder
            })
            let coord = validCoordinate(latString: bus.gpsY, lngString: bus.gpsX)
                ?? matchedStop.flatMap { validCoordinate(latString: $0.gpsY, lngString: $0.gpsX) }
            guard let coord else { return nil }
            let stopName = !bus.stationName.isEmpty
                ? bus.stationName
                : (matchedStop?.stationName ?? "")
            return RouteMapBus(
                id: bus.id,
                bus: bus,
                coordinate: coord,
                stopName: stopName
            )
        }
    }

    // 현재 정류소 핀을 상세 아이콘으로 보여줄지(줌 인 상태) 여부입니다.
    private var showsDetailedStopPins: Bool {
        cameraDistance < 5_000
    }

    // 현재 정류소 이름 라벨을 함께 보여줄지 여부입니다.
    private var showsStopNameLabels: Bool {
        cameraDistance < 1_600
    }

    // MARK: 본문 뷰

    // 노선 전체 폴리라인, 방향 화살표, 모든 경유 정류소, 실시간 버스, 선택 상세 카드 및 제어 버튼을 배치합니다.

    var body: some View {
        ZStack(alignment: .bottom) {
            if routeCoordinates.isEmpty && mapStops.isEmpty && !isLoadingPath {
                colors.background
                    .ignoresSafeArea()

                BusOniEmptyState(
                    systemImage: "map",
                    title: String(localized: "지도에 표시할 노선 좌표가 없습니다.")
                )
            } else {
                Map(position: $mapPosition) {
                    UserAnnotation()

                    if routeCoordinates.count >= 2 {
                        MapPolyline(coordinates: routeCoordinates)
                            .stroke(
                                colors.surface.opacity(0.75),
                                style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round)
                            )

                        MapPolyline(coordinates: routeCoordinates)
                            .stroke(
                                routeColor,
                                style: StrokeStyle(lineWidth: 5.5, lineCap: .round, lineJoin: .round)
                            )
                    }

                    ForEach(directionArrows) { arrow in
                        Annotation("", coordinate: arrow.coordinate, anchor: .center) {
                            RouteDirectionArrowShape()
                                .fill(.white)
                                .frame(width: 9, height: 8)
                                .rotationEffect(.radians(arrow.bearingRadians - cameraHeadingRadians))
                                .allowsHitTesting(false)
                        }
                    }

                    ForEach(mapStops) { stop in
                        let isHighlighted = (tappedStop?.id == stop.id) || (tappedStop == nil && stop.isSelected)
                        let isTerminalOrTurn = stop.isFirst || stop.isLast || stop.isTurning
                        Annotation(stopAnnotationTitle(for: stop, isHighlighted: isHighlighted), coordinate: stop.coordinate, anchor: .center) {
                            Button {
                                selectStop(stop)
                            } label: {
                                stopMarkerView(
                                    stop: stop,
                                    isHighlighted: isHighlighted,
                                    isTerminalOrTurn: isTerminalOrTurn
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(translator.displayStationName(stop.station.stationName))
                        }
                    }

                    ForEach(mapBuses) { item in
                        Annotation("", coordinate: item.coordinate, anchor: .center) {
                            Button {
                                selectBus(item)
                            } label: {
                                busMarkerView(item: item)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(
                                item.bus.plateNumber.isEmpty
                                    ? String(localized: "실시간 버스")
                                    : item.bus.plateNumber
                            )
                        }
                    }
                }
                .mapStyle(.standard(elevation: .flat))
                .ignoresSafeArea(edges: isEmbeddedInSplit ? [.bottom, .trailing] : .all)
                .onTapGesture {
                    tappedStop = nil
                    tappedBus = nil
                }
                .onMapCameraChange(frequency: .onEnd) { context in
                    cameraDistance = context.camera.distance
                    cameraHeadingRadians = context.camera.heading * .pi / 180.0
                    visibleRegion = context.region
                    rebuildDirectionArrows()
                }
            }

            // 경로 조회 중 안내 배지와 우측 하단 지도 제어 버튼, 선택된 정류소/차량 상세 카드를 배치합니다.
            VStack(spacing: 10) {
                if isLoadingPath {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(routeColor)
                        Text("노선 경로 불러오는 중...")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect(.regular, in: Capsule())
                    .padding(.top, 8)
                }

                Spacer()

                HStack {
                    Spacer()
                    routeMapControlButtons
                }
                .padding(.trailing, 16)

                if let stop = tappedStop {
                    selectedStopCard(stop)
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let selectedBus = tappedBus {
                    selectedBusCard(selectedBus)
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.bottom, 12)
        }
        .animation(.easeInOut(duration: 0.2), value: tappedStop?.id)
        .animation(.easeInOut(duration: 0.2), value: tappedBus?.id)
        .modifier(
            RouteMapStandaloneNavigationModifier(
                isEmbeddedInSplit: isEmbeddedInSplit,
                title: translator.displayRouteName(arrival.busNumber),
                isRefreshingPositions: isRefreshingPositions,
                isCooldown: refreshCooldown.isCooldown,
                onRefresh: {
                    refreshCooldown.trigger {
                        refreshCooldown.startCooldown()
                        Task {
                            await onRefreshPositions()
                        }
                    }
                }
            )
        )
        .busAutoRefresh(isRefreshing: isRefreshingPositions, enabled: !isEmbeddedInSplit) {
            Task {
                await onRefreshPositions()
            }
        }
        .task(id: routeCacheKey) {
            if let cached = RouteDetailCache.shared.routePaths[routeCacheKey], !cached.isEmpty {
                roadPathPoints = cached
            }
            fitRouteCamera(animated: false)
            rebuildDirectionArrows()
            await loadRoutePath()
        }
        .navigationDestination(item: $pushedStation) { station in
            ListDetailView(station: station, showsHeaderMap: true)
        }
        // 탭 재선택 시 지도에서 선택한 정류소·차량 카드와 하위 정류소 상세 푸시 상태를 초기화합니다.
        .onChange(of: TabNavigationManager.shared.resetEventCounter) { _, _ in
            let expectedTab = tabIndex ?? TabNavigationManager.shared.selectedTabIndex
            guard TabNavigationManager.shared.resetEventTab == expectedTab else { return }
            pushedStation = nil
            tappedStop = nil
            tappedBus = nil
        }
    }

    // MARK: 마커 및 선택 카드 빌더

    private var routeMapControlButtons: some View {
        VStack(spacing: 10) {
            if !busPositions.isEmpty {
                Button {
                    showLiveBuses.toggle()
                    if !showLiveBuses {
                        tappedBus = nil
                    }
                } label: {
                    Image(systemName: "bus.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(showLiveBuses ? routeColor : colors.onSurfaceVariant)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("실시간 버스 표시")
            }

            if let originStop {
                Button {
                    focusStop(originStop, animated: true)
                } label: {
                    Image(systemName: "scope")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(colors.primary)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("선택 정류소로 이동")
            }

            Button {
                fitRouteCamera(animated: true)
            } label: {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(colors.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("전체 노선 보기")
        }
    }

    // 경유 정류소 역할과 현재 줌 배율에 맞춰 마커 모양과 크기를 결정합니다.
    @ViewBuilder
    private func stopMarkerView(
        stop: RouteMapStop,
        isHighlighted: Bool,
        isTerminalOrTurn: Bool
    ) -> some View {
        if isHighlighted {
            ZStack {
                Circle()
                    .fill(colors.onSurface.opacity(0.2))
                    .frame(width: 44, height: 44)

                Image(systemName: "bus.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(colors.surface)
                    .frame(width: 30, height: 30)
                    .background(colors.onSurface)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .stroke(colors.surface, lineWidth: 2.5)
                    )
                    .shadow(color: .black.opacity(0.28), radius: 3, y: 1.5)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Circle())
        } else if isTerminalOrTurn || showsDetailedStopPins {
            let size: CGFloat = isTerminalOrTurn ? 27 : 22
            let iconSize: CGFloat = isTerminalOrTurn ? 12 : 10
            Image(systemName: "bus.fill")
                .font(.system(size: iconSize, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(routeColor)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .stroke(colors.surface, lineWidth: 2)
                )
                .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                .frame(minWidth: 34, minHeight: 34)
                .contentShape(Circle())
        } else {
            Circle()
                .fill(colors.surface)
                .frame(width: 10, height: 10)
                .overlay(
                    Circle()
                        .stroke(routeColor, lineWidth: 2.5)
                )
                .frame(minWidth: 26, minHeight: 26)
                .contentShape(Circle())
        }
    }

    // 지도 위 실시간 운행 버스를 차량 번호와 함께 표시하는 마커 뷰입니다.
    @ViewBuilder
    private func busMarkerView(item: RouteMapBus) -> some View {
        let shortPlate = vehicleBadgePlate(
            plateNumber: item.bus.plateNumber,
            displayType: arrival.displayType,
            routeType: arrival.routeType,
            busNumber: arrival.busNumber
        )
        let isBusSelected = tappedBus?.id == item.id

        if cameraDistance < 12_000 && !shortPlate.isEmpty {
            HStack(spacing: 3) {
                Image(systemName: "bus.fill")
                    .font(.system(size: 10, weight: .bold))
                Text(shortPlate)
                    .font(.caption2.weight(.bold))
            }
            .foregroundStyle(isBusSelected ? colors.surface : routeColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(isBusSelected ? routeColor : colors.surface, in: Capsule())
            .overlay(
                Capsule()
                    .stroke(isBusSelected ? colors.surface : routeColor, lineWidth: 1.8)
            )
            .shadow(color: .black.opacity(0.22), radius: 3, y: 1.5)
        } else {
            Image(systemName: "bus.fill")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(isBusSelected ? colors.surface : routeColor)
                .frame(width: 22, height: 22)
                .background(isBusSelected ? routeColor : colors.surface)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .stroke(isBusSelected ? colors.surface : routeColor, lineWidth: 2)
                )
                .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
        }
    }

    // 정류소를 탭했을 때 하단에 띄우는 정류소 요약·상세 이동 카드입니다.
    private func selectedStopCard(_ stop: RouteMapStop) -> some View {
        let busesHere = busPositions.filter { pos in
            let sameStop = !pos.stationId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && pos.stationId == stop.station.stationId
            return pos.sectionOrder == stop.station.order || sameStop
        }
        let roleText: String = {
            if stop.isFirst { return String(localized: "기점") }
            if stop.isTurning { return String(localized: "회차") }
            if stop.isLast { return String(localized: "종점") }
            return String(localized: "경유 정류소")
        }()
        let metaItems = [
            roleText,
            String(localized: "\(stop.station.order)번째"),
            stop.station.direction.isEmpty ? nil : translator.displayDirection(stop.station.direction),
            (stop.station.arsId.isEmpty || stop.station.arsId == "0") ? nil : "ARS \(stop.station.arsId)"
        ].compactMap { $0 }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(metaItems.joined(separator: " · "))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(routeColor)

                    Text(translator.displayStationName(stop.station.stationName))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(colors.onSurface)

                    if !stop.station.timeRangeText.isEmpty {
                        Text(stop.station.timeRangeText)
                            .font(.caption)
                            .foregroundStyle(colors.onSurfaceVariant)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    tappedStop = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(colors.onSurfaceVariant)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("닫기")
            }

            if !busesHere.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(busesHere) { bus in
                            let plate = vehicleBadgePlate(
                                plateNumber: bus.plateNumber,
                                displayType: arrival.displayType,
                                routeType: arrival.routeType,
                                busNumber: arrival.busNumber
                            )
                            Text(plate.isEmpty ? String(localized: "운행 중") : plate)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(routeColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(routeColor.opacity(0.14), in: Capsule())
                        }
                    }
                }
            }

            Button {
                let station = StationSearchResult(
                    stationId: stop.station.stationId,
                    arsId: stop.station.arsId,
                    stationName: stop.station.stationName,
                    distance: "",
                    region: arrival.region,
                    gpsX: stop.station.gpsX,
                    gpsY: stop.station.gpsY,
                    cityCode: arrival.cityCode,
                    apiSource: arrival.apiSource
                )
                if let onStationSelected {
                    onStationSelected(station)
                } else {
                    pushedStation = station
                }
            } label: {
                Text("정류소 상세 보기")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(routeColor)
        }
        .padding(14)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: AppLayoutMetrics.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppLayoutMetrics.cardCornerRadius, style: .continuous)
                .stroke(colors.outlineVariant.opacity(0.5), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }

    // 실시간 차량 마커를 탭했을 때 하단에 띄우는 차량 요약 카드입니다.
    private func selectedBusCard(_ item: RouteMapBus) -> some View {
        let plate = item.bus.plateNumber.isEmpty
            ? String(localized: "차량 번호 미확인")
            : item.bus.plateNumber
        let congestionInfo = congestionDisplayInfo(
            congestion: busPositionCongestionValue(
                bus: item.bus,
                displayType: arrival.displayType,
                region: arrival.colorRegion
            ),
            busNumber: arrival.busNumber,
            routeType: arrival.routeType,
            displayType: arrival.displayType,
            region: arrival.colorRegion,
            busRouteId: arrival.busRouteId
        )

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(plate)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(colors.onSurface)

                    if let label = vehicleTypeLabel(
                        type: item.bus.busType,
                        displayType: arrival.displayType,
                        routeType: arrival.routeType,
                        busNumber: arrival.busNumber,
                        region: arrival.region,
                        apiSource: arrival.apiSource
                    ) {
                        BusAttributeTag(text: localizedVehicleTypeLabel(label), accentColor: routeColor)
                    }
                    if item.bus.isLastBus {
                        BusAttributeTag(text: String(localized: "막차"), accentColor: routeColor)
                    }
                    if let congestionInfo {
                        BusAttributeTag(text: congestionInfo.text, accentColor: congestionInfo.color)
                    }
                }

                if !item.stopName.isEmpty {
                    Text(translator.displayStationName(item.stopName))
                        .font(.subheadline)
                        .foregroundStyle(colors.onSurfaceVariant)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                tappedBus = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(colors.onSurfaceVariant)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("닫기")
        }
        .padding(14)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: AppLayoutMetrics.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppLayoutMetrics.cardCornerRadius, style: .continuous)
                .stroke(colors.outlineVariant.opacity(0.5), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }

    // MARK: 지도 데이터 로드 · 화살표 · 카메라 헬퍼

    // 서울·경기 API에서 노선의 도로 기반 형상 좌표를 비동기로 불러와 상태와 캐시에 반영합니다.
    private func loadRoutePath() async {
        guard roadPathPoints.isEmpty else { return }
        let routeId = arrival.busRouteId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !routeId.isEmpty else { return }

        isLoadingPath = true
        defer { isLoadingPath = false }

        let loaded: [BusRoutePathPoint]
        switch sourceRegion {
        case .SEOUL:
            loaded = await SeoulBusService.shared.fetchRoutePath(routeId: routeId)
        case .GYEONGGI:
            loaded = (try? await GyeonggiBusService.shared.fetchRoutePath(routeId: routeId)) ?? []
        case .INCHEON:
            loaded = []
        }
        guard !Task.isCancelled else { return }

        if !loaded.isEmpty {
            roadPathPoints = loaded
            RouteDetailCache.shared.routePaths[routeCacheKey] = loaded
            fitRouteCamera(animated: false)
            rebuildDirectionArrows()
        }
    }

    // 현재 줌 배율과 정류소 역할에 따라 마커 아래 표시할 어노테이션 제목을 결정합니다.
    private func stopAnnotationTitle(for stop: RouteMapStop, isHighlighted: Bool) -> String {
        let name = translator.displayStationName(stop.station.stationName)
        if isHighlighted {
            return name
        }
        if stop.isFirst {
            return String(localized: "기점 \(name)")
        }
        if showsStopNameLabels || stop.isLast || stop.isTurning {
            return name
        }
        return ""
    }

    // 정류소 마커를 탭했을 때 선택 상태를 갱신하고 해당 정류소 쪽으로 부드럽게 이동합니다.
    private func selectStop(_ stop: RouteMapStop) {
        tappedBus = nil
        tappedStop = stop
        focusStop(stop, animated: true, targetDistance: min(cameraDistance, 1_500))
    }

    // 실시간 차량 마커를 탭했을 때 선택 상태를 갱신합니다.
    private func selectBus(_ item: RouteMapBus) {
        tappedStop = nil
        tappedBus = item
    }

    // 지정한 정류소 좌표 중심으로 지도 카메라를 이동합니다.
    private func focusStop(_ stop: RouteMapStop, animated: Bool, targetDistance: Double = 900) {
        let camera = MapCamera(
            centerCoordinate: stop.coordinate,
            distance: max(450, targetDistance),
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

    // 전체 노선 경로와 모든 경유 정류소가 화면 한눈에 들어오도록 카메라 영역을 맞춥니다.
    private func fitRouteCamera(animated: Bool) {
        let allCoords = routeCoordinates + mapStops.map(\.coordinate)
        guard !allCoords.isEmpty else { return }

        var rect = MKMapRect.null
        for coord in allCoords {
            let point = MKMapPoint(coord)
            let pointRect = MKMapRect(x: point.x, y: point.y, width: 1, height: 1)
            rect = rect.union(pointRect)
        }
        guard !rect.isNull else { return }

        let minSpan = 2_400.0
        let width = max(rect.size.width, minSpan)
        let height = max(rect.size.height, minSpan)
        let dx = width * 0.14
        let dy = height * 0.18
        let padded = MKMapRect(
            x: rect.midX - width * 0.5 - dx,
            y: rect.midY - height * 0.5 - dy,
            width: width + dx * 2,
            height: height + dy * 2
        )

        var minLat = 90.0
        var maxLat = -90.0
        var minLng = 180.0
        var maxLng = -180.0
        for coord in allCoords {
            minLat = min(minLat, coord.latitude)
            maxLat = max(maxLat, coord.latitude)
            minLng = min(minLng, coord.longitude)
            maxLng = max(maxLng, coord.longitude)
        }
        let spanMeters = haversineMeters(lat1: minLat, lng1: minLng, lat2: maxLat, lng2: maxLng)
        cameraDistance = max(1_200, spanMeters * 1.35)
        visibleRegion = MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: (minLat + maxLat) * 0.5,
                longitude: (minLng + maxLng) * 0.5
            ),
            span: MKCoordinateSpan(
                latitudeDelta: max(0.006, (maxLat - minLat) * 1.35),
                longitudeDelta: max(0.006, (maxLng - minLng) * 1.35)
            )
        )

        if animated {
            withAnimation(.easeInOut(duration: 0.3)) {
                mapPosition = .rect(padded)
            }
        } else {
            mapPosition = .rect(padded)
        }
    }

    // 현재 카메라 확대 수준과 보이는 영역에 맞춰 폴리라인 위 진행 방향 화살표를 적정 간격으로 배치합니다.
    private func rebuildDirectionArrows() {
        let coords = routeCoordinates
        let dists = cumulativeDistances
        guard coords.count >= 2, dists.count == coords.count, let totalMeters = dists.last, totalMeters > 120 else {
            directionArrows = []
            return
        }

        let spacing = max(170.0, min(3_000.0, cameraDistance * 0.11))
        let maxCount = 34
        var arrows: [RouteDirectionArrow] = []
        var segIdx = 0
        var target = spacing * 0.55

        while target < totalMeters - spacing * 0.25 && arrows.count < maxCount {
            while segIdx + 1 < dists.count && dists[segIdx + 1] < target {
                segIdx += 1
            }
            guard segIdx + 1 < coords.count else { break }

            let segStartDist = dists[segIdx]
            let segEndDist = dists[segIdx + 1]
            let segLen = segEndDist - segStartDist
            guard segLen > 0.5 else {
                target += spacing
                continue
            }

            let t = (target - segStartDist) / segLen
            let p1 = coords[segIdx]
            let p2 = coords[segIdx + 1]
            let sampleCoord = CLLocationCoordinate2D(
                latitude: p1.latitude + (p2.latitude - p1.latitude) * t,
                longitude: p1.longitude + (p2.longitude - p1.longitude) * t
            )

            if isCoordinateInPaddedVisibleRegion(sampleCoord) {
                let backTarget = max(0.0, target - 18.0)
                let forwardTarget = min(totalMeters, target + 18.0)
                let backCoord = coordinate(atDistance: backTarget, coords: coords, dists: dists)
                let forwardCoord = coordinate(atDistance: forwardTarget, coords: coords, dists: dists)
                let bearing = bearingRadians(from: backCoord, to: forwardCoord)

                arrows.append(RouteDirectionArrow(
                    id: arrows.count,
                    coordinate: sampleCoord,
                    bearingRadians: bearing
                ))
            }

            target += spacing
        }

        directionArrows = arrows
    }

    // 누적 거리 배열에서 특정 거리(m) 위치의 보간 좌표를 구합니다.
    private func coordinate(
        atDistance target: Double,
        coords: [CLLocationCoordinate2D],
        dists: [Double]
    ) -> CLLocationCoordinate2D {
        if target <= 0 { return coords[0] }
        if let last = dists.last, target >= last { return coords[coords.count - 1] }
        var low = 0
        var high = dists.count - 1
        while low + 1 < high {
            let mid = (low + high) / 2
            if dists[mid] <= target {
                low = mid
            } else {
                high = mid
            }
        }
        let segLen = max(0.001, dists[high] - dists[low])
        let t = (target - dists[low]) / segLen
        let a = coords[low]
        let b = coords[high]
        return CLLocationCoordinate2D(
            latitude: a.latitude + (b.latitude - a.latitude) * t,
            longitude: a.longitude + (b.longitude - a.longitude) * t
        )
    }

    // 두 좌표 사이의 진북 기준 시계 방향 방위각(라디안)을 계산합니다.
    private func bearingRadians(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let midLatRad = ((a.latitude + b.latitude) * 0.5) * .pi / 180.0
        let dx = (b.longitude - a.longitude) * cos(midLatRad)
        let dy = b.latitude - a.latitude
        return atan2(dx, dy)
    }

    // 화살표 좌표가 현재 보이는 지도 영역(여유 배율 1.35배 포함) 안에 있는지 판별합니다.
    private func isCoordinateInPaddedVisibleRegion(_ coord: CLLocationCoordinate2D) -> Bool {
        guard let region = visibleRegion else { return true }
        let latHalf = region.span.latitudeDelta * 0.68
        let lngHalf = region.span.longitudeDelta * 0.68
        return abs(coord.latitude - region.center.latitude) <= latHalf &&
               abs(coord.longitude - region.center.longitude) <= lngHalf
    }

    // 동일 좌표에 정류소가 겹칠 때 우선 노출할 역할 우선순위를 계산합니다.
    private func stopPriority(_ stop: RouteMapStop) -> Int {
        if stop.isSelected { return 4 }
        if stop.isTurning { return 3 }
        if stop.isFirst { return 2 }
        if stop.isLast { return 1 }
        return 0
    }

    // 문자열 위·경도 값이 유효한 대한민국/WGS84 좌표인지 검사해 CLLocationCoordinate2D로 변환합니다.
    private func validCoordinate(latString: String, lngString: String) -> CLLocationCoordinate2D? {
        guard let lat = Double(latString.trimmingCharacters(in: .whitespacesAndNewlines)),
              let lng = Double(lngString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return nil
        }
        return validCoordinate(lat: lat, lng: lng)
    }

    // Double 위·경도 값이 0이 아닌 유효 WGS84 범위인지 검사합니다.
    private func validCoordinate(lat: Double, lng: Double) -> CLLocationCoordinate2D? {
        guard lat != 0.0, lng != 0.0,
              (-90.0...90.0).contains(lat),
              (-180.0...180.0).contains(lng) else {
            return nil
        }
        let coord = CLLocationCoordinate2D(latitude: lat, longitude: lng)
        return CLLocationCoordinate2DIsValid(coord) ? coord : nil
    }
}

// 단독 푸시된 노선 지도에서만 내비게이션 타이틀·새로고침 툴바를 표시하고, 넓은 화면 분할 삽입 시에는 상위 노선 화면의 바를 유지합니다.
private struct RouteMapStandaloneNavigationModifier: ViewModifier {
    let isEmbeddedInSplit: Bool
    let title: String
    let isRefreshingPositions: Bool
    let isCooldown: Bool
    let onRefresh: () -> Void

    func body(content: Content) -> some View {
        if isEmbeddedInSplit {
            content
        } else {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: onRefresh) {
                            Label {
                                Text("정보 갱신")
                            } icon: {
                                Image(systemName: "arrow.clockwise")
                                    .symbolEffect(.rotate, options: .repeating, isActive: isRefreshingPositions)
                            }
                        }
                        .disabled(isCooldown || isRefreshingPositions)
                    }
                }
        }
    }
}

// MARK: - 안전 인덱스 접근

// 배열 범위를 벗어난 인덱스로 접근해도 앱이 강제 종료되지 않고 nil을 반환하도록 확장한 서브스크립트입니다.
private extension Array {
    // 인덱스가 유효 범위(indices) 안에 있을 때만 요소를 꺼내고, 벗어나면 nil을 반환합니다.
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
