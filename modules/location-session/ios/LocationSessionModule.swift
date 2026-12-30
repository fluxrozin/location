import ExpoModulesCore
import Foundation
import MapKit
import UIKit

public class LocationSessionModule: Module {
  private let queue = DispatchQueue(label: "jp.rozin.location.session")
  private let places = PlaceStore()
  private let placeQueue = DispatchQueue(label: "jp.rozin.location.places")
  private var search: MKLocalSearch?
  private let store = PairingStore()
  private lazy var transport = DeveloperTransport(store: store) { [weak self] stage in
    self?.sendEvent("onProgress", ["stage": stage])
  }
  private lazy var session = Session(transport: transport, defaults: .standard)

  public func definition() -> ModuleDefinition {
    Name("LocationSession")
    Events("onProgress")
    View(PlaceMap.self) {
      Events("onPick")
      Prop("target") { (view: PlaceMap, target: [String: Double]) in view.updatePin(target) }
    }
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
    AsyncFunction("checkDVT") { self.session.checkDVT() }.runOnQueue(queue)
    AsyncFunction("resetTimeline") { self.session.resetTimeline() }.runOnQueue(queue)
    AsyncFunction("resumeSession") { self.session.resume() }.runOnQueue(queue)
    AsyncFunction("getStatus") { () -> [String: String] in
      var status = self.session.status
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
        self.session.resetResults()
        return "このアプリのペアリング情報を削除しました"
      }
    }.runOnQueue(queue)
    AsyncFunction("connect") {
      guard self.store.fingerprint == nil else { return }
      self.session.connect { "\(self.transport.family)・RemotePairing認証、RSD、DVT接続成功" }
    }.runOnQueue(queue)
    AsyncFunction("setLocation") { (point: [String: Double]) in
      if self.store.fingerprint == nil { self.session.set(point) }
    }.runOnQueue(queue)
    AsyncFunction("clearLocation") {
      if self.store.fingerprint == nil { self.session.clear() }
    }.runOnQueue(queue)
    AsyncFunction("disconnect") { self.session.disconnect() }.runOnQueue(queue)
    OnAppEntersForeground {
      let date = Date()
      self.queue.async { self.session.foreground(at: date) }
    }
    OnAppEntersBackground {
      let date = Date()
      DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = false }
      self.queue.async { self.session.background(at: date) }
    }
    OnDestroy {
      DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = false }
      self.queue.async {
        self.session.disconnect()
        self.store.cancel()
      }
    }
  }
}
