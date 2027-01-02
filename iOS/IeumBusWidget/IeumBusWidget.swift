import ActivityKit
import AppIntents
import Foundation
import SwiftUI
import WidgetKit

// MARK: - 위젯 익스텐션 진입점 번들

// 홈 화면, 잠금 화면 도착 위젯 및 하차알림 Live Activity를 시스템에 등록하는 진입점 번들입니다.
@main
struct IeumBusWidgetBundle: WidgetBundle {
    // 시스템 위젯 갤러리와 Live Activity에 노출할 위젯들을 묶어 반환합니다.
    var body: some Widget {
        // 홈 화면 중간 크기(Medium) 실시간 도착 위젯입니다.
        IeumBusWidget()
        // 잠금 화면(원형/직사각형) 전용 실시간 도착 위젯입니다.
        IeumBusLockScreenWidget()
        // 다이나믹 아일랜드 및 잠금 화면 하차알림 Live Activity입니다.
        ArrivalAlarmLiveActivity()
    }
}

// MARK: - 위젯 타임라인 엔트리 및 공급자

// 위젯 한 프레임을 그리는 데 필요한 정류소 스냅샷 및 선택 노선 상태 모델입니다.
struct BusWidgetEntry: TimelineEntry {
    // 위젯 타임라인에서 이 엔트리가 화면에 표시될 기준 시각입니다.
    let date: Date
    // 사용자가 위젯 편집 화면에서 직접 고른 정류소 설정 엔티티입니다.
    let configuredStop: WidgetStopEntity?
    // App Group 공유 저장소에서 읽어온 정류소의 최신 도착 스냅샷입니다.
    let snapshot: WidgetStationSnapshot?
    // 스냅샷이 없을 때 정류소 이름·ARS ID 등을 대신 채우기 위한 즐겨찾기 정류소 옵션입니다.
    let fallbackOption: WidgetFavoriteStopOption?
    // 위젯에 표시할 단일 선택 노선 정보입니다.
    let selectedRouteOption: WidgetFavoriteRouteOption?

    // 위젯 갤러리 미리보기 및 초기 플레이스홀더 표시용 샘플 엔트리를 생성합니다.
    static func placeholder(configuredStop: WidgetStopEntity? = nil) -> BusWidgetEntry {
        let now = Date()
        let groupKey = "서울|101000001"
        // 미리보기 화면에 보여줄 가상의 402번 간선버스 도착 정보입니다.
        let sampleItems = [
            WidgetRouteArrivalItem(
                routeKey: makeWidgetRouteKey(
                    groupKey: groupKey,
                    region: "서울",
                    stationId: "101000001",
                    routeId: "100100063",
                    busNumber: "402",
                    nextStationName: "숭례문"
                ),
                region: "서울",
                stationId: "101000001",
                routeId: "100100063",
                busNumber: "402",
                busType: "간선버스",
                destination: "광화문",
                nextStationName: "숭례문",
                arrmsg1: "3분후[2번째 전]",
                arrmsg2: "12분후[8번째 전]",
                congestion1: "보통",
                congestion2: "여유",
                vehicleType1: "저상",
                vehicleType2: "",
                firstRemainingSeconds: 180,
                updatedAt: now
            )
        ]

        // 샘플 도착 항목을 노선 선택 옵션 형태로 변환합니다.
        let sampleRoutes = sampleItems.map { item in
            WidgetFavoriteRouteOption(
                routeKey: item.routeKey,
                groupKey: groupKey,
                region: item.region,
                stationId: item.stationId,
                routeId: item.routeId,
                busNumber: item.busNumber,
                busType: item.busType,
                destination: item.destination,
                nextStationName: item.nextStationName,
                updatedAt: now
            )
        }

        // 샘플 정류소(서울역버스환승센터) 스냅샷을 구성합니다.
        let sampleSnapshot = WidgetStationSnapshot(
            groupKey: groupKey,
            stationName: "서울역버스환승센터",
            arsId: "02001",
            regionLabel: "서울",
            items: sampleItems,
            updatedAt: now
        )

        return BusWidgetEntry(
            date: now,
            configuredStop: configuredStop,
            snapshot: sampleSnapshot,
            fallbackOption: nil,
            selectedRouteOption: sampleRoutes.first
        )
    }
}

// 홈 화면 위젯과 잠금 화면 위젯의 서로 다른 노선 엔티티를 공통 형식으로 변환해 담는 내부 구조체입니다.
private struct ConfiguredRouteSelection {
    // 선택된 노선의 고유 식별자(`routeKey`)입니다.
    let id: String
    // 노선이 속한 정류소 그룹 키입니다.
    let groupKey: String
    // 버스 노선 번호입니다.
    let busNumber: String
    // 버스 노선 유형입니다.
    let busType: String
    // 종점 이름입니다.
    let destination: String
    // 다음 정류소 이름입니다.
    let nextStationName: String
}

// 위젯의 스냅샷(미리보기)과 타임라인(주기적 갱신) 생성을 공통 처리하는 헬퍼 열거형입니다.
private enum BusWidgetTimelineHelper {
    // 위젯 갤러리 미리보기나 즉시 스냅샷 요청 시 표시할 단일 엔트리를 반환합니다.
    static func snapshot(
        stop: WidgetStopEntity?,
        route: ConfiguredRouteSelection?,
        isPreview: Bool
    ) async -> BusWidgetEntry {
        let entry = loadEntry(stop: stop, route: route)
        // 위젯 갤러리 미리보기(`isPreview`)인데 저장된 데이터가 전혀 없으면 샘플 플레이스홀더를 대신 보여줍니다.
        if isPreview && entry.snapshot == nil && entry.fallbackOption == nil && entry.selectedRouteOption == nil {
            return BusWidgetEntry.placeholder(configuredStop: stop)
        }
        return entry
    }

    // 위젯의 실시간 도착 정보를 필요 시 새로고침하고 다음 갱신 시점(5분 뒤)을 예약한 타임라인을 반환합니다.
    static func timeline(
        stop: WidgetStopEntity?,
        route: ConfiguredRouteSelection?
    ) async -> Timeline<BusWidgetEntry> {
        let requestedStopKey = stop?.id.trimmingCharacters(in: .whitespacesAndNewlines)
        // 마지막 갱신으로부터 일정 시간이 지났다면 위젯에서 직접 실시간 도착 API를 조회합니다.
        await WidgetLiveArrivalRefresher.refreshIfNeeded(groupKey: requestedStopKey)
        let entry = loadEntry(stop: stop, route: route)
        // 시스템 갱신 주기(300초 = 5분)마다 타임라인을 다시 불러오도록 스케줄링합니다.
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 5, to: Date()) ?? Date().addingTimeInterval(300)
        return Timeline(entries: [entry], policy: .after(nextRefresh))
    }

    // 선택된 정류소·노선 파라미터와 App Group 스냅샷을 매칭하여 엔트리를 조립합니다.
    private static func loadEntry(
        stop: WidgetStopEntity?,
        route: ConfiguredRouteSelection?
    ) -> BusWidgetEntry {
        let requestedStopKey = stop?.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshot = WidgetSharedStore.snapshot(for: requestedStopKey)
        // 요청된 정류소 키 → 조회된 스냅샷 키 → 기본 정류소 키 순으로 유효한 정류소 키를 확정합니다.
        let effectiveKey = (requestedStopKey?.isEmpty == false ? requestedStopKey : nil)
            ?? snapshot?.groupKey
            ?? WidgetSharedStore.defaultStopGroupKey()
        let fallbackOption = WidgetSharedStore.favoriteOption(for: effectiveKey)
        let resolvedKey = snapshot?.groupKey ?? fallbackOption?.groupKey ?? effectiveKey

        // 해당 정류소에 속한 즐겨찾기 노선 목록을 불러옵니다.
        var routeOptions = WidgetSharedStore.favoriteRoutes(for: resolvedKey)
        // 노선 선택지 목록이 비어 있더라도 스냅샷 안에 노선 항목이 남아 있다면 이를 선택지 목록으로 복원합니다.
        if routeOptions.isEmpty, let snapshot, !snapshot.items.isEmpty {
            routeOptions = snapshot.items.map { item in
                let routeKey = item.routeKey.isEmpty
                    ? makeWidgetRouteKey(
                        groupKey: snapshot.groupKey,
                        region: item.region,
                        stationId: item.stationId,
                        routeId: item.routeId,
                        busNumber: item.busNumber,
                        nextStationName: item.nextStationName
                    )
                    : item.routeKey
                return WidgetFavoriteRouteOption(
                    routeKey: routeKey,
                    groupKey: snapshot.groupKey,
                    region: item.region,
                    stationId: item.stationId,
                    routeId: item.routeId,
                    busNumber: item.busNumber,
                    busType: item.busType,
                    destination: item.destination,
                    nextStationName: item.nextStationName,
                    updatedAt: item.updatedAt
                )
            }
        }

        // 사용자가 고른 노선이 현재 정류소에 속해 있으면 그 노선을 선택하고, 아니면 첫 번째 노선을 기본 선택합니다.
        let selectedRouteOption: WidgetFavoriteRouteOption?
        if let route,
           let resolvedKey,
           route.groupKey == resolvedKey {
            selectedRouteOption = routeOptions.first(where: { $0.routeKey == route.id })
                ?? WidgetFavoriteRouteOption(
                    routeKey: route.id,
                    groupKey: route.groupKey,
                    region: "",
                    stationId: "",
                    routeId: "",
                    busNumber: route.busNumber,
                    busType: route.busType,
                    destination: route.destination,
                    nextStationName: route.nextStationName,
                    updatedAt: Date()
                )
        } else {
            selectedRouteOption = routeOptions.first
        }

        return BusWidgetEntry(
            date: Date(),
            configuredStop: stop,
            snapshot: snapshot,
            fallbackOption: fallbackOption,
            selectedRouteOption: selectedRouteOption
        )
    }
}

// App Group 공유 저장소에서 홈 화면 위젯 설정(정류소·노선)에 맞는 최신 스냅샷을 읽어 타임라인을 생성합니다.
struct BusWidgetProvider: AppIntentTimelineProvider {
    // 위젯 데이터가 로드되기 전에 시스템이 보여줄 플레이스홀더를 반환합니다.
    func placeholder(in context: Context) -> BusWidgetEntry {
        BusWidgetEntry.placeholder()
    }

    // 위젯 추가 갤러리나 일시적 미리보기에 사용할 스냅샷 엔트리를 비동기로 생성합니다.
    func snapshot(for configuration: SelectBusStopIntent, in context: Context) async -> BusWidgetEntry {
        await BusWidgetTimelineHelper.snapshot(
            stop: configuration.stop,
            route: configuration.route.map {
                ConfiguredRouteSelection(
                    id: $0.id,
                    groupKey: $0.groupKey,
                    busNumber: $0.busNumber,
                    busType: $0.busType,
                    destination: $0.destination,
                    nextStationName: $0.nextStationName
                )
            },
            isPreview: context.isPreview
        )
    }

    // 홈 화면 위젯이 주기적으로 표시할 타임라인을 비동기로 생성합니다.
    func timeline(for configuration: SelectBusStopIntent, in context: Context) async -> Timeline<BusWidgetEntry> {
        await BusWidgetTimelineHelper.timeline(
            stop: configuration.stop,
            route: configuration.route.map {
                ConfiguredRouteSelection(
                    id: $0.id,
                    groupKey: $0.groupKey,
                    busNumber: $0.busNumber,
                    busType: $0.busType,
                    destination: $0.destination,
                    nextStationName: $0.nextStationName
                )
            }
        )
    }
}

// 잠금 화면 위젯 설정(정류소·노선·안내 항목)에 맞는 최신 스냅샷 타임라인을 생성합니다.
struct LockScreenBusWidgetProvider: AppIntentTimelineProvider {
    // 잠금 화면 위젯의 기본 플레이스홀더를 반환합니다.
    func placeholder(in context: Context) -> BusWidgetEntry {
        BusWidgetEntry.placeholder()
    }

    // 잠금 화면 위젯 미리보기용 스냅샷 엔트리를 비동기로 생성합니다.
    func snapshot(for configuration: SelectLockScreenBusStopIntent, in context: Context) async -> BusWidgetEntry {
        await BusWidgetTimelineHelper.snapshot(
            stop: configuration.stop,
            route: configuration.route.map {
                ConfiguredRouteSelection(
                    id: $0.id,
                    groupKey: $0.groupKey,
                    busNumber: $0.busNumber,
                    busType: $0.busType,
                    destination: $0.destination,
                    nextStationName: $0.nextStationName
                )
            },
            isPreview: context.isPreview
        )
    }

    // 잠금 화면 위젯의 주기적 갱신 타임라인을 비동기로 생성합니다.
    func timeline(for configuration: SelectLockScreenBusStopIntent, in context: Context) async -> Timeline<BusWidgetEntry> {
        await BusWidgetTimelineHelper.timeline(
            stop: configuration.stop,
            route: configuration.route.map {
                ConfiguredRouteSelection(
                    id: $0.id,
                    groupKey: $0.groupKey,
                    busNumber: $0.busNumber,
                    busType: $0.busType,
                    destination: $0.destination,
                    nextStationName: $0.nextStationName
                )
            }
        )
    }
}

// MARK: - 홈 화면 위젯 엔트리 뷰

// 위젯 크기(잠금 화면 원형/직사각형, 홈 화면 중간 크기)에 맞춰 선택한 노선의 도착 정보를 렌더링하는 메인 뷰입니다.
struct IeumBusWidgetEntryView: View {
    // MARK: 입력 엔트리 및 환경 변수

    // 타임라인 공급자가 전달한 현재 프레임의 데이터 엔트리입니다.
    var entry: BusWidgetEntry

    // 기기의 라이트/다크 모드 설정을 읽어옵니다.
    @Environment(\.colorScheme) private var systemColorScheme
    // 위젯이 풀컬러로 그려지는지, 틴티드/강조(단색) 모드로 그려지는지 확인합니다.
    @Environment(\.widgetRenderingMode) private var widgetRenderingMode
    // 현재 위젯의 크기 패밀리(원형, 직사각형, 중간 크기 등)를 읽어옵니다.
    @Environment(\.widgetFamily) private var widgetFamily

    // 위젯 카드와 글자색에 사용하는 적응형 색상 팔레트입니다.
    private let palette = WidgetThemePalette()

    // MARK: 파생 표시 데이터 계산 프로퍼티

    // 현재 시스템이 다크 모드인지 여부를 반환합니다.
    private var isDark: Bool {
        systemColorScheme == .dark
    }

    // 위젯이 원래 색상을 그대로 표현할 수 있는 풀컬러 모드인지 반환합니다.
    private var isFullColor: Bool {
        widgetRenderingMode == .fullColor
    }

    // 스냅샷, 대체 정류소 옵션, 사용자 설정 순으로 유효한 정류소 그룹 키를 찾아 반환합니다.
    private var resolvedGroupKey: String? {
        if let key = entry.snapshot?.groupKey, !key.isEmpty { return key }
        if let key = entry.fallbackOption?.groupKey, !key.isEmpty { return key }
        if let key = entry.configuredStop?.id, !key.isEmpty { return key }
        return nil
    }

    // 화면 상단에 표시할 정류소 이름을 우선순위에 따라 찾아 반환합니다.
    private var stationName: String {
        if let name = entry.snapshot?.stationName, !name.isEmpty { return name }
        if let name = entry.fallbackOption?.stationName, !name.isEmpty { return name }
        if let name = entry.configuredStop?.stationName, !name.isEmpty { return name }
        return ""
    }

    // 정류소 번호(ARS ID)를 찾아 불필요한 "0" 또는 "00000" 값은 빈 문자열로 걸러내 반환합니다.
    private var arsId: String {
        let raw: String
        if let ars = entry.snapshot?.arsId, !ars.isEmpty {
            raw = ars
        } else if let ars = entry.fallbackOption?.arsId, !ars.isEmpty {
            raw = ars
        } else if let ars = entry.configuredStop?.arsId, !ars.isEmpty {
            raw = ars
        } else {
            raw = ""
        }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned == "0" || cleaned == "00000") ? "" : cleaned
    }

    // 위젯에 표시할 선택 노선의 도착 항목을 찾습니다. (routeKey 완전 일치 우선, 차선으로 노선ID·방면 매칭)
    private var resolvedSingleRouteItem: WidgetRouteArrivalItem? {
        // 선택된 노선이 없으면 스냅샷의 첫 번째 노선을 기본으로 보여줍니다.
        guard let selected = entry.selectedRouteOption else {
            return entry.snapshot?.items.first
        }

        // 스냅샷의 도착 목록 안에서 선택된 노선과 가장 정확히 일치하는 항목을 순서대로 찾습니다.
        if let items = entry.snapshot?.items {
            // 1순위: 고유 routeKey가 정확히 일치하는 경우
            if let exact = items.first(where: { !$0.routeKey.isEmpty && $0.routeKey == selected.routeKey }) {
                return exact
            }
            // 2순위: 노선 ID와 버스 번호가 같고 다음 정류소 방면도 호환되는 경우
            if let byDirection = items.first(where: {
                $0.routeId == selected.routeId &&
                $0.busNumber == selected.busNumber &&
                (selected.nextStationName.isEmpty || $0.nextStationName.isEmpty || $0.nextStationName == selected.nextStationName)
            }) {
                return byDirection
            }
            // 3순위: 방면까지 맞추지 못하더라도 노선 ID와 버스 번호가 같은 경우
            if let byRoute = items.first(where: { $0.routeId == selected.routeId && $0.busNumber == selected.busNumber }) {
                return byRoute
            }
        }

        // 아직 스냅샷 도착 정보가 없더라도 노선 번호와 방면 정보는 표시할 수 있게 빈 도착 항목을 만듭니다.
        return WidgetRouteArrivalItem(
            routeKey: selected.routeKey,
            region: selected.region,
            stationId: selected.stationId,
            routeId: selected.routeId,
            busNumber: selected.busNumber,
            busType: selected.busType,
            destination: selected.destination,
            nextStationName: selected.nextStationName,
            arrmsg1: "",
            arrmsg2: "",
            firstRemainingSeconds: nil,
            updatedAt: selected.updatedAt
        )
    }

    // 위젯을 탭했을 때 앱의 해당 즐겨찾기 정류소·노선 상세로 바로 이동하는 `busoni://widget` 딥링크입니다.
    private var tapURL: URL? {
        // 정류소 키가 없으면 기본 위젯 진입 URL만 반환합니다.
        guard let groupKey = resolvedGroupKey, !groupKey.isEmpty else {
            return URL(string: "busoni://widget")
        }
        var components = URLComponents()
        components.scheme = "busoni"
        components.host = "widget"
        var queryItems = [URLQueryItem(name: "groupKey", value: groupKey)]
        // 선택된 노선 키가 있으면 함께 쿼리에 담아 앱에서 바로 해당 노선으로 이동할 수 있게 합니다.
        if let routeKey = entry.selectedRouteOption?.routeKey, !routeKey.isEmpty {
            queryItems.append(URLQueryItem(name: "routeKey", value: routeKey))
        }
        components.queryItems = queryItems
        return components.url ?? URL(string: "busoni://widget")
    }

    // MARK: 위젯 루트 본문

    // 위젯 패밀리(원형/직사각형/중간 크기)에 따라 알맞은 레이아웃을 선택해 표시합니다.
    var body: some View {
        Group {
            switch widgetFamily {
            case .accessoryCircular:
                // 잠금 화면 1칸 원형 위젯 레이아웃입니다.
                accessoryCircularView
            case .accessoryRectangular:
                // 잠금 화면 2칸 직사각형 위젯 레이아웃입니다.
                accessoryRectangularView
            default:
                // 홈 화면 위젯에서 설정된 정류소나 노선이 전혀 없으면 안내 화면을, 있으면 상세 카드를 보여줍니다.
                if stationName.isEmpty && resolvedSingleRouteItem == nil {
                    emptyPromptView
                } else {
                    mediumLayoutView
                }
            }
        }
        .frame(
            maxWidth: .infinity,
            maxHeight: .infinity,
            alignment: widgetFamily == .accessoryCircular ? .center : .topLeading
        )
        // 위젯 전체 영역을 탭하면 해당 정류소 딥링크가 열리도록 연결합니다.
        .widgetURL(tapURL)
        // 시스템 권장 위젯 컨테이너 배경을 설정합니다. (잠금 화면은 투명, 홈 화면은 테마 배경색)
        .containerBackground(for: .widget) {
            if widgetFamily == .accessoryCircular || widgetFamily == .accessoryRectangular {
                Color.clear
            } else {
                palette.background
            }
        }
    }

    // MARK: 잠금 화면 위젯 (1칸 원형 / 2칸 직사각형)

    // 잠금 화면 1칸 원형 위젯에 노선 번호와 첫 번째 도착 예정 시간을 간결하게 표시합니다.
    private var accessoryCircularView: some View {
        ZStack {
            // 잠금 화면 원형 위젯 기본 반투명 원 배경입니다.
            AccessoryWidgetBackground()

            if stationName.isEmpty && resolvedSingleRouteItem == nil {
                // 정류소가 선택되지 않은 초기 상태 안내입니다.
                VStack(spacing: 2) {
                    Image(systemName: "bus.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .widgetAccentable()
                    Text("정류소 선택")
                        .font(.system(size: 9, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
                .padding(5)
            } else if let item = resolvedSingleRouteItem {
                // 선택된 노선의 첫 번째 도착 문구를 파싱하고 좁은 원형 공간에 맞게 축약합니다.
                let firstParsed = parseWidgetArrival(item.arrmsg1)
                let arrivalText = compactCircularArrivalText(parsed: firstParsed)
                let busNumber = WidgetTextLocalizer.displayRouteName(item.busNumber)

                VStack(spacing: 1) {
                    // 상단에 작은 버스 아이콘과 노선 번호를 표시합니다.
                    HStack(spacing: 2) {
                        Image(systemName: "bus.fill")
                            .font(.system(size: 8.5, weight: .bold))
                        Text(busNumber)
                            .font(.system(size: 11, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                    }
                    .foregroundStyle(.secondary)

                    // 중앙에 남은 도착 시간(예: "3분", "곧 도착")을 굵게 강조합니다.
                    Text(arrivalText)
                        .font(.system(size: 14, weight: .heavy))
                        .monospacedDigit()
                        .foregroundStyle(firstParsed.isOperating ? .primary : .secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .widgetAccentable(firstParsed.isOperating)
                }
                .padding(.horizontal, 5)
            } else {
                // 정류소는 있으나 선택 가능한 즐겨찾기 노선이 없거나 데이터를 불러오는 중인 상태입니다.
                VStack(spacing: 2) {
                    Image(systemName: "bus.fill")
                        .font(.system(size: 14, weight: .semibold))
                    Text(entry.snapshot == nil ? String(localized: "확인 중...") : String(localized: "노선 없음"))
                        .font(.system(size: 9.5, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .padding(5)
            }
        }
    }

    // 잠금 화면 2칸 직사각형 위젯에 노선 번호·정류소명과 이번/다음 도착 정보를 표시합니다.
    private var accessoryRectangularView: some View {
        Group {
            if stationName.isEmpty && resolvedSingleRouteItem == nil {
                // 정류소를 아직 고르지 않은 경우 안내 문구를 표시합니다.
                HStack(spacing: 6) {
                    Image(systemName: "bus.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .widgetAccentable()
                    Text("정류소를 선택해 주세요")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else if let item = resolvedSingleRouteItem {
                // 이번/다음 도착 문자열을 파싱해 각각 한 줄 요약 문자열로 포맷합니다.
                let firstParsed = parseWidgetArrival(item.arrmsg1)
                let secondParsed = parseWidgetArrival(item.arrmsg2)
                let firstLine = rectangularArrivalText(parsed: firstParsed, isPrimary: true)
                let secondLine = rectangularArrivalText(parsed: secondParsed, isPrimary: false)

                VStack(alignment: .leading, spacing: 2) {
                    // 첫 번째 줄: 노선 번호 배지와 정류소 이름을 나란히 배치합니다.
                    HStack(spacing: 4) {
                        Text(WidgetTextLocalizer.displayRouteName(item.busNumber))
                            .font(.system(size: 11.5, weight: .heavy))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(Color.primary.opacity(0.16))
                            )
                            .widgetAccentable()

                        Text(WidgetTextLocalizer.displayStationName(stationName))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    // 두 번째 줄: '이번' 도착 버스의 시간 및 잔여 정류소 정보입니다.
                    HStack(spacing: 4) {
                        Text("이번")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.secondary)
                        Text(firstLine)
                            .font(.system(size: 14, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(firstParsed.isOperating ? .primary : .secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .widgetAccentable(firstParsed.isOperating)
                    }

                    // 세 번째 줄: '다음' 도착 버스의 시간 및 잔여 정류소 정보입니다.
                    HStack(spacing: 4) {
                        Text("다음")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(secondLine)
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                // 정류소는 정해졌으나 즐겨찾기 노선이 없거나 로딩 중인 경우의 안내입니다.
                VStack(alignment: .leading, spacing: 3) {
                    if !stationName.isEmpty {
                        Text(WidgetTextLocalizer.displayStationName(stationName))
                            .font(.system(size: 12, weight: .bold))
                            .lineLimit(1)
                    }
                    Text(
                        entry.snapshot == nil
                            ? String(localized: "도착정보를 확인하고 있습니다")
                            : String(localized: "이 정류소에 즐겨찾기한 노선이 없습니다")
                    )
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
    }

    // 원형 잠금 화면 위젯의 좁은 공간에 맞게 도착 시간 문구를 짧게 줄입니다. (예: "3분후" -> "3분", "3 min" -> "3m")
    private func compactCircularArrivalText(parsed: WidgetArrivalParsed) -> String {
        if parsed.timeText.isEmpty {
            return entry.snapshot == nil ? "..." : "-"
        }
        var localized = WidgetTextLocalizer.localizedArrivalTimeText(parsed.timeText)
        if WidgetTextLocalizer.isEnglishActive {
            localized = localized.replacingOccurrences(of: " min", with: "m")
        } else if localized.hasSuffix("분후") {
            localized = String(localized.dropLast())
        }
        return localized
    }

    // 직사각형 잠금 화면 위젯 한 줄에 들어갈 도착 시간·잔여 정류소·막차 조합 문자열을 만듭니다.
    private func rectangularArrivalText(parsed: WidgetArrivalParsed, isPrimary: Bool) -> String {
        let timeString: String
        // 시간 문자열이 있으면 다국어 변환하고, 없으면 스냅샷 유무에 따라 대기/정보 없음 문구를 고릅니다.
        if !parsed.timeText.isEmpty {
            timeString = WidgetTextLocalizer.localizedArrivalTimeText(parsed.timeText)
        } else if isPrimary {
            timeString = entry.snapshot == nil ? String(localized: "확인 중...") : String(localized: "정보 없음")
        } else {
            timeString = String(localized: "정보 없음")
        }
        let stopsDisplay = WidgetTextLocalizer.localizedArrivalDetailText(parsed.stopsText)
        let lastSuffix = parsed.isLastBus ? " (\(String(localized: "막차")))" : ""
        if stopsDisplay.isEmpty {
            return timeString + lastSuffix
        }
        return "\(timeString) · \(stopsDisplay)\(lastSuffix)"
    }

    // MARK: Medium 레이아웃 (단일 노선 이번·다음 상세 카드)

    // 좌측 노선 배지·방면 카드와 우측 '이번'/'다음' 도착 슬롯을 나란히 배치하는 홈 화면 위젯 본문입니다.
    private var mediumLayoutView: some View {
        VStack(alignment: .leading, spacing: 9) {
            // 상단 헤더: 정류소명, ARS 번호, 기준 시각, 새로고침 버튼을 표시합니다.
            standardHeaderView

            if let item = resolvedSingleRouteItem {
                // 첫 번째·두 번째 도착 안내와 방면 문구를 미리 파싱·조합합니다.
                let firstParsed = parseWidgetArrival(item.arrmsg1)
                let secondParsed = parseWidgetArrival(item.arrmsg2)
                let directionText = primaryDirectionText(for: item)
                let secondaryDirection = secondaryNextStationText(for: item, primary: directionText)

                HStack(spacing: 10) {
                    // 좌측 카드: 노선 번호 배지, 버스 유형(간선/지선 등), 방면 안내를 담습니다.
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            busNumberBadge(item, fontSize: 18, horizontalPadding: 9, verticalPadding: 4, cornerRadius: 8)
                            Spacer(minLength: 0)
                        }

                        // 버스 유형 정보가 있으면 노선 배지 아래에 표시합니다.
                        if !item.busType.isEmpty {
                            Text(WidgetTextLocalizer.localizedBusTypeName(item.busType))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(palette.onSurfaceVariant)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)

                        // 카드 하단에 다음 정류소 방면 및 종점 방면을 표시합니다.
                        VStack(alignment: .leading, spacing: 2) {
                            if !directionText.isEmpty {
                                Text(directionText)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(palette.onSurface)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            if !secondaryDirection.isEmpty {
                                Text(secondaryDirection)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(palette.onSurfaceVariant)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: 138, maxHeight: .infinity, alignment: .topLeading)
                    .background(surfaceCardBackground(cornerRadius: 12))

                    // 우측 영역: '이번' 도착 카드와 '다음' 도착 카드를 위아래로 나란히 쌓습니다.
                    VStack(spacing: 6) {
                        mediumArrivalSlotView(
                            label: String(localized: "이번"),
                            parsed: firstParsed,
                            congestion: item.congestion1,
                            vehicleTag: firstVehicleTag(item: item, parsed: firstParsed),
                            isPrimary: true
                        )

                        mediumArrivalSlotView(
                            label: String(localized: "다음"),
                            parsed: secondParsed,
                            congestion: item.congestion2,
                            vehicleTag: secondVehicleTag(item: item, parsed: secondParsed),
                            isPrimary: false
                        )
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                // 정류소에 등록된 노선이 없거나 데이터를 확인 중일 때 중앙 안내 메시지를 표시합니다.
                Spacer(minLength: 0)
                Text(
                    entry.snapshot == nil
                        ? String(localized: "도착정보를 확인하고 있습니다")
                        : String(localized: "이 정류소에 즐겨찾기한 노선이 없습니다")
                )
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            }
        }
    }

    // '이번'/'다음' 개별 도착 슬롯(라벨, 혼잡도·저상·막차 배지, 도착 시간·잔여 정류소)을 렌더링합니다.
    private func mediumArrivalSlotView(
        label: String,
        parsed: WidgetArrivalParsed,
        congestion: String,
        vehicleTag: String?,
        isPrimary: Bool
    ) -> some View {
        // 도착 시간 문자열을 결정합니다. (없을 때는 '이번'만 로딩/없음 구분)
        let timeString: String
        if !parsed.timeText.isEmpty {
            timeString = WidgetTextLocalizer.localizedArrivalTimeText(parsed.timeText)
        } else if isPrimary {
            timeString = entry.snapshot == nil ? String(localized: "확인 중...") : String(localized: "정보 없음")
        } else {
            timeString = String(localized: "정보 없음")
        }
        // "N번째 전" 등의 세부 정류소 위치 텍스트를 현재 언어에 맞게 변환합니다.
        let stopsDisplay = WidgetTextLocalizer.localizedArrivalDetailText(parsed.stopsText)

        return HStack(alignment: .center, spacing: 6) {
            // 왼쪽: "이번"/"다음" 라벨과 혼잡도·차종·막차 배지 모음입니다.
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(isPrimary ? palette.onSurface : palette.onSurfaceVariant)
                    .widgetAccentable(isPrimary)

                // 혼잡도(또는 잔여 좌석), 저상/일반 차량 태그, 막차 태그를 작은 알약 배지로 나열합니다.
                HStack(spacing: 4) {
                    if !congestion.isEmpty {
                        attributeBadge(
                            text: WidgetTextLocalizer.localizedCongestionText(congestion),
                            color: widgetCongestionColor(for: congestion, isDark: isDark)
                        )
                    }
                    if let vehicleTag {
                        attributeBadge(
                            text: WidgetTextLocalizer.localizedVehicleTypeLabel(vehicleTag),
                            color: palette.primary
                        )
                    }
                    if parsed.isLastBus {
                        attributeBadge(text: String(localized: "막차"), color: Color(uiColor: .systemOrange))
                    }
                }
            }

            Spacer(minLength: 4)

            // 오른쪽: 남은 도착 시간(굵게)과 남은 정류장 수(작게)를 오른쪽 정렬로 표시합니다.
            VStack(alignment: .trailing, spacing: 1.5) {
                Text(timeString)
                    .font(.system(size: isPrimary ? 16 : 13.5, weight: isPrimary ? .bold : .semibold))
                    .monospacedDigit()
                    .foregroundStyle(
                        parsed.isOperating
                            ? (isPrimary ? palette.onSurface : palette.onSurfaceVariant)
                            : palette.onSurfaceVariant
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .widgetAccentable(isPrimary && parsed.isOperating)

                if !stopsDisplay.isEmpty {
                    Text(stopsDisplay)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.onSurfaceVariant)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(surfaceCardBackground(cornerRadius: 11, highlighted: isPrimary))
    }

    // MARK: 헤더 및 공통 UI 컴포넌트

    // 정류소명, ARS ID, 마지막 갱신 시각, 수동 새로고침 버튼을 한 줄에 배치하는 상단 헤더입니다.
    private var standardHeaderView: some View {
        HStack(alignment: .center, spacing: 6) {
            // 왼쪽: 정류소 이름과 정류소 번호(ARS ID)를 나란히 표시합니다.
            VStack(alignment: .leading, spacing: 1.5) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(WidgetTextLocalizer.displayStationName(stationName))
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(palette.onSurface)
                        .lineLimit(1)

                    if !arsId.isEmpty {
                        Text("ARS \(arsId)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.onSurfaceVariant)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 4)

            // 오른쪽: 스냅샷 기준 시각("HH:mm 기준")과 즉시 새로고침 버튼입니다.
            if let updatedAt = entry.snapshot?.updatedAt {
                Text(refreshedAtText(updatedAt))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.onSurfaceVariant)
                    .lineLimit(1)
            }

            refreshButton(size: 24, iconSize: 11)
        }
    }

    // `RefreshBusWidgetIntent`를 실행하는 원형 새로고침 버튼입니다. (시각 크기와 별도로 34x34pt 터치 영역 확보)
    private func refreshButton(size: CGFloat, iconSize: CGFloat) -> some View {
        Button(intent: RefreshBusWidgetIntent(groupKey: resolvedGroupKey)) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(palette.onSecondaryContainer)
                .frame(width: size, height: size)
                .background(
                    isFullColor
                        ? palette.buttonBackground
                        : Color.white.opacity(0.14)
                )
                .clipShape(Circle())
                // 시각적으로는 작은 원이지만 손가락으로 누르기 쉽도록 최소 터치 영역(34x34)을 확보합니다.
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // 노선 유형·지역별 배경색과 대비 전경색을 적용한 버스 번호 배지를 생성합니다. (틴티드 모드에서는 외곽선 스타일 사용)
    private func busNumberBadge(
        _ item: WidgetRouteArrivalItem,
        fontSize: CGFloat,
        horizontalPadding: CGFloat,
        verticalPadding: CGFloat,
        cornerRadius: CGFloat,
        minWidth: CGFloat? = nil
    ) -> some View {
        // 노선 유형과 지역에 맞는 고유 색상 및 그 위에서 잘 보이는 글자색(검정/흰색)을 계산합니다.
        let busColor = widgetBusColor(type: item.busType, region: item.region, isDark: isDark)
        let badgeFg = isFullColor ? widgetBusBadgeForeground(for: busColor) : Color.primary

        return Text(WidgetTextLocalizer.displayRouteName(item.busNumber))
            .font(.system(size: fontSize, weight: .bold))
            .foregroundStyle(badgeFg)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(minWidth: minWidth)
            .background(
                Group {
                    if isFullColor {
                        // 일반 풀컬러 모드에서는 노선 고유 색으로 채웁니다.
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(busColor)
                    } else {
                        // 홈 화면 단색(Tinted) 모드에서는 반투명 채움과 외곽선으로 구분합니다.
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(Color.white.opacity(0.14))
                            .overlay(
                                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                    .stroke(Color.primary.opacity(0.35), lineWidth: 1)
                            )
                    }
                }
            )
            .widgetAccentable()
    }

    // 저상/일반, 혼잡도·여유좌석 등 차량 보조 속성을 작은 알약 배지로 표시합니다.
    private func attributeBadge(text: String, color: Color?) -> some View {
        let resolvedColor = color ?? palette.onSurfaceVariant
        return Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .foregroundStyle(isFullColor ? resolvedColor : Color.primary)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(isFullColor ? resolvedColor.opacity(0.16) : Color.white.opacity(0.14))
            )
    }

    // 풀컬러/틴티드 렌더링 모드 및 강조(`highlighted`) 여부에 맞는 카드 배경과 테두리를 제공합니다.
    private func surfaceCardBackground(cornerRadius: CGFloat, highlighted: Bool = false) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(
                isFullColor
                    ? palette.cardBackground
                    : Color.white.opacity(highlighted ? 0.14 : 0.09)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        isFullColor
                            ? (highlighted ? palette.primary.opacity(0.24) : Color.clear)
                            : Color.white.opacity(highlighted ? 0.30 : 0.16),
                        lineWidth: 1
                    )
            )
    }

    // 정류소·노선이 아직 설정되지 않은 위젯에 안내 문구를 표시합니다.
    private var emptyPromptView: some View {
        VStack(spacing: 6) {
            Image(systemName: "bus.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(palette.primary)
                .widgetAccentable()
            Text("위젯을 길게 눌러 정류소를 선택해 주세요")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.onSurfaceVariant)
                .multilineTextAlignment(.center)
                .lineLimit(3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 텍스트 포맷팅 보조 함수

    // 스냅샷 갱신 시각을 현재 로케일에 맞는 "HH:mm 기준" 문자열로 변환합니다.
    private func refreshedAtText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: WidgetTextLocalizer.isEnglishActive ? "en_US_POSIX" : "ko_KR")
        formatter.dateFormat = "HH:mm"
        let timeString = formatter.string(from: date)
        return String(localized: "\(timeString) 기준")
    }

    // 다음 정류소명을 우선하고, 비어 있으면 종점 방면으로 대체해 주 방향 문구를 조합합니다.
    private func primaryDirectionText(for item: WidgetRouteArrivalItem) -> String {
        let next = item.nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let dest = item.destination.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = !next.isEmpty ? next : dest
        return target.isEmpty ? "" : WidgetTextLocalizer.displayDirection("\(target) 방면")
    }

    // 주 방향(`primary`)과 다른 경우에 한해 종점 방면을 보조 문구로 반환합니다.
    private func secondaryNextStationText(for item: WidgetRouteArrivalItem, primary: String) -> String {
        let dest = item.destination.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = item.nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dest.isEmpty, !next.isEmpty, dest != next else { return "" }
        let destLabel = WidgetTextLocalizer.displayDirection("\(dest) 방면")
        return destLabel == primary ? "" : destLabel
    }

    // 첫 번째 도착 차량의 차종 배지(`저상`/`일반` 등) 문구를 결정합니다.
    private func firstVehicleTag(item: WidgetRouteArrivalItem, parsed: WidgetArrivalParsed) -> String? {
        if !item.vehicleType1.isEmpty {
            return item.vehicleType1
        }
        return parsed.hasExplicitLowFloor ? "저상" : "일반"
    }

    // 두 번째 도착 차량의 차종 배지 문구를 결정합니다.
    private func secondVehicleTag(item: WidgetRouteArrivalItem, parsed: WidgetArrivalParsed) -> String? {
        if !item.vehicleType2.isEmpty {
            return item.vehicleType2
        }
        return parsed.hasExplicitLowFloor ? "저상" : "일반"
    }
}

// MARK: - 위젯 구성 정의 및 프리뷰

// 홈 화면에 추가 가능한 버스오니 도착정보 위젯 정의입니다.
struct IeumBusWidget: Widget {
    // 시스템이 위젯 종류를 구분하는 고유 식별 문자열입니다.
    let kind: String = "IeumBusWidget"

    // 위젯의 설정 인텐트, 타임라인 공급자, 렌더링 뷰, 지원 크기를 연결합니다.
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectBusStopIntent.self, provider: BusWidgetProvider()) { entry in
            IeumBusWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("실시간 도착 정보")
        .description("선택한 노선의 실시간 도착 정보를 확인합니다.")
        .supportedFamilies([.systemMedium])
    }
}

// 잠금 화면(1칸 원형 / 2칸 직사각형) 전용 버스오니 도착정보 위젯 정의입니다.
struct IeumBusLockScreenWidget: Widget {
    // 시스템이 잠금 화면 위젯 종류를 구분하는 고유 식별 문자열입니다.
    let kind: String = "IeumBusLockScreenWidget"

    // 잠금 화면용 설정 인텐트, 타임라인 공급자, 렌더링 뷰, 지원 액세서리 크기를 연결합니다.
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectLockScreenBusStopIntent.self, provider: LockScreenBusWidgetProvider()) { entry in
            IeumBusWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("실시간 도착 정보")
        .description("시스템 갱신 주기(300초)마다 버스 정보를 갱신합니다.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

// MARK: - 하차알림 Live Activity (다이나믹 아일랜드 & 잠금 화면)

// 다이나믹 아일랜드 기본(왼쪽 버스번호 / 오른쪽 남은 정류소) 및 길게 누름·잠금 화면(탑승 버스 정보 및 정류소 상태)을 렌더링하는 Live Activity입니다.
struct ArrivalAlarmLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ArrivalAlarmAttributes.self) { context in
            ArrivalAlarmLockScreenBannerView(context: context)
                .widgetURL(URL(string: "busoni://arrival"))
        } dynamicIsland: { context in
            let routeColor = widgetBusColor(
                type: context.attributes.busType,
                region: context.attributes.colorRegion,
                isDark: true
            )
            let displayBusNumber = WidgetTextLocalizer.displayRouteName(context.attributes.busNumber)
            let shortType = WidgetTextLocalizer.localizedShortBusType(widgetShortBusType(context.attributes.busType))
            let compactRemaining = arrivalCompactRemainingText(
                remainingStops: context.state.remainingStops,
                isArrived: context.state.isArrived
            )
            let detailRemaining = arrivalDetailRemainingText(
                remainingStops: context.state.remainingStops,
                isArrived: context.state.isArrived
            )
            let statusColor = arrivalUrgencyColor(
                remainingStops: context.state.remainingStops,
                isArrived: context.state.isArrived,
                fallback: routeColor,
                isDark: true
            )

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Text(displayBusNumber)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(widgetBusBadgeForeground(for: routeColor))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(routeColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .lineLimit(1)

                        Text(shortType)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                DynamicIslandExpandedRegion(.trailing) {
                    Text(detailRemaining)
                        .font(.system(size: 16, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    ArrivalAlarmExpandedDetailsView(
                        attributes: context.attributes,
                        state: context.state,
                        routeColor: routeColor,
                        isDark: true
                    )
                    .padding(.top, 4)
                }
            } compactLeading: {
                // 다이나믹 아일랜드 기본 왼쪽: 버스번호
                Text(displayBusNumber)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(routeColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            } compactTrailing: {
                // 다이나믹 아일랜드 기본 오른쪽: 남은 정류소
                Text(compactRemaining)
                    .font(.system(size: 13, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(statusColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            } minimal: {
                Text(compactRemaining)
                    .font(.system(size: 11, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(statusColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .keylineTint(statusColor)
            .widgetURL(URL(string: "busoni://arrival"))
        }
    }
}

// MARK: - 하차알림 Live Activity 보조 뷰 및 포맷터

// 잠금 화면(Lock Screen) 및 알림 센터에 표시되는 하차알림 배너 뷰입니다.
private struct ArrivalAlarmLockScreenBannerView: View {
    let context: ActivityViewContext<ArrivalAlarmAttributes>
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        let routeColor = widgetBusColor(
            type: context.attributes.busType,
            region: context.attributes.colorRegion,
            isDark: isDark
        )
        let displayBusNumber = WidgetTextLocalizer.displayRouteName(context.attributes.busNumber)
        let shortType = WidgetTextLocalizer.localizedShortBusType(widgetShortBusType(context.attributes.busType))
        let detailRemaining = arrivalDetailRemainingText(
            remainingStops: context.state.remainingStops,
            isArrived: context.state.isArrived
        )
        let statusColor = arrivalUrgencyColor(
            remainingStops: context.state.remainingStops,
            isArrived: context.state.isArrived,
            fallback: routeColor,
            isDark: isDark
        )

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(displayBusNumber)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(widgetBusBadgeForeground(for: routeColor))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(routeColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .lineLimit(1)

                Text(shortType)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(detailRemaining)
                    .font(.system(size: 15, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(statusColor)
                    .lineLimit(1)
            }

            ArrivalAlarmExpandedDetailsView(
                attributes: context.attributes,
                state: context.state,
                routeColor: routeColor,
                isDark: isDark
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .activityBackgroundTint(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.92))
        .activitySystemActionForegroundColor(Color.primary)
    }
}

// 다이나믹 아일랜드 길게 누르기(.bottom)와 잠금 화면 배너에서 동일한 탑승 버스·정류소 정보를 표시하는 공통 본문 뷰입니다.
private struct ArrivalAlarmExpandedDetailsView: View {
    let attributes: ArrivalAlarmAttributes
    let state: ArrivalAlarmAttributes.ContentState
    let routeColor: Color
    let isDark: Bool

    var body: some View {
        let vehicleLine = arrivalBoardedVehicleSummary(state: state)
        let currentStation = WidgetTextLocalizer.displayStationName(state.currentStationName)
        let targetStation = WidgetTextLocalizer.displayStationName(attributes.targetStationName)
        let cleanArs = attributes.targetStationArsId.trimmingCharacters(in: .whitespacesAndNewlines)
        let validArs = (cleanArs.isEmpty || cleanArs == "0" || cleanArs == "00000") ? "" : cleanArs
        let stopMotionText = state.isArrived
            ? String(localized: "도착 완료")
            : (state.isAtStop ? String(localized: "정차 중") : String(localized: "이동 중"))
        let currentDisplay = currentStation.isEmpty
            ? String(localized: "위치 확인 중")
            : "\(currentStation) (\(stopMotionText))"
        let targetDisplay = validArs.isEmpty ? targetStation : "\(targetStation) (ARS \(validArs))"

        VStack(alignment: .leading, spacing: 5) {
            // 1줄: 하차알림 설정한 노선의 탑승한 버스 정보
            HStack(spacing: 6) {
                Image(systemName: widgetVehicleSymbol(displayType: attributes.busType, busNumber: attributes.busNumber))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(routeColor)

                Text(vehicleLine)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }

            // 2줄: 현재 정류소 위치
            HStack(spacing: 6) {
                Text("현재")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.secondary.opacity(0.16), in: RoundedRectangle(cornerRadius: 4, style: .continuous))

                Text(currentDisplay)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            // 3줄: 하차 목표 정류소
            HStack(spacing: 6) {
                Text("하차")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(routeColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(routeColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 4, style: .continuous))

                Text(targetDisplay)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// 다이나믹 아일랜드 Compact Trailing/Minimal용 짧은 남은 정류소 문자열("2전", "1전", "도착")을 생성합니다.
private func arrivalCompactRemainingText(remainingStops: Int, isArrived: Bool) -> String {
    if isArrived || remainingStops <= 0 {
        return String(localized: "도착")
    }
    return String(localized: "\(remainingStops)전")
}

// 다이나믹 아일랜드 길게 누르기·잠금 화면·비지원 기기 알림에서 공용으로 쓰는 남은 정류소 상태 문자열을 생성합니다.
private func arrivalDetailRemainingText(remainingStops: Int, isArrived: Bool) -> String {
    if isArrived || remainingStops <= 0 {
        return String(localized: "하차 정류소 도착")
    }
    return String(localized: "\(remainingStops)번째 전")
}

// 남은 정류소 임박 여부에 따라 강조 색상(1전/도착 빨강, 2전 주황, 평소 노선색)을 결정합니다.
private func arrivalUrgencyColor(
    remainingStops: Int,
    isArrived: Bool,
    fallback: Color,
    isDark: Bool
) -> Color {
    if isArrived || remainingStops <= 1 {
        return isDark
            ? Color(red: 1.0, green: 107.0 / 255.0, blue: 107.0 / 255.0)
            : Color(red: 211.0 / 255.0, green: 47.0 / 255.0, blue: 47.0 / 255.0)
    }
    if remainingStops == 2 {
        return isDark
            ? Color(red: 1.0, green: 183.0 / 255.0, blue: 77.0 / 255.0)
            : Color(red: 230.0 / 255.0, green: 81.0 / 255.0, blue: 0.0)
    }
    return fallback
}

// 탑승한 버스의 차량번호·차종·혼잡도(잔여석)·막차 정보를 한 줄 요약 문자열로 조합합니다.
private func arrivalBoardedVehicleSummary(state: ArrivalAlarmAttributes.ContentState) -> String {
    var parts: [String] = []
    let cleanPlate = state.plateNumber.trimmingCharacters(in: .whitespacesAndNewlines)
    parts.append(cleanPlate.isEmpty ? String(localized: "차량 번호 미확인") : cleanPlate)

    let cleanVehicleType = state.vehicleTypeLabel.trimmingCharacters(in: .whitespacesAndNewlines)
    if !cleanVehicleType.isEmpty {
        parts.append(WidgetTextLocalizer.localizedVehicleTypeLabel(cleanVehicleType))
    }

    let cleanCongestion = state.congestionText.trimmingCharacters(in: .whitespacesAndNewlines)
    if !cleanCongestion.isEmpty {
        parts.append(WidgetTextLocalizer.localizedCongestionText(cleanCongestion))
    }

    if state.isLastBus {
        parts.append(String(localized: "막차"))
    }

    return String(localized: "탑승 차량: \(parts.joined(separator: " · "))")
}

