import Foundation

enum Failure: Error { case offline }

final class Stub: DeviceTransport {
  var offline = true
  var lastRoute: ConnectionRoute?
  var reply = DVTResponse.replied
  var probes = 0
  func probe() -> DVTResponse { probes += 1; return reply }
  var routeValid = true
  var vpnMissing = false
  var connections = 0
  var attempts = 0
  var failures = 0
  func verifyRoute(_ route: ConnectionRoute) throws -> Bool {
    if vpnMissing { throw SessionIssue("VPN経路なし") }
    return routeValid
  }
  func connect(route: ConnectionRoute) throws {
    connections += 1
    lastRoute = route
    if offline { throw Failure.offline }
  }
  var sent: [[Double]] = []
  var clears = 0
  func send(latitude: Double, longitude: Double) throws {
    if offline { throw SessionIssue("送信失敗") }
    sent.append([latitude, longitude])
  }
  func clear() throws {
    attempts += 1
    if offline { throw Failure.offline }
    if failures > 0 { failures -= 1; throw SessionIssue("位置解除・時間切れ") }
    clears += 1
  }
  func close() {}
}

let stub = Stub()
let session = Session(transport: stub)
let diagnostic = Session()
diagnostic.diagnose { "TCP成功" }
precondition(diagnostic.status["state"] == "disconnected")
precondition(diagnostic.status["message"] == "TCP成功")
diagnostic.diagnose { "検出失敗" }
precondition(diagnostic.status["message"] == "検出失敗")
session.pairing { throw SessionIssue("登録失敗") }
precondition(session.status["message"] == "登録失敗")
session.connect()
precondition(session.status["state"] == "disconnected")
stub.offline = false
session.connect()
session.diagnose { preconditionFailure("既存接続は診断しない") }
session.pairing { preconditionFailure("接続中は変更しない") }
session.set(["latitude": 91, "longitude": 0])
precondition(session.status["state"] == "ready")
session.set(["latitude": 0, "longitude": -180])
precondition(session.status["state"] == "active")
session.disconnect()
precondition(session.status["state"] == "unknown")
session.connect()
stub.offline = true
session.clear()
precondition(session.status["state"] == "unknown")
stub.offline = false
session.connect()
session.clear()
precondition(session.status["state"] == "ready")

precondition(SessionIssue.stageName(1).contains("検証前"))
precondition(SessionIssue.stageName(2) == "ペアリング検証")
precondition(SessionIssue.stageName(3).contains("認証成功後"))
precondition(SessionIssue.detail(1, 0) == "ソケット通信エラー")
precondition(SessionIssue.detail(1, 1).contains("受信完了前"))
precondition(SessionIssue.detail(1, 2) == "接続リセット")
precondition(SessionIssue.detail(1, 3) == "送信先が切断済み")
precondition(SessionIssue.detail(109, 0) == "時間切れ")
precondition(SessionIssue.detail(103, 1) != SessionIssue.detail(1, 1))

let comparison = Session(transport: stub)
precondition(comparison.route.hosts == ["127.0.0.1", "::1"])
comparison.diagnose { "直接成功" }
comparison.selectRoute("example.com")
precondition(comparison.route == .direct)
comparison.selectRoute("vpn")
precondition(comparison.route.hosts == ["10.7.0.1"])
comparison.connect()
precondition(stub.lastRoute == .vpn)
comparison.selectRoute("direct")
precondition(comparison.route == .vpn)
comparison.disconnect()
precondition(comparison.status["directResult"] == "診断　直接成功")
precondition(comparison.status["vpnResult"] == "DVT接続成功")
comparison.resetResults()
precondition(comparison.status["directResult"] == nil && comparison.status["vpnResult"] == nil)

let suite = UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
let phone = Stub()
phone.offline = false
let real = Session(transport: phone, defaults: defaults)
real.selectRoute("vpn")
real.connect()
real.set(["latitude": .nan, "longitude": 0])
real.set(["latitude": 0, "longitude": .infinity])
precondition(phone.sent.isEmpty)
real.set(["latitude": 35.681236, "longitude": 139.767125])
real.background()
precondition(real.status["state"] == "active" && phone.sent.count == 1)
real.set(["latitude": 34.702485, "longitude": 135.495951])
precondition(phone.sent.last == [34.702485, 135.495951])
real.disconnect()
let restored = Session(transport: phone, defaults: defaults)
precondition(restored.status["state"] == "unknown" && restored.route == .vpn)
restored.set(["latitude": 0, "longitude": 0])
phone.offline = true
restored.clear()
precondition(restored.status["state"] == "unknown" && phone.clears == 0)
phone.offline = false
restored.clear()
precondition(restored.status["state"] == "ready" && phone.clears == 1)
precondition(phone.sent.count == 2 && phone.lastRoute == .vpn)
precondition(Session(transport: phone, defaults: defaults).status["state"] == "disconnected")
phone.offline = true
restored.set(["latitude": 0, "longitude": 0])
precondition(restored.status["state"] == "unknown")
precondition(restored.status["message"]!.contains("送信失敗"))
phone.offline = false
restored.clear()
restored.background()
precondition(restored.status["state"] == "disconnected")

let stale = Stub()
stale.offline = false
let recovery = Session(transport: stale, defaults: defaults)
recovery.selectRoute("vpn")
recovery.connect()
recovery.set(["latitude": 0, "longitude": 0])
recovery.background()
recovery.resume()
precondition(recovery.status["state"] == "active" && stale.attempts == 0)
stale.vpnMissing = true
recovery.clear()
precondition(recovery.status["state"] == "unknown" && stale.attempts == 0)
precondition(recovery.status["message"]!.contains("VPN経路なし"))
recovery.diagnose { "TCP診断" }
precondition(recovery.status["message"]!.contains("TCP診断"))
precondition(Session(transport: stale, defaults: defaults).status["state"] == "unknown")
stale.vpnMissing = false
recovery.clear()
precondition(stale.connections == 2 && stale.clears == 1)
recovery.set(["latitude": 0, "longitude": 0])
stale.routeValid = false
recovery.clear()
precondition(stale.connections == 3 && stale.attempts == 2)
stale.routeValid = true
stale.failures = 1
recovery.clear()
precondition(stale.connections == 4 && stale.attempts == 4 && stale.clears == 3)
stale.failures = 2
recovery.clear()
precondition(stale.connections == 5 && stale.attempts == 6)
precondition(recovery.status["state"] == "unknown" && recovery.status["message"]!.contains("時間切れ"))
recovery.clear()
recovery.set(["latitude": 0, "longitude": 0])
stale.routeValid = false
recovery.resume()
precondition(recovery.status["state"] == "unknown" && stale.sent.count == 3)

let monitored = Stub()
monitored.offline = false
let check = Session(transport: monitored, defaults: defaults)
check.checkDVT()
precondition(monitored.probes == 0)
check.connect()
check.set(["latitude": 1, "longitude": 2])
let sentAt = check.status["sentAt"]
precondition(sentAt != nil)
check.background(at: Date(timeIntervalSince1970: 50))
check.foreground(at: Date(timeIntervalSince1970: 350))
check.resume()
precondition(check.status["backgroundAt"] == "50000" && check.status["foregroundAt"] == "350000")
precondition(check.status["health"] == "replied" && check.status["replyAt"] != nil)
monitored.reply = .inconclusive
check.checkDVT()
precondition(check.status["state"] == "active" && check.status["health"] == "inconclusive")
monitored.reply = .closed
check.checkDVT()
precondition(check.status["state"] == "unknown" && check.status["lostAt"] != nil)
precondition(monitored.sent.count == 1 && monitored.clears == 0 && monitored.probes == 3)
let afterRestart = Session(transport: monitored, defaults: defaults)
precondition(afterRestart.status["sentAt"] == sentAt)
afterRestart.resetTimeline()
precondition(afterRestart.status["state"] == "unknown" && afterRestart.status["sentAt"] == nil)
afterRestart.clear()
precondition(afterRestart.status["clearedAt"] != nil && monitored.clears == 1)

var complete = TrialSamples()
var interrupted = TrialSamples()
var missing = TrialSamples()
for index in 0...20 {
  complete.add(elapsed: index * 15, background: index > 0, replied: true)
  interrupted.add(elapsed: index == 3 ? 90 : index * 15, background: true, replied: true)
  missing.add(elapsed: index * 15, background: true, replied: index != 19)
}
precondition(complete.complete && complete.summary.contains("背景で20回"))
precondition(!interrupted.complete && !missing.complete)
afterRestart.background()
precondition(afterRestart.inBackground)
afterRestart.foreground(at: Date())
precondition(!afterRestart.inBackground)
afterRestart.saveTrial(complete.summary)
precondition(Session(transport: monitored, defaults: defaults).lastTrial == complete.summary)
afterRestart.resetTimeline()
precondition(afterRestart.lastTrial.isEmpty)

precondition(TrialLength(rawValue: 10) == nil)
precondition(TrialLength.short.count == 21 && TrialLength.long.count == 121)
var longTrial = TrialSamples(length: .long)
for index in 0...119 {
  longTrial.add(elapsed: index * 15, background: index > 0, replied: true)
  precondition(!longTrial.complete)
}
longTrial.add(elapsed: 1800, background: true, replied: true)
precondition(longTrial.complete && longTrial.summary.contains("121/121"))
var lateTrial = TrialSamples(length: .long)
for index in 0...120 {
  lateTrial.add(elapsed: index * 15 + (index == 60 ? 10 : 0), background: true, replied: true)
}
precondition(!lateTrial.complete)

let returnTest = Session(transport: monitored, defaults: defaults)
returnTest.confirmReturn()
precondition(returnTest.status["confirmedAt"] == nil)
returnTest.connect()
returnTest.set(["latitude": 0, "longitude": 0])
returnTest.clear()
precondition(returnTest.status["clearStartedAt"] != nil && returnTest.status["clearedAt"] != nil)
returnTest.background()
let confirmation = Session(transport: monitored, defaults: defaults)
confirmation.confirmReturn(at: Date(timeIntervalSince1970: 1))
precondition(confirmation.status["confirmedAt"] == nil)
confirmation.confirmReturn()
let firstConfirmation = confirmation.status["confirmedAt"]
precondition(firstConfirmation != nil)
confirmation.confirmReturn(at: Date().addingTimeInterval(30))
precondition(confirmation.status["confirmedAt"] == firstConfirmation)
confirmation.connect()
confirmation.set(["latitude": 1, "longitude": 1])
precondition(confirmation.status["confirmedAt"] == nil && confirmation.status["clearedAt"] == nil)

for length in [TrialLength.short, .long, .hour, .threeHours] {
  var measurements = TrialSamples(length: length)
  for i in 0..<length.count {
    measurements.add(elapsed: i * 15, background: i > 0, replied: true)
  }
  precondition(measurements.complete)
  precondition(length.remaining(length.seconds + 1) == 0)
  precondition(length.remaining(-1) == length.seconds)
}
precondition(TrialLength.hour.count == 241 && TrialLength.threeHours.count == 721)
precondition(TrialLength.threeHours.countdown(1) == "02:59:59")
precondition(TrialLength.short.countdown(301) == "00:00:00")
let timedPhone = Stub()
timedPhone.offline = false
let timed = Session(transport: timedPhone)
timed.connect()
precondition(!timed.clearAtDeadline())
precondition(timed.set(["latitude": 0, "longitude": 0]))
timed.background()
precondition(timed.clearAtDeadline() && !timed.clearAtDeadline())
precondition(timedPhone.clears == 1 && timedPhone.sent.count == 1)
precondition(timed.status["clearedAt"] != nil && timed.status["state"] == "ready")
timed.foreground(at: Date())
timed.set(["latitude": 1, "longitude": 1])
timedPhone.routeValid = false
precondition(!timed.clearAtDeadline())
precondition(timed.status["state"] == "unknown" && timed.status["clearedAt"] == nil)
precondition(timedPhone.attempts == 1 && timedPhone.connections == 1)
timedPhone.routeValid = true
timed.clear()
precondition(timedPhone.clears == 2 && timedPhone.connections == 2)
timed.set(["latitude": 2, "longitude": 2])
timedPhone.failures = 1
precondition(!timed.clearAtDeadline() && timed.status["state"] == "unknown")
precondition(timedPhone.sent.count == 3 && timedPhone.connections == 2)

let origin = Waypoint(["latitude": 0, "longitude": 179.999])!
let east = Waypoint(["latitude": 0, "longitude": -179.999])!
var cursor = RouteCursor([origin, origin, east, east])!
cursor.advance(meters: 110)
precondition(abs(origin.distance(to: cursor.position) - 110) < 0.001 && cursor.next == 2)
cursor.advance(meters: 200)
precondition(cursor.finished && cursor.position == east && abs(cursor.traveled - 222.39) < 0.1)
precondition(RouteCursor(Array(repeating: origin, count: 5001)) == nil)
func readGPX(_ text: String) -> [Waypoint]? { GPXReader.parse(Data(text.utf8)) }
precondition(readGPX("<gpx><wpt lat='1' lon='2'/><trk><trkseg><trkpt lat='0' lon='179.999'/></trkseg></trk></gpx>") == [origin])
precondition(readGPX("<gpx><rtept lat='91' lon='2'/></gpx>") == nil)
precondition(readGPX("<!DOCTYPE gpx><gpx><wpt lat='1' lon='2'/></gpx>") == nil)
precondition(readGPX("<gpx>" + String(repeating: "<wpt lat='0' lon='0'/>", count: 5001) + "</gpx>") == nil)

let mover = Stub()
mover.offline = false
let trip = Session(transport: mover)
let movementQueue = DispatchQueue(label: "movement.tests")
movementQueue.sync {
  trip.connect()
  let motion = Movement(queue: movementQueue, session: trip) { false }
  let track = [origin.values, east.values]
  precondition(!motion.start(track, kmh: .nan))
  precondition(!motion.start([origin.values], kmh: 10))
  precondition(!motion.start([origin.values, origin.values], kmh: 10))
  precondition(motion.start(track, kmh: 10))
  precondition(!motion.start(track, kmh: 10))
  let startTime = trip.status["sentAt"]
  trip.background()
  motion.background()
  precondition(motion.report()["movement"] == "paused")
  motion.changeSpeed(36)
  motion.changeSpeed(.infinity)
  precondition(motion.report()["kmh"] == "36.0" && mover.sent.count == 1)
  trip.foreground(at: Date())
  motion.resume()
  precondition(motion.report()["movement"] == "playing")
  precondition(trip.move(to: east, arrived: true) && trip.status["sentAt"] == startTime)
  precondition(trip.clearAtDeadline())
  precondition(motion.report().isEmpty && !trip.move(to: origin, arrived: false))
  precondition(mover.sent.count == 2)
  precondition(motion.start(track, kmh: 5))
  mover.offline = true
  precondition(!trip.move(to: east, arrived: false))
  precondition(motion.report().isEmpty && trip.status["state"] == "unknown")
}

let legLength = origin.distance(to: east)
var returnTrip = RouteCursor([origin, east], mode: .roundTrip)!
precondition(returnTrip.points == [origin, east, origin])
returnTrip.advance(meters: legLength + 30)
precondition(!returnTrip.finished && abs(returnTrip.position.distance(to: east) - 30) < 0.001)
returnTrip.advance(meters: legLength)
precondition(returnTrip.finished && returnTrip.position == origin)
var circuit = RouteCursor([east, origin, origin], mode: .loop)!
precondition(circuit.points == [east, origin, origin, east])
let severalLaps = circuit.total * 50 + 5
circuit.advance(meters: severalLaps)
precondition(!circuit.finished && abs(circuit.position.distance(to: east) - 5) < 0.001)
precondition(abs(circuit.traveled - severalLaps) < 0.001)
precondition(RouteCursor([origin, origin], mode: .loop) == nil)
precondition(RouteCursor([east, origin, east], mode: .loop)?.points.count == 3)

// Synthetic fixes only. A prior session, stale cached values and delayed callbacks
// must not be mistaken for a sample from the current measurement phase.
func testProbeSummary() {
  var summary = ProbeSummary(started: 20000, target: east)
  let initial = ["state": "disconnected", "sentAt": "100", "clearedAt": "200"]
  let activeStatus = ["state": "active", "sentAt": "22000"]
  let released = ["state": "ready", "sentAt": "22000", "clearedAt": "24000"]
  func fix(_ time: Double, _ point: Waypoint, _ simulated: Bool?, accuracy: Double = 5) -> ProbeFix {
    ProbeFix(point: point, time: time, accuracy: accuracy, speed: -1, course: -1, simulated: simulated)
  }
  summary.receive(fix(19000, origin, false), now: 20000, status: initial)
  summary.receive(fix(20001, origin, false), now: 31000, status: initial)
  summary.receive(fix(20002, origin, false, accuracy: -1), now: 20010, status: initial)
  summary.receive(fix(20003, origin, false), now: 20001, status: initial)
  summary.receive(fix(20004, origin, false), now: 20005, status: ["state": "unknown"])
  precondition(summary.report().isEmpty)
  summary.receive(fix(21000, origin, false), now: 21001, status: initial)
  summary.receive(fix(21000, east, true), now: 21002, status: initial)
  summary.receive(fix(21900, origin, false), now: 22010, status: activeStatus)
  precondition(summary.report()["before"]?["count"] == "1")
  precondition(summary.report()["during"] == nil)
  summary.receive(fix(22100, east, true), now: 22200, status: activeStatus)
  summary.receive(fix(22300, east, nil), now: 22400, status: activeStatus)
  let measured = summary.report()["during"]!
  precondition(measured["yes"] == "1" && measured["unknown"] == "1" && measured["source"] == "不明")
  precondition(measured["speed"] == nil && measured["course"] == nil && measured["target"] == "0.0")
  precondition(Double(measured["baseline"]!)! > 220)
  summary.receive(fix(23000, origin, false), now: 23010, status: activeStatus)
  precondition(Double(summary.report()["during"]!["shift"]!)! > 220)
  summary.receive(fix(23999, east, true), now: 24050, status: released)
  precondition(summary.report()["after"] == nil)
  let returned = ProbeFix(point: origin, time: 25000, accuracy: 6, speed: 1.2, course: 0, simulated: false)
  summary.receive(returned, now: 25100, status: released)
  let after = summary.report()["after"]!
  precondition(after["source"] == "false" && after["baseline"] == "0.0")
  precondition(after["course"] == "0.0" && after["speed"] == "1.2")
  for metrics in summary.report().values {
    precondition(metrics["latitude"] == nil && metrics["longitude"] == nil)
  }
}
testProbeSummary()

func testMotionSummary() {
  var samples = MotionSummary()
  precondition(samples.report()["steps"] == nil && samples.report()["walkBG"] == "0")
  samples.pedometer(3, distance: nil, at: 5, background: false)
  precondition(samples.report()["meters"] == nil)
  samples.pedometer(10, distance: 7, at: 12, background: true)
  samples.pedometer(34, distance: 23, at: 40, background: false)
  var data = samples.report()
  precondition(data["steps"] == "34" && data["meters"] == "23.0")
  precondition(data["walk"] == "3" && data["walkBG"] == "1" && data["walkBGAt"] == "12")
  samples.magnetic(15, accuracy: -1, at: 10, background: false)
  precondition(samples.report()["heading"] == nil)
  samples.magnetic(0, accuracy: 6, at: 12, background: true)
  precondition(samples.report()["heading"] == "0.0" && samples.report()["compassBG"] == "1")
  func yaw(_ degrees: Double, _ time: Double) {
    samples.device(yaw: degrees * .pi / 180, acceleration: 0.25, time: time, at: time, background: true)
  }
  yaw(-179, 1)
  yaw(179, 1.1)
  precondition(abs(Double(samples.report()["rotation"]!)! - 2) < 0.001)
  yaw(90, 1.2)
  yaw(0, 1.2)
  yaw(-80, 5)
  data = samples.report()
  precondition(data["gaps"] == "1" && data["turns"] == "1")
  precondition(data["motionBG"] == "4" && data["peak"] == "0.25")
  precondition(abs(Double(data["rotation"]!)! - 91) < 0.001)
  yaw(10, 5.1)
  precondition(samples.report()["turns"] == "2")
}

func testPositionEnd() {
  let device = Stub()
  device.offline = false
  let session = Session(transport: device)
  var ended = 0
  session.onPositionEnd = { ended += 1 }
  session.connect()
  session.set(origin.values)
  session.set(east.values)
  precondition(ended == 0)
  precondition(session.clearAtDeadline() && ended == 1)
  session.set(origin.values)
  session.clear()
  precondition(ended == 2)
  session.set(east.values)
  session.disconnect()
  precondition(ended == 3)
}
testMotionSummary()
testPositionEnd()

func testStepsAndTurns() {
  var walk = WalkSegment(started: 0)
  walk.bearing.compass(359, accuracy: 5, at: 0)
  walk.bearing.compass(1, accuracy: 5, at: 0.2)
  walk.bearing.turn(0, at: 0.2)
  precondition(abs(walk.bearing.direction(at: 0.3)!) < 0.02)
  let north = walk.advance(count: 2, meters: 1.5, at: 1, now: 1, from: origin)!
  precondition(north.0.latitude > 0 && abs(origin.distance(to: north.0) - 1.5) < 0.001)
  walk.bearing.turn(-.pi / 2, at: 1.1)
  let facingEast = walk.bearing.direction(at: 1.1)!
  precondition(abs(facingEast - .pi / 2) < 0.02)
  walk.bearing.turn(.pi / 2, at: 1.2)
  precondition(walk.bearing.direction(at: 1.2) == facingEast)
  precondition(walk.advance(count: 2, meters: 1.5, at: 1.5, now: 1.5, from: north.0) == nil)
  let right = walk.advance(count: 3, meters: 2.3, at: 2, now: 2, from: north.0)!
  precondition(right.0.longitude > north.0.longitude && abs(right.1 - 0.8) < 0.001)
  precondition(walk.advance(count: 4, meters: 3, at: 2, now: 2.2, from: right.0) == nil)
  precondition(walk.advance(count: 4, meters: 120, at: 2.5, now: 2.5, from: right.0) == nil)
  precondition(walk.advance(count: 5, meters: 121, at: 3, now: 10, from: right.0) == nil)
  precondition(walk.bearing.direction(at: 10) == nil)
  walk.bearing.turn(1, at: 10)
  walk.bearing.compass(90, accuracy: 60, at: 10)
  precondition(walk.bearing.direction(at: 10) == nil)
  walk.bearing.compass(90, accuracy: 8, at: 10.1)
  precondition(walk.advance(count: 7, meters: 123, at: 10.2, now: 10.2, from: right.0) == nil)
  let fresh = walk.advance(count: 8, meters: 124, at: 10.9, now: 10.9, from: right.0)
  precondition(fresh?.1 == 1)
}

func testWalkingSession() {
  let device = Stub()
  device.offline = false
  let session = Session(transport: device)
  var id: UUID?
  let walk = Walking(session: session) { id = $0 }
  session.onPositionEnd = { [weak walk] in walk?.stop() }
  session.connect()
  precondition(walk.start(origin.values))
  let initial = id!
  let now = Date().timeIntervalSince1970 + 1
  func send(_ token: UUID, _ event: WalkEvent, background: Bool = true) {
    walk.receive(event, id: token, allowBackground: background, now: now)
  }
  func step(_ token: UUID) {
    send(token, .compass(degrees: 90, accuracy: 5, at: now))
    send(token, .yaw(radians: 0, at: now))
    send(token, .steps(count: 2, meters: 1.5, at: now))
  }
  step(initial)
  precondition(device.sent.count == 2 && walk.report()["walkSteps"] == "2")
  walk.pause()
  step(initial)
  precondition(device.sent.count == 2 && id == nil)
  walk.resume()
  let second = id!
  step(initial)
  session.background()
  step(second)
  precondition(device.sent.count == 3 && walk.report()["walkMeters"] == "3.0")
  send(second, .yaw(radians: 1, at: now), background: false)
  precondition(walk.report()["walking"] == "paused" && id == nil)
  session.foreground(at: Date())
  walk.resume()
  let third = id!
  precondition(session.clearAtDeadline())
  step(third)
  precondition(!walk.engaged && id == nil && device.sent.count == 3)
  precondition(walk.start(east.values))
  let last = id!
  device.offline = true
  step(last)
  precondition(!walk.engaged && id == nil && session.status["state"] == "unknown")
}
testStepsAndTurns()
testWalkingSession()
