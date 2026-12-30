import CoreLocation
import CoreMotion
import UIKit

// Solely a foreground-initiated observation. No session, location updates,
// persistence or network access. All mutations occur on the main queue.
final class MotionTest: NSObject, CLLocationManagerDelegate {
  private let pedometer = CMPedometer()
  private let motion = CMMotionManager()
  private let compass = CLLocationManager()
  private let start = Date()
  private let clock = ContinuousClock.now
  private var summary = MotionSummary()
  private var errors: [String: String] = [:]
  private var end: String?
  private var finalSeconds = 0
  private var timer: Timer?
  private var elapsed: Double {
    let duration = clock.duration(to: .now).components
    return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
  }
  private var background: Bool { UIApplication.shared.applicationState == .background }

  func begin() {
    timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { [weak self] _ in
      self?.stop("5分経過")
    }
    if CMPedometer.isStepCountingAvailable() {
      pedometer.startUpdates(from: start) { [weak self] data, error in
        DispatchQueue.main.async {
          guard let self, self.accepting() else { return }
          guard error == nil, let data else {
            self.errors["walkNote"] = "取得失敗・モーションとフィットネスの許可を確認"
            return
          }
          self.errors["walkNote"] = nil
          self.summary.pedometer(data.numberOfSteps.intValue, distance: data.distance?.doubleValue,
                                 at: self.elapsed, background: self.background)
        }
      }
    } else { errors["walkNote"] = "歩数計非対応" }
    if CLLocationManager.headingAvailable() {
      compass.delegate = self
      compass.headingOrientation = .portrait
      compass.headingFilter = 1
      compass.startUpdatingHeading()
    } else { errors["compassNote"] = "コンパス非対応" }
    if motion.isDeviceMotionAvailable {
      motion.deviceMotionUpdateInterval = 0.1
      motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] sample, error in
        guard let self, self.accepting() else { return }
        guard error == nil, let sample else {
          self.errors["motionNote"] = "端末姿勢を取得できません"
          return
        }
        self.errors["motionNote"] = nil
        let a = sample.userAcceleration
        self.summary.device(yaw: sample.attitude.yaw, acceleration: sqrt(a.x*a.x + a.y*a.y + a.z*a.z),
                            time: sample.timestamp, at: self.elapsed, background: self.background)
      }
    } else { errors["motionNote"] = "端末姿勢非対応" }
  }

  private func accepting() -> Bool {
    if elapsed >= 300 { stop("5分経過") }
    return end == nil
  }

  func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
    guard accepting(), newHeading.timestamp >= start else { return }
    if newHeading.headingAccuracy < 0 {
      errors["compassNote"] = "方位精度が不足しています"
      return
    }
    errors["compassNote"] = nil
    summary.magnetic(newHeading.magneticHeading, accuracy: newHeading.headingAccuracy,
                     at: elapsed, background: background)
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    if accepting() { errors["compassNote"] = "方位を取得できません" }
  }

  func stop(_ reason: String) {
    guard end == nil else { return }
    end = reason
    finalSeconds = min(300, Int(elapsed))
    timer?.invalidate()
    timer = nil
    pedometer.stopUpdates()
    compass.stopUpdatingHeading()
    compass.delegate = nil
    motion.stopDeviceMotionUpdates()
  }

  func report() -> [String: String] {
    let running = accepting()
    var data = summary.report()
    data.merge(errors) { _, new in new }
    data["state"] = end ?? "測定中"
    data["seconds"] = String(running ? Int(elapsed) : finalSeconds)
    if [.denied, .restricted].contains(CMPedometer.authorizationStatus()) {
      data["walkNote"] = "モーションとフィットネスが許可されていません"
    }
    return data
  }
}
