import ExpoModulesCore
import Foundation

public class LocationSessionModule: Module {
  private let queue = DispatchQueue(label: "jp.rozin.location.session")
  private let store = PairingStore()
  private lazy var transport = DeveloperTransport(store: store) { [weak self] stage in
    self?.sendEvent("onProgress", ["stage": stage])
  }
  private lazy var session = Session(transport: transport, defaults: .standard)

  public func definition() -> ModuleDefinition {
    Name("LocationSession")
    Events("onProgress")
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
    OnAppEntersBackground {
      self.queue.async {
        self.session.background()
      }
    }
    OnDestroy {
      self.queue.async {
        self.session.disconnect()
        self.store.cancel()
      }
    }
  }
}
