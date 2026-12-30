import Foundation

enum WalkEvent {
  case compass(degrees: Double, accuracy: Double, at: Double)
  case yaw(radians: Double, at: Double)
  case steps(count: Int, meters: Double?, at: Double)
  case failure(String)
}

// Angles are clockwise from magnetic north. Follow short turns with gyro
// deltas and gently correct drift along the shortest arc to magnetic north.
struct WalkBearing {
  private var angle: Double?
  private var compassTime: Double?
  private var yaw: Double?
  private var yawTime: Double?
  private(set) var gap = false
  private(set) var accuracy: Double?

  private func arc(_ delta: Double) -> Double { atan2(sin(delta), cos(delta)) }

  mutating func compass(_ degrees: Double, accuracy: Double, at time: Double) {
    guard (0..<360).contains(degrees), (0...30).contains(accuracy),
          time > (compassTime ?? -.infinity) else { return }
    let reading = degrees * .pi / 180
    if let angle, let last = compassTime, time - last < 3 {
      let error = arc(reading - angle)
      if abs(error) > .pi / 3 { return }
      self.angle = arc(angle + error * min(0.25, (time - last) * 1.5))
    } else {
      angle = reading
    }
    self.accuracy = accuracy
    compassTime = time
  }

  mutating func turn(_ radians: Double, at time: Double) {
    guard radians.isFinite, time > (yawTime ?? -.infinity) else { return }
    if let angle, let previous = yaw, let last = yawTime {
      if time - last > 1 {
        gap = true
        self.angle = nil
        compassTime = nil
      } else {
        let delta = arc(previous - radians)
        if abs(delta) <= .pi / 2 { self.angle = arc(angle + delta) }
      }
    }
    yaw = radians
    yawTime = time
  }

  mutating func consumeGap() -> Bool {
    defer { gap = false }
    return gap
  }

  func direction(at time: Double) -> Double? {
    guard let compassTime, let yawTime, (-0.5...3).contains(time - compassTime),
          (-0.5...1).contains(time - yawTime) else { return nil }
    return angle
  }
}

// A new segment begins on each resume. The pedometer delivers cumulative
// distance since that start, so consume each increment at most once.
struct WalkSegment {
  var bearing = WalkBearing()
  private var previousMeters = 0.0
  private var previousTime: Double
  private(set) var steps = 0
  private(set) var note = "端末を水平にして方位を待っています"

  init(started: Double) { previousTime = started }

  mutating func advance(count: Int, meters: Double?, at time: Double, now: Double,
                        from point: Waypoint) -> (Waypoint, Double)? {
    guard time > previousTime, count >= steps, time <= now + 0.5 else { return nil }
    let added = count - steps
    let interval = time - previousTime
    let increment = meters.map { $0 - previousMeters }
    previousTime = time
    steps = count
    guard let meters, meters.isFinite, meters >= 0, let increment else {
      previousMeters = .nan
      note = "推定距離を取得できません"
      return nil
    }
    previousMeters = meters
    if bearing.consumeGap() { note = "姿勢の更新が途切れた区間を除外しました"; return nil }
    guard added > 0, increment > 0 else { note = "新しい歩行を待っています"; return nil }
    guard now - time <= 3, increment <= 12, increment <= Double(added) * 1.8,
          increment <= max(3, interval * 3.5) else {
      note = "遅延または過大な距離を除外しました"
      return nil
    }
    guard let angle = bearing.direction(at: now) else {
      note = "方位が不安定なため移動を見送りました"
      return nil
    }
    note = "歩行を反映しました"
    return (point.offset(meters: increment, bearing: angle), increment)
  }
}

// Only the session's serial queue can send points or change the segment token.
final class Walking {
  private let session: Session
  private let sampling: (UUID?) -> Void
  private var token: UUID?
  private var position: Waypoint?
  private var segment: WalkSegment?
  private var previousSteps = 0
  private var distance = 0.0
  private var pausedReason = ""
  var engaged: Bool { position != nil }

  init(session: Session, sampling: @escaping (UUID?) -> Void) {
    self.session = session
    self.sampling = sampling
  }

  func start(_ raw: [String: Double]) -> Bool {
    guard !engaged, !session.inBackground, session.status["state"] == "ready",
          let point = Waypoint(raw), session.set(point.values) else { return false }
    position = point
    distance = 0
    previousSteps = 0
    resume()
    return true
  }

  func resume() {
    guard engaged, token == nil, !session.inBackground, session.status["state"] == "active" else { return }
    let id = UUID()
    token = id
    segment = WalkSegment(started: Date().timeIntervalSince1970)
    sampling(id)
  }

  func pause(_ reason: String = "一時停止中") {
    guard token != nil else { return }
    previousSteps += segment?.steps ?? 0
    token = nil
    segment = nil
    pausedReason = reason
    sampling(nil)
  }

  func stop() {
    pause()
    position = nil
  }

  func receive(_ event: WalkEvent, id: UUID, allowBackground: Bool, now: Double = Date().timeIntervalSince1970) {
    guard token == id, let position else { return }
    guard session.status["state"] == "active" else { stop(); return }
    if session.inBackground && !allowBackground { pause("背景で位置維持が終了しました"); return }
    switch event {
    case let .compass(degrees, accuracy, time):
      segment?.bearing.compass(degrees, accuracy: accuracy, at: time)
    case let .yaw(radians, time):
      segment?.bearing.turn(radians, at: time)
    case let .steps(count, meters, time):
      guard let (next, increment) = segment?.advance(count: count, meters: meters, at: time,
                                                    now: now, from: position) else { return }
      guard session.move(to: next, arrived: false) else { stop(); return }
      self.position = next
      distance += increment
    case .failure(let reason): pause(reason)
    }
  }

  func report(now: Double = Date().timeIntervalSince1970) -> [String: String] {
    guard let position else { return [:] }
    var data = ["walking": token == nil ? "paused" : "playing",
                "walkSteps": String(previousSteps + (segment?.steps ?? 0)),
                "walkMeters": String(distance), "walkNote": segment?.note ?? pausedReason,
                "moveLat": String(position.latitude), "moveLon": String(position.longitude)]
    if let bearing = segment?.bearing, let angle = bearing.direction(at: now) {
      data["walkHeading"] = String((angle * 180 / .pi + 360).truncatingRemainder(dividingBy: 360))
      if let accuracy = bearing.accuracy { data["walkAccuracy"] = String(accuracy) }
      if segment?.steps == 0 { data["walkNote"] = "方位取得済み・歩行待ち" }
    }
    return data
  }
}
