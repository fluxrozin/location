import ExpoModulesCore
import Foundation
import MapKit
import UIKit

public class LocationSessionModule: Module {
  private let queue = DispatchQueue(label: "jp.rozin.location.session")
  private let routes = PlaceStore(routes: true)
  private let places = PlaceStore()
  private let placeQueue = DispatchQueue(label: "jp.rozin.location.places")
  private var search: MKLocalSearch?
  private let store = PairingStore()
  private lazy var transport = DeveloperTransport(store: store) { [weak self] stage in
    self?.sendEvent("onProgress", ["stage": stage])
  }
  private var motionTest: MotionTest?
  private lazy var session: Session = {
    let session = Session(transport: transport, defaults: .standard)
    session.onPositionEnd = { [weak self] in self?.endPosition() }
    return session
  }()

  private lazy var trial: BackgroundTrial = {
    let trial = BackgroundTrial(queue: queue, session: session)
    trial.onFinish = { [weak self] in self?.pauseAfterTrial() }
    return trial
  }()

  private func endPosition() {
    movement.stop()
    walking?.stop()
    DispatchQueue.main.async { [weak self] in self?.motionTest?.stop("設定セッション終了") }
  }

  private func pauseAfterTrial() {
    movement.pause()
    walking?.pause("位置維持が終了しました。必要なら解除してください")
  }

  private var walking: Walking?
  private var walkingSensors: WalkingSensors?
  private var origin: WalkOrigin?
  private var walkingActive: Bool { walking?.engaged == true }

  private func sampleWalk(_ token: UUID?) {
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.walkingSensors?.stop()
      self.walkingSensors = nil
      guard let token else { return }
      self.motionTest?.stop("歩行連動を開始")
      self.stopProbe()
      self.origin?.cancel()
      let sensors = WalkingSensors { [weak self] event in
        self?.queue.async { [weak self] in
          guard let self else { return }
          self.walking?.receive(event, id: token, allowBackground: self.trial.executing)
        }
      }
      self.walkingSensors = sensors
      sensors.begin()
    }
  }

  private var probe: LocationProbe?

  private func stopProbe() {
    probe?.stop()
    probe = nil
  }

  private let picker = GPXPicker()
  private lazy var movement: Movement = Movement(queue: queue, session: session) { [weak self] in
    self?.trial.executing == true
  }

  public func definition() -> ModuleDefinition {
    Name("LocationSession")
    Events("onProgress")
    View(PlaceMap.self) {
      Events("onPick")
      Prop("pathPoints") { (view: PlaceMap, points: [[String: Double]]) in view.updatePath(points) }
      Prop("target") { (view: PlaceMap, target: [String: Double]) in view.updatePin(target) }
    }
    AsyncFunction("walkOrigin") { (promise: Promise) in
      let origin = self.origin ?? WalkOrigin()
      self.origin = origin
      origin.request { promise.resolve($0) }
    }.runOnQueue(.main)
    AsyncFunction("cancelWalkOrigin") { () -> Void in self.origin?.cancel() }.runOnQueue(.main)
    AsyncFunction("prepareWalking") { (promise: Promise) in
      WalkingSensors.prepare { promise.resolve($0) }
    }.runOnQueue(.main)
    AsyncFunction("startWalking") { (point: [String: Double], minutes: Int, autoClear: Bool) in
      guard self.store.fingerprint == nil, !self.walkingActive, !self.movement.engaged,
            !self.trial.running, minutes == 0 || TrialLength(rawValue: minutes) != nil else { return }
      let walk = Walking(session: self.session) { [weak self] token in self?.sampleWalk(token) }
      guard walk.start(point) else { return }
      self.walking = walk
      self.trial.reset()
      if minutes != 0 { self.trial.start(minutes: minutes, hold: true, autoClear: autoClear) }
    }.runOnQueue(queue)
    AsyncFunction("pauseWalking") { () -> Void in self.walking?.pause() }.runOnQueue(queue)
    AsyncFunction("resumeWalking") { () -> Void in self.walking?.resume() }.runOnQueue(queue)
    AsyncFunction("startMotionTest") { () -> [String: String] in
      guard UIApplication.shared.applicationState == .active else { return [:] }
      self.motionTest?.stop("再測定")
      let test = MotionTest()
      self.motionTest = test
      test.begin()
      return test.report()
    }.runOnQueue(.main)
    AsyncFunction("readMotionTest") { () -> [String: String] in
      self.motionTest?.report() ?? [:]
    }.runOnQueue(.main)
    AsyncFunction("stopMotionTest") { (discard: Bool) -> [String: String] in
      self.motionTest?.stop("手動終了")
      if discard { self.motionTest = nil }
      return self.motionTest?.report() ?? [:]
    }.runOnQueue(.main)
    AsyncFunction("startProbe") { (target: [String: Double]) -> Bool in
      guard let point = Waypoint(target), UIApplication.shared.applicationState == .active else { return false }
      self.stopProbe()
      self.probe = LocationProbe(target: point, queue: self.queue) { [weak self] in
        self?.session.status ?? [:]
      }
      return true
    }.runOnQueue(.main)
    AsyncFunction("readProbe") { (promise: Promise) in
      guard let probe = self.probe else { promise.resolve([String: [String: String]]()); return }
      probe.read { promise.resolve($0) }
    }.runOnQueue(.main)
    AsyncFunction("stopProbe") { self.stopProbe() }.runOnQueue(.main)
    AsyncFunction("pickGPX") { (promise: Promise) in
      self.picker.open(from: self.appContext?.utilities?.currentViewController(), promise: promise)
    }.runOnQueue(.main)
    AsyncFunction("startMovement") { (points: [[String: Double]], speed: Double, mode: String, minutes: Int, autoClear: Bool) in
      guard self.store.fingerprint == nil, !self.walkingActive, !self.trial.running,
            minutes == 0 || TrialLength(rawValue: minutes) != nil,
            let playback = Playback(rawValue: mode),
            self.movement.start(points, kmh: speed, mode: playback) else { return }
      self.trial.reset()
      if minutes != 0 { self.trial.start(minutes: minutes, hold: true, autoClear: autoClear) }
    }.runOnQueue(queue)
    AsyncFunction("changeSpeed") { (speed: Double) in self.movement.changeSpeed(speed) }.runOnQueue(queue)
    AsyncFunction("loadRoutes") { () -> String? in self.routes.read() }.runOnQueue(placeQueue)
    AsyncFunction("saveRoutes") { (data: String) -> Bool in self.routes.write(data) }.runOnQueue(placeQueue)
    AsyncFunction("pauseMovement") { self.movement.pause() }.runOnQueue(queue)
    AsyncFunction("resumeMovement") { self.movement.resume() }.runOnQueue(queue)
    AsyncFunction("loadPlaces") { () -> String? in self.places.read() }.runOnQueue(placeQueue)
    AsyncFunction("savePlaces") { (data: String) -> Bool in self.places.write(data) }.runOnQueue(placeQueue)
    AsyncFunction("searchPlaces") { (query: String, promise: Promise) in
      self.search?.cancel()
      let request = MKLocalSearch.Request()
      request.naturalLanguageQuery = query
      request.resultTypes = [.address, .pointOfInterest]
      let search = MKLocalSearch(request: request)
      self.search = search
      search.start { response, error in
        if let error = error as? MKError, error.code == .placemarkNotFound {
          promise.resolve([[String: Any]]())
          return
        }
        guard let response else {
          promise.reject("ERR_SEARCH", "地図検索に失敗しました")
          return
        }
        let items: [[String: Any]] = response.mapItems.prefix(8).map { item in
          let coordinate = item.placemark.coordinate
          return ["name": item.name ?? query, "address": item.placemark.title ?? "",
                  "latitude": coordinate.latitude, "longitude": coordinate.longitude]
        }
        promise.resolve(items)
      }
    }.runOnQueue(.main)
    AsyncFunction("setAwake") { (enabled: Bool) in
      let app = UIApplication.shared
      app.isIdleTimerDisabled = enabled && app.applicationState == .active
    }.runOnQueue(.main)
    AsyncFunction("startTrial") { (minutes: Int) in
      if !self.walkingActive && !self.movement.engaged { self.trial.start(minutes: minutes) }
    }.runOnQueue(queue)
    AsyncFunction("startHold") { (minutes: Int, autoClear: Bool) in
      if !self.walkingActive && !self.movement.engaged { self.trial.start(minutes: minutes, hold: true, autoClear: autoClear) }
    }.runOnQueue(queue)
    AsyncFunction("confirmReturn") { self.session.confirmReturn() }.runOnQueue(queue)
    AsyncFunction("stopTrial") { self.trial.stop() }.runOnQueue(queue)
    AsyncFunction("checkDVT") {
      if !self.trial.running { self.session.checkDVT() }
    }.runOnQueue(queue)
    AsyncFunction("resetTimeline") {
      guard !self.trial.running else { return }
      self.trial.reset()
      self.session.resetTimeline()
    }.runOnQueue(queue)
    AsyncFunction("resumeSession") {
      if !self.trial.running { self.session.resume() }
    }.runOnQueue(queue)
    AsyncFunction("getStatus") { () -> [String: String] in
      var status = self.session.status
      status.merge(self.walking?.report() ?? [:]) { _, new in new }
      status.merge(self.movement.report()) { _, new in new }
      status.merge(self.trial.report()) { _, new in new }
      do { status["pairing"] = try self.store.read() == nil ? "empty" : "stored" }
      catch { status["pairing"] = "unavailable" }
      status["fingerprint"] = self.store.fingerprint
      return status
    }.runOnQueue(queue)
    AsyncFunction("selectRoute") { (value: String) in
      if self.store.fingerprint == nil { self.session.selectRoute(value) }
    }.runOnQueue(queue)
    AsyncFunction("diagnose") {
      guard self.store.fingerprint == nil else { return }
      self.session.diagnose { LocalCheck().run(route: self.session.route) }
    }.runOnQueue(queue)
    AsyncFunction("prepareImport") {
      self.session.pairing {
        try self.store.prepare()
        return "アプリを開いたままPCの転送スクリプトを実行してください"
      }
    }.runOnQueue(queue)
    AsyncFunction("finishImport") {
      self.session.pairing {
        try self.store.receive()
        self.trial.reset()
        self.session.resetResults()
        return "このiPhoneのKeychainに保存しました。USBを外して接続できます"
      }
    }.runOnQueue(queue)
    AsyncFunction("cancelImport") {
      self.session.pairing {
        self.store.cancel()
        return "取込を中止しました"
      }
    }.runOnQueue(queue)
    AsyncFunction("removePairing") {
      self.session.pairing {
        try self.store.remove()
        self.trial.reset()
        self.session.resetResults()
        return "このアプリのペアリング情報を削除しました"
      }
    }.runOnQueue(queue)
    AsyncFunction("connect") {
      guard self.store.fingerprint == nil else { return }
      self.session.connect { "\(self.transport.family)・RemotePairing認証、RSD、DVT接続成功" }
    }.runOnQueue(queue)
    AsyncFunction("setLocation") { (point: [String: Double]) -> Bool in
      guard self.store.fingerprint == nil && !self.walkingActive && !self.movement.engaged && !self.trial.running else { return false }
      guard self.session.set(point) else { return false }
      self.trial.reset()
      return true
    }.runOnQueue(queue)
    AsyncFunction("setTimedLocation") { (point: [String: Double], minutes: Int, autoClear: Bool) -> Bool in
      guard self.store.fingerprint == nil, !self.walkingActive, !self.movement.engaged, !self.trial.running, TrialLength(rawValue: minutes) != nil else { return false }
      guard self.session.set(point) else { return false }
      self.trial.reset()
      self.trial.start(minutes: minutes, hold: true, autoClear: autoClear)
      return true
    }.runOnQueue(queue)
    AsyncFunction("clearLocation") {
      self.walking?.stop()
      self.movement.stop()
      self.trial.stop("解除のため終了")
      if self.store.fingerprint == nil { self.session.clear() }
    }.runOnQueue(queue)
    AsyncFunction("disconnect") { self.movement.stop(); self.trial.stop(); self.session.disconnect() }.runOnQueue(queue)
    OnAppEntersForeground {
      let date = Date()
      self.queue.async { self.session.foreground(at: date) }
    }
    OnAppEntersBackground {
      let date = Date()
      DispatchQueue.main.async { self.origin?.cancel(); self.stopProbe(); UIApplication.shared.isIdleTimerDisabled = false }
      self.queue.async {
        self.session.background(at: date)
        self.movement.background()
        if !self.trial.executing { self.walking?.pause("位置維持なしで背景に移りました") }
      }
    }
    OnDestroy {
      DispatchQueue.main.async {
        self.origin?.cancel()
        self.walkingSensors?.stop()
        self.motionTest?.stop("アプリ終了")
        self.motionTest = nil
        self.stopProbe()
        UIApplication.shared.isIdleTimerDisabled = false
      }
      self.queue.async {
        self.walking?.stop()
        self.movement.stop()
        self.trial.stop("アプリ終了")
        self.session.disconnect()
        self.store.cancel()
      }
    }
  }
}
