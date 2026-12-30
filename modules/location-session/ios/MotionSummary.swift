import Foundation

// Count deliveries, not inferred steps in the background. A pedometer may
// deliver a single cumulative value after the app returns to the foreground.
struct MotionCount {
  private(set) var total = 0
  private(set) var background = 0
  private(set) var last: Double?
  private(set) var lastBackground: Double?

  mutating func add(at seconds: Double, background: Bool) {
    total += 1
    last = seconds
    if background {
      self.background += 1
      lastBackground = seconds
    }
  }

  func fields(_ prefix: String) -> [String: String] {
    var data = [prefix: String(total), prefix + "BG": String(background)]
    if let last { data[prefix + "At"] = String(Int(last)) }
    if let lastBackground { data[prefix + "BGAt"] = String(Int(lastBackground)) }
    return data
  }
}

struct MotionSummary {
  private var walk = MotionCount()
  private var compass = MotionCount()
  private var attitude = MotionCount()
  private var steps: Int?
  private var meters: Double?
  private var heading: Double?
  private var accuracy: Double?
  private var previousYaw: Double?
  private var previousTime: Double?
  private var rotation = 0.0
  private var anchor = 0.0
  private var turns = 0
  private var peak = 0.0
  private var gaps = 0

  mutating func pedometer(_ steps: Int, distance: Double?, at seconds: Double, background: Bool) {
    guard steps >= 0 else { return }
    walk.add(at: seconds, background: background)
    self.steps = steps
    meters = distance.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
  }

  mutating func magnetic(_ degrees: Double, accuracy: Double, at seconds: Double, background: Bool) {
    guard (0..<360).contains(degrees), accuracy.isFinite, accuracy >= 0 else { return }
    compass.add(at: seconds, background: background)
    heading = degrees
    self.accuracy = accuracy
  }

  // Core Motion yaw increases counterclockwise. Do not join angles across gaps.
  mutating func device(yaw: Double, acceleration: Double, time: Double, at seconds: Double, background: Bool) {
    guard yaw.isFinite, time.isFinite, acceleration.isFinite, acceleration >= 0 else { return }
    if let previousTime, time <= previousTime { return }
    attitude.add(at: seconds, background: background)
    peak = max(peak, acceleration)
    if let previousYaw, let previousTime {
      if time - previousTime > 1 {
        gaps += 1
        anchor = rotation
      } else {
        let delta = previousYaw - yaw
        rotation += atan2(sin(delta), cos(delta)) * 180 / .pi
        if abs(rotation - anchor) >= 60 {
          turns += 1
          anchor = rotation
        }
      }
    }
    previousTime = time
    previousYaw = yaw
  }

  func report() -> [String: String] {
    var data = walk.fields("walk")
    data.merge(compass.fields("compass")) { _, new in new }
    data.merge(attitude.fields("motion")) { _, new in new }
    if let steps { data["steps"] = String(steps) }
    if let meters { data["meters"] = String(meters) }
    if let heading, let accuracy {
      data["heading"] = String(heading)
      data["accuracy"] = String(accuracy)
    }
    if previousYaw != nil {
      data["rotation"] = String(rotation)
      data["turns"] = String(turns)
      data["peak"] = String(peak)
      data["gaps"] = String(gaps)
    }
    return data
  }
}
