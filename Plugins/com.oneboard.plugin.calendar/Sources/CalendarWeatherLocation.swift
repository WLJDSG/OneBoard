import CoreLocation
import Foundation

enum WeatherLocationError: Error { case denied, unavailable, needsConsent }

@MainActor
final class CalendarWeatherLocation: NSObject, @preconcurrency CLLocationManagerDelegate {
    private var manager: CLLocationManager?
    private var pending: CheckedContinuation<CLLocationCoordinate2D, Error>?
    private var requestID: UUID?
    private var timer: Timer?
    private var locating = false
    var revoked: (() -> Void)?

    func coordinate(allowPrompt: Bool) async throws -> CLLocationCoordinate2D {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                stop()
                let source = CLLocationManager()
                source.desiredAccuracy = kCLLocationAccuracyKilometer
                pending = continuation
                requestID = id
                manager = source
                source.delegate = self
                if source.authorizationStatus == .notDetermined {
                    guard Bundle.main.object(forInfoDictionaryKey: "NSLocationUsageDescription") != nil else {
                        finish(.failure(WeatherLocationError.unavailable))
                        return
                    }
                    guard allowPrompt else { finish(.failure(WeatherLocationError.needsConsent)); return }
                    source.requestWhenInUseAuthorization()
                } else {
                    locationManagerDidChangeAuthorization(source)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                if self?.requestID == id { self?.stop() }
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ source: CLLocationManager) {
        guard source === manager else { return }
        switch source.authorizationStatus {
        case .notDetermined: break
        case .authorizedAlways:
            guard pending != nil, !locating else { return }
            locating = true
            let timeout = Timer.scheduledTimer(withTimeInterval: 18, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.finish(.failure(WeatherLocationError.unavailable)) }
            }
            timeout.tolerance = 1
            timer = timeout
            source.requestLocation()
        default:
            source.delegate = nil
            if pending == nil { revoked?() }
            finish(.failure(WeatherLocationError.denied))
        }
    }

    func locationManager(_ source: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard source === manager, pending != nil else { return }
        guard let fix = locations.last, fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= 25000,
              abs(fix.timestamp.timeIntervalSinceNow) < 600 else {
            finish(.failure(WeatherLocationError.unavailable))
            return
        }
        finish(.success(fix.coordinate))
    }

    func locationManager(_ source: CLLocationManager, didFailWithError error: Error) {
        guard source === manager, pending != nil else { return }
        finish(.failure((error as? CLError)?.code == .denied ? WeatherLocationError.denied : .unavailable))
    }

    func stop() {
        manager?.delegate = nil
        manager?.stopUpdatingLocation()
        manager = nil
        finish(.failure(CancellationError()))
    }

    private func finish(_ result: Result<CLLocationCoordinate2D, Error>) {
        timer?.invalidate()
        timer = nil
        locating = false
        requestID = nil
        let continuation = pending
        pending = nil
        continuation?.resume(with: result)
    }
}
