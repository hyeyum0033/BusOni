import CoreLocation
import MapKit
import Observation
import SwiftUI

// MARK: - 지도 핀 마커 도형

// 지도 위 정류소 동그란 마커 아래쪽에 붙는 역삼각형 꼬리 모양 도형입니다.
struct MapPinTriangle: Shape {
    // 주어진 사각형 영역(rect) 안에 아래쪽을 향하는 삼각형 경로를 그립니다.
    func path(in rect: CGRect) -> Path {
        // 도형의 선과 꼭짓점을 담을 빈 경로 객체를 만듭니다.
        var path = Path()
        // 아래쪽 가운데 꼭짓점으로 펜을 이동합니다.
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        // 왼쪽 위 모서리까지 직선을 긋습니다.
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        // 오른쪽 위 모서리까지 직선을 긋습니다.
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        // 시작점과 끝점을 연결해 삼각형을 닫습니다.
        path.closeSubpath()
        return path
    }
}

// MARK: - 검색 위치 관리자

// 정류소 검색 지도에서 현재 GPS 좌표를 요청하고, 위치 권한 변화를 감지하는 관리자 클래스입니다.
@Observable
@MainActor
final class LocationManager: NSObject, CLLocationManagerDelegate {
    // MARK: 저장 프로퍼티

    // 실제 iOS 위치 서비스를 제어하는 Apple 기본 위치 관리자 객체입니다.
    // UI 갱신 감시 대상에서 제외(@ObservationIgnored)해 불필요한 화면 재렌더링을 막습니다.
    @ObservationIgnored private let manager = CLLocationManager()

    // 위치 조회가 끝났을 때 좌표를 전달해 줄 완료 콜백 함수입니다.
    private var completion: ((CLLocationCoordinate2D?) -> Void)?

    // GPS 응답이 너무 오래 걸릴 때 제한 시간을 체크하는 비동기 타이머 작업입니다.
    private var timeoutTask: Task<Void, Never>?

    // MARK: 초기화

    // 위치 관리자를 초기화하고 델리게이트 연결 및 최고 정확도 모드를 설정합니다.
    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    // MARK: 위치 권한 및 좌표 조회

    // 현재 앱이 위치 사용 권한('앱을 사용하는 동안' 또는 '항상')을 얻었는지 알려줍니다.
    var hasLocationPermission: Bool {
        manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways
    }

    // 현재 GPS 위치를 1회 요청하고 결과를 콜백으로 전달합니다.
    // 이전 요청이 아직 대기 중이면 이전 콜백에 nil을 전달해 정리한 뒤 새 요청을 시작합니다.
    func requestCurrentLocation(completion: @escaping (CLLocationCoordinate2D?) -> Void) {
        self.completion?(nil)
        self.completion = completion
        timeoutTask?.cancel()

        // 현재 위치 권한 상태에 따라 권한 요청 팝업을 띄우거나 바로 좌표를 요청합니다.
        switch manager.authorizationStatus {
        // 아직 권한을 묻지 않은 상태: 사용 중 허용 팝업을 띄우고 제한 시간 타이머를 켭니다.
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
            scheduleTimeout()
        // 이미 허용된 상태: 즉시 현재 위치를 1회 요청하고 제한 시간 타이머를 켭니다.
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
            scheduleTimeout()
        // 사용자가 거부했거나 기기 설정으로 제한된 상태: 좌표를 얻을 수 없으므로 즉시 nil로 종료합니다.
        case .denied, .restricted:
            finish(with: nil)
        // 향후 OS에서 추가될 수 있는 알 수 없는 권한 상태도 안전하게 nil로 처리합니다.
        @unknown default:
            finish(with: nil)
        }
    }

    // async/await 문법으로 현재 GPS 좌표를 한 번 기다려서 받아오는 비동기 함수입니다.
    func requestCurrentLocation() async -> CLLocationCoordinate2D? {
        await withCheckedContinuation { continuation in
            // continuation이 두 번 이상 호출되어 앱이 비정상 종료되는 것을 막는 안전 플래그입니다.
            var resumed = false
            requestCurrentLocation { coord in
                // 이미 결과를 반환했다면 중복 호출을 무시합니다.
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: coord)
            }
        }
    }

    // 10초 안에 GPS 응답이 오지 않으면 직전에 저장된 마지막 좌표라도 반환해 무한 대기를 방지합니다.
    private func scheduleTimeout() {
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            // 10초 동안 대기합니다.
            try? await Task.sleep(for: .seconds(10))
            // 대기 중 위치 수신에 성공해 타이머가 취소되었다면 그대로 종료합니다.
            guard !Task.isCancelled else { return }
            // 타임아웃 시 직전에 캐시된 마지막 위치 좌표라도 반환하도록 폴백합니다.
            self?.finish(with: self?.manager.location?.coordinate)
        }
    }

    // 대기 중인 타임아웃 타이머를 끄고, 저장된 완료 콜백을 안전하게 한 번만 호출합니다.
    private func finish(with coordinate: CLLocationCoordinate2D?) {
        timeoutTask?.cancel()
        timeoutTask = nil
        let cb = completion
        completion = nil
        cb?(coordinate)
    }

    // MARK: CLLocationManagerDelegate 콜백

    // 사용자가 위치 권한 팝업에서 선택을 마치거나 설정에서 권한을 바꿨을 때 자동으로 호출됩니다.
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            // 대기 중인 위치 요청 콜백이 없다면 아무 작업도 하지 않습니다.
            guard self.completion != nil else { return }
            // 바뀐 권한 상태에 따라 위치 요청을 이어서 진행하거나 종료합니다.
            switch manager.authorizationStatus {
            // 권한이 허용되었으면 실제 GPS 위치 요청을 시작합니다.
            case .authorizedWhenInUse, .authorizedAlways:
                manager.requestLocation()
            // 권한이 거부되거나 제한되었으면 nil로 요청을 마무리합니다.
            case .denied, .restricted:
                self.finish(with: nil)
            // 아직 결정되지 않은 상태면 다음 상태 변경을 기다립니다.
            case .notDetermined:
                break
            // 알 수 없는 권한 상태도 안전하게 nil로 종료합니다.
            @unknown default:
                self.finish(with: nil)
            }
        }
    }

    // GPS가 새로운 위치 좌표를 성공적으로 받아왔을 때 호출됩니다.
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // 전달된 위치 배열 중 가장 최신 좌표만 꺼냅니다.
        let coord = locations.last?.coordinate
        Task { @MainActor in
            self.finish(with: coord)
        }
    }

    // GPS 신호 수신에 실패했을 때 호출되며, 직전 캐시 좌표가 있으면 그것을 대신 전달합니다.
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.finish(with: self.manager.location?.coordinate)
        }
    }
}
