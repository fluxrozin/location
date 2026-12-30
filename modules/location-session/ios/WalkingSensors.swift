import CoreLocation
import CoreMotion
import UIKit

// Own the iOS managers on the main thread. Only measurements, never callbacks
// from a retired segment, may drive the current walk.
final class WalkingSensors: NSObject, CLLocationManagerDelegate {
  private let pedometer = CMPedometer()
  private let motion = CMMotionManager()
  private let compass = CLLocationManager()
  private let emit: (WalkEvent) -> Void
  private let start = Date()

  init(emit: @escaping (WalkEvent) -> Void) { self.emit = emit; super.init() }

  static func prepare(_ reply: @escaping (String) -> Void) {
    guard CMPedometer.isStepCountingAvailable(), CMPedometer.isDistanceAvailable(),
          CLLocationManager.headingAvailable(), CMMotionManager().isDeviceMotionAvailable else {
      reply("歩数・距離・方位・端末姿勢に対応した端末が必要です")
      return
    }
    func finish() {
      reply(CMPedometer.authorizationStatus() == .authorized ? "" :
        "設定でLocationのモーションとフィットネスを許可してください")
    }
    guard CMPedometer.authorizationStatus() == .notDetermined else { finish(); return }
    let request = CMPedometer()
    let end = Date()
    request.queryPedometerData(from: end.addingTimeInterval(-1), to: end) { [request] _, _ in
      DispatchQueue.main.async { _ = request; finish() }
    }
  }

  func begin() {
    compass.delegate = self
    compass.headingOrientation = .portrait
    compass.headingFilter = kCLHeadingFilterNone
    compass.startUpdatingHeading()
    motion.deviceMotionUpdateInterval = 0.1
    motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] data, error in
      guard error == nil, let data else { self?.emit(.failure("端末姿勢の取得に失敗しました")); return }
      let age = ProcessInfo.processInfo.systemUptime - data.timestamp
      guard (-0.5...1).contains(age) else { return }
      self?.emit(.yaw(radians: data.attitude.yaw, at: Date().timeIntervalSince1970 - age))
    }
    pedometer.startUpdates(from: start) { [weak self] data, error in
      guard error == nil, let data else { self?.emit(.failure("歩数の取得に失敗しました。権限を確認してください")); return }
      self?.emit(.steps(count: data.numberOfSteps.intValue, meters: data.distance?.doubleValue,
                        at: data.endDate.timeIntervalSince1970))
    }
  }

  func stop() {
    pedometer.stopUpdates()
    compass.stopUpdatingHeading()
    compass.delegate = nil
    motion.stopDeviceMotionUpdates()
  }

  func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
    guard newHeading.timestamp >= start else { return }
    emit(.compass(degrees: newHeading.magneticHeading, accuracy: newHeading.headingAccuracy,
                  at: newHeading.timestamp.timeIntervalSince1970))
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    emit(.failure("方位の取得に失敗しました"))
  }
}

// Explicit, foreground-only origin selection. Do not keep an active GPS feed.
final class WalkOrigin: NSObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var reply: (([String: Double]) -> Void)?
  private var requested: Date?

  func request(_ completion: @escaping ([String: Double]) -> Void) {
    cancel()
    reply = completion
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyBest
    if manager.authorizationStatus == .notDetermined {
      manager.requestWhenInUseAuthorization()
    } else {
      locationManagerDidChangeAuthorization(manager)
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    guard reply != nil else { return }
    switch manager.authorizationStatus {
    case .notDetermined: break
    case .authorizedWhenInUse, .authorizedAlways:
      guard requested == nil else { return }
      let start = Date()
      requested = start
      manager.startUpdatingLocation()
      DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
        if self?.requested == start { self?.cancel() }
      }
    default: cancel()
    }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let requested, let fix = locations.last, fix.timestamp >= requested,
          (0...50).contains(fix.horizontalAccuracy), fix.sourceInformation?.isSimulatedBySoftware == false,
          CLLocationCoordinate2DIsValid(fix.coordinate) else { return }
    finish(["latitude": fix.coordinate.latitude, "longitude": fix.coordinate.longitude])
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    if (error as? CLError)?.code != .locationUnknown { cancel() }
  }

  func cancel() { finish([:]) }

  private func finish(_ result: [String: Double]) {
    manager.stopUpdatingLocation()
    manager.delegate = nil
    requested = nil
    let completion = reply
    reply = nil
    completion?(result)
  }
}
