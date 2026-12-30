import Foundation

struct ProbeFix {
  let point: Waypoint
  let time: Double  // milliseconds since epoch, as in Session
  let accuracy: Double
  let speed: Double
  let course: Double
  let simulated: Bool?
}

struct ProbeSummary {
  let started: Double
  let target: Waypoint
  private var baseline: Waypoint?
  private var lastTime = 0.0
  private var phases: [String: Phase] = [:]

  init(started: Double, target: Waypoint) {
    self.started = started
    self.target = target
  }

  private struct Phase {
    let first: Waypoint
    var latest: ProbeFix
    var count = 0
    var yes = 0
    var no = 0
    var maxShift = 0.0
    var nearest = Double.infinity
    var farthest = 0.0
  }

  mutating func receive(_ fix: ProbeFix, now: Double, status: [String: String]) {
    guard fix.time > lastTime, fix.time >= started, (0...10000).contains(now - fix.time),
          fix.accuracy.isFinite, fix.accuracy >= 0 else { return }
    let sent = Double(status["sentAt"] ?? "") ?? 0
    let cleared = Double(status["clearedAt"] ?? "") ?? 0
    let key: String
    switch status["state"] {
    case "active":
      guard sent >= started, fix.time >= sent else { return }
      key = "during"
    case "ready", "disconnected":
      if cleared >= started {
        guard fix.time >= cleared else { return }
        key = "after"
      } else {
        guard sent < started else { return }
        key = "before"
        baseline = fix.point
      }
    default: return
    }
    lastTime = fix.time
    var phase = phases[key] ?? Phase(first: fix.point, latest: fix)
    phase.latest = fix
    phase.count += 1
    if fix.simulated == true { phase.yes += 1 }
    if fix.simulated == false { phase.no += 1 }
    let distance = target.distance(to: fix.point)
    phase.nearest = min(phase.nearest, distance)
    phase.farthest = max(phase.farthest, distance)
    phase.maxShift = max(phase.maxShift, phase.first.distance(to: fix.point))
    phases[key] = phase
  }

  // Only derived metrics cross the bridge. Never return a measured coordinate.
  func report() -> [String: [String: String]] {
    phases.mapValues { phase in
      let fix = phase.latest
      var result = [
        "time": String(fix.time), "accuracy": String(fix.accuracy),
        "count": String(phase.count), "yes": String(phase.yes), "no": String(phase.no),
        "unknown": String(phase.count - phase.yes - phase.no),
        "source": fix.simulated.map { $0 ? "true" : "false" } ?? "不明",
        "shift": String(phase.maxShift),
        "target": String(fix.point.distance(to: target)),
        "min": String(phase.nearest), "max": String(phase.farthest)
      ]
      if let baseline { result["baseline"] = String(fix.point.distance(to: baseline)) }
      if fix.speed >= 0 && fix.speed.isFinite { result["speed"] = String(fix.speed) }
      if (0..<360).contains(fix.course) { result["course"] = String(fix.course) }
      return result
    }
  }
}
