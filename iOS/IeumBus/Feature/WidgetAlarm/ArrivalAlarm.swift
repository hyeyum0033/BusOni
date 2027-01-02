import ActivityKit
import AudioToolbox
import Foundation
import Observation
import SwiftUI
import UIKit
import UserNotifications

// MARK: - 하차알림 Live Activity 속성 모델 (위젯 익스텐션과 동일 구조 유지)

// 위젯 익스텐션의 ArrivalAlarmAttributes와 필드·타입·이름을 1:1로 일치시킨 Live Activity 속성 모델입니다.
nonisolated struct ArrivalAlarmAttributes: ActivityAttributes {
    // 실시간 갱신되는 탑승 차량 및 남은 정류소 상태입니다.
    nonisolated struct ContentState: Codable, Hashable, Sendable {
        // 하차 목표 정류소까지 남은 정류소 수(0이면 도착)입니다.
        var remainingStops: Int
        // 현재 버스가 정차 중이거나 통과 중인 정류소 이름입니다.
        var currentStationName: String
        // 탑승한 버스의 차량 번호판입니다.
        var plateNumber: String
        // 차량 유형 라벨(저상, 일반, 2층 등)입니다.
        var vehicleTypeLabel: String
        // 혼잡도 또는 잔여 좌석 텍스트(여유, 보통, 혼잡, 12석 등)입니다.
        var congestionText: String
        // 막차 차량 여부입니다.
        var isLastBus: Bool
        // 하차 정류소 도착 완료 여부입니다.
        var isArrived: Bool
        // 정류소 정차 여부입니다.
        var isAtStop: Bool
        // 마지막 위치 갱신 시각입니다.
        var updatedAt: Date
    }

    // 하차알림 고유 ID입니다.
    var alarmId: String
    // 노선 버스 번호(예: "402", "M7106")입니다.
    var busNumber: String
    // 버스 노선 유형(예: "간선버스", "직행좌석버스")입니다.
    var busType: String
    // 색상 조회용 지역 구분("서울", "인천", "GBIS")입니다.
    var colorRegion: String
    // 하차할 목표 정류소 이름입니다.
    var targetStationName: String
    // 하차할 목표 정류소 ARS 번호입니다.
    var targetStationArsId: String
    // 노선 방면(종점) 이름입니다.
    var destination: String
}

// MARK: - 하차알림 단계, 데이터 모델 및 공용 포맷

// 2정류소 전, 1정류소 전, 도착 시점에 소리·진동 알림을 한 번씩 울리기 위한 마일스톤 단계입니다.
nonisolated enum ArrivalMilestone: String, Codable, Hashable, Sendable, CaseIterable {
    case twoStopsBefore
    case oneStopBefore
    case arrived

    // 남은 정류소 수에 대응하는 마일스톤을 반환합니다. (해당하지 않으면 nil)
    static func milestone(for remainingStops: Int) -> ArrivalMilestone? {
        switch remainingStops {
        case 2: return .twoStopsBefore
        case 1: return .oneStopBefore
        case ...0: return .arrived
        default: return nil
        }
    }
}

// 현재 기기가 하드웨어적으로 다이나믹 아일랜드를 지원하는지 판별하는 헬퍼입니다.
enum DynamicIslandSupport {
    // 다이나믹 아일랜드 탑재 iPhone인지 확인합니다. (노치/홈버튼 iPhone은 false)
    static var hasDynamicIsland: Bool {
        let identifier = hardwareModelIdentifier()
        guard identifier.hasPrefix("iPhone") else {
            return false
        }

        let numbers = identifier
            .dropFirst("iPhone".count)
            .split(separator: ",")
            .compactMap { Int($0) }
        guard numbers.count >= 2 else {
            return false
        }

        let major = numbers[0]
        let minor = numbers[1]

        // iPhone15,2~5(14 Pro/Max, 15/15 Plus), iPhone16,x(15 Pro/Max), iPhone17,1~4(16 시리즈, 16e(17,5) 제외), iPhone18 이상
        if major < 15 { return false }
        if major == 15 { return minor >= 2 }
        if major == 16 { return true }
        if major == 17 { return minor != 5 }
        return true
    }

    // 실제 기기 또는 시뮬레이터의 모델 식별자 문자열을 읽어옵니다.
    private static func hardwareModelIdentifier() -> String {
        #if targetEnvironment(simulator)
        if let simModel = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"],
           !simModel.isEmpty {
            return simModel
        }
        #endif
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        return mirror.children.reduce(into: "") { partial, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            partial.append(Character(UnicodeScalar(UInt8(value))))
        }
    }
}

// 하차알림 설정 및 실시간 추적 상태 데이터 모델입니다.
nonisolated struct ArrivalAlarm: Identifiable, Codable, Hashable, Sendable {
    // MARK: 식별 및 노선 정보

    let id: String
    var busRouteId: String
    var busNumber: String
    var busType: String
    var routeType: String
    var region: String
    var apiSource: String
    var cityCode: String
    var destination: String

    // MARK: 탑승 버스 정보

    var vehicleId: String
    var plateNumber: String
    var vehicleTypeLabel: String
    var congestionText: String
    var isLastBus: Bool

    // MARK: 현재 위치 및 하차 정류소 정보

    var currentStationId: String
    var currentStationName: String
    var currentStationOrder: Int
    var isAtStop: Bool

    var targetStationId: String
    var targetStationArsId: String
    var targetStationName: String
    var targetStationOrder: Int

    // MARK: 실시간 진행 상태

    var remainingStops: Int
    var isArrived: Bool
    var arrivedAt: Date? = nil
    var isActive: Bool
    var triggeredMilestones: [ArrivalMilestone]
    var createdAt: Date
    var updatedAt: Date

    // 노선 배지 색상 조회용 지역 키("서울", "인천", "GBIS")를 기존 공용 판별 헬퍼로 반환합니다.
    var colorRegion: String {
        resolvedArrivalColorRegion(apiSource: apiSource, region: region)
    }

    // 표시용 노선 유형 문자열을 기존 공용 라이브러리(UnifiedBusArrival · formatBusTypeTitle)로 정규화해 반환합니다.
    var displayBusType: String {
        resolvedArrivalBusType(busType: busType, arrival: toUnifiedBusArrival(), colorRegion: colorRegion)
    }

    // 위젯 익스텐션과 동일한 Live Activity Attributes를 생성합니다.
    func makeActivityAttributes() -> ArrivalAlarmAttributes {
        ArrivalAlarmAttributes(
            alarmId: id,
            busNumber: busNumber,
            busType: displayBusType,
            colorRegion: colorRegion,
            targetStationName: targetStationName,
            targetStationArsId: targetStationArsId,
            destination: destination
        )
    }

    // 위젯 익스텐션과 동일한 Live Activity ContentState를 생성합니다.
    func makeContentState() -> ArrivalAlarmAttributes.ContentState {
        ArrivalAlarmAttributes.ContentState(
            remainingStops: max(remainingStops, 0),
            currentStationName: currentStationName,
            plateNumber: plateNumber,
            vehicleTypeLabel: vehicleTypeLabel,
            congestionText: congestionText,
            isLastBus: isLastBus,
            isArrived: isArrived,
            isAtStop: isAtStop,
            updatedAt: updatedAt
        )
    }

    // 노선 실시간 위치 상세 화면(RouteDetailView)으로 이동할 때 사용할 도착 정보 객체를 생성합니다.
    func toUnifiedBusArrival() -> UnifiedBusArrival {
        let resolvedSource = apiSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (routeProvider(apiSource: apiSource, region: region)?.apiSource ?? "SEOUL")
            : apiSource
        return UnifiedBusArrival(
            busRouteId: busRouteId,
            busNumber: busNumber,
            destination: destination,
            firstStatus: "",
            secondStatus: "",
            congestion: "",
            region: region,
            nextStationName: "",
            routeType: routeType.isEmpty ? busType : routeType,
            cityCode: cityCode,
            apiSource: resolvedSource
        )
    }

    // RouteDetailView가 하차 목표 정류소를 찾아 스크롤할 수 있도록 구조화된 정류소 키를 반환합니다.
    var structuredTargetStationKey: String {
        "\(targetStationName)|\(targetStationArsId)|\(targetStationId)"
    }
}

// 다이나믹 아일랜드 길게 누르기 화면과 비지원 기기 상단 알림이 완전히 동일한 정보를 표시하도록 생성하는 공용 포맷터입니다.
@MainActor
enum ArrivalAlarmPresentation {
    // 짧은 남은 정류소 라벨("2전", "1전", "도착")입니다.
    static func compactRemainingText(for alarm: ArrivalAlarm) -> String {
        if alarm.isArrived || alarm.remainingStops <= 0 {
            return String(localized: "도착")
        }
        return String(localized: "\(alarm.remainingStops)전")
    }

    // 다이나믹 아일랜드 길게 누르기·비지원 기기 알림 공용 남은 정류소 상세 문자열입니다.
    static func detailRemainingText(for alarm: ArrivalAlarm) -> String {
        if alarm.isArrived || alarm.remainingStops <= 0 {
            return String(localized: "하차 정류소 도착")
        }
        return String(localized: "\(alarm.remainingStops)번째 전")
    }

    // 탑승한 버스 정보 한 줄 요약("탑승 차량: 차량번호 · 차종 · 혼잡도 · 막차")을 생성합니다.
    static func boardedVehicleSummary(for alarm: ArrivalAlarm) -> String {
        var parts: [String] = []
        let cleanPlate = alarm.plateNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        parts.append(cleanPlate.isEmpty ? String(localized: "차량 번호 미확인") : cleanPlate)

        let cleanVehicleType = alarm.vehicleTypeLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanVehicleType.isEmpty {
            parts.append(localizedVehicleTypeLabel(cleanVehicleType))
        }

        let cleanCongestion = alarm.congestionText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanCongestion.isEmpty {
            parts.append(localizedCongestionText(cleanCongestion))
        }

        if alarm.isLastBus {
            parts.append(String(localized: "막차"))
        }

        return String(localized: "탑승 차량: \(parts.joined(separator: " · "))")
    }

    // 현재 위치 정류소 표시 문자열("정류소명 (정차 중/이동 중)")을 생성합니다.
    static func currentLocationText(for alarm: ArrivalAlarm) -> String {
        let translator = OnDeviceBusTranslator.shared
        let stationName = translator.displayStationName(alarm.currentStationName)
        guard !stationName.isEmpty else {
            return String(localized: "위치 확인 중")
        }
        let motion = alarm.isArrived
            ? String(localized: "도착 완료")
            : (alarm.isAtStop ? String(localized: "정차 중") : String(localized: "이동 중"))
        return "\(stationName) (\(motion))"
    }

    // 하차 목표 정류소 표시 문자열("정류소명 (ARS ...)")을 생성합니다.
    static func targetStopText(for alarm: ArrivalAlarm) -> String {
        let translator = OnDeviceBusTranslator.shared
        let targetName = translator.displayStationName(alarm.targetStationName)
        let cleanArs = formatDisplayArsId(alarm.targetStationArsId)
        return cleanArs.isEmpty ? targetName : "\(targetName) (ARS \(cleanArs))"
    }

    // 비지원 기기 상단 알림 및 Live Activity AlertConfiguration에 공통으로 사용하는 제목·부제·본문을 생성합니다.
    static func notificationStrings(for alarm: ArrivalAlarm) -> (title: String, subtitle: String, body: String) {
        let translator = OnDeviceBusTranslator.shared
        let busName = translator.displayRouteName(alarm.busNumber)
        let shortType = localizedShortBusType(alarm.displayBusType)
        let remaining = detailRemainingText(for: alarm)

        let title = "\(busName) (\(shortType)) · \(remaining)"
        let subtitle = boardedVehicleSummary(for: alarm)
        let currentLine = String(localized: "현재: \(currentLocationText(for: alarm))")
        let targetLine = String(localized: "하차: \(targetStopText(for: alarm))")
        let body = "\(currentLine)\n\(targetLine)"
        return (title, subtitle, body)
    }

    // 이미 하차알림이 등록된 상태에서 새 알람을 추가하려 할 때 띄우는 경고 팝업 제목입니다.
    static var duplicateAlarmWarningTitle: String {
        String(localized: "하차알림은 1개만 설정할 수 있어요")
    }

    // 이미 하차알림이 등록된 상태에서 새 알람을 추가하려 할 때 띄우는 경고 팝업 안내 문구를 생성합니다.
    static func duplicateAlarmWarningMessage(for alarm: ArrivalAlarm?) -> String {
        guard let alarm else {
            return String(localized: "이미 등록된 하차알림이 있어요. 기존 하차알림을 종료한 뒤 새로 설정해 주세요.")
        }
        let translator = OnDeviceBusTranslator.shared
        let busName = translator.displayRouteName(alarm.busNumber)
        let stationName = translator.displayStationName(alarm.targetStationName)
        return String(localized: "이미 등록된 하차알림(\(busName) · \(stationName))이 있어요.\n기존 하차알림을 종료한 뒤 새로 설정해 주세요.")
    }
}

// MARK: - 2전·1전·도착 소리 및 진동 알림 헬퍼

// 마일스톤(2전, 1전, 도착) 도달 시 포그라운드 소리·햅틱 진동과 로컬 알림/Live Activity 알림을 발송하는 헬퍼입니다.
@MainActor
enum ArrivalAlarmAudioHaptics {
    nonisolated static let requestPrefix = "arrival_alarm_"

    // 포그라운드에서 소리 및 진동을 즉시 재생합니다.
    static func playSoundAndVibration(for milestone: ArrivalMilestone) {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(milestone == .arrived ? .success : .warning)

        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        AudioServicesPlaySystemSound(1007)
    }

    // 비지원 기기(또는 Live Activity 비활성 상태) 상단 알림 및 상태 배너를 발송합니다.
    static func postLocalNotification(
        for alarm: ArrivalAlarm,
        milestone: ArrivalMilestone?,
        identifier: String
    ) async {
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        let texts = ArrivalAlarmPresentation.notificationStrings(for: alarm)

        content.title = texts.title
        content.subtitle = texts.subtitle
        content.body = texts.body
        content.userInfo = ["arrivalAlarmId": alarm.id]

        if milestone != nil {
            content.sound = .default
            content.interruptionLevel = .timeSensitive
        } else {
            content.sound = nil
            content.interruptionLevel = .passive
        }

        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        try? await center.add(request)
    }

    // 대기 및 전달된 모든 하차알림 로컬 알림을 제거합니다.
    static func removeAllArrivalNotifications() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let pendingIds = pending.map(\.identifier).filter { $0.hasPrefix(requestPrefix) }
        if !pendingIds.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: pendingIds)
        }
        let delivered = await center.deliveredNotifications()
        let deliveredIds = delivered.map(\.request.identifier).filter { $0.hasPrefix(requestPrefix) }
        if !deliveredIds.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: deliveredIds)
        }
    }
}

// MARK: - 노선 선택 및 차량 선택 보조 모델

// 기존 공용 제공처 판별 헬퍼(`routeProvider`)로 배지·색상 조회용 지역 키("서울", "인천", "GBIS")를 결정합니다.
nonisolated private func resolvedArrivalColorRegion(apiSource: String, region: String) -> String {
    switch routeProvider(apiSource: apiSource, region: region) {
    case .GYEONGGI:
        return GyeonggiRouteCategory.source
    case .INCHEON:
        return "인천"
    case .SEOUL:
        return "서울"
    case nil:
        let cleanRegion = region.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanRegion.isEmpty ? apiSource.trimmingCharacters(in: .whitespacesAndNewlines) : cleanRegion
    }
}

// 기존 공용 라이브러리(`UnifiedBusArrival.displayType`, `formatBusTypeTitle`, `isRouteDestination`)를 재사용해 표시용 버스 유형을 정규화합니다.
nonisolated private func resolvedArrivalBusType(
    busType: String,
    arrival: UnifiedBusArrival,
    colorRegion: String
) -> String {
    let cleanType = busType.trimmingCharacters(in: .whitespacesAndNewlines)
    let baseType: String
    if !cleanType.isEmpty,
       isRouteDestination(cleanType),
       cleanType.contains("버스") || cleanType == "DRT" || cleanType == "타바라" {
        baseType = cleanType
    } else {
        baseType = arrival.displayType
    }
    return formatBusTypeTitle(
        displayType: baseType,
        region: colorRegion,
        hasConflictingTypes: false
    )
}

// 기·종점 구간("A ↔ B")과 단일 방면("강남역")을 구분해 하차알림 노선 보조 설명 문구를 포맷합니다.
@MainActor
func formatArrivalRouteDestination(_ rawDestination: String, translator: OnDeviceBusTranslator) -> String {
    let trimmed = rawDestination.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "" }
    if trimmed.contains("↔") || trimmed.contains("->") {
        return translator.displayRouteDescription(trimmed)
    }
    return translator.displayDirection(formatStationDirectionHint(trimmed))
}

// 하차알림 설정에서 검색 또는 즐겨찾기로 선택할 버스 노선 후보 모델입니다.
nonisolated struct ArrivalRouteOption: Identifiable, Hashable, Sendable {
    let busRouteId: String
    let busNumber: String
    let busType: String
    let routeType: String
    let region: String
    let apiSource: String
    let cityCode: String
    let destination: String

    var id: String {
        "\(colorRegion)|\(busRouteId)"
    }

    var colorRegion: String {
        resolvedArrivalColorRegion(apiSource: apiSource, region: region)
    }

    var displayBusType: String {
        resolvedArrivalBusType(busType: busType, arrival: toUnifiedBusArrival(), colorRegion: colorRegion)
    }

    var resolvedRegionProvider: SearchRegion {
        routeProvider(apiSource: apiSource, region: region) ?? .SEOUL
    }

    // 기존 공용 노선 유형·색상 판별 로직(UnifiedBusArrival.displayType)을 재사용하기 위한 변환 메서드입니다.
    func toUnifiedBusArrival() -> UnifiedBusArrival {
        let resolvedSource = apiSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (routeProvider(apiSource: apiSource, region: region)?.apiSource ?? MetroProvider.seoul)
            : apiSource
        return UnifiedBusArrival(
            busRouteId: busRouteId,
            busNumber: busNumber,
            destination: destination,
            firstStatus: "",
            secondStatus: "",
            congestion: "",
            region: region,
            routeType: routeType,
            cityCode: cityCode,
            apiSource: resolvedSource
        )
    }

    // 즐겨찾기 노선 모델로부터 하차알림용 노선 선택 후보를 생성합니다.
    init(favorite: FavoriteBus) {
        self.busRouteId = favorite.busRouteId
        self.busNumber = favorite.busNumber
        self.busType = favorite.busType
        self.routeType = favorite.routeType
        self.region = favorite.region
        self.apiSource = favorite.apiSource
        self.cityCode = favorite.cityCode
        self.destination = favorite.destination
    }

    // 노선 검색 결과 모델로부터 하차알림용 노선 선택 후보를 생성합니다. (distance가 아닌 UnifiedBusArrival.displayType으로 버스 유형 판별)
    init(searchRoute: StationSearchResult) {
        self.busRouteId = searchRoute.stationId
        self.busNumber = searchRoute.stationName
        self.routeType = searchRoute.routeType
        self.region = searchRoute.region
        self.apiSource = searchRoute.apiSource
        self.cityCode = searchRoute.cityCode
        self.destination = searchRoute.routeDescription
        self.busType = UnifiedBusArrival(
            busRouteId: searchRoute.stationId,
            busNumber: searchRoute.stationName,
            destination: searchRoute.routeDescription,
            firstStatus: "",
            secondStatus: "",
            congestion: "",
            region: searchRoute.region,
            routeType: searchRoute.routeType,
            cityCode: searchRoute.cityCode,
            apiSource: searchRoute.apiSource
        ).displayType
    }

    // 노선 상세 화면의 도착 정보 모델로부터 하차알림용 노선 선택 후보를 생성합니다.
    init(arrival: UnifiedBusArrival, regionOverride: SearchRegion? = nil) {
        self.busRouteId = arrival.busRouteId
        self.busNumber = arrival.busNumber
        self.busType = arrival.displayType
        self.routeType = arrival.routeType
        self.region = regionOverride?.regionName ?? arrival.region
        self.apiSource = regionOverride?.capitalApiSource ?? arrival.apiSource
        self.cityCode = arrival.cityCode
        self.destination = arrival.destination
    }

    // 저장된 승차알림 모델로부터 노선 선택 후보를 복원합니다.
    init(boardingAlarm alarm: BoardingAlarm) {
        self.busRouteId = alarm.busRouteId
        self.busNumber = alarm.busNumber
        self.busType = alarm.busType
        self.routeType = alarm.routeType
        self.region = alarm.region
        self.apiSource = alarm.apiSource
        self.cityCode = alarm.cityCode
        self.destination = alarm.destination
    }
}

// 노선 상세 화면 등에서 특정 버스 차량을 누르고 바로 하차알림 설정을 열 때 전달하는 초기 선택 값입니다.
struct ArrivalAlarmPreselection: Identifiable, Hashable {
    let id = UUID()
    let route: ArrivalRouteOption
    let bus: BusPosition?
}

// MARK: - 하차알림 실시간 추적 및 저장소

// 현재 활성 하차알림의 실시간 버스 위치 폴링(10초), Live Activity / 상단 알림 동기화, 소리·진동 트리거를 총괄하는 스토어입니다.
@Observable
@MainActor
final class ArrivalAlarmStore {
    static let shared = ArrivalAlarmStore()

    // 현재 등록된(진행 중 또는 막 도착한) 하차알림입니다.
    private(set) var activeAlarm: ArrivalAlarm?
    // 마지막으로 불러온 해당 노선의 경유 정류소 목록입니다.
    private(set) var routeStations: [RouteStation] = []
    // 마지막으로 불러온 해당 노선의 실시간 차량 목록입니다.
    private(set) var routeBusPositions: [BusPosition] = []
    // 실시간 위치 갱신 중 여부입니다.
    private(set) var isRefreshing: Bool = false
    // 다이나믹 아일랜드 Live Activity 사용 중 여부입니다. (비지원 기기·권한 off 시 false)
    private(set) var isUsingLiveActivity: Bool = false
    // API 조회 오류 또는 차량 이탈 안내 메시지입니다.
    private(set) var lastStatusNotice: String? = nil

    private let storageKey = "arrival_alarm_active_v1"
    private let defaults: UserDefaults
    private var pollingTask: Task<Void, Never>?
    private var backgroundTaskId: UIBackgroundTaskIdentifier = .invalid
    private var consecutiveMissingCountAfterArrival: Int = 0

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        loadSavedAlarm()
    }

    // MARK: 외부 제어 API

    // 선택한 노선·탑승 버스·하차 정류소로 하차알림을 시작합니다.
    func startAlarm(
        route: ArrivalRouteOption,
        bus: BusPosition,
        targetStation: RouteStation,
        stations: [RouteStation],
        busPositions: [BusPosition]
    ) async -> UNAuthorizationStatus {
        guard activeAlarm == nil else {
            return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        }
        await stopInternal(clearNotifications: true)

        let sortedStations = stations.sorted { $0.order < $1.order }
        self.routeStations = sortedStations
        self.routeBusPositions = busPositions
        self.lastStatusNotice = nil
        self.consecutiveMissingCountAfterArrival = 0

        let currentStopName = resolveStationName(for: bus, in: sortedStations)
        let targetIndex = findStationIndex(order: targetStation.order, stationId: targetStation.stationId, in: sortedStations) ?? 0
        let busIndex = findBusIndex(for: bus, targetIndex: targetIndex, in: sortedStations) ?? targetIndex
        let rawInitialDiff = targetIndex - busIndex
        let initialRemaining = max(rawInitialDiff, 0)
        let initialArrived = rawInitialDiff <= 0
        let initialIsActive = rawInitialDiff >= 0

        let vehicleLabel = vehicleTypeLabel(
            type: bus.busType,
            displayType: route.displayBusType,
            routeType: route.routeType,
            busNumber: route.busNumber,
            region: route.region,
            apiSource: route.apiSource
        ) ?? ""
        let rawCongestion = busPositionCongestionValue(
            bus: bus,
            displayType: route.displayBusType,
            region: route.colorRegion
        )
        let congestionText = congestionDisplayInfo(
            congestion: rawCongestion,
            busNumber: route.busNumber,
            routeType: route.routeType,
            displayType: route.displayBusType,
            region: route.colorRegion,
            busRouteId: route.busRouteId
        )?.text ?? ""

        var initialTriggered: [ArrivalMilestone] = []
        if let initialMilestone = ArrivalMilestone.milestone(for: initialRemaining) {
            initialTriggered.append(initialMilestone)
        }

        let newAlarm = ArrivalAlarm(
            id: UUID().uuidString,
            busRouteId: route.busRouteId,
            busNumber: route.busNumber,
            busType: route.displayBusType,
            routeType: route.routeType,
            region: route.region,
            apiSource: route.apiSource,
            cityCode: route.cityCode,
            destination: route.destination,
            vehicleId: bus.vehicleId,
            plateNumber: bus.plateNumber,
            vehicleTypeLabel: vehicleLabel,
            congestionText: congestionText,
            isLastBus: bus.isLastBus,
            currentStationId: bus.stationId,
            currentStationName: currentStopName,
            currentStationOrder: bus.sectionOrder,
            isAtStop: bus.isArrivedAtStop,
            targetStationId: targetStation.stationId,
            targetStationArsId: targetStation.arsId,
            targetStationName: targetStation.stationName,
            targetStationOrder: targetStation.order,
            remainingStops: initialRemaining,
            isArrived: initialArrived,
            arrivedAt: initialArrived ? Date() : nil,
            isActive: initialIsActive,
            triggeredMilestones: initialTriggered,
            createdAt: Date(),
            updatedAt: Date()
        )

        activeAlarm = newAlarm
        saveActiveAlarm()

        let authStatus = await BoardingAlarmNotificationCenter.shared.requestAuthorizationIfNeeded()

        // 다이나믹 아일랜드 하드웨어 + Live Activity 허용 시 Live Activity를 시작하고, 아니면 상단 로컬 알림을 띄웁니다.
        let startedLiveActivity = await startLiveActivityIfSupported(for: newAlarm)
        isUsingLiveActivity = startedLiveActivity

        if let initialMilestone = initialTriggered.last {
            ArrivalAlarmAudioHaptics.playSoundAndVibration(for: initialMilestone)
            if !startedLiveActivity {
                await ArrivalAlarmAudioHaptics.postLocalNotification(
                    for: newAlarm,
                    milestone: initialMilestone,
                    identifier: milestoneNotificationId(alarmId: newAlarm.id, milestone: initialMilestone)
                )
            }
        } else if !startedLiveActivity {
            await ArrivalAlarmAudioHaptics.postLocalNotification(
                for: newAlarm,
                milestone: nil,
                identifier: statusNotificationId(alarmId: newAlarm.id)
            )
        }

        if newAlarm.isActive {
            startPollingLoop()
        }

        return authStatus
    }

    // 현재 진행 중인 하차알림을 수동으로 즉시 갱신합니다.
    func refreshNow() async {
        guard var alarm = activeAlarm, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let regionProvider = routeProvider(apiSource: alarm.apiSource, region: alarm.region) ?? .SEOUL
        let fetched = await Self.fetchRouteSnapshot(
            routeId: alarm.busRouteId,
            region: regionProvider,
            cachedStations: routeStations
        )

        if !fetched.stations.isEmpty {
            routeStations = fetched.stations
        }
        routeBusPositions = fetched.positions

        guard !routeStations.isEmpty else {
            lastStatusNotice = String(localized: "노선 정류소 정보를 불러오지 못했습니다. 잠시 후 다시 시도합니다.")
            return
        }

        guard let matchedBus = matchBoardedBus(for: alarm, in: fetched.positions) else {
            if alarm.isArrived {
                consecutiveMissingCountAfterArrival += 1
                if consecutiveMissingCountAfterArrival >= 2 {
                    await finishAlarmAfterPassingTarget(finalAlarm: alarm)
                    return
                }
            }
            lastStatusNotice = String(localized: "탑승 차량 위치를 일시적으로 확인할 수 없습니다. 다음 주기에 다시 조회합니다.")
            return
        }

        consecutiveMissingCountAfterArrival = 0
        lastStatusNotice = nil
        let previousRemaining = alarm.remainingStops
        let previousStationName = alarm.currentStationName
        let previousAtStop = alarm.isAtStop
        let previousArrived = alarm.isArrived

        let targetIdx = findStationIndex(
            order: alarm.targetStationOrder,
            stationId: alarm.targetStationId,
            in: routeStations
        ) ?? (routeStations.count - 1)
        let busIdx = findBusIndex(
            for: matchedBus,
            targetIndex: targetIdx,
            preferAfterTarget: alarm.isArrived,
            in: routeStations
        ) ?? targetIdx

        let rawDiff = targetIdx - busIdx
        let hasNextStopAfterTarget = (targetIdx + 1) < routeStations.count
        let didLoopAfterArrival = alarm.isArrived
            && (targetIdx >= max(routeStations.count - 3, 0))
            && rawDiff >= 3
        let didExpireAtTerminus = !hasNextStopAfterTarget
            && alarm.isArrived
            && Date().timeIntervalSince(alarm.arrivedAt ?? alarm.updatedAt) >= 180
        // 설정한 하차 정류장보다 다음 정류장(+1)에 도착하거나 종점 도착 후 운행이 종료되면 알람 및 아일랜드를 종료합니다.
        let didFinishAfterTarget = (rawDiff <= -1) || didLoopAfterArrival || didExpireAtTerminus
        let isArrivedNow = didFinishAfterTarget || (rawDiff <= 0) || alarm.isArrived
        let computedRemaining = isArrivedNow ? 0 : max(rawDiff, 0)

        alarm.currentStationId = matchedBus.stationId
        alarm.currentStationName = resolveStationName(for: matchedBus, in: routeStations)
        alarm.currentStationOrder = matchedBus.sectionOrder
        alarm.isAtStop = matchedBus.isArrivedAtStop
        alarm.isLastBus = alarm.isLastBus || matchedBus.isLastBus
        if let label = vehicleTypeLabel(
            type: matchedBus.busType,
            displayType: alarm.displayBusType,
            routeType: alarm.routeType,
            busNumber: alarm.busNumber,
            region: alarm.region,
            apiSource: alarm.apiSource
        ) {
            alarm.vehicleTypeLabel = label
        }
        let rawCong = busPositionCongestionValue(
            bus: matchedBus,
            displayType: alarm.displayBusType,
            region: alarm.colorRegion
        )
        if let info = congestionDisplayInfo(
            congestion: rawCong,
            busNumber: alarm.busNumber,
            routeType: alarm.routeType,
            displayType: alarm.displayBusType,
            region: alarm.colorRegion,
            busRouteId: alarm.busRouteId
        ) {
            alarm.congestionText = info.text
        }
        alarm.remainingStops = computedRemaining
        alarm.isArrived = isArrivedNow
        if isArrivedNow, alarm.arrivedAt == nil {
            alarm.arrivedAt = Date()
        }
        alarm.updatedAt = Date()

        // 2전 -> 1전 -> 도착 마일스톤 도달 여부를 확인합니다.
        var newlyTriggeredMilestone: ArrivalMilestone?
        if let milestone = ArrivalMilestone.milestone(for: computedRemaining),
           !alarm.triggeredMilestones.contains(milestone) {
            alarm.triggeredMilestones.append(milestone)
            newlyTriggeredMilestone = milestone
        }

        if didFinishAfterTarget {
            if let milestone = newlyTriggeredMilestone {
                ArrivalAlarmAudioHaptics.playSoundAndVibration(for: milestone)
                if !isUsingLiveActivity || UIApplication.shared.applicationState != .active {
                    await ArrivalAlarmAudioHaptics.postLocalNotification(
                        for: alarm,
                        milestone: milestone,
                        identifier: milestoneNotificationId(alarmId: alarm.id, milestone: milestone)
                    )
                }
            }
            alarm.isActive = false
            await finishAlarmAfterPassingTarget(finalAlarm: alarm)
            return
        }

        alarm.isActive = true
        activeAlarm = alarm
        saveActiveAlarm()

        let locationChanged = (previousRemaining != alarm.remainingStops)
            || (previousStationName != alarm.currentStationName)
            || (previousAtStop != alarm.isAtStop)
            || (previousArrived != alarm.isArrived)

        if let milestone = newlyTriggeredMilestone {
            ArrivalAlarmAudioHaptics.playSoundAndVibration(for: milestone)
            if isUsingLiveActivity {
                await updateLiveActivity(for: alarm, alertMilestone: milestone)
            } else {
                await ArrivalAlarmAudioHaptics.postLocalNotification(
                    for: alarm,
                    milestone: milestone,
                    identifier: milestoneNotificationId(alarmId: alarm.id, milestone: milestone)
                )
            }
        } else if locationChanged {
            if isUsingLiveActivity {
                await updateLiveActivity(for: alarm, alertMilestone: nil)
            } else {
                await ArrivalAlarmAudioHaptics.postLocalNotification(
                    for: alarm,
                    milestone: nil,
                    identifier: statusNotificationId(alarmId: alarm.id)
                )
            }
        }
    }

    // 현재 진행 중이거나 완료된 하차알림을 종료하고 Live Activity 및 알림 배너를 정리합니다.
    func stopAlarm() async {
        await stopInternal(clearNotifications: true)
    }

    // 앱 포그라운드/백그라운드 전환에 맞춰 폴링·백그라운드 작업·Live Activity 상태를 동기화합니다.
    func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .active:
            endBackgroundTaskIfNeeded()
            guard let alarm = activeAlarm else { return }
            // 마지막 갱신 후 4시간이 지난 오래된 알람은 자동 정리합니다.
            if Date().timeIntervalSince(alarm.updatedAt) > 4 * 3600 {
                Task { await stopInternal(clearNotifications: true) }
                return
            }
            if alarm.isActive {
                isUsingLiveActivity = hasRunningLiveActivity(for: alarm.id)
                startPollingLoop()
                Task {
                    await refreshNow()
                }
            }
        case .background:
            if activeAlarm?.isActive == true {
                beginBackgroundTaskIfNeeded()
            }
        case .inactive:
            break
        @unknown default:
            break
        }
    }

    // MARK: 노선 실시간 데이터 조회 (설정 화면 공용)

    // 지정한 지역 API에서 노선의 경유 정류소 목록만 조회합니다.
    static func fetchRouteStations(
        routeId: String,
        region: SearchRegion
    ) async -> [RouteStation] {
        guard region.isEnabled else { return [] }
        switch region {
        case .SEOUL:
            let rawStations = await SeoulBusService.shared.fetchRouteStations(busRouteId: routeId)
            return rawStations.sorted { $0.order < $1.order }
        case .INCHEON:
            let rawStations = await IncheonBusService.shared.fetchRouteStations(routeId: routeId)
            return rawStations.sorted { $0.order < $1.order }
        case .GYEONGGI:
            let rawStations = (try? await GyeonggiBusService.shared.fetchRouteStations(routeId: routeId)) ?? []
            return rawStations.sorted { $0.order < $1.order }
        }
    }

    // 지정한 지역 API에서 노선의 경유 정류소와 실시간 버스 위치를 함께 조회합니다.
    static func fetchRouteSnapshot(
        routeId: String,
        region: SearchRegion,
        cachedStations: [RouteStation] = []
    ) async -> (stations: [RouteStation], positions: [BusPosition]) {
        guard region.isEnabled else {
            return (cachedStations, [])
        }
        switch region {
        case .SEOUL:
            let seoul = SeoulBusService.shared
            async let stationsTask: [RouteStation] = cachedStations.isEmpty
                ? await seoul.fetchRouteStations(busRouteId: routeId)
                : cachedStations
            async let positionsTask: [BusPosition] = await seoul.fetchBusPositions(busRouteId: routeId)
            let rawStations = await stationsTask
            let rawPositions = await positionsTask
            let resolved = rawStations.isEmpty ? cachedStations : rawStations
            return (resolved.sorted { $0.order < $1.order }, rawPositions)

        case .INCHEON:
            let incheon = IncheonBusService.shared
            async let stationsTask: [RouteStation] = cachedStations.isEmpty
                ? await incheon.fetchRouteStations(routeId: routeId)
                : cachedStations
            async let positionsTask: [BusPosition] = await incheon.fetchBusPositions(routeId: routeId)
            let rawStations = await stationsTask
            let rawPositions = await positionsTask
            let resolved = rawStations.isEmpty ? cachedStations : rawStations
            return (resolved.sorted { $0.order < $1.order }, rawPositions)

        case .GYEONGGI:
            let gyeonggi = GyeonggiBusService.shared
            async let stationsTask: [RouteStation] = cachedStations.isEmpty
                ? ((try? await gyeonggi.fetchRouteStations(routeId: routeId)) ?? [])
                : cachedStations
            async let positionsTask: [BusPosition] = (try? await gyeonggi.fetchBusPositions(routeId: routeId)) ?? []
            let rawStations = await stationsTask
            let rawPositions = await positionsTask
            let resolved = rawStations.isEmpty ? cachedStations : rawStations
            return (resolved.sorted { $0.order < $1.order }, rawPositions)
        }
    }

    // MARK: 내부 폴링 및 정류소·차량 매칭

    private func startPollingLoop() {
        pollingTask?.cancel()
        pollingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self, self.activeAlarm?.isActive == true else {
                    break
                }
                await self.refreshNow()
            }
        }
    }

    private func stopInternal(clearNotifications: Bool) async {
        pollingTask?.cancel()
        pollingTask = nil
        endBackgroundTaskIfNeeded()
        consecutiveMissingCountAfterArrival = 0
        activeAlarm = nil
        routeStations = []
        routeBusPositions = []
        lastStatusNotice = nil
        isUsingLiveActivity = false
        defaults.removeObject(forKey: storageKey)

        for activity in Activity<ArrivalAlarmAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        if clearNotifications {
            await ArrivalAlarmAudioHaptics.removeAllArrivalNotifications()
        }
    }

    // 하차 정류장 다음(+1) 정류장 도착 또는 종점 운행 종료 시 다이나믹 아일랜드와 하차알림을 즉시 종료합니다.
    private func finishAlarmAfterPassingTarget(finalAlarm: ArrivalAlarm) async {
        pollingTask?.cancel()
        pollingTask = nil
        endBackgroundTaskIfNeeded()
        consecutiveMissingCountAfterArrival = 0
        activeAlarm = nil
        routeStations = []
        routeBusPositions = []
        lastStatusNotice = nil
        isUsingLiveActivity = false
        defaults.removeObject(forKey: storageKey)

        let finalContent = ActivityContent(state: finalAlarm.makeContentState(), staleDate: nil)
        for activity in Activity<ArrivalAlarmAttributes>.activities {
            await activity.end(finalContent, dismissalPolicy: .immediate)
        }

        let statusId = statusNotificationId(alarmId: finalAlarm.id)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [statusId])
        center.removeDeliveredNotifications(withIdentifiers: [statusId])
    }

    private func matchBoardedBus(for alarm: ArrivalAlarm, in positions: [BusPosition]) -> BusPosition? {
        let targetVehicleId = alarm.vehicleId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !targetVehicleId.isEmpty,
           let byId = positions.first(where: { $0.vehicleId.trimmingCharacters(in: .whitespacesAndNewlines) == targetVehicleId }) {
            return byId
        }
        let targetPlate = alarm.plateNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        if !targetPlate.isEmpty,
           let byPlate = positions.first(where: { $0.plateNumber.trimmingCharacters(in: .whitespacesAndNewlines) == targetPlate }) {
            return byPlate
        }
        return nil
    }

    private func findStationIndex(order: Int, stationId: String, in stations: [RouteStation]) -> Int? {
        if order > 0, let idx = stations.firstIndex(where: { $0.order == order }) {
            return idx
        }
        let cleanId = canonicalBusRouteId(stationId)
        if !cleanId.isEmpty {
            return stations.firstIndex(where: { canonicalBusRouteId($0.stationId) == cleanId })
        }
        return nil
    }

    private func findBusIndex(
        for bus: BusPosition,
        targetIndex: Int,
        preferAfterTarget: Bool = false,
        in stations: [RouteStation]
    ) -> Int? {
        if bus.sectionOrder > 0, let idx = stations.firstIndex(where: { $0.order == bus.sectionOrder }) {
            return idx
        }
        let cleanBusStop = canonicalBusRouteId(bus.stationId)
        guard !cleanBusStop.isEmpty else { return nil }
        let candidates = stations.indices.filter { canonicalBusRouteId(stations[$0].stationId) == cleanBusStop }
        if candidates.count <= 1 {
            return candidates.first
        }
        if preferAfterTarget, let after = candidates.first(where: { $0 >= targetIndex }) {
            return after
        }
        return candidates.last(where: { $0 <= targetIndex }) ?? candidates.first
    }

    private func resolveStationName(for bus: BusPosition, in stations: [RouteStation]) -> String {
        if let byOrder = stations.first(where: { $0.order == bus.sectionOrder }) {
            return byOrder.stationName
        }
        let cleanId = canonicalBusRouteId(bus.stationId)
        if !cleanId.isEmpty, let byId = stations.first(where: { canonicalBusRouteId($0.stationId) == cleanId }) {
            return byId.stationName
        }
        return bus.stationName
    }

    // MARK: Live Activity 및 로컬 알림 제어

    private func hasRunningLiveActivity(for alarmId: String) -> Bool {
        Activity<ArrivalAlarmAttributes>.activities.contains {
            $0.attributes.alarmId == alarmId && $0.activityState != .ended && $0.activityState != .dismissed
        }
    }

    private func startLiveActivityIfSupported(for alarm: ArrivalAlarm) async -> Bool {
        guard DynamicIslandSupport.hasDynamicIsland,
              ActivityAuthorizationInfo().areActivitiesEnabled else {
            return false
        }

        let attributes = alarm.makeActivityAttributes()
        let content = ActivityContent(state: alarm.makeContentState(), staleDate: Date().addingTimeInterval(90))
        do {
            _ = try Activity<ArrivalAlarmAttributes>.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            return true
        } catch {
            return false
        }
    }

    private func updateLiveActivity(for alarm: ArrivalAlarm, alertMilestone: ArrivalMilestone?) async {
        let matching = Activity<ArrivalAlarmAttributes>.activities.filter {
            $0.attributes.alarmId == alarm.id && $0.activityState != .ended && $0.activityState != .dismissed
        }
        guard !matching.isEmpty else {
            isUsingLiveActivity = false
            await ArrivalAlarmAudioHaptics.postLocalNotification(
                for: alarm,
                milestone: alertMilestone,
                identifier: alertMilestone.map { milestoneNotificationId(alarmId: alarm.id, milestone: $0) }
                    ?? statusNotificationId(alarmId: alarm.id)
            )
            return
        }

        let content = ActivityContent(
            state: alarm.makeContentState(),
            staleDate: alarm.isActive ? Date().addingTimeInterval(90) : nil
        )
        let alertConfig: AlertConfiguration?
        if alertMilestone != nil {
            let texts = ArrivalAlarmPresentation.notificationStrings(for: alarm)
            alertConfig = AlertConfiguration(
                title: LocalizedStringResource(stringLiteral: texts.title),
                body: LocalizedStringResource(stringLiteral: "\(texts.subtitle)\n\(texts.body)"),
                sound: .default
            )
        } else {
            alertConfig = nil
        }

        for activity in matching {
            await activity.update(content, alertConfiguration: alertConfig)
        }
    }

    private func statusNotificationId(alarmId: String) -> String {
        "\(ArrivalAlarmAudioHaptics.requestPrefix)live_\(alarmId)"
    }

    private func milestoneNotificationId(alarmId: String, milestone: ArrivalMilestone) -> String {
        "\(ArrivalAlarmAudioHaptics.requestPrefix)milestone_\(alarmId)_\(milestone.rawValue)"
    }

    // MARK: 백그라운드 작업 수명 연장

    private func beginBackgroundTaskIfNeeded() {
        guard backgroundTaskId == .invalid else { return }
        backgroundTaskId = UIApplication.shared.beginBackgroundTask(withName: "IeumBusArrivalAlarm") { [weak self] in
            Task { @MainActor in
                self?.endBackgroundTaskIfNeeded()
            }
        }
    }

    private func endBackgroundTaskIfNeeded() {
        guard backgroundTaskId != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskId)
        backgroundTaskId = .invalid
    }

    // MARK: 영구 저장 및 복원

    private func loadSavedAlarm() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(ArrivalAlarm.self, from: data) else {
            activeAlarm = nil
            return
        }
        // 오래된 하차알림(4시간 초과)은 앱 실행 시 자동으로 비웁니다.
        if Date().timeIntervalSince(decoded.updatedAt) > 4 * 3600 {
            defaults.removeObject(forKey: storageKey)
            activeAlarm = nil
            return
        }
        activeAlarm = decoded
        isUsingLiveActivity = hasRunningLiveActivity(for: decoded.id)
        if decoded.isActive {
            startPollingLoop()
        }
    }

    private func saveActiveAlarm() {
        guard let activeAlarm,
              let data = try? JSONEncoder().encode(activeAlarm) else {
            defaults.removeObject(forKey: storageKey)
            return
        }
        defaults.set(data, forKey: storageKey)
    }
}

// MARK: - 애플 정책 경고 배너 (공용)

// 하차알림 설정 및 실행 화면에 공통으로 노출하는 애플 정책(앱 실행 유지 필요) 안내 본문입니다.
private struct ArrivalAlarmPolicyWarningContent: View {
    @Environment(\.busOniColors) private var colors

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)
                .frame(width: 34, height: 34)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text("앱 실행 유지 안내")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(colors.onSurface)

                Text("Apple 정책상 앱을 열어두지 않거나 앱을 완전히 종료하면 하차알림을 이용할 수 없으며, 백그라운드 실행 제한으로 인해 장거리 노선은 알림이 원할하지 않을 수 있습니다.")
                    .font(.caption)
                    .foregroundStyle(colors.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// 일반 목록에서 독립 카드 형태로 표시할 때 사용하는 애플 정책 안내 카드입니다.
struct ArrivalAlarmPolicyWarningCard: View {
    @Environment(\.busOniColors) private var colors

    var body: some View {
        let cornerRadius: CGFloat = AppLayoutMetrics.cardCornerRadius
        ArrivalAlarmPolicyWarningContent()
            .padding(14)
            .busOniCardSurface(cornerRadius: cornerRadius)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
            )
    }
}

// MARK: - 하차알림 탭 본문 섹션

// 알림 탭의 공용 스크롤 목록 안에서 '하차알림' 세그먼트 본문 섹션(정책 안내·진행 중 카드·즐겨찾기 빠른 설정)을 제공합니다.
struct ArrivalAlarmContentSections: View {
    let onOpenRoute: (ArrivalAlarm) -> Void
    let onStartSetup: (ArrivalAlarmPreselection?) -> Void

    private let alarmStore = ArrivalAlarmStore.shared
    private let favoriteStore = FavoriteBusStore.shared
    private let translator = OnDeviceBusTranslator.shared

    @Environment(\.busOniColors) private var colors
    @Environment(\.busOniIsExpandedWorkspace) private var isExpandedWorkspace

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 애플 정책상 앱을 열어두지 않거나 완전히 종료하면 하차알림을 사용할 수 없음을 항상 안내합니다.
            ArrivalAlarmPolicyWarningCard()

            if let active = alarmStore.activeAlarm {
                VStack(alignment: .leading, spacing: 8) {
                    Text(active.isArrived ? "도착 완료" : "진행 중인 하차알림")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.top, 4)

                    ArrivalAlarmActiveCard(
                        alarm: active,
                        isRefreshing: alarmStore.isRefreshing,
                        isUsingLiveActivity: alarmStore.isUsingLiveActivity,
                        statusNotice: alarmStore.lastStatusNotice,
                        onRefresh: {
                            Task { await alarmStore.refreshNow() }
                        },
                        onOpenRoute: {
                            onOpenRoute(active)
                        },
                        onStop: {
                            Task { await alarmStore.stopAlarm() }
                        }
                    )
                }
            } else {
                emptyStateCard
            }

            // 즐겨찾기 노선이 있으면 빠르게 해당 노선으로 하차알림을 설정할 수 있도록 제공합니다.
            let uniqueRoutes = deduplicatedFavoriteRoutes()
            if !uniqueRoutes.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("즐겨찾기 노선으로 빠른 설정")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.top, 4)

                    if isExpandedWorkspace {
                        let columns = [
                            GridItem(.adaptive(minimum: 260, maximum: 440), spacing: 12, alignment: .top)
                        ]
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                            ForEach(uniqueRoutes) { route in
                                favoriteQuickStartRow(route)
                            }
                        }
                    } else {
                        ForEach(uniqueRoutes) { route in
                            favoriteQuickStartRow(route)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyStateCard: some View {
        VStack(spacing: 14) {
            // ContentUnavailableView는 자체 상하 여백이 크게 잡혀 카드 내부가 과도하게 길어지므로 컴팩트 스택으로 배치합니다.
            VStack(spacing: 8) {
                Image(systemName: "figure.walk.arrival")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(colors.onSurfaceVariant)
                    .padding(.bottom, 2)

                Text("진행 중인 하차알림이 없어요")
                    .font(.headline)
                    .foregroundStyle(colors.onSurface)
                    .multilineTextAlignment(.center)

                Text(
                    DynamicIslandSupport.hasDynamicIsland
                        ? "탑승한 버스와 하차 정류소를 고르면 다이나믹 아일랜드와 2전·1전·도착 진동 알림으로 안내해 드려요."
                        : "탑승한 버스와 하차 정류소를 고르면 상단 알림과 2전·1전·도착 진동 알림으로 안내해 드려요."
                )
                .font(.footnote)
                .foregroundStyle(colors.onSurfaceVariant)
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 6)

            Button {
                onStartSetup(nil)
            } label: {
                Label("하차알림 설정하기", systemImage: "plus.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(colors.primary)
        }
        .padding(14)
        .busOniCardSurface()
    }

    private func favoriteQuickStartRow(_ route: ArrivalRouteOption) -> some View {
        let busColor = getBusTypeColor(route.displayBusType, region: route.colorRegion, colors: colors)
        let displayNumber = translator.displayRouteName(route.busNumber)

        return Button {
            onStartSetup(ArrivalAlarmPreselection(route: route, bus: nil))
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(displayNumber)
                            .font(.headline.bold())
                            .foregroundStyle(busColor)

                        if !route.displayBusType.isEmpty {
                            BusTypeBadge(
                                busType: route.displayBusType,
                                fontSize: 10,
                                region: route.colorRegion
                            )
                        }
                    }

                    if !route.destination.isEmpty {
                        Text(formatArrivalRouteDestination(route.destination, translator: translator))
                            .font(.caption)
                            .foregroundStyle(colors.onSurfaceVariant)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text("설정")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(colors.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(colors.primary.opacity(0.12), in: Capsule())
            }
            .padding(14)
            .busOniCardSurface()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
    }

    private func deduplicatedFavoriteRoutes() -> [ArrivalRouteOption] {
        var seen: Set<String> = []
        var result: [ArrivalRouteOption] = []
        for fav in favoriteStore.favorites {
            let option = ArrivalRouteOption(favorite: fav)
            if seen.insert(option.id).inserted {
                result.append(option)
            }
        }
        return result
    }
}

// MARK: - 진행 중 하차알림 카드

// 현재 추적 중인 노선·탑승 버스 정보·남은 정류소·현재/하차 정류소 및 제어 버튼을 표시하는 카드입니다.
struct ArrivalAlarmActiveCard: View {
    let alarm: ArrivalAlarm
    let isRefreshing: Bool
    let isUsingLiveActivity: Bool
    let statusNotice: String?
    let onRefresh: () -> Void
    let onOpenRoute: () -> Void
    let onStop: () -> Void

    @Environment(\.busOniColors) private var colors
    private let translator = OnDeviceBusTranslator.shared

    var body: some View {
        let busColor = getBusTypeColor(alarm.displayBusType, region: alarm.colorRegion, colors: colors)
        let displayBusNumber = translator.displayRouteName(alarm.busNumber)
        let remainingDetail = ArrivalAlarmPresentation.detailRemainingText(for: alarm)
        let vehicleSummary = ArrivalAlarmPresentation.boardedVehicleSummary(for: alarm)
        let currentText = ArrivalAlarmPresentation.currentLocationText(for: alarm)
        let targetText = ArrivalAlarmPresentation.targetStopText(for: alarm)
        let badgeAccent: Color = (alarm.isArrived || alarm.remainingStops <= 1)
            ? .red
            : (alarm.remainingStops == 2 ? .orange : busColor)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(displayBusNumber)
                    .font(.title2.bold())
                    .foregroundStyle(busColor)

                if !alarm.displayBusType.isEmpty {
                    BusTypeBadge(
                        busType: alarm.displayBusType,
                        fontSize: 10,
                        region: alarm.colorRegion
                    )
                }

                Spacer()

                Text(remainingDetail)
                    .font(.subheadline.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(badgeAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(badgeAccent.opacity(0.14), in: Capsule())
            }

            // 탑승 차량 정보
            HStack(spacing: 6) {
                Image(systemName: isHangangBusRoute(displayType: alarm.displayBusType, routeType: alarm.routeType, busNumber: alarm.busNumber) ? "ferry.fill" : "bus.fill")
                    .font(.subheadline)
                    .foregroundStyle(busColor)

                Text(vehicleSummary)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(colors.onSurface)
            }

            // 현재 위치 및 하차 목표 정류소
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("현재")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(colors.onSurfaceVariant)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(colors.surfaceContainerHighest, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    Text(currentText)
                        .font(.caption)
                        .foregroundStyle(colors.onSurfaceVariant)
                }

                HStack(spacing: 6) {
                    Text("하차")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(colors.primary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(colors.primary.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    Text(targetText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(colors.onSurface)
                }
            }

            // 실행 방식 안내 배지 (다이나믹 아일랜드 vs 상단 알림)
            HStack(spacing: 6) {
                Image(systemName: isUsingLiveActivity ? "island.fill" : "bell.badge.fill")
                    .font(.caption)
                    .foregroundStyle(colors.primary)

                Text(
                    alarm.isArrived
                        ? (isUsingLiveActivity
                            ? "다이나믹 아일랜드 '도착' 표시 중 · 다음 정류소 도착 시 자동 종료"
                            : "하차 정류소 도착 · 다음 정류소 도착 시 자동 종료")
                        : (isUsingLiveActivity
                            ? "다이나믹 아일랜드 표시 중 · 2전·1전·도착 시 소리 및 진동 알림"
                            : "상단 알림 모드 실행 중 · 2전·1전·도착 시 소리 및 진동 알림")
                )
                .font(.caption2)
                .foregroundStyle(colors.onSurfaceVariant)
            }

            if let statusNotice, !statusNotice.isEmpty {
                Text(statusNotice)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 6) {
                Button(action: onRefresh) {
                    HStack(spacing: 4) {
                        if isRefreshing {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text("위치 갱신")
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle((isRefreshing || !alarm.isActive) ? colors.onSurfaceVariant.opacity(0.6) : colors.primary)
                    .frame(maxWidth: .infinity, minHeight: 16)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 9)
                    .background(
                        (isRefreshing || !alarm.isActive) ? colors.surfaceContainerHighest : colors.primary.opacity(0.12),
                        in: Capsule()
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .disabled(isRefreshing || !alarm.isActive)

                Button(action: onOpenRoute) {
                    HStack(spacing: 4) {
                        Image(systemName: "map")
                        Text("노선 보기")
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(colors.primary)
                    .frame(maxWidth: .infinity, minHeight: 16)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 9)
                    .background(colors.primary.opacity(0.12), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)

                Button(role: .destructive, action: onStop) {
                    HStack(spacing: 4) {
                        Image(systemName: "xmark.circle")
                        Text("종료")
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.red)
                    .frame(maxWidth: .infinity, minHeight: 16)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 9)
                    .background(Color.red.opacity(0.12), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
            }
        }
        .padding(14)
        .busOniCardSurface()
    }
}

// MARK: - 하차알림 설정 시트 및 본문 뷰

// 모달 시트 안에서 하차알림 설정 화면을 표시하는 래퍼 뷰입니다.
struct ArrivalAlarmEditorSheet: View {
    var preselection: ArrivalAlarmPreselection? = nil
    let onPermissionDenied: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ArrivalAlarmEditorView(
                preselection: preselection,
                showsNavigationChrome: true,
                onClose: {
                    dismiss()
                },
                onPermissionDenied: onPermissionDenied
            )
        }
    }
}

// 하차알림 설정 폼 내부에서 이동할 단계(노선 / 탑승 버스 / 하차 정류소) 열거형입니다.
private enum ArrivalEditorPickerStep: String, Identifiable, Hashable {
    case route
    case bus
    case stop

    var id: String { rawValue }
}

// 노선 선택, 탑승 차량 선택, 하차 정류소 선택, 애플 정책 안내를 제공하는 하차알림 설정 본문 뷰입니다.
struct ArrivalAlarmEditorView: View {
    var preselection: ArrivalAlarmPreselection? = nil
    let showsNavigationChrome: Bool
    let onClose: () -> Void
    let onPermissionDenied: () -> Void

    private let alarmStore = ArrivalAlarmStore.shared
    private let translator = OnDeviceBusTranslator.shared

    @Environment(\.busOniColors) private var colors

    @State private var selectedRoute: ArrivalRouteOption?
    @State private var selectedBus: BusPosition?
    @State private var selectedTargetStation: RouteStation?

    @State private var stations: [RouteStation] = []
    @State private var busPositions: [BusPosition] = []
    @State private var loadedRouteId: String? = nil
    @State private var isLoadingRouteData = false
    @State private var isStarting = false
    @State private var activePickerStep: ArrivalEditorPickerStep? = nil
    @State private var showDuplicateAlarmAlert = false

    init(
        preselection: ArrivalAlarmPreselection? = nil,
        showsNavigationChrome: Bool,
        onClose: @escaping () -> Void,
        onPermissionDenied: @escaping () -> Void
    ) {
        self.preselection = preselection
        self.showsNavigationChrome = showsNavigationChrome
        self.onClose = onClose
        self.onPermissionDenied = onPermissionDenied
        _selectedRoute = State(initialValue: preselection?.route)
        _selectedBus = State(initialValue: preselection?.bus)
    }

    private var canStart: Bool {
        selectedRoute != nil && selectedBus != nil && selectedTargetStation != nil && !isStarting
    }

    var body: some View {
        Form {
            // 애플 정책 안내 배너를 최상단에 Form 섹션 카드 형태로 배치해 좌우 잘림 없이 노출합니다.
            Section {
                ArrivalAlarmPolicyWarningContent()
                    .padding(.vertical, 4)
                    .listRowBackground(colors.cardBackground)
            }

            // 단계 1: 노선 선택
            Section("1. 노선 선택") {
                pickerRowButton(step: .route) {
                    routeSelectionPreview
                }
                .listRowBackground(colors.cardBackground)
            }

            // 단계 2: 탑승 중인 버스 선택
            if let route = selectedRoute {
                Section("2. 탑승한 버스 선택") {
                    busCardContent(route: route)
                        .padding(.vertical, 4)
                        .listRowBackground(colors.cardBackground)
                }
            }

            // 단계 3: 하차할 정류소 선택
            if selectedRoute != nil, let bus = selectedBus {
                Section("3. 하차 정류소 선택") {
                    targetStopCardContent(bus: bus)
                        .listRowBackground(colors.cardBackground)
                }
            }

            // 알림 방식 요약 안내
            Section("알림 안내") {
                arrivalGuideLabel1
                    .listRowBackground(colors.cardBackground)

                arrivalGuideLabel2
                    .listRowBackground(colors.cardBackground)
            }

            // 스크롤 맨 아래에 하차알림 시작 버튼을 배치합니다.
            Section {
                bottomStartBar
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .scrollContentBackground(.hidden)
        .busOniPanelBackground()
        .containerBackground(colors.background, for: .navigation)
        .navigationTitle("하차알림 설정")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $activePickerStep) { step in
            pickerDestinationView(for: step)
        }
        .toolbar {
            if showsNavigationChrome {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") {
                        onClose()
                    }
                }
            }
        }
        .task(id: selectedRoute?.id ?? "") {
            guard let route = selectedRoute else {
                loadedRouteId = nil
                stations = []
                busPositions = []
                selectedBus = nil
                selectedTargetStation = nil
                return
            }
            // 차량·정류소 선택 화면에서 돌아올 때 같은 노선을 다시 불러와 선택된 탑승 버스가 사라지지 않도록 방지합니다.
            guard loadedRouteId != route.id else { return }
            await loadRouteDetails(for: route, resetSelections: true)
        }
        .onChange(of: selectedBus?.id) { _, _ in
            // 차량을 새로 고르면 이전 차량 기준의 하차 정류소가 현재 차량보다 뒤쪽에 있을 수 있으므로 검증합니다.
            if let bus = selectedBus, let target = selectedTargetStation, target.order <= bus.sectionOrder {
                selectedTargetStation = nil
            }
        }
        // 설정 화면이 열린 뒤에도 이미 등록된 하차알림이 있는 경우 중복 시작을 차단하고 경고 팝업을 띄웁니다.
        .alert(
            ArrivalAlarmPresentation.duplicateAlarmWarningTitle,
            isPresented: $showDuplicateAlarmAlert
        ) {
            Button("확인", role: .cancel) {}
        } message: {
            Text(ArrivalAlarmPresentation.duplicateAlarmWarningMessage(for: alarmStore.activeAlarm))
        }
        .onChange(of: TabNavigationManager.shared.resetEventCounter) { _, _ in
            if TabNavigationManager.shared.resetEventTab == 1 {
                activePickerStep = nil
                showDuplicateAlarmAlert = false
            }
        }
    }

    @ViewBuilder
    private func busCardContent(route: ArrivalRouteOption) -> some View {
        if isLoadingRouteData {
            HStack(spacing: 10) {
                ProgressView()
                Text("실시간 운행 차량을 불러오는 중...")
                    .font(.subheadline)
                    .foregroundStyle(colors.onSurfaceVariant)
            }
        } else if busPositions.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("현재 운행 중인 버스가 없어요")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(colors.onSurface)
                Button("다시 조회") {
                    Task { await loadRouteDetails(for: route, resetSelections: false) }
                }
                .font(.caption.weight(.semibold))
            }
        } else {
            pickerRowButton(step: .bus) {
                busSelectionPreview(route: route)
            }
        }
    }

    @ViewBuilder
    private func targetStopCardContent(bus: BusPosition) -> some View {
        if stations.isEmpty {
            Text("경유 정류소 목록을 확인할 수 없습니다.")
                .font(.subheadline)
                .foregroundStyle(colors.onSurfaceVariant)
        } else {
            pickerRowButton(step: .stop) {
                targetStopSelectionPreview(bus: bus)
            }
        }
    }

    private var arrivalGuideLabel1: some View {
        Label(
            DynamicIslandSupport.hasDynamicIsland
                ? "다이나믹 아일랜드 왼쪽에 버스번호, 오른쪽에 남은 정류소가 표시되며 길게 누르면 탑승 차량 정보가 나타납니다."
                : "다이나믹 아일랜드를 지원하지 않는 기기에서는 상단 알림으로 다이나믹 아일랜드와 동일한 탑승 차량 정보가 표시됩니다.",
            systemImage: DynamicIslandSupport.hasDynamicIsland ? "island.fill" : "bell.badge.fill"
        )
        .font(.caption)
        .foregroundStyle(colors.onSurfaceVariant)
    }

    private var arrivalGuideLabel2: some View {
        Label(
            "하차 정류소 2전, 1전, 도착 시점에 소리와 진동 알림이 울리며, 도착 후 다음 정류소에 도착하면 자동으로 종료됩니다.",
            systemImage: "speaker.wave.2.fill"
        )
        .font(.caption)
        .foregroundStyle(colors.onSurfaceVariant)
    }

    private func pickerRowButton<LabelContent: View>(
        step: ArrivalEditorPickerStep,
        @ViewBuilder label: () -> LabelContent
    ) -> some View {
        Button {
            activePickerStep = step
        } label: {
            HStack(spacing: 10) {
                label()
                    .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(colors.onSurfaceVariant.opacity(0.65))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func pickerDestinationView(for step: ArrivalEditorPickerStep) -> some View {
        switch step {
        case .route:
            ArrivalRoutePickerView(
                selectedRoute: $selectedRoute,
                onDismissPicker: { activePickerStep = nil }
            )
        case .bus:
            if let route = selectedRoute {
                ArrivalBusPickerView(
                    route: route,
                    buses: busPositions,
                    stations: stations,
                    selectedBus: $selectedBus,
                    onDismissPicker: { activePickerStep = nil }
                )
            }
        case .stop:
            if let route = selectedRoute, let bus = selectedBus {
                ArrivalStopPickerView(
                    route: route,
                    bus: bus,
                    stations: stations,
                    selectedStation: $selectedTargetStation,
                    onDismissPicker: { activePickerStep = nil }
                )
            }
        }
    }

    @ViewBuilder
    private var routeSelectionPreview: some View {
        if let route = selectedRoute {
            let busColor = getBusTypeColor(route.displayBusType, region: route.colorRegion, colors: colors)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(translator.displayRouteName(route.busNumber))
                        .font(.headline.bold())
                        .foregroundStyle(busColor)
                    if !route.displayBusType.isEmpty {
                        BusTypeBadge(busType: route.displayBusType, fontSize: 10, region: route.colorRegion)
                    }
                }
                if !route.destination.isEmpty {
                    Text(formatArrivalRouteDestination(route.destination, translator: translator))
                        .font(.caption)
                        .foregroundStyle(colors.onSurfaceVariant)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 2)
        } else {
            Text("노선 검색 또는 선택")
                .foregroundStyle(colors.onSurfaceVariant)
        }
    }

    @ViewBuilder
    private func busSelectionPreview(route: ArrivalRouteOption) -> some View {
        if let bus = selectedBus {
            let busColor = getBusTypeColor(route.displayBusType, region: route.colorRegion, colors: colors)
            let stationName = stationNameForBus(bus)
            let vehicleLabel = vehicleTypeLabel(
                type: bus.busType,
                displayType: route.displayBusType,
                routeType: route.routeType,
                busNumber: route.busNumber,
                region: route.region,
                apiSource: route.apiSource
            )
            let congestionInfo = congestionDisplayInfo(
                congestion: busPositionCongestionValue(
                    bus: bus,
                    displayType: route.displayBusType,
                    region: route.colorRegion
                ),
                busNumber: route.busNumber,
                routeType: route.routeType,
                displayType: route.displayBusType,
                region: route.colorRegion,
                busRouteId: route.busRouteId
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(bus.plateNumber.isEmpty ? String(localized: "차량 번호 미확인") : bus.plateNumber)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(colors.onSurface)

                    if let vehicleLabel {
                        BusAttributeTag(text: localizedVehicleTypeLabel(vehicleLabel), accentColor: busColor)
                    }
                    if bus.isLastBus {
                        BusAttributeTag(text: String(localized: "막차"), accentColor: busColor)
                    }
                    if let congestionInfo {
                        BusAttributeTag(text: congestionInfo.text, accentColor: congestionInfo.color)
                    }
                }

                Text(
                    stationName.isEmpty
                        ? String(localized: "현재 위치 확인 중")
                        : "\(translator.displayStationName(stationName)) (\(bus.isArrivedAtStop ? String(localized: "정차 중") : String(localized: "이동 중")))"
                )
                .font(.caption)
                .foregroundStyle(colors.onSurfaceVariant)
            }
            .padding(.vertical, 2)
        } else {
            Text("현재 운행 차량 선택 (\(busPositions.count)대)")
                .foregroundStyle(colors.onSurfaceVariant)
        }
    }

    @ViewBuilder
    private func targetStopSelectionPreview(bus: BusPosition) -> some View {
        if let target = selectedTargetStation {
            let cleanArs = formatDisplayArsId(target.arsId)
            let remaining = max(target.order - bus.sectionOrder, 0)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(translator.displayStationName(target.stationName))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(colors.onSurface)
                    if remaining > 0 {
                        Text("\(remaining)정류소 후")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(colors.primary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(colors.primary.opacity(0.12), in: Capsule())
                    }
                }
                if !cleanArs.isEmpty {
                    Text("ARS \(cleanArs)")
                        .font(.caption)
                        .foregroundStyle(colors.onSurfaceVariant)
                }
            }
            .padding(.vertical, 2)
        } else {
            Text("내릴 정류소 선택")
                .foregroundStyle(colors.onSurfaceVariant)
        }
    }

    private var bottomStartBar: some View {
        Button {
            startAction()
        } label: {
            HStack(spacing: 8) {
                if isStarting {
                    ProgressView()
                        .tint(colors.onPrimary)
                }
                Text("하차알림 시작")
                    .font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
        .buttonStyle(.borderedProminent)
        .tint(colors.primary)
        .disabled(!canStart)
        .padding(.vertical, 4)
    }

    private func loadRouteDetails(for route: ArrivalRouteOption, resetSelections: Bool) async {
        isLoadingRouteData = true
        defer { isLoadingRouteData = false }

        if resetSelections {
            let preBus = (preselection?.route.id == route.id) ? preselection?.bus : nil
            selectedBus = preBus
            selectedTargetStation = nil
        }

        let snapshot = await ArrivalAlarmStore.fetchRouteSnapshot(
            routeId: route.busRouteId,
            region: route.resolvedRegionProvider
        )
        guard !Task.isCancelled else { return }

        stations = snapshot.stations
        busPositions = snapshot.positions.sorted { $0.sectionOrder < $1.sectionOrder }
        loadedRouteId = route.id

        if let currentBus = selectedBus {
            let matched = busPositions.first(where: {
                (!$0.vehicleId.isEmpty && $0.vehicleId == currentBus.vehicleId) ||
                (!$0.plateNumber.isEmpty && $0.plateNumber == currentBus.plateNumber)
            })
            selectedBus = matched ?? currentBus
        }

        if let target = selectedTargetStation {
            if let matchedTarget = stations.first(where: {
                $0.id == target.id || ($0.order == target.order && $0.stationId == target.stationId)
            }) {
                selectedTargetStation = matchedTarget
            }
        }
    }

    private func stationNameForBus(_ bus: BusPosition) -> String {
        if let match = stations.first(where: { $0.order == bus.sectionOrder }) {
            return match.stationName
        }
        let cleanId = canonicalBusRouteId(bus.stationId)
        if !cleanId.isEmpty, let match = stations.first(where: { canonicalBusRouteId($0.stationId) == cleanId }) {
            return match.stationName
        }
        return bus.stationName
    }

    private func startAction() {
        guard alarmStore.activeAlarm == nil else {
            showDuplicateAlarmAlert = true
            return
        }
        guard let route = selectedRoute,
              let bus = selectedBus,
              let targetStation = selectedTargetStation,
              !isStarting else {
            return
        }
        isStarting = true

        Task {
            defer { isStarting = false }
            let status = await alarmStore.startAlarm(
                route: route,
                bus: bus,
                targetStation: targetStation,
                stations: stations,
                busPositions: busPositions
            )
            onClose()
            if status == .denied {
                onPermissionDenied()
            }
        }
    }
}

// MARK: - 노선·차량·하차 정류소 선택 하위 피커 뷰

// 즐겨찾기 및 키워드 검색으로 알림 대상 노선을 선택하는 공용 피커 화면입니다.
struct ArrivalRoutePickerView: View {
    // 지역별로 묶은 검색 노선 섹션 모델입니다.
    private struct SearchRegionSection: Identifiable {
        let providerKey: String
        let title: String
        let routes: [ArrivalRouteOption]

        var id: String { providerKey }
    }

    @Binding var selectedRoute: ArrivalRouteOption?
    let onDismissPicker: () -> Void

    private let favoriteStore = FavoriteBusStore.shared
    private let translator = OnDeviceBusTranslator.shared
    @Environment(\.busOniColors) private var colors

    @State private var searchText = ""
    @State private var searchResults: [ArrivalRouteOption] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?
    // 검색된 노선 내부 지역별(서울·인천·경기) 박스의 접기/펼치기 상태입니다.
    @State private var expandedSearchRegions: [String: Bool] = [:]

    private var favoriteRoutes: [ArrivalRouteOption] {
        var seen: Set<String> = []
        var list: [ArrivalRouteOption] = []
        for fav in favoriteStore.favorites {
            let opt = ArrivalRouteOption(favorite: fav)
            if seen.insert(opt.id).inserted {
                list.append(opt)
            }
        }
        return list
    }

    // 검색된 노선 목록을 서울·인천·경기 제공처 순서로 그룹화합니다.
    private var searchRegionSections: [SearchRegionSection] {
        guard !searchResults.isEmpty else { return [] }
        let byProvider = Dictionary(grouping: searchResults) { route in
            let key = metroProviderKey(route.apiSource, route.region)
            return key.isEmpty ? MetroProvider.seoul : key
        }
        return byProvider
            .sorted { metroProviderSortOrder($0.key) < metroProviderSortOrder($1.key) }
            .map { providerKey, routes in
                SearchRegionSection(
                    providerKey: providerKey,
                    title: busSectionTitle(for: providerKey),
                    routes: routes
                )
            }
    }

    var body: some View {
        let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        List {
            if !trimmedQuery.isEmpty {
                Section("검색된 노선") {
                    if isSearching && searchResults.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("노선을 검색하고 있습니다...")
                                .font(.subheadline)
                                .foregroundStyle(colors.onSurfaceVariant)
                        }
                        .listRowBackground(colors.cardBackground)
                    } else if searchResults.isEmpty {
                        Text("일치하는 노선이 없습니다.")
                            .font(.subheadline)
                            .foregroundStyle(colors.onSurfaceVariant)
                            .listRowBackground(colors.cardBackground)
                    } else {
                        // 검색된 노선 박스 내부에 서울·인천·경기 지역별 접기/펼치기 박스를 계층적으로 배치합니다.
                        VStack(spacing: 12) {
                            ForEach(searchRegionSections) { section in
                                let isRegionExpanded = expandedSearchRegions[section.providerKey] ?? true
                                VStack(spacing: 8) {
                                    RouteRegionSectionHeader(
                                        title: section.title,
                                        count: section.routes.count,
                                        expanded: isRegionExpanded
                                    ) {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            expandedSearchRegions[section.providerKey] = !isRegionExpanded
                                        }
                                    }

                                    if isRegionExpanded {
                                        VStack(spacing: 0) {
                                            ForEach(Array(section.routes.enumerated()), id: \.element.id) { idx, route in
                                                routeRowButton(route)
                                                    .padding(.horizontal, 14)
                                                    .padding(.vertical, 11)

                                                if idx < section.routes.count - 1 {
                                                    Divider()
                                                        .overlay(colors.outlineVariant.opacity(0.45))
                                                        .padding(.leading, 14)
                                                }
                                            }
                                        }
                                        .background(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .fill(colors.surfaceContainerHighest)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .stroke(colors.outlineVariant.opacity(0.35), lineWidth: 0.6)
                                        )
                                    }
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 12, leading: 14, bottom: 14, trailing: 14))
                        .listRowBackground(colors.cardBackground)
                    }
                }
            }

            if !favoriteRoutes.isEmpty {
                Section("즐겨찾기 노선") {
                    ForEach(favoriteRoutes) { route in
                        routeRow(route)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .busOniPanelBackground()
        .containerBackground(colors.background, for: .navigation)
        .navigationTitle("노선 선택")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "버스 번호 검색 (예: 150, 5535)"
        )
        .onChange(of: searchText) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                expandedSearchRegions.removeAll()
            }
            scheduleSearch(keyword: newValue)
        }
        .onDisappear {
            searchTask?.cancel()
        }
    }

    private func routeRow(_ route: ArrivalRouteOption) -> some View {
        routeRowButton(route)
            .listRowBackground(colors.cardBackground)
    }

    private func routeRowButton(_ route: ArrivalRouteOption) -> some View {
        let busColor = getBusTypeColor(route.displayBusType, region: route.colorRegion, colors: colors)
        let isChosen = selectedRoute?.id == route.id

        return Button {
            selectedRoute = route
            onDismissPicker()
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(translator.displayRouteName(route.busNumber))
                            .font(.headline.bold())
                            .foregroundStyle(busColor)
                        if !route.displayBusType.isEmpty {
                            BusTypeBadge(busType: route.displayBusType, fontSize: 10, region: route.colorRegion)
                        }
                    }
                    if !route.destination.isEmpty {
                        Text(formatArrivalRouteDestination(route.destination, translator: translator))
                            .font(.caption)
                            .foregroundStyle(colors.onSurfaceVariant)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if isChosen {
                    Image(systemName: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(colors.primary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func scheduleSearch(keyword: String) {
        searchTask?.cancel()
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = []
            isSearching = false
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            isSearching = true
            defer { isSearching = false }
            let coordinator = BusSearchCoordinator()
            if let rows = try? await coordinator.routes(keyword: trimmed, onPartial: { partial in
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    self.searchResults = deduplicatedRouteOptions(partial)
                }
            }) {
                guard !Task.isCancelled else { return }
                searchResults = deduplicatedRouteOptions(rows)
            }
        }
    }

    private func deduplicatedRouteOptions(_ rows: [StationSearchResult]) -> [ArrivalRouteOption] {
        var seen: Set<String> = []
        var list: [ArrivalRouteOption] = []
        for row in rows {
            let opt = ArrivalRouteOption(searchRoute: row)
            if seen.insert(opt.id).inserted {
                list.append(opt)
            }
        }
        return list
    }
}

// 선택한 노선 위에서 현재 운행 중인 버스 중 탑승한 차량을 선택하는 피커 화면입니다.
private struct ArrivalBusPickerView: View {
    let route: ArrivalRouteOption
    let buses: [BusPosition]
    let stations: [RouteStation]
    @Binding var selectedBus: BusPosition?
    let onDismissPicker: () -> Void

    private let translator = OnDeviceBusTranslator.shared
    @Environment(\.busOniColors) private var colors

    var body: some View {
        let busColor = getBusTypeColor(route.displayBusType, region: route.colorRegion, colors: colors)

        List {
            Section("현재 운행 차량 (\(buses.count)대)") {
                ForEach(Array(buses.enumerated()), id: \.offset) { _, bus in
                    busRowButton(bus, busColor: busColor)
                        .padding(.vertical, 2)
                        .listRowBackground(colors.cardBackground)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .busOniPanelBackground()
        .containerBackground(colors.background, for: .navigation)
        .navigationTitle("탑승 버스 선택")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func busRowButton(_ bus: BusPosition, busColor: Color) -> some View {
        let isChosen = selectedBus?.id == bus.id
        let currentStation = stationName(for: bus)
        let vehicleLabel = vehicleTypeLabel(
            type: bus.busType,
            displayType: route.displayBusType,
            routeType: route.routeType,
            busNumber: route.busNumber,
            region: route.region,
            apiSource: route.apiSource
        )
        let congestionInfo = congestionDisplayInfo(
            congestion: busPositionCongestionValue(
                bus: bus,
                displayType: route.displayBusType,
                region: route.colorRegion
            ),
            busNumber: route.busNumber,
            routeType: route.routeType,
            displayType: route.displayBusType,
            region: route.colorRegion,
            busRouteId: route.busRouteId
        )

        return Button {
            selectedBus = bus
            onDismissPicker()
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(bus.plateNumber.isEmpty ? String(localized: "차량 번호 미확인") : bus.plateNumber)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(colors.onSurface)

                        if let vehicleLabel {
                            BusAttributeTag(text: localizedVehicleTypeLabel(vehicleLabel), accentColor: busColor)
                        }
                        if bus.isLastBus {
                            BusAttributeTag(text: String(localized: "막차"), accentColor: busColor)
                        }
                        if let congestionInfo {
                            BusAttributeTag(text: congestionInfo.text, accentColor: congestionInfo.color)
                        }
                    }

                    Text(
                        currentStation.isEmpty
                            ? String(localized: "위치 확인 중")
                            : "\(translator.displayStationName(currentStation)) (\(bus.isArrivedAtStop ? String(localized: "정차 중") : String(localized: "이동 중")))"
                    )
                    .font(.caption)
                    .foregroundStyle(colors.onSurfaceVariant)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if isChosen {
                    Image(systemName: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(colors.primary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func stationName(for bus: BusPosition) -> String {
        if let match = stations.first(where: { $0.order == bus.sectionOrder }) {
            return match.stationName
        }
        let cleanId = canonicalBusRouteId(bus.stationId)
        if !cleanId.isEmpty, let match = stations.first(where: { canonicalBusRouteId($0.stationId) == cleanId }) {
            return match.stationName
        }
        return bus.stationName
    }
}

// 선택한 차량의 현재 위치 이후 정류소 목록에서 하차할 목표 정류소를 선택하는 피커 화면입니다.
private struct ArrivalStopPickerView: View {
    // 하차 후보 정류소와 즐겨찾기 일치 여부를 묶어 표시하는 모델입니다.
    private struct CandidateStop: Identifiable {
        let index: Int
        let station: RouteStation
        let matchedFavorite: FavoriteBus?
        let isTurning: Bool

        var id: String { "\(station.id)|\(index)" }
    }

    let route: ArrivalRouteOption
    let bus: BusPosition
    let stations: [RouteStation]
    @Binding var selectedStation: RouteStation?
    let onDismissPicker: () -> Void

    private let favoriteStore = FavoriteBusStore.shared
    private let translator = OnDeviceBusTranslator.shared
    @Environment(\.busOniColors) private var colors

    @State private var searchText = ""

    // 전체 노선에서 방향이 바뀌는 회차 지점 정류소의 order를 추론합니다.
    private var turningOrder: Int? {
        guard stations.count >= 3 else { return nil }
        for idx in 0..<(stations.count - 1) {
            let cur = stations[idx].direction.trimmingCharacters(in: .whitespacesAndNewlines)
            let next = stations[idx + 1].direction.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cur.isEmpty && !next.isEmpty && cur != next {
                if cur == "상행" && next == "하행" {
                    return stations[idx + 1].order
                }
                return stations[idx].order
            }
        }
        return nil
    }

    // 현재 노선에 등록된 즐겨찾기 정류소 항목만 추려냅니다.
    private var matchingFavorites: [FavoriteBus] {
        let targetRouteId = canonicalBusRouteId(route.busRouteId)
        let targetRegion = route.resolvedRegionProvider
        return favoriteStore.favorites.filter { fav in
            let favRegion = routeProvider(apiSource: fav.apiSource, region: fav.region) ?? .SEOUL
            return favRegion == targetRegion && canonicalBusRouteId(fav.busRouteId) == targetRouteId
        }
    }

    // 차량 이후(또는 전체) 정류소 목록에 즐겨찾기·회차 여부를 결합해 후보 모델을 구성합니다.
    private var allCandidates: [CandidateStop] {
        let upcoming = stations.filter { $0.order > bus.sectionOrder }
        let base = upcoming.isEmpty ? stations : upcoming
        let turnOrder = turningOrder
        let favs = matchingFavorites

        return base.enumerated().map { idx, station in
            let stationIdx = stations.firstIndex(where: { $0.id == station.id })
            let nextName = if let stationIdx, stationIdx + 1 < stations.count {
                stations[stationIdx + 1].stationName
            } else {
                ""
            }
            let matchedFav = favs.first { fav in
                matchesFavoriteBus(
                    favorite: fav,
                    stationArsId: station.arsId,
                    routeId: route.busRouteId,
                    nextStationName: nextName,
                    stationId: station.stationId
                )
            }
            return CandidateStop(
                index: idx,
                station: station,
                matchedFavorite: matchedFav,
                isTurning: turnOrder == station.order
            )
        }
    }

    private var filteredCandidates: [CandidateStop] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return allCandidates }
        return allCandidates.filter { candidate in
            candidate.station.stationName.localizedCaseInsensitiveContains(trimmed)
                || candidate.station.arsId.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private var favoriteCandidates: [CandidateStop] {
        filteredCandidates.filter { $0.matchedFavorite != nil }
    }

    var body: some View {
        List {
            if !favoriteCandidates.isEmpty {
                Section("즐겨찾기 정류소") {
                    ForEach(favoriteCandidates) { candidate in
                        stopRow(candidate)
                    }
                }
            }

            Section("하차 가능 정류소") {
                if filteredCandidates.isEmpty {
                    Text("일치하는 정류소가 없습니다.")
                        .font(.subheadline)
                        .foregroundStyle(colors.onSurfaceVariant)
                        .listRowBackground(colors.cardBackground)
                } else {
                    ForEach(filteredCandidates) { candidate in
                        stopRow(candidate)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .busOniPanelBackground()
        .containerBackground(colors.background, for: .navigation)
        .navigationTitle("하차 정류소 선택")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "정류소 이름 또는 ARS 검색"
        )
    }

    private func stopRow(_ candidate: CandidateStop) -> some View {
        stopRowButton(candidate)
            .padding(.vertical, 2)
            .listRowBackground(colors.cardBackground)
    }

    private func stopRowButton(_ candidate: CandidateStop) -> some View {
        let station = candidate.station
        let isChosen = selectedStation?.id == station.id
        let remaining = max(station.order - bus.sectionOrder, 0)
        let cleanArs = formatDisplayArsId(station.arsId)

        return Button {
            selectedStation = station
            onDismissPicker()
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(translator.displayStationName(station.stationName))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(colors.onSurface)

                        if candidate.isTurning {
                            Text("회차")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(colors.primary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(colors.primary.opacity(0.12), in: Capsule())
                        }

                        if candidate.matchedFavorite != nil {
                            Text("즐겨찾기")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.14), in: Capsule())
                        }
                    }

                    let details = [
                        cleanArs.isEmpty ? "" : "ARS \(cleanArs)",
                        remaining > 0 ? "\(remaining)정류소 후" : ""
                    ].filter { !$0.isEmpty }.joined(separator: " · ")

                    if !details.isEmpty {
                        Text(details)
                            .font(.caption)
                            .foregroundStyle(colors.onSurfaceVariant)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if isChosen {
                    Image(systemName: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(colors.primary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
