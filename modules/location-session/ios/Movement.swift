import Foundation

struct Waypoint: Equatable {
  let latitude: Double
  let longitude: Double
  var values: [String: Double] { ["latitude": latitude, "longitude": longitude] }
  private static let radius = 6_371_008.8
  private static let rad = Double.pi / 180

  init?(_ values: [String: Double]) {
    guard let lat = values["latitude"], let lon = values["longitude"],
          (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
    latitude = lat
    longitude = lon
  }

  private init(_ lat: Double, _ lon: Double) { latitude = lat; longitude = lon }

  func distance(to other: Self) -> Double {
    let k = Self.rad
    let a = sin((other.latitude - latitude) * k / 2)
    let b = sin((other.longitude - longitude) * k / 2)
    let h = a * a + cos(latitude * k) * cos(other.latitude * k) * b * b
    return 2 * Self.radius * asin(sqrt(min(1, max(0, h))))
  }

  func bearing(to other: Self) -> Double {
    let k = Self.rad
    let a = latitude * k, b = other.latitude * k, d = (other.longitude - longitude) * k
    return atan2(sin(d) * cos(b), cos(a) * sin(b) - sin(a) * cos(b) * cos(d))
  }

  func offset(meters: Double, bearing: Double) -> Self {
    let k = Self.rad
    let a = latitude * k, angle = meters / Self.radius
    let x = sin(a) * cos(angle) + cos(a) * sin(angle) * cos(bearing)
    let b = asin(min(1, max(-1, x)))
    let d = atan2(sin(bearing) * sin(angle) * cos(a), cos(angle) - sin(a) * sin(b))
    let lon = (longitude + d / k + 540).truncatingRemainder(dividingBy: 360) - 180
    return Self(b / k, lon)
  }
}

struct RouteCursor {
  let points: [Waypoint]
  private(set) var position: Waypoint
  private(set) var next = 1
  private(set) var traveled = 0.0
  var finished: Bool { next >= points.count }

  init?(_ points: [Waypoint]) {
    guard (1...5000).contains(points.count), let first = points.first else { return nil }
    self.points = points
    position = first
  }

  mutating func advance(meters: Double) {
    guard meters.isFinite, meters > 0 else { return }
    var left = meters
    while !finished && left > 0 {
      let target = points[next]
      let length = position.distance(to: target)
      traveled += min(left, length)
      if length <= left {
        position = target
        left -= length
        next += 1
      } else {
        position = position.offset(meters: left, bearing: position.bearing(to: target))
        break
      }
    }
  }

  mutating func steer(east: Double, north: Double, meters: Double) {
    let distance = min(1, hypot(east, north)) * meters
    guard distance > 0, distance.isFinite, east.isFinite, north.isFinite else { return }
    position = position.offset(meters: distance, bearing: atan2(east, north))
    traveled += distance
  }
}

// Runs only on LocationSession's serial queue. No catch-up jump after suspension.
final class Movement {
  private let queue: DispatchQueue
  private let session: Session
  private var timer: DispatchSourceTimer?
  private var cursor: RouteCursor?
  private var speed = 0.0
  private var joystick = false
  private var paused = false
  private var last = 0.0
  private var vector = (east: 0.0, north: 0.0, at: 0.0)
  private var generation = 0
  private let canRunInBackground: () -> Bool
  var engaged: Bool { cursor != nil }

  init(queue: DispatchQueue, session: Session, background: @escaping () -> Bool) {
    self.queue = queue
    self.session = session
    canRunInBackground = background
  }

  func start(_ raw: [[String: Double]], kmh: Double, manual: Bool) -> Bool {
    let points = raw.compactMap { Waypoint($0) }
    guard !engaged, !session.inBackground, (0.1...300).contains(kmh),
          points.count == raw.count, let route = RouteCursor(points),
          manual ? points.count == 1 : points.contains(where: { $0 != route.position }),
          session.set(route.position.values) else { return false }
    cursor = route
    joystick = manual
    speed = kmh / 3.6
    paused = true
    resume()
    return true
  }

  func report() -> [String: String] {
    guard let route = cursor else { return [:] }
    if session.status["state"] != "active" { stop(); return [:] }
    return ["movement": paused ? "paused" : "playing", "manual": joystick ? "yes" : "no",
            "moveLat": String(route.position.latitude), "moveLon": String(route.position.longitude),
            "meters": String(Int(route.traveled)), "waypoint": String(route.next)]
  }

  func steer(east: Double, north: Double) {
    guard joystick, engaged, !paused, !session.inBackground,
          (-1...1).contains(east), (-1...1).contains(north) else { return }
    vector = (east, north, ProcessInfo.processInfo.systemUptime)
  }

  func pause() {
    generation += 1
    timer?.cancel()
    timer = nil
    vector = (0, 0, 0)
    paused = true
  }

  func background() {
    if joystick || !canRunInBackground() { pause() }
  }

  func stop() {
    pause()
    cursor = nil
  }

  func resume() {
    guard engaged, paused, !session.inBackground, session.status["state"] == "active" else { return }
    paused = false
    last = ProcessInfo.processInfo.systemUptime
    let token = generation
    let source = DispatchSource.makeTimerSource(queue: queue)
    source.schedule(deadline: .now() + .milliseconds(500), repeating: .milliseconds(500))
    source.setEventHandler { [weak self] in
      guard let self, self.generation == token else { return }
      self.tick()
    }
    timer = source
    source.resume()
  }

  private func tick() {
    guard var route = cursor, !paused, session.status["state"] == "active" else { stop(); return }
    if session.inBackground && (joystick || !canRunInBackground()) { pause(); return }
    let now = ProcessInfo.processInfo.systemUptime
    let meters = min(1, max(0, now - last)) * speed
    last = now
    if joystick {
      guard now - vector.at < 0.75, hypot(vector.east, vector.north) > 0.05 else { return }
      route.steer(east: vector.east, north: vector.north, meters: meters)
    } else {
      route.advance(meters: meters)
    }
    guard session.move(to: route.position, arrived: !joystick && route.finished) else { stop(); return }
    cursor = route
    if !joystick && route.finished { stop() }
  }
}

// GPX tracks take precedence over routes, then standalone waypoints.
final class GPXReader: NSObject, XMLParserDelegate {
  private var groups: [String: [Waypoint]] = [:]
  private var depth = 0
  private var count = 0
  private var invalid = false

  static func parse(_ data: Data) -> [Waypoint]? {
    guard data.count <= 5_000_000, let text = String(data: data, encoding: .utf8),
          !text.contains("<!DOCTYPE"), !text.contains("<!ENTITY"), !text.utf8.contains(0) else { return nil }
    let reader = GPXReader()
    let parser = XMLParser(data: data)
    parser.shouldResolveExternalEntities = false
    parser.shouldProcessNamespaces = true
    parser.delegate = reader
    guard parser.parse(), !reader.invalid else { return nil }
    return reader.groups["trkpt"] ?? reader.groups["rtept"] ?? reader.groups["wpt"]
  }

  func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
              qualifiedName: String?, attributes attrs: [String: String] = [:]) {
    depth += 1
    if depth > 64 || (depth == 1 && name != "gpx") { invalid = true; parser.abortParsing(); return }
    guard ["trkpt", "rtept", "wpt"].contains(name) else { return }
    count += 1
    guard count <= 5000, let lat = Double(attrs["lat"] ?? ""), let lon = Double(attrs["lon"] ?? ""),
          let p = Waypoint(["latitude": lat, "longitude": lon]) else {
      invalid = true
      parser.abortParsing()
      return
    }
    groups[name, default: []].append(p)
  }

  func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
    depth -= 1
  }
}
