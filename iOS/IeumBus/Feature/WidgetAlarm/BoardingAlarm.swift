import Foundation
import Observation
import SwiftUI
import UserNotifications

// MARK: - 승차알림 모델

// 사용자가 즐겨찾기한 정류소·버스 노선에 대해 반복 요일과 시각으로 예약한 승차알림 데이터 모델입니다.
nonisolated struct BoardingAlarm: Identifiable, Codable, Hashable, Sendable {
    // MARK: 저장 프로퍼티

    // 알람을 고유하게 식별하는 UUID 문자열입니다.
    let id: String
    // 승차알림이 울릴 시(0~23)입니다.
    var hour: Int
    // 승차알림이 울릴 분(0~59)입니다.
    var minute: Int
    // 반복할 요일 목록입니다. (1: 일, 2: 월, 3: 화, 4: 수, 5: 목, 6: 금, 7: 토)
    var weekdays: [Int]
    // 알람 활성화 여부입니다.
    var isEnabled: Bool
    // 연결된 즐겨찾기 항목의 원본 식별자입니다.
    var favoriteId: String
    // 정류소 이름입니다.
    var stationName: String
    // 정류소의 ARS 번호입니다.
    var stationArsId: String
    // 정류소의 API 고유 ID입니다.
    var stationId: String
    // 버스 노선 고유 ID입니다.
    var busRouteId: String
    // 사용자에게 표시되는 버스 노선 번호입니다.
    var busNumber: String
    // 버스의 종점 또는 방면 문자열입니다.
    var destination: String
    // 표시용 버스 유형 문자열입니다(간선버스, 지선버스 등).
    var busType: String
    // 다음 정류소 이름(상·하행 방면 구분용)입니다.
    var nextStationName: String
    // API 원본 노선 유형 코드 또는 문자열입니다.
    var routeType: String
    // 노선이 속한 지역 이름입니다(서울, 인천, 경기).
    var region: String
    // API 제공처 식별자입니다(SEOUL, GBIS, INCHEON).
    var apiSource: String
    // 도시 코드입니다.
    var cityCode: String
    // 알람이 처음 생성된 시각입니다.
    var createdAt: Date
    // 알람이 마지막으로 수정된 시각입니다.
    var updatedAt: Date

    // MARK: 요일 상수 및 포맷 도우미

    // 요일 선택 UI 및 알림 표시에 사용하는 일~토 표준 요일 목록입니다.
    static let weekdayOptions: [(weekday: Int, label: LocalizedStringResource)] = [
        (1, "일"),
        (2, "월"),
        (3, "화"),
        (4, "수"),
        (5, "목"),
        (6, "금"),
        (7, "토")
    ]

    // 요일 배열에서 1...7 범위만 추려 중복 없이 일~토 순으로 정렬해 반환합니다.
    static func normalizedWeekdays<S: Sequence>(_ raw: S) -> [Int] where S.Element == Int {
        Array(Set(raw.filter { (1...7).contains($0) })).sorted()
    }

    // 주어진 요일 번호(1=일...7=토)에 해당하는 요약용 짧은 요일 문자열을 반환합니다.
    static func shortLabel(for weekday: Int) -> String {
        switch weekday {
        case 1: return String(localized: "일 (요약)", defaultValue: "일")
        case 2: return String(localized: "월 (요약)", defaultValue: "월")
        case 3: return String(localized: "화 (요약)", defaultValue: "화")
        case 4: return String(localized: "수 (요약)", defaultValue: "수")
        case 5: return String(localized: "목 (요약)", defaultValue: "목")
        case 6: return String(localized: "금 (요약)", defaultValue: "금")
        case 7: return String(localized: "토 (요약)", defaultValue: "토")
        default: return ""
        }
    }

    // 선택된 요일 목록을 '매일', '평일', '주말' 또는 '월 · 수 · 금' 형태로 요약해 반환합니다.
    static func weekdaySummary(for weekdays: [Int]) -> String {
        let sorted = normalizedWeekdays(weekdays)
        if sorted == [1, 2, 3, 4, 5, 6, 7] {
            return String(localized: "매일")
        }
        if sorted == [2, 3, 4, 5, 6] {
            return String(localized: "평일")
        }
        if sorted == [1, 7] {
            return String(localized: "주말")
        }
        return sorted.map { shortLabel(for: $0) }.joined(separator: " · ")
    }

    // 지정된 시·분을 오늘 날짜 기준 Date로 만들어 포맷팅 및 DatePicker 초기값에 사용합니다.
    static func timeDate(hour: Int, minute: Int, referenceDate: Date = Date()) -> Date {
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year, .month, .day], from: referenceDate)
        components.hour = min(max(hour, 0), 23)
        components.minute = min(max(minute, 0), 59)
        components.second = 0
        return calendar.date(from: components) ?? referenceDate
    }

    // MARK: 초기화 및 Codable 호환

    private nonisolated enum CodingKeys: String, CodingKey {
        case id
        case hour
        case minute
        case weekdays
        case scheduledDate
        case isEnabled
        case favoriteId
        case stationName
        case stationArsId
        case stationId
        case busRouteId
        case busNumber
        case destination
        case busType
        case nextStationName
        case routeType
        case region
        case apiSource
        case cityCode
        case createdAt
        case updatedAt
    }

    // 선택한 즐겨찾기 버스, 시각(시·분), 반복 요일로 새 승차알림을 생성합니다.
    init(
        id: String = UUID().uuidString,
        favorite: FavoriteBus,
        hour: Int,
        minute: Int,
        weekdays: [Int],
        isEnabled: Bool = true,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
        self.weekdays = Self.normalizedWeekdays(weekdays)
        self.isEnabled = isEnabled
        self.favoriteId = favorite.id
        self.stationName = favorite.stationName
        self.stationArsId = favorite.stationArsId
        self.stationId = favorite.stationId
        self.busRouteId = favorite.busRouteId
        self.busNumber = favorite.busNumber
        self.destination = favorite.destination
        self.busType = favorite.busType
        self.nextStationName = favorite.nextStationName
        self.routeType = favorite.routeType
        self.region = favorite.region
        self.apiSource = favorite.apiSource
        self.cityCode = favorite.cityCode
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    // 검색·선택한 노선과 탑승 정류소 정보, 시각(시·분), 반복 요일로 새 승차알림을 생성합니다.
    init(
        id: String = UUID().uuidString,
        route: ArrivalRouteOption,
        favoriteId: String = "",
        stationName: String,
        stationArsId: String,
        stationId: String,
        nextStationName: String,
        hour: Int,
        minute: Int,
        weekdays: [Int],
        isEnabled: Bool = true,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
        self.weekdays = Self.normalizedWeekdays(weekdays)
        self.isEnabled = isEnabled
        self.favoriteId = favoriteId
        self.stationName = stationName
        self.stationArsId = stationArsId
        self.stationId = stationId
        self.busRouteId = route.busRouteId
        self.busNumber = route.busNumber
        self.destination = route.destination
        self.busType = route.displayBusType
        self.nextStationName = nextStationName
        self.routeType = route.routeType
        self.region = route.region
        self.apiSource = route.apiSource
        self.cityCode = route.cityCode
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    // 기존 날짜 기반 데이터가 남아 있는 경우에도 요일·시·분 모델로 안전하게 디코딩합니다.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        favoriteId = try container.decode(String.self, forKey: .favoriteId)
        stationName = try container.decode(String.self, forKey: .stationName)
        stationArsId = try container.decode(String.self, forKey: .stationArsId)
        stationId = try container.decode(String.self, forKey: .stationId)
        busRouteId = try container.decode(String.self, forKey: .busRouteId)
        busNumber = try container.decode(String.self, forKey: .busNumber)
        destination = try container.decode(String.self, forKey: .destination)
        busType = try container.decode(String.self, forKey: .busType)
        nextStationName = try container.decode(String.self, forKey: .nextStationName)
        routeType = try container.decode(String.self, forKey: .routeType)
        region = try container.decode(String.self, forKey: .region)
        apiSource = try container.decode(String.self, forKey: .apiSource)
        cityCode = try container.decode(String.self, forKey: .cityCode)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)

        if let decodedHour = try container.decodeIfPresent(Int.self, forKey: .hour),
           let decodedMinute = try container.decodeIfPresent(Int.self, forKey: .minute),
           let decodedWeekdays = try container.decodeIfPresent([Int].self, forKey: .weekdays) {
            hour = min(max(decodedHour, 0), 23)
            minute = min(max(decodedMinute, 0), 59)
            weekdays = Self.normalizedWeekdays(decodedWeekdays)
        } else if let legacyDate = try container.decodeIfPresent(Date.self, forKey: .scheduledDate) {
            let comps = Calendar.current.dateComponents([.hour, .minute, .weekday], from: legacyDate)
            hour = comps.hour ?? 8
            minute = comps.minute ?? 0
            weekdays = Self.normalizedWeekdays([comps.weekday ?? 2])
        } else {
            hour = 8
            minute = 0
            weekdays = [2]
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(hour, forKey: .hour)
        try container.encode(minute, forKey: .minute)
        try container.encode(weekdays, forKey: .weekdays)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(favoriteId, forKey: .favoriteId)
        try container.encode(stationName, forKey: .stationName)
        try container.encode(stationArsId, forKey: .stationArsId)
        try container.encode(stationId, forKey: .stationId)
        try container.encode(busRouteId, forKey: .busRouteId)
        try container.encode(busNumber, forKey: .busNumber)
        try container.encode(destination, forKey: .destination)
        try container.encode(busType, forKey: .busType)
        try container.encode(nextStationName, forKey: .nextStationName)
        try container.encode(routeType, forKey: .routeType)
        try container.encode(region, forKey: .region)
        try container.encode(apiSource, forKey: .apiSource)
        try container.encode(cityCode, forKey: .cityCode)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
    }

    // 지정한 즐겨찾기 버스, 시각, 반복 요일, 활성화 상태로 갱신한 알람 복사본을 반환합니다.
    func updated(
        favorite: FavoriteBus,
        hour: Int,
        minute: Int,
        weekdays: [Int],
        isEnabled: Bool
    ) -> BoardingAlarm {
        BoardingAlarm(
            id: id,
            favorite: favorite,
            hour: hour,
            minute: minute,
            weekdays: weekdays,
            isEnabled: isEnabled,
            createdAt: createdAt,
            updatedAt: Date()
        )
    }

    // 지정한 노선·정류소 정보, 시각, 반복 요일, 활성화 상태로 갱신한 알람 복사본을 반환합니다.
    func updated(
        route: ArrivalRouteOption,
        favoriteId: String = "",
        stationName: String,
        stationArsId: String,
        stationId: String,
        nextStationName: String,
        hour: Int,
        minute: Int,
        weekdays: [Int],
        isEnabled: Bool
    ) -> BoardingAlarm {
        BoardingAlarm(
            id: id,
            route: route,
            favoriteId: favoriteId,
            stationName: stationName,
            stationArsId: stationArsId,
            stationId: stationId,
            nextStationName: nextStationName,
            hour: hour,
            minute: minute,
            weekdays: weekdays,
            isEnabled: isEnabled,
            createdAt: createdAt,
            updatedAt: Date()
        )
    }

    // MARK: 파생 프로퍼티 및 변환

    // 중복 없이 일~토 순으로 정렬된 반복 요일 배열입니다.
    var normalizedWeekdays: [Int] {
        Self.normalizedWeekdays(weekdays)
    }

    // 하루 중 몇 분째인지 계산해 정렬에 사용합니다.
    var totalMinutesOfDay: Int {
        hour * 60 + minute
    }

    // 오늘 날짜 기준 시·분을 반영한 Date 표현입니다.
    var timeDate: Date {
        Self.timeDate(hour: hour, minute: minute)
    }

    // 선택된 요일을 요약한 문자열입니다(예: 매일, 평일, 월 · 수 · 금).
    var weekdaySummaryText: String {
        Self.weekdaySummary(for: normalizedWeekdays)
    }

    // RouteDetailView가 정류소 위치와 상·하행을 정확히 찾도록 구조화된 정류소 키("정류소명|ARS|ID")를 반환합니다.
    var structuredStationKey: String {
        "\(stationName)|\(stationArsId)|\(stationId)"
    }

    // 노선 배지 색상 조회 시 경기(GBIS)·인천·서울 구분을 정규화해 반환합니다.
    var colorRegion: String {
        let cleanSource = apiSource.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRegion = region.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanSource == GyeonggiRouteCategory.source || ["경기", "GGB", "GBIS"].contains(cleanRegion) {
            return GyeonggiRouteCategory.source
        }
        if cleanSource.caseInsensitiveCompare("INCHEON") == .orderedSame ||
            ["인천", "INCHEON"].contains(cleanRegion) {
            return "인천"
        }
        return cleanRegion.isEmpty ? cleanSource : cleanRegion
    }

    // 노선 배지에 표시할 버스 유형 문자열입니다.
    var displayBusType: String {
        let clean = busType.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty {
            return clean
        }
        return routeType
    }

    // 주어진 즐겨찾기 버스 항목이 현재 알람의 정류소·노선과 일치하는지 확인합니다.
    func matches(favorite: FavoriteBus) -> Bool {
        if !favoriteId.isEmpty && favorite.id == favoriteId {
            return true
        }
        return matchesFavoriteBus(
            favorite: favorite,
            stationArsId: stationArsId,
            routeId: busRouteId,
            nextStationName: nextStationName,
            stationId: stationId
        )
    }

    // 노선 실시간 위치 상세 화면(RouteDetailView)에 전달할 UnifiedBusArrival 모델을 생성합니다.
    func toUnifiedBusArrival() -> UnifiedBusArrival {
        let resolvedApiSource = apiSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (routeProvider(apiSource: apiSource, region: region)?.apiSource ?? "SEOUL")
            : apiSource
        let resolvedRouteType = routeType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? busType
            : routeType
        return UnifiedBusArrival(
            busRouteId: busRouteId,
            busNumber: busNumber,
            destination: destination,
            firstStatus: "",
            secondStatus: "",
            congestion: "",
            region: region,
            nextStationName: nextStationName,
            routeType: resolvedRouteType,
            cityCode: cityCode,
            apiSource: resolvedApiSource
        )
    }

    // 저장된 알람 데이터를 즐겨찾기 선택용 FavoriteBus 형태로 복원합니다.
    func asFavoriteBus() -> FavoriteBus {
        FavoriteBus(
            id: favoriteId,
            stationName: stationName,
            stationArsId: stationArsId,
            busRouteId: busRouteId,
            busNumber: busNumber,
            destination: destination,
            busType: busType,
            nextStationName: nextStationName,
            routeType: routeType,
            region: region,
            stationId: stationId,
            apiSource: apiSource,
            cityCode: cityCode
        )
    }
}

// MARK: - 로컬 알림 스케줄링 및 응답 처리

// 승차알림의 요일별 반복 로컬 알림 예약, 취소, 포그라운드 표시, 알림 탭 이동을 담당하는 매니저입니다.
nonisolated final class BoardingAlarmNotificationCenter: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    // 앱 전역에서 공유하는 싱글턴 인스턴스입니다.
    static let shared = BoardingAlarmNotificationCenter()

    // 승차알림 알림 요청을 다른 로컬 알림과 구분하기 위한 식별자 접두어입니다.
    static let requestPrefix = "boarding_alarm_"

    // 알림 userInfo에 알람 ID와 직렬화 JSON을 담기 위한 키 정의입니다.
    private nonisolated enum PayloadKey {
        static let alarmId = "boardingAlarmId"
        static let alarmJSON = "boardingAlarmJSON"
    }

    private override init() {
        super.init()
    }

    // 앱 시작 시 UNUserNotificationCenter 대리자를 연결해 포그라운드 표시와 알림 탭 딥링크를 수신합니다.
    func configure() {
        let center = UNUserNotificationCenter.current()
        if center.delegate !== self {
            center.delegate = self
        }
    }

    // 알람 ID와 요일 번호(1~7)에 대응하는 UNNotificationRequest 식별자 문자열을 만듭니다.
    static func requestIdentifier(for alarmId: String, weekday: Int) -> String {
        "\(requestPrefix)\(alarmId)_w\(weekday)"
    }

    // 알람 ID에 속한 모든 요일별·레거시 알림 식별자 후보를 반환합니다.
    static func allCandidateIdentifiers(for alarmId: String) -> [String] {
        var ids = (1...7).map { requestIdentifier(for: alarmId, weekday: $0) }
        ids.append(requestPrefix + alarmId)
        return ids
    }

    // 현재 시스템의 알림 권한 상태를 비동기로 조회합니다.
    func authorizationStatus() async -> UNAuthorizationStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus
    }

    // 알림 권한이 아직 결정되지 않았다면 사용자에게 알림 허용 팝업을 요청하고 최신 상태를 반환합니다.
    func requestAuthorizationIfNeeded() async -> UNAuthorizationStatus {
        let center = UNUserNotificationCenter.current()
        let current = await center.notificationSettings().authorizationStatus
        guard current == .notDetermined else {
            return current
        }
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        return await center.notificationSettings().authorizationStatus
    }

    // 알람이 활성화되어 있으면 선택된 요일(일~토)마다 매주 반복되는 로컬 알림을 예약하고, 아니면 취소합니다.
    func syncSchedule(for alarm: BoardingAlarm) async {
        cancel(alarmId: alarm.id)

        let weekdays = alarm.normalizedWeekdays
        guard alarm.isEnabled, !weekdays.isEmpty else {
            return
        }

        let content = await notificationContent(for: alarm)
        let center = UNUserNotificationCenter.current()

        for weekday in weekdays {
            var components = DateComponents()
            components.weekday = weekday
            components.hour = alarm.hour
            components.minute = alarm.minute

            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
            let identifier = Self.requestIdentifier(for: alarm.id, weekday: weekday)
            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
            try? await center.add(request)
        }
    }

    // 승차알림 로컬 알림에 표시할 제목·정류소·방면 안내 문구와 페이로드를 생성합니다.
    @MainActor
    private func notificationContent(for alarm: BoardingAlarm) -> UNMutableNotificationContent {
        let translator = OnDeviceBusTranslator.shared
        let displayBusNumber = translator.displayRouteName(alarm.busNumber)
        let displayStationName = translator.displayStationName(alarm.stationName)

        let content = UNMutableNotificationContent()
        content.title = String(localized: "\(displayBusNumber)번 버스 승차알림")

        let cleanedArs = formatDisplayArsId(alarm.stationArsId)
        if !cleanedArs.isEmpty {
            content.subtitle = "\(displayStationName) · ARS \(cleanedArs)"
        } else {
            content.subtitle = displayStationName
        }

        let trimmedNext = alarm.nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDest = alarm.destination.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNext.isEmpty {
            let directionText = translator.displayDirection(trimmedNext)
            content.body = String(localized: "\(directionText) 방면 승차알림 시간이에요. 탭하면 실시간 버스 위치를 확인할 수 있어요.")
        } else if !trimmedDest.isEmpty {
            let directionText = translator.displayDirection(trimmedDest)
            content.body = String(localized: "\(directionText) 방면 승차알림 시간이에요. 탭하면 실시간 버스 위치를 확인할 수 있어요.")
        } else {
            content.body = String(localized: "승차알림 시간이에요. 탭하면 실시간 버스 위치를 확인할 수 있어요.")
        }
        content.sound = .default

        var info: [String: String] = [PayloadKey.alarmId: alarm.id]
        if let encoded = try? JSONEncoder().encode(alarm),
           let jsonString = String(data: encoded, encoding: .utf8) {
            info[PayloadKey.alarmJSON] = jsonString
        }
        content.userInfo = info
        return content
    }

    // 지정한 알람 ID의 대기·전달된 모든 요일별 로컬 알림을 제거합니다.
    func cancel(alarmId: String) {
        let identifiers = Self.allCandidateIdentifiers(for: alarmId)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    // 저장된 알람 목록과 실제 시스템 대기 알림을 동기화해 누락된 요일을 채우고 불필요한 구 예약을 정리합니다.
    func reconcilePendingNotifications(with alarms: [BoardingAlarm]) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()

        var validIds = Set<String>()
        for alarm in alarms where alarm.isEnabled {
            for weekday in alarm.normalizedWeekdays {
                validIds.insert(Self.requestIdentifier(for: alarm.id, weekday: weekday))
            }
        }

        let staleIds = pending
            .map(\.identifier)
            .filter { $0.hasPrefix(Self.requestPrefix) && !validIds.contains($0) }
        if !staleIds.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: staleIds)
        }

        let existingIds = Set(pending.map(\.identifier))
        for alarm in alarms where alarm.isEnabled && !alarm.normalizedWeekdays.isEmpty {
            let expectedIds = alarm.normalizedWeekdays.map {
                Self.requestIdentifier(for: alarm.id, weekday: $0)
            }
            if !expectedIds.allSatisfy({ existingIds.contains($0) }) {
                await syncSchedule(for: alarm)
            }
        }
    }

    // 앱이 포그라운드에서 실행 중일 때도 배너와 소리로 승차알림을 표시합니다.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    // 사용자가 승차알림 또는 하차알림을 탭해 앱으로 들어오면 해당 노선 상세 또는 하차알림 화면으로 자동 이동합니다.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        guard response.actionIdentifier != UNNotificationDismissActionIdentifier else {
            completionHandler()
            return
        }
        let identifier = response.notification.request.identifier
        let userInfo = response.notification.request.content.userInfo
        let isArrivalAlarm = identifier.hasPrefix(ArrivalAlarmAudioHaptics.requestPrefix)
            || userInfo["arrivalAlarmId"] != nil
        let alarmId = userInfo[PayloadKey.alarmId] as? String
        let alarmJSON = userInfo[PayloadKey.alarmJSON] as? String
        nonisolated(unsafe) let finish = completionHandler

        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if isArrivalAlarm {
                    TabNavigationManager.shared.openArrivalAlarm()
                } else {
                    Self.handleNotificationResponseOnMainActor(alarmId: alarmId, alarmJSON: alarmJSON)
                }
            }
            finish()
        }
    }

    // 메인 액터에서 저장소 또는 페이로드 JSON으로 알람을 복원해 상세 화면 이동 상태를 기록합니다.
    @MainActor
    private static func handleNotificationResponseOnMainActor(alarmId: String?, alarmJSON: String?) {
        let store = BoardingAlarmStore.shared
        var resolvedAlarm: BoardingAlarm?
        if let alarmId {
            resolvedAlarm = store.alarms.first { $0.id == alarmId }
        }
        if resolvedAlarm == nil,
           let alarmJSON,
           let data = alarmJSON.data(using: .utf8) {
            resolvedAlarm = try? JSONDecoder().decode(BoardingAlarm.self, from: data)
        }
        guard let resolvedAlarm else { return }
        TabNavigationManager.shared.openBoardingAlarmRoute(resolvedAlarm)
    }
}

// MARK: - 승차알림 영구 저장소

// 승차알림 목록을 UserDefaults에 영구 저장하고 요일별 반복 알림 스케줄과 동기화하는 저장소입니다.
@Observable
@MainActor
final class BoardingAlarmStore {
    // 앱 전역에서 공유해 사용하는 싱글턴 인스턴스입니다.
    static let shared = BoardingAlarmStore()

    // 저장된 승차알림 목록입니다(이른 시각 순 정렬).
    private(set) var alarms: [BoardingAlarm] = []
    // 현재 시스템의 로컬 알림 권한 상태입니다.
    private(set) var notificationStatus: UNAuthorizationStatus = .notDetermined

    private let storageKey = "boarding_alarms_v1"
    private let defaults: UserDefaults
    private let notificationCenter = BoardingAlarmNotificationCenter.shared

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    // 전달된 시각 Date에서 시·분 값을 추출해 반환합니다.
    static func extractHourAndMinute(from date: Date) -> (hour: Int, minute: Int) {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (comps.hour ?? 8, comps.minute ?? 0)
    }

    // 새 승차알림 추가 화면에서 기본값으로 제안할 시각(현재 기준 +5분)을 계산합니다.
    static func defaultAlarmTimeDate(from now: Date = Date()) -> Date {
        let calendar = Calendar.current
        let rounded = calendar.date(byAdding: .minute, value: 5, to: now) ?? now
        let comps = calendar.dateComponents([.hour, .minute], from: rounded)
        return BoardingAlarm.timeDate(hour: comps.hour ?? 8, minute: comps.minute ?? 0, referenceDate: now)
    }

    // 시스템 알림 권한 상태를 최신으로 다시 읽어옵니다.
    func refreshNotificationStatus() async {
        notificationStatus = await notificationCenter.authorizationStatus()
    }

    // 앱 실행 직후 저장된 알람과 시스템 알림 대기열을 동기화합니다.
    func syncNotificationsOnLaunch() async {
        await refreshNotificationStatus()
        await notificationCenter.reconcilePendingNotifications(with: alarms)
    }

    // 즐겨찾기 노선, 시각, 선택 요일(일~토)로 새 승차알림을 추가하고 로컬 알림을 등록합니다.
    func addAlarm(
        favorite: FavoriteBus,
        time: Date,
        weekdays: Set<Int>
    ) async -> UNAuthorizationStatus {
        let (hour, minute) = Self.extractHourAndMinute(from: time)
        let newAlarm = BoardingAlarm(
            favorite: favorite,
            hour: hour,
            minute: minute,
            weekdays: Array(weekdays),
            isEnabled: true
        )
        alarms = sortAlarms(alarms + [newAlarm])
        save()

        let status = await notificationCenter.requestAuthorizationIfNeeded()
        notificationStatus = status
        await notificationCenter.syncSchedule(for: newAlarm)
        return status
    }

    // 검색·선택한 노선과 탑승 정류소, 시각, 선택 요일(일~토)로 새 승차알림을 추가하고 로컬 알림을 등록합니다.
    func addAlarm(
        route: ArrivalRouteOption,
        favoriteId: String = "",
        stationName: String,
        stationArsId: String,
        stationId: String,
        nextStationName: String,
        time: Date,
        weekdays: Set<Int>
    ) async -> UNAuthorizationStatus {
        let (hour, minute) = Self.extractHourAndMinute(from: time)
        let newAlarm = BoardingAlarm(
            route: route,
            favoriteId: favoriteId,
            stationName: stationName,
            stationArsId: stationArsId,
            stationId: stationId,
            nextStationName: nextStationName,
            hour: hour,
            minute: minute,
            weekdays: Array(weekdays),
            isEnabled: true
        )
        alarms = sortAlarms(alarms + [newAlarm])
        save()

        let status = await notificationCenter.requestAuthorizationIfNeeded()
        notificationStatus = status
        await notificationCenter.syncSchedule(for: newAlarm)
        return status
    }

    // 기존 승차알림의 즐겨찾기 노선, 시각, 반복 요일, 활성화 상태를 수정하고 알림 예약을 다시 맞춥니다.
    func updateAlarm(
        id: String,
        favorite: FavoriteBus,
        time: Date,
        weekdays: Set<Int>,
        isEnabled: Bool
    ) async -> UNAuthorizationStatus {
        guard let index = alarms.firstIndex(where: { $0.id == id }) else {
            return notificationStatus
        }
        let (hour, minute) = Self.extractHourAndMinute(from: time)
        let updated = alarms[index].updated(
            favorite: favorite,
            hour: hour,
            minute: minute,
            weekdays: Array(weekdays),
            isEnabled: isEnabled
        )
        var list = alarms
        list[index] = updated
        alarms = sortAlarms(list)
        save()

        if isEnabled {
            let status = await notificationCenter.requestAuthorizationIfNeeded()
            notificationStatus = status
            await notificationCenter.syncSchedule(for: updated)
            return status
        } else {
            notificationCenter.cancel(alarmId: id)
            return notificationStatus
        }
    }

    // 기존 승차알림의 노선·탑승 정류소, 시각, 반복 요일, 활성화 상태를 수정하고 알림 예약을 다시 맞춥니다.
    func updateAlarm(
        id: String,
        route: ArrivalRouteOption,
        favoriteId: String = "",
        stationName: String,
        stationArsId: String,
        stationId: String,
        nextStationName: String,
        time: Date,
        weekdays: Set<Int>,
        isEnabled: Bool
    ) async -> UNAuthorizationStatus {
        guard let index = alarms.firstIndex(where: { $0.id == id }) else {
            return notificationStatus
        }
        let (hour, minute) = Self.extractHourAndMinute(from: time)
        let updated = alarms[index].updated(
            route: route,
            favoriteId: favoriteId,
            stationName: stationName,
            stationArsId: stationArsId,
            stationId: stationId,
            nextStationName: nextStationName,
            hour: hour,
            minute: minute,
            weekdays: Array(weekdays),
            isEnabled: isEnabled
        )
        var list = alarms
        list[index] = updated
        alarms = sortAlarms(list)
        save()

        if isEnabled {
            let status = await notificationCenter.requestAuthorizationIfNeeded()
            notificationStatus = status
            await notificationCenter.syncSchedule(for: updated)
            return status
        } else {
            notificationCenter.cancel(alarmId: id)
            return notificationStatus
        }
    }

    // 리스트 스위치로 승차알림 활성화 상태만 켜거나 끕니다.
    func setAlarmEnabled(_ alarm: BoardingAlarm, isEnabled: Bool) async -> UNAuthorizationStatus {
        await updateAlarm(
            id: alarm.id,
            favorite: alarm.asFavoriteBus(),
            time: alarm.timeDate,
            weekdays: Set(alarm.normalizedWeekdays),
            isEnabled: isEnabled
        )
    }

    // 지정한 승차알림을 목록에서 삭제하고 예약된 로컬 알림을 취소합니다.
    func deleteAlarm(id: String) {
        alarms.removeAll { $0.id == id }
        save()
        notificationCenter.cancel(alarmId: id)
    }

    // MARK: 내부 저장·정렬 헬퍼

    private func load() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([BoardingAlarm].self, from: data) else {
            alarms = []
            return
        }
        alarms = sortAlarms(decoded)
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(alarms) else { return }
        defaults.set(data, forKey: storageKey)
    }

    // 알림 추가 순서나 활성화 여부와 무관하게 이른 시각(시·분) 순으로 정렬합니다.
    private func sortAlarms(_ list: [BoardingAlarm]) -> [BoardingAlarm] {
        list.sorted { lhs, rhs in
            if lhs.totalMinutesOfDay != rhs.totalMinutesOfDay {
                return lhs.totalMinutesOfDay < rhs.totalMinutesOfDay
            }
            let lhsFirstDay = lhs.normalizedWeekdays.first ?? 8
            let rhsFirstDay = rhs.normalizedWeekdays.first ?? 8
            if lhsFirstDay != rhsFirstDay {
                return lhsFirstDay < rhsFirstDay
            }
            return lhs.createdAt < rhs.createdAt
        }
    }
}

// MARK: - 알림 탭 섹션 구분

// 알림 탭 상단에서 승차알림과 하차알림 화면을 전환할 때 사용하는 세그먼트 항목입니다.
enum AlarmSection: String, CaseIterable, Hashable {
    case boarding
    case arrival

    // 세그먼트 컨트롤에 표시할 다국어 제목입니다.
    var title: LocalizedStringKey {
        switch self {
        case .boarding: return "승차알림"
        case .arrival: return "하차알림"
        }
    }
}

@MainActor
private enum AlarmNavigationDestination: Hashable {
    case arrivalRoute(ArrivalAlarm)
    case station(StationSearchResult)
    case route(arrival: UnifiedBusArrival, stationArsId: String, nextStationName: String)
}

// MARK: - 알림 메인 탭 화면 (승차알림 / 하차알림)

// 승차알림과 하차알림을 상단 세그먼트로 전환하며 조회·추가·수정·실행할 수 있는 알림 탭 루트 화면입니다.
struct AlarmTabView: View {
    // MARK: 스토어 및 환경 프로퍼티

    private let alarmStore = BoardingAlarmStore.shared
    private let arrivalStore = ArrivalAlarmStore.shared
    private let favoriteStore = FavoriteBusStore.shared
    private let tabManager = TabNavigationManager.shared
    private let translator = OnDeviceBusTranslator.shared

    @Environment(\.busOniColors) private var colors
    @Environment(\.busOniIsExpandedWorkspace) private var isExpandedWorkspace
    @Environment(\.scenePhase) private var scenePhase

    // MARK: 화면 상태

    // iPhone Duo 펼침 분할 뷰의 사이드바 표시 상태입니다.
    @State private var splitColumnVisibility: NavigationSplitViewVisibility = .all

    // 새 승차알림 추가 시트 표시 여부입니다.
    @State private var isShowingCreateBoardingSheet = false
    // 새 하차알림 설정 시트 표시 여부입니다.
    @State private var isShowingCreateArrivalSheet = false
    // 승차알림 행을 눌렀을 때 수정 시트로 띄울 대상 알람입니다.
    @State private var editingSheetAlarm: BoardingAlarm? = nil
    @State private var pendingArrivalPreselection: ArrivalAlarmPreselection? = nil
    // 노선 실시간 위치·정류소 상세로 푸시 이동할 경로 스택입니다.
    @State private var alarmPath: [AlarmNavigationDestination] = []
    // 시스템 알림 권한이 거부된 상태에서 알람을 추가/활성화할 때 띄울 안내 얼럿 여부입니다.
    @State private var showPermissionDeniedAlert = false
    // 이미 등록된 하차알림이 있는 상태에서 새 하차알림을 추가하려 할 때 띄울 경고 팝업 여부입니다.
    @State private var showDuplicateArrivalAlarmAlert = false

    // MARK: 계산 프로퍼티

    private var selectedSectionBinding: Binding<AlarmSection> {
        Binding(
            get: { tabManager.selectedAlarmSection },
            set: { tabManager.selectedAlarmSection = $0 }
        )
    }

    // MARK: 뷰 본문

    var body: some View {

        withSheetsAndAlerts(
            mainLayout()
                // 화면 진입 및 포그라운드 복귀 시 시스템 알림 권한 상태를 갱신합니다.
                .task {
                    await alarmStore.refreshNotificationStatus()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        Task {
                            await alarmStore.refreshNotificationStatus()
                        }
                    }
                }
                .onChange(of: tabManager.resetEventCounter) { _, _ in
                    if tabManager.resetEventTab == 1 {
                        alarmPath.removeAll()
                        editingSheetAlarm = nil
                        isShowingCreateBoardingSheet = false
                        isShowingCreateArrivalSheet = false
                        pendingArrivalPreselection = nil
                        showPermissionDeniedAlert = false
                        showDuplicateArrivalAlarmAlert = false
                    }
                }
        )
    }

    @ViewBuilder
    private func mainLayout() -> some View {
        if isExpandedWorkspace {
            NavigationSplitView(columnVisibility: $splitColumnVisibility) {
                alarmSidebarList()
                    .navigationSplitViewColumnWidth(min: 250, ideal: 280, max: 320)
            } detail: {
                NavigationStack(path: $alarmPath) {
                    expandedAlarmDetailContent()
                        .navigationDestination(for: AlarmNavigationDestination.self) { destination in
                            alarmNavigationView(destination)
                        }
                }
            }
            .navigationSplitViewStyle(.balanced)
            .containerBackground(colors.background, for: .navigationSplitView)
        } else {
            NavigationStack(path: $alarmPath) {
                alarmListContent()
                    .navigationDestination(for: AlarmNavigationDestination.self) { destination in
                        alarmNavigationView(destination)
                    }
            }
        }
    }

    // iPhone Duo 펼침 알림 분할 뷰의 좌측 카테고리 사이드바입니다.
    private func alarmSidebarList() -> some View {
        let selectionBinding = Binding<AlarmSection?>(
            get: { tabManager.selectedAlarmSection },
            set: { newValue in
                if let newValue {
                    if tabManager.selectedAlarmSection != newValue {
                        alarmPath.removeAll()
                    }
                    tabManager.selectedAlarmSection = newValue
                }
            }
        )
        let activeBoardingCount = alarmStore.alarms.filter(\.isEnabled).count

        return List(selection: selectionBinding) {
            Section {
                NavigationLink(value: AlarmSection.boarding) {
                    Label("승차알림", systemImage: "bell.badge")
                }
                .badge(activeBoardingCount)

                NavigationLink(value: AlarmSection.arrival) {
                    Label("하차알림", systemImage: "figure.walk.arrival")
                }
                .badge(arrivalStore.activeAlarm != nil ? Text("진행 중") : nil)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .containerBackground(.thinMaterial, for: .navigation)
        .navigationTitle("알림")
    }

    // iPhone Duo 펼침 알림 분할 뷰의 우측 상세 콘텐츠(2열 그리드 알람 카드 및 하차알림 대시보드)입니다.
    @ViewBuilder
    private func expandedAlarmDetailContent() -> some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Color.clear
                        .frame(height: 0)
                        .id("alarmSectionPickerTop")

                    if tabManager.selectedAlarmSection == .boarding {
                        if alarmStore.notificationStatus == .denied {
                            notificationPermissionBanner
                        }

                        if alarmStore.alarms.isEmpty {
                            emptyAlarmListState
                                .frame(maxWidth: .infinity)
                                .padding(.top, 48)
                        } else {
                            let columns = [
                                GridItem(.adaptive(minimum: 300, maximum: 460), spacing: 14, alignment: .top)
                            ]
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                                ForEach(alarmStore.alarms) { alarm in
                                    BoardingAlarmRow(
                                        alarm: alarm,
                                        translator: translator,
                                        onTap: {
                                            editingSheetAlarm = alarm
                                        },
                                        onToggleEnabled: { newValue in
                                            Task {
                                                let status = await alarmStore.setAlarmEnabled(alarm, isEnabled: newValue)
                                                if newValue && status == .denied {
                                                    showPermissionDeniedAlert = true
                                                }
                                            }
                                        }
                                    )
                                }
                            }
                        }
                    } else {
                        ArrivalAlarmContentSections(
                            onOpenRoute: { alarm in
                                alarmPath = [.arrivalRoute(alarm)]
                            },
                            onStartSetup: { preselection in
                                guard arrivalStore.activeAlarm == nil else {
                                    showDuplicateArrivalAlarmAlert = true
                                    return
                                }
                                if let preselection {
                                    pendingArrivalPreselection = preselection
                                } else {
                                    isShowingCreateArrivalSheet = true
                                }
                            }
                        )
                    }
                }
                .frame(maxWidth: 920, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .onChange(of: tabManager.arrivalNavigationCounter) { _, _ in
                withAnimation(.easeInOut(duration: 0.25)) {
                    scrollProxy.scrollTo("alarmSectionPickerTop", anchor: .top)
                }
            }
            .onChange(of: tabManager.resetEventCounter) { _, _ in
                if tabManager.resetEventTab == 1 {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        scrollProxy.scrollTo("alarmSectionPickerTop", anchor: .top)
                    }
                }
            }
        }
        .busOniPanelBackground()
        .containerBackground(colors.background, for: .navigation)
        .navigationTitle(tabManager.selectedAlarmSection.title)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                addAlarmToolbarButton()
            }
        }
    }

    @ViewBuilder
    private func alarmSheetContainer<SheetContent: View>(@ViewBuilder _ content: () -> SheetContent) -> some View {
        if isExpandedWorkspace {
            content()
                .presentationSizing(.form)
                .presentationBackground(colors.background)
        } else {
            content()
                .presentationBackground(colors.background)
        }
    }

    @ViewBuilder
    private func withSheetsAndAlerts<Content: View>(_ content: Content) -> some View {
        content
            // 우측 상단 '+' 버튼으로 여는 새 승차알림 추가 시트입니다.
            .sheet(isPresented: $isShowingCreateBoardingSheet) {
                alarmSheetContainer {
                    BoardingAlarmEditorSheet(
                        mode: .create,
                        onPermissionDenied: {
                            showPermissionDeniedAlert = true
                        }
                    )
                }
            }
            // 우측 상단 '+' 버튼 등으로 여는 새 하차알림 설정 시트입니다.
            .sheet(isPresented: $isShowingCreateArrivalSheet) {
                alarmSheetContainer {
                    ArrivalAlarmEditorSheet(
                        preselection: nil,
                        onPermissionDenied: {
                            showPermissionDeniedAlert = true
                        }
                    )
                }
            }
            .sheet(item: $pendingArrivalPreselection) { preselection in
                alarmSheetContainer {
                    ArrivalAlarmEditorSheet(
                        preselection: preselection,
                        onPermissionDenied: {
                            showPermissionDeniedAlert = true
                        }
                    )
                }
            }
            // 승차알림 행을 탭했을 때 열리는 승차알림 수정·삭제 시트입니다.
            .sheet(item: $editingSheetAlarm) { alarm in
                alarmSheetContainer {
                    BoardingAlarmEditorSheet(
                        mode: .edit(alarm),
                        onPermissionDenied: {
                            showPermissionDeniedAlert = true
                        }
                    )
                }
            }
            // 시스템 알림 권한이 거부되어 있을 때 설정 앱 이동을 안내하는 얼럿입니다.
            .alert("알림 권한이 꺼져 있어요", isPresented: $showPermissionDeniedAlert) {
                Button("취소", role: .cancel) {}
                Button("설정 열기") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            } message: {
                Text(
                    tabManager.selectedAlarmSection == .arrival
                        ? "하차알림을 받으려면 iOS 설정에서 버스오니 알림을 허용해 주세요."
                        : "승차알림을 받으려면 iOS 설정에서 버스오니 알림을 허용해 주세요."
                )
            }
            // 이미 등록된 하차알림이 있을 때 추가 시도를 차단하고 경고 팝업을 띄웁니다.
            .alert(
                ArrivalAlarmPresentation.duplicateAlarmWarningTitle,
                isPresented: $showDuplicateArrivalAlarmAlert
            ) {
                Button("확인", role: .cancel) {}
            } message: {
                Text(ArrivalAlarmPresentation.duplicateAlarmWarningMessage(for: arrivalStore.activeAlarm))
            }
    }

    // MARK: 알람 목록 영역

    @ViewBuilder
    private func alarmListContent() -> some View {
        let baseContent = ScrollViewReader { scrollProxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    alarmSectionPicker
                        .id("alarmSectionPickerTop")

                    if tabManager.selectedAlarmSection == .boarding {
                        boardingListSections()
                    } else {
                        ArrivalAlarmContentSections(
                            onOpenRoute: { alarm in
                                alarmPath = [.arrivalRoute(alarm)]
                            },
                            onStartSetup: { preselection in
                                guard arrivalStore.activeAlarm == nil else {
                                    showDuplicateArrivalAlarmAlert = true
                                    return
                                }
                                if let preselection {
                                    pendingArrivalPreselection = preselection
                                } else {
                                    isShowingCreateArrivalSheet = true
                                }
                            }
                        )
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 16)
            }
            // 외부 알림 진입이나 알림 탭 재선택 시 상단 세그먼트 바 위치로 스크롤을 복원합니다.
            .onChange(of: tabManager.arrivalNavigationCounter) { _, _ in
                withAnimation(.easeInOut(duration: 0.25)) {
                    scrollProxy.scrollTo("alarmSectionPickerTop", anchor: .top)
                }
            }
            .onChange(of: tabManager.resetEventCounter) { _, _ in
                if tabManager.resetEventTab == 1 {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        scrollProxy.scrollTo("alarmSectionPickerTop", anchor: .top)
                    }
                }
            }
        }
        baseContent
            .busOniPanelBackground()
            .containerBackground(colors.background, for: .navigation)
            .navigationTitle("알림")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    addAlarmToolbarButton()
                }
            }
    }

    @ViewBuilder
    private func boardingListSections() -> some View {
        // 알림 권한이 거부된 경우 상단에 설정 이동 배너를 표시합니다.
        if alarmStore.notificationStatus == .denied {
            notificationPermissionBanner
        }

        if alarmStore.alarms.isEmpty {
            emptyAlarmListState
                .frame(maxWidth: .infinity)
                .padding(.top, 18)
        } else {
            ForEach(alarmStore.alarms) { alarm in
                BoardingAlarmRow(
                    alarm: alarm,
                    translator: translator,
                    onTap: {
                        editingSheetAlarm = alarm
                    },
                    onToggleEnabled: { newValue in
                        Task {
                            let status = await alarmStore.setAlarmEnabled(alarm, isEnabled: newValue)
                            if newValue && status == .denied {
                                showPermissionDeniedAlert = true
                            }
                        }
                    }
                )
            }
        }
    }

    private var alarmSectionPicker: some View {
        Picker("알림 종류", selection: selectedSectionBinding) {
            ForEach(AlarmSection.allCases, id: \.self) { section in
                Text(section.title).tag(section)
            }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func alarmNavigationView(_ destination: AlarmNavigationDestination) -> some View {
        switch destination {
        case .arrivalRoute(let alarm):
            RouteDetailView(
                arrival: alarm.toUnifiedBusArrival(),
                selectedStationArsId: alarm.structuredTargetStationKey,
                selectedNextStationName: nil,
                onStationClick: { station in
                    let next = AlarmNavigationDestination.station(station)
                    alarmPath.append(next)
                },
                sourceRegion: routeProvider(apiSource: alarm.apiSource, region: alarm.region)
            )
        case .station(let station):
            ListDetailView(
                station: station,
                showsHeaderMap: true,
                onNavigateToRouteDetail: { arrival, arsId, nextName in
                    let next = AlarmNavigationDestination.route(
                        arrival: arrival,
                        stationArsId: arsId ?? station.arsId,
                        nextStationName: nextName ?? arrival.nextStationName
                    )
                    alarmPath.append(next)
                }
            )
        case let .route(arrival, stationArsId, nextStationName):
            RouteDetailView(
                arrival: arrival,
                selectedStationArsId: stationArsId,
                selectedNextStationName: nextStationName,
                onStationClick: { station in
                    let next = AlarmNavigationDestination.station(station)
                    alarmPath.append(next)
                }
            )
        }
    }

    // MARK: 공통 서브 뷰

    private func triggerAddAlarmAction() {
        if tabManager.selectedAlarmSection == .boarding {
            isShowingCreateBoardingSheet = true
        } else if arrivalStore.activeAlarm != nil {
            showDuplicateArrivalAlarmAlert = true
        } else {
            isShowingCreateArrivalSheet = true
        }
    }

    private func addAlarmToolbarButton() -> some View {
        Button {
            triggerAddAlarmAction()
        } label: {
            Label("알람 추가", systemImage: "plus")
        }
    }

    private var notificationPermissionBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "bell.slash.fill")
                .font(.title3)
                .foregroundStyle(.orange)
                .frame(width: 36, height: 36)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text("알림 권한이 허용되지 않았어요")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(colors.onSurface)
                Text("승차알림을 받으려면 설정에서 알림을 켜 주세요.")
                    .font(.caption)
                    .foregroundStyle(colors.onSurfaceVariant)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button("설정") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.bordered)
            .tint(colors.primary)
        }
        .padding(14)
        .busOniCardSurface()
    }

    private var emptyAlarmListState: some View {
        BusOniEmptyState(
            systemImage: "bell.badge.fill",
            title: String(localized: "등록된 승차알림이 없어요"),
            description: String(localized: "오른쪽 위 + 버튼을 눌러 버스 노선과 정류소를 선택해 승차알림을 추가해 보세요.")
        )
    }
}

// MARK: - 승차알림 목록 행 카드

// 알람 시각, 반복 요일(일~토), 정류소·버스 노선 정보 및 활성화 스위치를 표시하는 카드 행입니다.
private struct BoardingAlarmRow: View {
    let alarm: BoardingAlarm
    let translator: OnDeviceBusTranslator
    let onTap: () -> Void
    let onToggleEnabled: (Bool) -> Void

    @Environment(\.busOniColors) private var colors

    private var timeText: String {
        alarm.timeDate.formatted(
            Date.FormatStyle(date: .omitted, time: .shortened)
        )
    }

    var body: some View {
        let isMuted = !alarm.isEnabled
        let selectedDaySet = Set(alarm.normalizedWeekdays)
        let busColor = getBusTypeColor(alarm.displayBusType, region: alarm.colorRegion, colors: colors)
        let displayBusNumber = translator.displayRouteName(alarm.busNumber)
        let displayStation = translator.displayStationName(alarm.stationName)
        let cleanedArs = formatDisplayArsId(alarm.stationArsId)
        let trimmedNext = alarm.nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let directionText = trimmedNext.isEmpty
            ? ""
            : translator.displayDirection("\(trimmedNext) 방면")

        HStack(spacing: 12) {
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(timeText)
                            .font(.title2.bold())
                            .monospacedDigit()
                            .foregroundStyle(isMuted ? colors.onSurfaceVariant : colors.onSurface)

                        if !alarm.weekdaySummaryText.isEmpty {
                            Text(alarm.weekdaySummaryText)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(isMuted ? colors.onSurfaceVariant : colors.primary)
                        }

                        if !alarm.isEnabled {
                            Text("꺼짐")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(colors.onSurfaceVariant)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(colors.surfaceContainerHighest, in: Capsule())
                        }
                    }

                    // 일~토 7일 중 어떤 요일이 활성화되어 있는지 한눈에 보이도록 미니 요일 배지를 표시합니다.
                    HStack(spacing: 4) {
                        ForEach(BoardingAlarm.weekdayOptions, id: \.weekday) { option in
                            let isActiveDay = selectedDaySet.contains(option.weekday)
                            Text(option.label)
                                .font(.caption2.weight(isActiveDay ? .bold : .medium))
                                .foregroundStyle(
                                    isActiveDay
                                        ? (isMuted ? colors.onSurfaceVariant : colors.onPrimary)
                                        : colors.onSurfaceVariant.opacity(0.6)
                                )
                                .frame(width: 22, height: 22)
                                .background(
                                    isActiveDay
                                        ? (isMuted ? colors.surfaceContainerHighest : colors.primary)
                                        : colors.surfaceContainerHighest.opacity(0.45),
                                    in: Circle()
                                )
                        }
                    }

                    HStack(spacing: 6) {
                        Text(displayBusNumber)
                            .font(.headline.bold())
                            .foregroundStyle(isMuted ? colors.onSurfaceVariant : busColor)

                        if !alarm.displayBusType.isEmpty {
                            BusTypeBadge(
                                busType: alarm.displayBusType,
                                fontSize: 10,
                                region: alarm.colorRegion
                            )
                            .opacity(isMuted ? 0.65 : 1)
                        }
                    }

                    let stationDetails = [
                        displayStation,
                        cleanedArs.isEmpty ? "" : "ARS \(cleanedArs)",
                        directionText
                    ].filter { !$0.isEmpty }.joined(separator: " · ")

                    Text(stationDetails)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(colors.onSurfaceVariant)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)

            Toggle(
                "알람 활성화",
                isOn: Binding(
                    get: { alarm.isEnabled },
                    set: { onToggleEnabled($0) }
                )
            )
            .labelsHidden()
            .tint(colors.primary)
        }
        .padding(14)
        .busOniCardSurface()
    }
}

// MARK: - 승차알림 추가·수정 시트 래퍼

// 모달 시트 안에서 승차알림 추가 및 수정·삭제 화면을 표시하는 래퍼 뷰입니다.
private struct BoardingAlarmEditorSheet: View {
    let mode: BoardingAlarmEditorView.Mode
    let onPermissionDenied: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            BoardingAlarmEditorView(
                mode: mode,
                showsNavigationChrome: true,
                onClose: {
                    dismiss()
                },
                onPermissionDenied: onPermissionDenied
            )
        }
    }
}

// MARK: - 승차알림 추가·수정·삭제 본문 뷰

// 승차알림 설정 폼 내부에서 이동할 단계(노선 / 탑승 정류소) 열거형입니다.
private enum BoardingEditorPickerStep: String, Identifiable, Hashable {
    case route
    case stop

    var id: String { rawValue }
}

// 승차알림 편집 화면에서 선택한 탑승 정류소와 방면 정보를 보관하는 선택 모델입니다.
private struct BoardingStopSelection: Hashable {
    let routeId: String
    let favoriteId: String
    let stationName: String
    let stationArsId: String
    let stationId: String
    let nextStationName: String

    init(
        routeId: String,
        favoriteId: String = "",
        stationName: String,
        stationArsId: String,
        stationId: String,
        nextStationName: String
    ) {
        self.routeId = routeId
        self.favoriteId = favoriteId
        self.stationName = stationName
        self.stationArsId = stationArsId
        self.stationId = stationId
        self.nextStationName = nextStationName
    }

    init(routeId: String, boardingAlarm alarm: BoardingAlarm) {
        self.routeId = routeId
        self.favoriteId = alarm.favoriteId
        self.stationName = alarm.stationName
        self.stationArsId = alarm.stationArsId
        self.stationId = alarm.stationId
        self.nextStationName = alarm.nextStationName
    }
}

// 노선 검색·선택, 탑승 정류소 선택, 시간·반복 요일(일~토) 설정, 추가/저장·삭제 버튼을 제공하는 편집 화면입니다.
private struct BoardingAlarmEditorView: View {
    enum Mode {
        case create
        case edit(BoardingAlarm)
    }

    let mode: Mode
    let showsNavigationChrome: Bool
    let onClose: () -> Void
    let onPermissionDenied: () -> Void

    private let alarmStore = BoardingAlarmStore.shared
    private let favoriteStore = FavoriteBusStore.shared
    private let translator = OnDeviceBusTranslator.shared

    @Environment(\.busOniColors) private var colors

    @State private var selectedRoute: ArrivalRouteOption?
    @State private var selectedStop: BoardingStopSelection?
    @State private var stations: [RouteStation] = []
    @State private var loadedRouteId: String? = nil
    @State private var isLoadingStations = false
    @State private var activePickerStep: BoardingEditorPickerStep? = nil

    @State private var selectedTime: Date
    @State private var selectedWeekdays: Set<Int>
    @State private var isEnabled: Bool
    @State private var isSaving = false
    @State private var didShowSavedFeedback = false

    init(
        mode: Mode,
        showsNavigationChrome: Bool,
        onClose: @escaping () -> Void,
        onPermissionDenied: @escaping () -> Void
    ) {
        self.mode = mode
        self.showsNavigationChrome = showsNavigationChrome
        self.onClose = onClose
        self.onPermissionDenied = onPermissionDenied

        switch mode {
        case .create:
            _selectedRoute = State(initialValue: nil)
            _selectedStop = State(initialValue: nil)
            _selectedTime = State(initialValue: BoardingAlarmStore.defaultAlarmTimeDate())
            _selectedWeekdays = State(initialValue: [])
            _isEnabled = State(initialValue: true)
        case .edit(let alarm):
            let route = ArrivalRouteOption(boardingAlarm: alarm)
            _selectedRoute = State(initialValue: route)
            _selectedStop = State(initialValue: BoardingStopSelection(routeId: route.id, boardingAlarm: alarm))
            _selectedTime = State(initialValue: alarm.timeDate)
            _selectedWeekdays = State(initialValue: Set(alarm.normalizedWeekdays))
            _isEnabled = State(initialValue: alarm.isEnabled)
        }
    }

    private var isEditMode: Bool {
        if case .edit = mode { return true }
        return false
    }

    private var sortedSelectedWeekdays: [Int] {
        BoardingAlarm.normalizedWeekdays(selectedWeekdays)
    }

    private var canSubmit: Bool {
        selectedRoute != nil && selectedStop != nil && !sortedSelectedWeekdays.isEmpty && !isSaving
    }

    private var formattedTimeText: String {
        selectedTime.formatted(
            Date.FormatStyle(date: .omitted, time: .shortened)
        )
    }

    private var formattedSummaryText: String {
        let daySummary = BoardingAlarm.weekdaySummary(for: sortedSelectedWeekdays)
        return String(localized: "매주 \(daySummary) \(formattedTimeText)에 승차알림을 보냅니다.")
    }

    var body: some View {
        Form {
            // 단계 1: 즐겨찾기 및 일반 검색으로 노선 선택
            Section("1. 노선 선택") {
                pickerRowButton(step: .route) {
                    routeSelectionPreview
                }
                .listRowBackground(colors.cardBackground)
            }

            // 단계 2: 선택한 노선의 경유 정류소 중 탑승 정류소 선택
            if let route = selectedRoute {
                Section("2. 탑승 정류소 선택") {
                    boardingStopCardContent(route: route)
                        .padding(.vertical, 4)
                        .listRowBackground(colors.cardBackground)
                }
            }

            // 단계 3: 시간 및 반복 요일(일~토) 선택
            Section {
                ResponsiveWheelDatePicker(selection: $selectedTime)
                    .listRowBackground(colors.cardBackground)

                weekdaySelectorContent(spacing: 6)
                    .padding(.vertical, 4)
                    .listRowBackground(colors.cardBackground)

                if isEditMode {
                    Toggle("알람 활성화", isOn: $isEnabled)
                        .tint(colors.primary)
                        .listRowBackground(colors.cardBackground)
                }
            } header: {
                Text("알람 시간 및 요일")
            } footer: {
                timeSectionFooter
            }

            // 스크롤 맨 아래에 추가하기 또는 삭제·저장 버튼을 배치합니다.
            Section {
                bottomActionBar
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .scrollContentBackground(.hidden)
        .busOniPanelBackground()
        .containerBackground(colors.background, for: .navigation)
        .navigationTitle(isEditMode ? "알람 수정" : "새 승차알림")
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
                selectedStop = nil
                return
            }
            // 다른 노선으로 바뀐 경우 이전 노선의 탑승 정류소 선택을 초기화합니다.
            if selectedStop?.routeId != route.id {
                selectedStop = nil
            }
            // 정류소 선택 화면에서 돌아올 때 같은 노선을 다시 불러오지 않습니다.
            guard loadedRouteId != route.id else { return }
            await loadStations(for: route)
        }
        .onChange(of: TabNavigationManager.shared.resetEventCounter) { _, _ in
            if TabNavigationManager.shared.resetEventTab == 1 {
                activePickerStep = nil
            }
        }
    }

    @ViewBuilder
    private func boardingStopCardContent(route: ArrivalRouteOption) -> some View {
        if isLoadingStations && selectedStop == nil {
            HStack(spacing: 10) {
                ProgressView()
                Text("경유 정류소를 불러오는 중...")
                    .font(.subheadline)
                    .foregroundStyle(colors.onSurfaceVariant)
            }
        } else if stations.isEmpty {
            if let stop = selectedStop {
                VStack(alignment: .leading, spacing: 8) {
                    stopSelectionPreview(stop: stop)
                    if isLoadingStations {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("경유 정류소를 불러오는 중...")
                                .font(.caption)
                                .foregroundStyle(colors.onSurfaceVariant)
                        }
                    } else {
                        Button("다시 조회") {
                            Task { await loadStations(for: route) }
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("경유 정류소 목록을 확인할 수 없습니다.")
                        .font(.subheadline)
                        .foregroundStyle(colors.onSurfaceVariant)
                    Button("다시 조회") {
                        Task { await loadStations(for: route) }
                    }
                    .font(.caption.weight(.semibold))
                }
            }
        } else {
            pickerRowButton(step: .stop) {
                if let stop = selectedStop {
                    stopSelectionPreview(stop: stop)
                } else {
                    Text("탈 정류소 선택")
                        .foregroundStyle(colors.onSurfaceVariant)
                }
            }
        }
    }

    private func weekdaySelectorContent(spacing: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("반복 요일")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(colors.onSurface)

            HStack(spacing: spacing) {
                ForEach(BoardingAlarm.weekdayOptions, id: \.weekday) { option in
                    let isChosen = selectedWeekdays.contains(option.weekday)
                    Button {
                        toggleWeekday(option.weekday)
                    } label: {
                        Text(option.label)
                            .font(.subheadline.weight(isChosen ? .bold : .medium))
                            .foregroundStyle(weekdayButtonTextColor(weekday: option.weekday, isChosen: isChosen))
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(
                                isChosen ? colors.primary : colors.surfaceContainerHighest,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isChosen ? [.isSelected] : [])
                }
            }
        }
    }

    private var timeSectionFooter: some View {
        VStack(alignment: .leading, spacing: 4) {
            if sortedSelectedWeekdays.isEmpty {
                Text("알림을 받을 요일(일~토)을 하나 이상 선택해 주세요.")
                    .foregroundStyle(.red)
            } else if isEditMode && !isEnabled {
                Text("알람이 꺼져 있어 알림이 울리지 않습니다.")
            } else {
                Text(formattedSummaryText)
            }

            if didShowSavedFeedback {
                Label("저장되었습니다.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(colors.primary)
            }
        }
    }

    private func pickerRowButton<LabelContent: View>(
        step: BoardingEditorPickerStep,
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
    private func pickerDestinationView(for step: BoardingEditorPickerStep) -> some View {
        switch step {
        case .route:
            ArrivalRoutePickerView(
                selectedRoute: $selectedRoute,
                onDismissPicker: { activePickerStep = nil }
            )
        case .stop:
            if let route = selectedRoute {
                BoardingStopPickerView(
                    route: route,
                    stations: stations,
                    favoriteStops: matchingFavorites(for: route),
                    selectedStop: $selectedStop,
                    onDismissPicker: { activePickerStep = nil }
                )
            }
        }
    }

    private func loadStations(for route: ArrivalRouteOption) async {
        isLoadingStations = true
        defer { isLoadingStations = false }

        let fetched = await ArrivalAlarmStore.fetchRouteStations(
            routeId: route.busRouteId,
            region: route.resolvedRegionProvider
        )
        guard !Task.isCancelled else { return }
        stations = fetched
        loadedRouteId = route.id
    }

    private func matchingFavorites(for route: ArrivalRouteOption) -> [FavoriteBus] {
        let targetRouteId = canonicalBusRouteId(route.busRouteId)
        let targetRegion = route.resolvedRegionProvider
        return favoriteStore.favorites.filter { fav in
            let favRegion = routeProvider(apiSource: fav.apiSource, region: fav.region) ?? .SEOUL
            return favRegion == targetRegion && canonicalBusRouteId(fav.busRouteId) == targetRouteId
        }
    }

    // 선택된 요일 집합에서 해당 요일을 추가하거나 제거합니다.
    private func toggleWeekday(_ weekday: Int) {
        if selectedWeekdays.contains(weekday) {
            selectedWeekdays.remove(weekday)
        } else {
            selectedWeekdays.insert(weekday)
        }
    }

    // 선택 여부와 주말(일/토) 여부에 맞는 요일 버튼 글자 색상을 반환합니다.
    private func weekdayButtonTextColor(weekday: Int, isChosen: Bool) -> Color {
        if isChosen {
            return colors.onPrimary
        }
        if weekday == 1 {
            return .red
        }
        if weekday == 7 {
            return .blue
        }
        return colors.onSurface
    }

    // 현재 선택된 노선 미리보기 행입니다.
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
            .padding(.vertical, 2)
        } else {
            Text("노선 검색 또는 선택")
                .foregroundStyle(colors.onSurfaceVariant)
        }
    }

    // 현재 선택된 탑승 정류소와 방면 미리보기 행입니다.
    private func stopSelectionPreview(stop: BoardingStopSelection) -> some View {
        let displayStation = translator.displayStationName(stop.stationName)
        let cleanedArs = formatDisplayArsId(stop.stationArsId)
        let trimmedNext = stop.nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let directionText = trimmedNext.isEmpty
            ? ""
            : translator.displayDirection("\(trimmedNext) 방면")
        let details = [
            cleanedArs.isEmpty ? "" : "ARS \(cleanedArs)",
            directionText
        ].filter { !$0.isEmpty }.joined(separator: " · ")

        return VStack(alignment: .leading, spacing: 4) {
            Text(displayStation)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(colors.onSurface)

            if !details.isEmpty {
                Text(details)
                    .font(.caption)
                    .foregroundStyle(colors.onSurfaceVariant)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }

    // 스크롤 하단 영역에 생성 시 '추가하기', 수정 시 '삭제' + '저장' 버튼을 나란히 배치합니다.
    private var bottomActionBar: some View {
        Group {
            switch mode {
            case .create:
                Button {
                    saveAction()
                } label: {
                    Text("추가하기")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(colors.primary)
                .disabled(!canSubmit)

            case .edit(let alarm):
                // 수정 모드에서는 저장 버튼 옆에 삭제 버튼을 나란히 배치합니다.
                HStack(spacing: 12) {
                    Button(role: .destructive) {
                        alarmStore.deleteAlarm(id: alarm.id)
                        onClose()
                    } label: {
                        Text("삭제")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)

                    Button {
                        saveAction()
                    } label: {
                        Text("저장")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(colors.primary)
                    .disabled(!canSubmit)
                }
            }
        }
        .padding(.vertical, 4)
    }

    // 추가 또는 수정 내용을 저장소와 로컬 알림 센터에 반영합니다.
    private func saveAction() {
        guard let route = selectedRoute,
              let stop = selectedStop,
              !sortedSelectedWeekdays.isEmpty,
              !isSaving else {
            return
        }
        isSaving = true
        didShowSavedFeedback = false

        Task {
            defer { isSaving = false }
            let status: UNAuthorizationStatus
            switch mode {
            case .create:
                status = await alarmStore.addAlarm(
                    route: route,
                    favoriteId: stop.favoriteId,
                    stationName: stop.stationName,
                    stationArsId: stop.stationArsId,
                    stationId: stop.stationId,
                    nextStationName: stop.nextStationName,
                    time: selectedTime,
                    weekdays: selectedWeekdays
                )
                onClose()
            case .edit(let alarm):
                status = await alarmStore.updateAlarm(
                    id: alarm.id,
                    route: route,
                    favoriteId: stop.favoriteId,
                    stationName: stop.stationName,
                    stationArsId: stop.stationArsId,
                    stationId: stop.stationId,
                    nextStationName: stop.nextStationName,
                    time: selectedTime,
                    weekdays: selectedWeekdays,
                    isEnabled: isEnabled
                )
                if showsNavigationChrome {
                    onClose()
                } else {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        didShowSavedFeedback = true
                    }
                }
            }

            if status == .denied {
                onPermissionDenied()
            }
        }
    }
}

// MARK: - 승차 정류소 선택 피커 화면

// 선택한 노선의 경유 정류소 목록(즐겨찾기 정류소 우선 표시 + 전체 정류소 검색)에서 탑승 정류소를 선택합니다.
private struct BoardingStopPickerView: View {
    struct CandidateStop: Identifiable {
        let index: Int
        let station: RouteStation
        let nextStationName: String
        let matchedFavorite: FavoriteBus?
        let isTurning: Bool

        var id: String { "\(station.id)|\(index)" }
    }

    let route: ArrivalRouteOption
    let stations: [RouteStation]
    let favoriteStops: [FavoriteBus]
    @Binding var selectedStop: BoardingStopSelection?
    let onDismissPicker: () -> Void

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

    private var allCandidates: [CandidateStop] {
        let turnOrder = turningOrder
        return stations.enumerated().map { idx, station in
            let nextName = (idx + 1 < stations.count) ? stations[idx + 1].stationName : ""
            let matchedFav = favoriteStops.first { fav in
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
                nextStationName: nextName,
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
                || candidate.nextStationName.localizedCaseInsensitiveContains(trimmed)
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

            Section("경유 정류소") {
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
        .navigationTitle("탑승 정류소 선택")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "정류소 이름 또는 ARS 검색"
        )
    }

    private func isCandidateSelected(_ candidate: CandidateStop) -> Bool {
        guard let selected = selectedStop, selected.routeId == route.id else {
            return false
        }
        let sameNext = selected.nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)
            == candidate.nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !candidate.station.stationId.isEmpty && !selected.stationId.isEmpty {
            return canonicalBusRouteId(selected.stationId) == canonicalBusRouteId(candidate.station.stationId) && sameNext
        }
        if !candidate.station.arsId.isEmpty && !selected.stationArsId.isEmpty {
            return selected.stationArsId == candidate.station.arsId && sameNext
        }
        return selected.stationName == candidate.station.stationName && sameNext
    }

    private func stopRow(_ candidate: CandidateStop) -> some View {
        stopRowButton(candidate)
            .padding(.vertical, 2)
            .listRowBackground(colors.cardBackground)
    }

    private func stopRowButton(_ candidate: CandidateStop) -> some View {
        let station = candidate.station
        let isChosen = isCandidateSelected(candidate)
        let cleanArs = formatDisplayArsId(station.arsId)
        let trimmedNext = candidate.nextStationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let directionText = trimmedNext.isEmpty
            ? String(localized: "종점")
            : translator.displayDirection("\(trimmedNext) 방면")
        let details = [
            cleanArs.isEmpty ? "" : "ARS \(cleanArs)",
            directionText
        ].filter { !$0.isEmpty }.joined(separator: " · ")

        return Button {
            selectedStop = BoardingStopSelection(
                routeId: route.id,
                favoriteId: candidate.matchedFavorite?.id ?? "",
                stationName: station.stationName,
                stationArsId: station.arsId,
                stationId: station.stationId,
                nextStationName: candidate.nextStationName
            )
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
private struct ResponsiveWheelDatePicker: View {
    @Binding var selection: Date
    @State private var availableWidth: CGFloat = 0

    var body: some View {
        let naturalWidth: CGFloat = 300
        let naturalHeight: CGFloat = 188
        let scale = availableWidth > 0 ? min(1.0, max(0.72, availableWidth / naturalWidth)) : 1.0

        VStack(spacing: 0) {
            Color.clear
                .frame(height: 0)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.width
                } action: { newWidth in
                    if newWidth > 0, abs(newWidth - availableWidth) > 0.5 {
                        availableWidth = newWidth
                    }
                }

            DatePicker(
                "시간",
                selection: $selection,
                displayedComponents: .hourAndMinute
            )
            .datePickerStyle(.wheel)
            .labelsHidden()
            .frame(width: naturalWidth, height: naturalHeight)
            .scaleEffect(scale)
            .frame(width: availableWidth > 0 ? availableWidth : nil, height: naturalHeight * scale)
            .clipped()
        }
        .frame(maxWidth: .infinity)
    }
}

