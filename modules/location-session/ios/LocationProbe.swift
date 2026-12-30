import CoreLocation
import Foundation

// Create and drive CLLocationManager on the main thread. Match each reading
// to DVT state on the same serial queue that commits set and clear operations.
final class LocationProbe: NSObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private let queue: DispatchQueue
  private let sessionStatus: () -> [String: String]
  private var samples: ProbeSummary
  private var state = "permission"
  private var reduced = false
  private var stopped = false

  init(target: Waypoint, queue: DispatchQueue, status: @escaping () -> [String: String]) {
    samples = ProbeSummary(started: Date().timeIntervalSince1970 * 1000, target: target)
    self.queue = queue
    sessionStatus = status
    super.init()
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyBest
    manager.distanceFilter = kCLDistanceFilterNone
    if manager.authorizationStatus == .notDetermined {
      manager.requestWhenInUseAuthorization()
    } else {
      locationManagerDidChangeAuthorization(manager)
    }
  }

  func stop() {
    stopped = true
    manager.stopUpdatingLocation()
    manager.delegate = nil
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    guard !stopped else { return }
    reduced = manager.accuracyAuthorization == .reducedAccuracy
    switch manager.authorizationStatus {
    case .authorizedAlways, .authorizedWhenInUse:
      state = "running"
      manager.startUpdatingLocation()
    case .notDetermined: state = "permission"
    default:
      state = "denied"
      manager.stopUpdatingLocation()
    }
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    if (error as? CLError)?.code == .denied {
      manager.stopUpdatingLocation()
      state = "denied"
    } else {
      state = "unavailable"
    }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard !stopped, state == "running" || state == "unavailable" else { return }
    state = "running"
    let now = Date().timeIntervalSince1970 * 1000
    for location in locations {
      let c = location.coordinate
      guard let point = Waypoint(["latitude": c.latitude, "longitude": c.longitude]) else { continue }
      let fix = ProbeFix(point: point, time: location.timestamp.timeIntervalSince1970 * 1000,
                         accuracy: location.horizontalAccuracy, speed: location.speed, course: location.course,
                         simulated: location.sourceInformation?.isSimulatedBySoftware)
      queue.async { [weak self] in
        guard let self else { return }
        let status = self.sessionStatus()
        self.samples.receive(fix, now: now, status: status)
      }
    }
  }

  func read(_ deliver: @escaping ([String: [String: String]]) -> Void) {
    let info = ["state": state, "precision": reduced ? "reduced" : "full"]
    queue.async { [weak self] in
      guard let self else { deliver([:]); return }
      var report = self.samples.report()
      report["info"] = info
      deliver(report)
    }
  }
}
