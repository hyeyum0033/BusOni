import Foundation
import Observation
import SwiftUI
import Translation

// MARK: - 온디바이스 한·영 번역기 및 App Group 캐시 (OnDeviceBusTranslator)

// 시스템 언어(또는 iOS 앱별 언어 설정)가 영어일 때 정류소명·방면·노선명·TOPIS 공지사항 등
// 공공 API의 동적 한국어 명칭을 기기 내 Apple `Translation` 프레임워크로만 번역·캐싱합니다.
@Observable
@MainActor
final class OnDeviceBusTranslator {
    // MARK: 싱글톤 및 언어/캐시 상수

    // 앱 전역에서 하나만 공유해 사용하는 번역기 인스턴스입니다.
    static let shared = OnDeviceBusTranslator()

    // 번역 원본 언어(한국어) 설정입니다.
    nonisolated static let sourceLanguage = Locale.Language(identifier: "ko")
    // 번역 대상 언어(영어) 설정입니다.
    nonisolated static let targetLanguage = Locale.Language(identifier: "en")

    // 기기 저장소에 영구 보관할 번역 캐시 JSON 파일 이름입니다.
    private static let cacheFileName = "ondevice_ko_en_cache_v1.json"
    // 언어팩 다운로드 안내를 이미 자동으로 띄웠는지 기록하는 UserDefaults 키입니다.
    private static let autoPromptedDefaultsKey = "key_ondevice_ko_en_auto_prompted_v1"
    // 디스크에 저장할 최대 번역 캐시 항목 개수(최대 4,000개)입니다.
    private static let maxPersistedEntries = 4000

    // 문자열 안에 한글 자모나 완성형 한글이 포함되어 있는지 판별하는 정규식입니다.
    private static let hangulScalarRegex = try? NSRegularExpression(pattern: #"[가-힣ㄱ-ㅎㅏ-ㅣ]"#)
    // 정류소명 끝의 "N번출구" 패턴을 분리하기 위한 정규식입니다.
    private static let trailingExitRegex = try? NSRegularExpression(pattern: #"^(.*?)(\d+)번\s*출구$"#)

    // 현재 앱 로케일이 영어인지 판별합니다. (iOS 시스템 설정 > 앱 > 언어 우선 반영)
    nonisolated static var isEnglishActive: Bool {
        // 앱에 직접 지정된 우선 언어가 있으면 영어/한국어 여부를 가장 먼저 확인합니다.
        if let preferred = Bundle.main.preferredLocalizations.first?.lowercased() {
            if preferred.hasPrefix("en") { return true }
            if preferred.hasPrefix("ko") { return false }
        }
        // 앱별 언어 설정이 없으면 기기 전체 기본 언어 목록의 첫 번째 언어를 확인합니다.
        return Locale.preferredLanguages.first?.lowercased().hasPrefix("en") == true
    }

    // MARK: 상태 프로퍼티

    // 번역 결과가 새로 추가될 때마다 증가시켜 SwiftUI 화면이 다시 그려지도록 알리는 카운터입니다.
    private(set) var revision: Int = 0
    // 한-영 온디바이스 번역 언어팩의 현재 설치 상태입니다.
    private(set) var availabilityStatus: LanguageAvailability.Status? = nil
    // 시스템 언어팩 다운로드 시트를 띄워 준비 중인지 나타냅니다.
    private(set) var isPreparingDownload: Bool = false
    // 대기 중인 문장들을 백그라운드에서 번역 처리 중인지 나타냅니다.
    private(set) var isTranslating: Bool = false

    // SwiftUI `.translationTask(configuration)`에 바인딩되어 언어팩 다운로드 시트를 표시합니다.
    var translationConfiguration: TranslationSession.Configuration? = nil

    // 한국어 원문을 키, 영어 번역문을 값으로 보관하는 메모리 캐시입니다. (관찰 대상 제외)
    @ObservationIgnored private var cache: [String: String] = [:]
    // 번역을 기다리며 대기열에 쌓인 한국어 원문 목록입니다.
    @ObservationIgnored private var pendingQueue: [String] = []
    // 중복 요청을 막기 위해 현재 번역이 진행 중인 문자열 집합입니다.
    @ObservationIgnored private var inFlightTexts: Set<String> = []
    // 짧은 시간 동안 들어온 요청을 모아 한 번에 번역하기 위한 지연 실행 작업입니다.
    @ObservationIgnored private var flushTask: Task<Void, Never>? = nil
    // 번역 캐시를 디스크 파일에 저장할 때 디바운스(지연 저장)를 수행하는 작업입니다.
    @ObservationIgnored private var persistTask: Task<Void, Never>? = nil
    // 언어팩이 이미 설치되어 있을 때 재사용하는 번역 세션 객체입니다.
    @ObservationIgnored private var installedSession: TranslationSession? = nil
    // 사용자가 언어팩 다운로드 팝업을 명시적으로 요청했는지 표시하는 플래그입니다.
    @ObservationIgnored private var isPromptRequestPending = false

    // 초기화 시 디스크에 저장되어 있던 기존 번역 캐시를 불러옵니다.
    private init() {
        loadCacheFromDisk()
    }

    // 현재 메모리에 캐시된 번역 항목의 총 개수입니다.
    var cachedEntryCount: Int {
        cache.count
    }

    // MARK: - 공개 번역 표시 API (정류소명칭 · 노선명칭 전용)

    // 정류소명을 영어 모드에 맞게 반환합니다. 미번역 상태면 배치 큐에 등록하고 원문을 임시 반환합니다.
    func displayStationName(_ raw: String) -> String {
        // revision 값을 읽어 SwiftUI 뷰가 번역 완료 시 자동으로 재평가되도록 연결합니다.
        _ = revision
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 영어 모드가 아니거나, 빈 문자열이거나, 한글이 전혀 없으면 원문을 그대로 반환합니다.
        guard Self.isEnglishActive, !trimmed.isEmpty, containsHangul(trimmed) else {
            return raw
        }
        // "(중)", "2번출구" 같은 부가 표기를 떼어 내어 핵심 정류소 이름만 번역한 뒤 다시 붙입니다.
        let (core, suffix) = splitStationAnnotations(trimmed)
        let translatedCore = Self.fixedStationTerm(core) ?? lookupOrQueue(core)
        return suffix.isEmpty ? translatedCore : "\(translatedCore)\(suffix)"
    }

    // 방면/종점 문자열(`"금하마을 방면"`, `"도봉산역"`)을 영어 모드에 맞게 반환합니다.
    func displayDirection(_ raw: String) -> String {
        _ = revision
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 영어 모드가 아니거나 빈 문자열이면 원문을 반환합니다.
        guard Self.isEnglishActive, !trimmed.isEmpty else {
            return raw
        }
        // "기점", "종점", "회차지" 같은 고정 용어면 즉시 다국어 문자열을 반환합니다.
        if let fixed = Self.fixedStationTerm(trimmed) {
            return fixed
        }
        // 한글이 포함되지 않았으면 번역 없이 원문을 반환합니다.
        guard containsHangul(trimmed) else {
            return raw
        }

        // 문자열 끝의 "방면", "방향" 접미사를 분리해 핵심 지명만 번역한 뒤 다국어 포맷으로 조합합니다.
        var hasDirectionSuffix = false
        var core = trimmed
        for suffix in [" 방면", "방면", " 방향", "방향"] where core.hasSuffix(suffix) {
            core = String(core.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            hasDirectionSuffix = true
            break
        }

        guard !core.isEmpty else { return raw }
        let (baseName, suffix) = splitStationAnnotations(core)
        let translated = Self.fixedStationTerm(baseName) ?? lookupOrQueue(baseName)
        let combined = suffix.isEmpty ? translated : "\(translated)\(suffix)"
        return hasDirectionSuffix ? String(localized: "\(combined) 방면") : combined
    }

    // 노선 번호/명칭(`"150"`, `"영등포03"`, `"마을01"`, `"8110(출근)"`)을 영어 모드에 맞게 반환합니다.
    func displayRouteName(_ raw: String) -> String {
        _ = revision
        let normalized = getDisplayBusNumber(raw)
        // 영어 모드가 아니거나 한글이 없는 숫자 노선이면 표시용 노선 번호를 그대로 반환합니다.
        guard Self.isEnglishActive, !normalized.isEmpty, containsHangul(normalized) else {
            return normalized
        }
        // "(출근)", "급행" 같은 뒤쪽 태그를 분리하고 본체만 번역한 뒤 태그를 다시 붙입니다.
        let (core, suffix) = splitRouteSuffixes(normalized)
        let translatedCore = core.isEmpty ? "" : lookupOrQueue(core)
        return suffix.isEmpty ? translatedCore : "\(translatedCore)\(suffix)"
    }

    // 노선 기·종점 또는 경유 설명(`"A ↔ B"`, `"OO정류소 경유"`)을 영어 모드에 맞게 반환합니다.
    func displayRouteDescription(_ raw: String) -> String {
        _ = revision
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isEnglishActive, !trimmed.isEmpty, containsHangul(trimmed) else {
            return raw
        }
        // "기점 ↔ 종점" 형태면 화살표를 기준으로 양쪽 정류소 이름을 각각 번역해 합칩니다.
        if trimmed.contains("↔") {
            let parts = trimmed
                .components(separatedBy: "↔")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !parts.isEmpty {
                return parts.map { displayStationName($0) }.joined(separator: " ↔ ")
            }
        }
        // "OO정류소 경유" 형태면 정류소 이름만 번역한 뒤 다국어 "경유" 포맷으로 묶습니다.
        if trimmed.hasSuffix(" 경유") {
            let stopName = String(trimmed.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !stopName.isEmpty {
                return String(localized: "\(displayStationName(stopName)) 경유")
            }
        }
        // 그 외 문장은 통째로 번역 캐시를 조회하거나 큐에 등록합니다.
        return lookupOrQueue(trimmed)
    }

    // TOPIS 공지사항 제목·본문을 줄바꿈 구조를 유지한 채 영어 모드에 맞게 온디바이스 번역해 반환합니다.
    func displayNoticeText(_ raw: String) -> String {
        _ = revision
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let trimmed = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isEnglishActive, !trimmed.isEmpty, containsHangul(trimmed) else {
            return raw
        }

        // 한 줄짜리 공지문이면 바로 번역 조회/요청을 수행합니다.
        if !normalized.contains("\n") {
            return lookupNoticeOrQueue(trimmed)
        }

        // 여러 줄 공지문은 줄바꿈을 유지하면서 한글이 포함된 줄만 각각 번역해 재조립합니다.
        let lines = normalized.components(separatedBy: "\n")
        let translatedLines = lines.map { line -> String in
            let lineTrimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !lineTrimmed.isEmpty else { return "" }
            guard containsHangul(lineTrimmed) else { return line }
            return lookupNoticeOrQueue(lineTrimmed)
        }
        return translatedLines.joined(separator: "\n")
    }

    // 여러 정류소명·방면명을 미리 배치 번역 큐에 적재합니다.
    func prefetchStationsAndDirections(_ rawTexts: [String]) {
        guard Self.isEnglishActive else { return }
        // 목록을 순회하며 방면 접미사와 괄호 주석을 제거한 핵심 명칭을 번역 큐에 미리 넣습니다.
        for raw in rawTexts {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, containsHangul(trimmed) else { continue }
            var core = trimmed
            for suffix in [" 방면", "방면", " 방향", "방향"] where core.hasSuffix(suffix) {
                core = String(core.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
            let (base, _) = splitStationAnnotations(core)
            _ = lookupOrQueue(base)
        }
    }

    // 영어 검색어 입력 시 로컬 영·한 캐시 매칭 및 온디바이스 역번역(`en -> ko`)으로 한국어 검색 후보를 생성합니다.
    func koreanSearchQueries(for rawQuery: String) async -> [String] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        // 영어 모드가 아니거나, 검색어가 비었거나, 이미 한글이 들어 있으면 역번역이 필요 없습니다.
        guard Self.isEnglishActive, !trimmed.isEmpty, !containsHangul(trimmed) else {
            return []
        }
        // 순수 숫자(ARS 번호 등)는 역번역이 불필요하므로 빈 배열을 반환합니다.
        if trimmed.allSatisfy(\.isNumber) {
            return []
        }

        let lowered = trimmed.lowercased()
        var candidates: [String] = []
        var seen: Set<String> = []

        // 1) 이미 캐시된 한국어->영어 정류소명 중에서 영어 번역문이 검색어를 포함하는 항목을 역색인 매칭합니다.
        for (ko, en) in cache where en.lowercased().contains(lowered) {
            if seen.insert(ko).inserted {
                candidates.append(ko)
                if candidates.count >= 5 { break }
            }
        }

        // 2) 기기에 en -> ko 언어팩이 설치되어 있으면 온디바이스 역번역 결과를 최우선 후보(0번)로 추가합니다.
        let availability = LanguageAvailability()
        let status = await availability.status(from: Self.targetLanguage, to: Self.sourceLanguage)
        if status == .installed {
            let reverseSession = TranslationSession(installedSource: Self.targetLanguage, target: Self.sourceLanguage)
            if let response = try? await reverseSession.translate(trimmed) {
                let koText = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !koText.isEmpty, containsHangul(koText), seen.insert(koText).inserted {
                    candidates.insert(koText, at: 0)
                }
            }
        }
        return candidates
    }

    // MARK: - 언어팩 가용성 확인 및 다운로드 준비

    // 앱 실행 시 영어 모드라면 언어팩 상태를 확인하고, 미설치 시 최초 1회 시스템 다운로드 시트를 요청합니다.
    func prepareOnLaunchIfNeeded() async {
        guard Self.isEnglishActive else { return }
        await refreshAvailability()

        // 언어팩 설치 상태에 따라 세션을 준비하거나 최초 1회 다운로드를 유도합니다.
        switch availabilityStatus {
        case .installed:
            ensureInstalledSession()
            scheduleFlush()
        case .supported:
            let defaults = UserDefaults.standard
            if !defaults.bool(forKey: Self.autoPromptedDefaultsKey) {
                defaults.set(true, forKey: Self.autoPromptedDefaultsKey)
                requestLanguagePackDownload()
            }
        case .unsupported, .none:
            break
        @unknown default:
            break
        }
    }

    // 언어팩 설치 상태만 다시 확인합니다.
    func refreshAvailability() async {
        let availability = LanguageAvailability()
        let status = await availability.status(from: Self.sourceLanguage, to: Self.targetLanguage)
        availabilityStatus = status
        // 설치 완료 상태가 확인되면 즉시 재사용 세션을 생성합니다.
        if status == .installed {
            ensureInstalledSession()
        }
    }

    // 사용자가 설정 등 UI에서 온디바이스 언어팩 다운로드를 명시적으로 요청할 때 호출합니다.
    func requestLanguagePackDownload() {
        isPromptRequestPending = true
        // 설정 객체가 없으면 새로 생성하고, 이미 있으면 무효화해 `.translationTask`가 다시 실행되게 만듭니다.
        if translationConfiguration == nil {
            translationConfiguration = TranslationSession.Configuration(
                source: Self.sourceLanguage,
                target: Self.targetLanguage
            )
        } else {
            translationConfiguration?.invalidate()
        }
    }

    // Root SwiftUI View의 `.translationTask(translator.translationConfiguration)` 클로저에서 호출됩니다.
    func handleTranslationTask(session: TranslationSession) async {
        // 다운로드 요청이 대기 중이었다면 시스템 언어팩 준비 시트를 띄워 설치를 진행합니다.
        if isPromptRequestPending {
            isPromptRequestPending = false
            isPreparingDownload = true
            defer { isPreparingDownload = false }
            do {
                try await session.prepareTranslation()
                await refreshAvailability()
            } catch {
                // 사용자가 취소했거나 지원되지 않는 환경(예: 시뮬레이터)인 경우 원문 폴백 유지
                await refreshAvailability()
                return
            }
        }

        // 언어팩이 설치되어 있다면 대기 큐에 쌓여 있던 문장들을 일괄 번역합니다.
        if availabilityStatus == .installed {
            await translatePendingBatch(using: session)
        }
    }

    // 저장된 한·영 온디바이스 번역 캐시를 모두 비웁니다.
    func clearTranslationCache() {
        cache.removeAll()
        pendingQueue.removeAll()
        inFlightTexts.removeAll()
        revision &+= 1
        // 디스크에 저장된 캐시 파일도 함께 삭제합니다.
        if let url = cacheFileURL() {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - 내부 전처리 및 배치 번역 큐

    // 정류소/방면 핵심 텍스트를 고정 용어 사전에서 먼저 찾고, 없으면 캐시 조회 및 번역 큐 등록을 수행합니다.
    private func lookupOrQueue(_ coreText: String) -> String {
        let key = coreText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return coreText }
        if let fixed = Self.fixedStationTerm(key) {
            return fixed
        }
        return lookupNoticeOrQueue(key)
    }

    // 캐시에서 번역문을 찾고, 아직 번역 전이면 대기 큐에 추가한 뒤 임시로 원문을 반환합니다.
    private func lookupNoticeOrQueue(_ text: String) -> String {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return text }
        // 이미 번역된 결과가 캐시에 있으면 즉시 반환합니다.
        if let cached = cache[key] {
            return cached
        }
        // 한글이 없는 텍스트는 번역 대상에서 제외합니다.
        guard containsHangul(key) else {
            return text
        }
        // 현재 번역 중이거나 이미 대기열에 들어있는 문장이 아니라면 큐에 넣고 배치 실행을 예약합니다.
        if !inFlightTexts.contains(key) && !pendingQueue.contains(key) {
            pendingQueue.append(key)
            scheduleFlush()
        }
        return text
    }

    // 문자열에 한글 문자가 한 글자라도 들어 있는지 정규식으로 검사합니다.
    private func containsHangul(_ text: String) -> Bool {
        guard let regex = Self.hangulScalarRegex else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    // 정류소 이름에 자주 등장하는 고정 행정 용어("기점", "종점" 등)를 로컬라이징 문자열로 매핑합니다.
    private static func fixedStationTerm(_ term: String) -> String? {
        switch term.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "기점": return String(localized: "기점")
        case "종점": return String(localized: "종점")
        case "회차", "회차지": return String(localized: "회차지")
        case "차고지": return String(localized: "차고지")
        default: return nil
        }
    }

    // 괄호 안 정류소 속성 표기("중앙차로", "가상", "상행" 등)를 다국어 표기로 변환합니다.
    private static func localizedAnnotation(for inner: String) -> String? {
        switch inner.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "중앙차로", "중앙", "중": return String(localized: "중앙")
        case "가변차로", "가변", "가": return String(localized: "가변")
        case "가상": return String(localized: "가상")
        case "미정차": return String(localized: "미정차")
        case "마을": return String(localized: "마을")
        case "시점": return String(localized: "시점")
        case "종점": return String(localized: "종점")
        case "상행": return String(localized: "상행")
        case "하행": return String(localized: "하행")
        default: return nil
        }
    }

    // 정류소명 끝의 괄호 주석이나 "N번출구" 표기를 분리해 별도 로컬라이징 접미사로 떼어 냅니다.
    private func splitStationAnnotations(_ text: String) -> (core: String, suffix: String) {
        var working = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var suffixes: [String] = []

        // 끝부분 괄호 주석 예: "(중)", "(가상)", "[중앙차로]"를 뒤에서부터 차례로 분리합니다.
        while working.hasSuffix(")") || working.hasSuffix("]") {
            let openChar: Character = working.hasSuffix(")") ? "(" : "["
            guard let openIdx = working.lastIndex(of: openChar) else { break }
            let inner = String(working[working.index(after: openIdx)..<working.index(before: working.endIndex)])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let mapped = Self.localizedAnnotation(for: inner) {
                suffixes.insert(" (\(mapped))", at: 0)
                working = String(working[..<openIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                break
            }
        }

        // 끝부분 "N번출구" 패턴이 있으면 숫자 출구 번호를 보존해 다국어 출구 접미사로 분리합니다.
        if let regex = Self.trailingExitRegex {
            let nsRange = NSRange(working.startIndex..., in: working)
            if let match = regex.firstMatch(in: working, range: nsRange),
               match.numberOfRanges >= 3,
               let prefixRange = Range(match.range(at: 1), in: working),
               let numberRange = Range(match.range(at: 2), in: working) {
                let prefixPart = String(working[prefixRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                let exitNo = String(working[numberRange])
                let localizedExit = String(localized: "\(exitNo)번출구")
                if !prefixPart.isEmpty {
                    working = prefixPart
                    suffixes.insert(" \(localizedExit)", at: 0)
                } else {
                    return (localizedExit, suffixes.joined())
                }
            }
        }

        return (working, suffixes.joined())
    }

    // 노선 번호 뒤의 "(출근)", "(예약)", "급행" 같은 운행 형태 접미사를 분리해 다국어로 치환합니다.
    private func splitRouteSuffixes(_ normalizedBusNumber: String) -> (core: String, suffix: String) {
        var working = normalizedBusNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        var suffixes: [String] = []

        // 괄호로 감싸진 운행 태그(출근/퇴근/예약/급행/지역명 등)를 뒤에서부터 떼어 냅니다.
        while working.hasSuffix(")") || working.hasSuffix("]") {
            let openChar: Character = working.hasSuffix(")") ? "(" : "["
            guard let openIdx = working.lastIndex(of: openChar) else { break }
            let inner = String(working[working.index(after: openIdx)..<working.index(before: working.endIndex)])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let mapped: String?
            switch inner {
            case "출근": mapped = String(localized: "출근")
            case "퇴근": mapped = String(localized: "퇴근")
            case "예약": mapped = String(localized: "예약")
            case "급행": mapped = String(localized: "급행")
            case "급행상행": mapped = String(localized: "급행상행")
            case "급행하행": mapped = String(localized: "급행하행")
            case "심야": mapped = String(localized: "심야")
            case "서울", "인천", "경기", "수도권": mapped = localizedRegionName(inner)
            default: mapped = nil
            }
            if let mapped {
                suffixes.insert(" (\(mapped))", at: 0)
                working = String(working[..<openIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                break
            }
        }

        // 괄호 없이 노선명 끝에 붙어 있는 "급행", "예약" 등의 태그를 추가로 분리합니다.
        let trailingTags: [(token: String, key: String.LocalizationValue)] = [
            ("급행하행", "급행하행"),
            ("급행상행", "급행상행"),
            ("급행", "급행"),
            ("예약", "예약")
        ]
        for item in trailingTags where working.hasSuffix(item.token) && working.count > item.token.count {
            let prefix = String(working.dropLast(item.token.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty {
                suffixes.insert(" (\(String(localized: item.key)))", at: 0)
                working = prefix
                break
            }
        }

        return (working, suffixes.joined())
    }

    // 설치된 언어팩을 사용하는 백그라운드 번역 세션 인스턴스를 필요 시 생성합니다.
    private func ensureInstalledSession() {
        if installedSession == nil {
            installedSession = TranslationSession(
                installedSource: Self.sourceLanguage,
                target: Self.targetLanguage
            )
        }
    }

    // 화면 렌더링 중 들어온 여러 번역 요청을 60ms 동안 모았다가 한꺼번에 처리하도록 예약합니다.
    private func scheduleFlush() {
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard let self else { return }
            self.flushTask = nil
            await self.flushQueueIfReady()
        }
    }

    // 영어 모드이며 언어팩이 설치되어 있는지 확인한 후 대기 큐 번역 작업을 실행합니다.
    private func flushQueueIfReady() async {
        guard Self.isEnglishActive, !pendingQueue.isEmpty else { return }

        if availabilityStatus == nil {
            await refreshAvailability()
        }
        guard availabilityStatus == .installed else { return }

        ensureInstalledSession()
        guard let session = installedSession else { return }
        await translatePendingBatch(using: session)
    }

    // 대기 큐에 쌓인 문장을 최대 30개씩 묶어 온디바이스 번역 API로 일괄 번역합니다.
    private func translatePendingBatch(using session: TranslationSession) async {
        while !pendingQueue.isEmpty {
            // 한 번에 너무 많은 문장을 보내지 않도록 최대 30개 단위로 잘라 꺼냅니다.
            let batchTexts = Array(pendingQueue.prefix(30))
            pendingQueue.removeFirst(batchTexts.count)

            // 이미 캐시에 있거나 현재 번역 진행 중인 항목은 제외합니다.
            let targets = batchTexts.filter { cache[$0] == nil && !inFlightTexts.contains($0) }
            guard !targets.isEmpty else { continue }

            // 진행 중 목록에 등록하고 번역 상태를 활성화합니다.
            for text in targets {
                inFlightTexts.insert(text)
            }
            isTranslating = true

            // Apple Translation 세션이 요구하는 요청 배열을 생성합니다.
            let requests = targets.enumerated().map { idx, text in
                TranslationSession.Request(sourceText: text, clientIdentifier: String(idx))
            }

            do {
                // 온디바이스 일괄 번역을 수행하고 결과를 캐시에 반영합니다.
                let responses = try await session.translations(from: requests)
                var updated = false
                for (idx, response) in responses.enumerated() where idx < targets.count {
                    let source = targets[idx]
                    let translated = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !translated.isEmpty {
                        cache[source] = translated
                        updated = true
                    }
                }
                for text in targets {
                    inFlightTexts.remove(text)
                }
                isTranslating = false
                // 새로 번역된 항목이 있으면 화면 갱신 카운터(revision)를 올리고 디스크 저장을 예약합니다.
                if updated {
                    revision &+= 1
                    schedulePersist()
                }
            } catch {
                // 오류 발생 시 진행 중 상태를 해제하고 언어팩 가용성을 다시 점검한 뒤 루프를 종료합니다.
                for text in targets {
                    inFlightTexts.remove(text)
                }
                isTranslating = false
                await refreshAvailability()
                break
            }
        }
    }

    // MARK: - App Group 영구 캐시 입출력

    // 위젯과 본 앱이 함께 참조할 수 있는 App Group 컨테이너(실패 시 기본 캐시 폴더)의 파일 경로를 반환합니다.
    private func cacheFileURL() -> URL? {
        if let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ieumBusAppGroupID) {
            return containerURL.appendingPathComponent(Self.cacheFileName)
        }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Self.cacheFileName)
    }

    // 디스크에 저장된 번역 캐시 JSON 파일을 읽어 메모리에 복원합니다.
    private func loadCacheFromDisk() {
        guard let url = cacheFileURL(),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return
        }
        cache = decoded
    }

    // 잦은 파일 쓰기를 줄이기 위해 400ms 지연 후 백그라운드 스레드에서 안전하게(atomic) JSON을 저장합니다.
    private func schedulePersist() {
        persistTask?.cancel()
        let snapshot = prunedCacheSnapshot()
        guard let url = cacheFileURL() else { return }
        persistTask = Task.detached(priority: .utility) {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    // 캐시 크기가 최대 허용 개수(`maxPersistedEntries`)를 넘으면 개수를 제한한 사본을 반환합니다.
    private func prunedCacheSnapshot() -> [String: String] {
        guard cache.count > Self.maxPersistedEntries else { return cache }
        let keysToKeep = Array(cache.keys.prefix(Self.maxPersistedEntries))
        var result: [String: String] = [:]
        result.reserveCapacity(keysToKeep.count)
        for key in keysToKeep {
            result[key] = cache[key]
        }
        return result
    }
}
