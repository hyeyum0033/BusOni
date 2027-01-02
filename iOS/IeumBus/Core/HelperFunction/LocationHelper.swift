import Foundation

// MARK: - 지리 좌표계 변환 및 거리 계산 (Geodetic Projection & Distance Helpers)

// 인천 BIS API가 반환하는 구(Bessel 1841 TM) 평면 직각 좌표를 WGS84 경위도로 변환합니다.
nonisolated enum IncheonCoordinates {
    // EPSG:5174 (Bessel 1841 중부원점 TM + 3매개변수 타원체 보정) 투영 설정값입니다.
    private static let params = TransverseMercatorParams(
        lat0Deg: 38.0,
        lon0Deg: 127.0028902777778,
        k0: 1.0,
        x0: 200_000.0,
        y0: 500_000.0,
        ellipsoid: .bessel1841,
        dx: -146.43,
        dy: 507.89,
        dz: 681.46
    )

    // 인천 TM 평면 직각 좌표(x, y)를 WGS84 경위도 문자열(lng, lat)로 변환합니다.
    static func toWgs84(x: String, y: String) -> (lng: String, lat: String) {
        // 입력 문자열이 유한한 숫자인지 확인합니다.
        guard let east = Double(x.trimmingCharacters(in: .whitespacesAndNewlines)),
              let north = Double(y.trimmingCharacters(in: .whitespacesAndNewlines)),
              east.isFinite, north.isFinite else {
            return ("", "")
        }
        // (0, 0)은 유효하지 않은 좌표로 간주해 빈 값을 반환합니다.
        if east == 0.0 && north == 0.0 { return ("", "") }
        // 이미 WGS84 범위(한국 경도 124~132, 위도 33~39)로 들어온 경우 변환 없이 그대로 반환합니다.
        if (124.0...132.0).contains(east) && (33.0...39.0).contains(north) {
            return (x, y)
        }
        // TM 좌표 유효 범위를 벗어나면 잘못된 좌표로 간주합니다.
        guard (-100_000.0...500_000.0).contains(east),
              (-100_000.0...1_000_000.0).contains(north) else {
            return ("", "")
        }
        // TM 평면 좌표를 WGS84 경위도로 역투영 변환합니다.
        let wgs = GeoProjection.tmToWgs84(east: east, north: north, params: params)
        // 변환된 경위도도 대한민국 유효 영역 안인지 한 번 더 검증합니다.
        guard (124.0...132.0).contains(wgs.lng), (33.0...39.0).contains(wgs.lat) else {
            return ("", "")
        }
        return (String(wgs.lng), String(wgs.lat))
    }
}

// 지구 타원체 장반경(a)·편평률(f) 및 이심률 파라미터 정의입니다.
nonisolated struct Ellipsoid {
    // 타원체의 긴 반지름(장반경, 미터 단위)입니다.
    let a: Double
    // 타원체가 납작한 정도(편평률)입니다.
    let f: Double
    // 타원체의 짧은 반지름(단반경, 미터 단위)입니다.
    var b: Double { a * (1.0 - f) }
    // 제1이심률의 제곱(e^2)입니다.
    var e2: Double { 2.0 * f - f * f }
    // 제2이심률의 제곱(e'^2)입니다.
    var ep2: Double { e2 / (1.0 - e2) }

    // 과거 한국 측지계에서 쓰던 Bessel 1841 타원체 규격입니다.
    static let bessel1841 = Ellipsoid(a: 6_377_397.155, f: 1.0 / 299.1528128)
    // 현재 GPS와 지도 표준으로 쓰는 WGS84 타원체 규격입니다.
    static let wgs84 = Ellipsoid(a: 6_378_137.0, f: 1.0 / 298.257223563)
}

// 횡메르카토르(TM) 투영 원점 및 데이텀 보정(+towgs84) 매개변수입니다.
nonisolated struct TransverseMercatorParams {
    // 투영 원점의 위도(도 단위)입니다.
    let lat0Deg: Double
    // 투영 원점의 경도(도 단위)입니다.
    let lon0Deg: Double
    // 원점 축척 계수입니다.
    let k0: Double
    // 동쪽(X) 방향 가산 원점 오프셋(미터)입니다.
    let x0: Double
    // 북쪽(Y) 방향 가산 원점 오프셋(미터)입니다.
    let y0: Double
    // 투영에 사용되는 기준 지구 타원체입니다.
    let ellipsoid: Ellipsoid
    // ECEF X축 평행 이동 보정값(미터)입니다.
    let dx: Double
    // ECEF Y축 평행 이동 보정값(미터)입니다.
    let dy: Double
    // ECEF Z축 평행 이동 보정값(미터)입니다.
    let dz: Double
}

// TM 직각좌표 ↔ WGS84 경위도 역투영 및 타원체 변환 연산 유틸리티입니다.
nonisolated enum GeoProjection {
    // TM 동/북 좌표(east, north)를 역투영한 뒤 3매개변수 ECEF 평행 이동으로 WGS84 경위도를 구합니다.
    static func tmToWgs84(east: Double, north: Double, params: TransverseMercatorParams) -> (lng: Double, lat: Double) {
        // 기준 타원체의 반경과 이심률 상수를 꺼냅니다.
        let ell = params.ellipsoid
        let a = ell.a
        let e2 = ell.e2
        let ep2 = ell.ep2
        let e1 = (1.0 - sqrt(1.0 - e2)) / (1.0 + sqrt(1.0 - e2))

        // 도(Degree)와 라디안(Radian) 단위 변환 비율 및 투영 원점을 라디안으로 계산합니다.
        let deg2rad = Double.pi / 180.0
        let rad2deg = 180.0 / Double.pi
        let lat0 = params.lat0Deg * deg2rad
        let lon0 = params.lon0Deg * deg2rad

        // 원점에서의 자오선 호장(m0)과 현재 좌표까지의 자오선 호장(m), 구심 위도(mu)를 구합니다.
        let m0 = meridionalArc(lat: lat0, a: a, e2: e2)
        let m = m0 + (north - params.y0) / params.k0
        let mu = m / (a * (1.0 - e2 / 4.0 - 3.0 * e2 * e2 / 64.0 - 5.0 * e2 * e2 * e2 / 256.0))

        // 급수 전개를 통해 풋포인트 위도(phi1)를 계산합니다.
        let phi1 = mu
            + (3.0 * e1 / 2.0 - 27.0 * pow(e1, 3) / 32.0) * sin(2.0 * mu)
            + (21.0 * e1 * e1 / 16.0 - 55.0 * pow(e1, 4) / 32.0) * sin(4.0 * mu)
            + (151.0 * pow(e1, 3) / 96.0) * sin(6.0 * mu)
            + (1097.0 * pow(e1, 4) / 512.0) * sin(8.0 * mu)

        // 역투영 공식에 필요한 삼각함수 값과 곡률 반경, 정규화된 동서 거리(d)를 구합니다.
        let sinPhi1 = sin(phi1)
        let cosPhi1 = cos(phi1)
        let tanPhi1 = tan(phi1)

        let c1 = ep2 * cosPhi1 * cosPhi1
        let t1 = tanPhi1 * tanPhi1
        let n1 = a / sqrt(1.0 - e2 * sinPhi1 * sinPhi1)
        let r1 = a * (1.0 - e2) / pow(1.0 - e2 * sinPhi1 * sinPhi1, 1.5)
        let d = (east - params.x0) / (n1 * params.k0)

        let d2 = d * d
        let d3 = d2 * d
        let d4 = d3 * d
        let d5 = d4 * d
        let d6 = d5 * d

        // 기준 타원체(Bessel 1841) 상의 위도(latSrc)와 경도(lonSrc)를 역투영으로 계산합니다.
        let latSrc = phi1 - (n1 * tanPhi1 / r1) * (
            d2 / 2.0
            - (5.0 + 3.0 * t1 + 10.0 * c1 - 4.0 * c1 * c1 - 9.0 * ep2) * d4 / 24.0
            + (61.0 + 90.0 * t1 + 298.0 * c1 + 45.0 * t1 * t1 - 252.0 * ep2 - 3.0 * c1 * c1) * d6 / 720.0
        )

        let lonSrc = lon0 + (
            d
            - (1.0 + 2.0 * t1 + c1) * d3 / 6.0
            + (5.0 - 2.0 * c1 + 28.0 * t1 - 3.0 * c1 * c1 + 8.0 * ep2 + 24.0 * t1 * t1) * d5 / 120.0
        ) / cosPhi1

        // 데이텀 평행 이동 오프셋이 모두 0이면 타원체 보정 없이 바로 도(degree) 단위로 반환합니다.
        if params.dx == 0.0 && params.dy == 0.0 && params.dz == 0.0 {
            return (lonSrc * rad2deg, latSrc * rad2deg)
        }

        // ECEF 3차원 직교좌표 평행 이동(+towgs84=dx,dy,dz)으로 Bessel 타원체를 WGS84로 변환합니다.
        let sinLat = sin(latSrc)
        let cosLat = cos(latSrc)
        let v = a / sqrt(1.0 - e2 * sinLat * sinLat)
        let xEcef = v * cosLat * cos(lonSrc) + params.dx
        let yEcef = v * cosLat * sin(lonSrc) + params.dy
        let zEcef = (v * (1.0 - e2)) * sinLat + params.dz

        // 보정된 ECEF 좌표를 다시 WGS84 타원체 기준의 위도·경도로 변환합니다.
        let wgs = Ellipsoid.wgs84
        let p = hypot(xEcef, yEcef)
        let theta = atan2(zEcef * wgs.a, p * wgs.b)
        let sinT = sin(theta)
        let cosT = cos(theta)
        let latWgs = atan2(
            zEcef + wgs.ep2 * wgs.b * sinT * sinT * sinT,
            p - wgs.e2 * wgs.a * cosT * cosT * cosT
        )
        let lonWgs = atan2(yEcef, xEcef)

        return (lonWgs * rad2deg, latWgs * rad2deg)
    }

    // 적도부터 특정 위도(lat)까지의 자오선 호 길이(미터)를 계산합니다.
    private static func meridionalArc(lat: Double, a: Double, e2: Double) -> Double {
        let e4 = e2 * e2
        let e6 = e4 * e2
        return a * (
            (1.0 - e2 / 4.0 - 3.0 * e4 / 64.0 - 5.0 * e6 / 256.0) * lat
            - (3.0 * e2 / 8.0 + 3.0 * e4 / 32.0 + 45.0 * e6 / 1024.0) * sin(2.0 * lat)
            + (15.0 * e4 / 256.0 + 45.0 * e6 / 1024.0) * sin(4.0 * lat)
            - (35.0 * e6 / 3072.0) * sin(6.0 * lat)
        )
    }
}

// 두 WGS84 좌표 간의 대원 거리(미터)를 Haversine 공식으로 계산합니다.
nonisolated func haversineMeters(lat1: Double, lng1: Double, lat2: Double, lng2: Double) -> Double {
    // 지구의 평균 반지름(미터)과 라디안 변환 비율입니다.
    let r = 6_371_000.0
    let deg2rad = Double.pi / 180.0
    // 두 지점 간 위도·경도 차이를 라디안으로 구합니다.
    let dLat = (lat2 - lat1) * deg2rad
    let dLng = (lng2 - lng1) * deg2rad
    let sinLat = sin(dLat / 2.0)
    let sinLng = sin(dLng / 2.0)
    // 구면 삼각법 기반 중심각의 절반 사인 제곱값을 계산해 미터 거리로 환산합니다.
    let a = sinLat * sinLat + cos(lat1 * deg2rad) * cos(lat2 * deg2rad) * sinLng * sinLng
    return 2.0 * r * asin(min(1.0, max(0.0, sqrt(a))))
}

// 경유 정류소/경로 좌표열을 순차 합산해 전체 노선 길이(km)를 계산합니다.
nonisolated func calculatePathLengthKm(_ coordinates: [(lat: Double, lng: Double)]) -> Double? {
    // 지구 좌표 유효 범위 내이며 (0, 0)이 아닌 정상 좌표만 걸러냅니다.
    let valid = coordinates.filter { coord in
        coord.lat >= -90.0 && coord.lat <= 90.0 &&
        coord.lng >= -180.0 && coord.lng <= 180.0 &&
        coord.lat != 0.0 && coord.lng != 0.0
    }
    // 거리를 계산하려면 최소 2개 이상의 점이 필요합니다.
    guard valid.count >= 2 else { return nil }
    // 인접한 두 점 사이의 직선 거리를 순서대로 모두 더합니다.
    var totalMeters = 0.0
    for idx in 0..<(valid.count - 1) {
        totalMeters += haversineMeters(
            lat1: valid[idx].lat,
            lng1: valid[idx].lng,
            lat2: valid[idx + 1].lat,
            lng2: valid[idx + 1].lng
        )
    }
    // 미터를 킬로미터(km) 단위로 나누어 양수일 때만 반환합니다.
    let km = totalMeters / 1000.0
    return km > 0.0 ? km : nil
}
