import ExpoModulesCore
import Foundation

public class LocationSessionModule: Module {
  private let queue = DispatchQueue(label: "jp.rozin.location.session")
  private let session = Session()

  public func definition() -> ModuleDefinition {
    Name("LocationSession")
    AsyncFunction("getStatus") { self.session.status }.runOnQueue(queue)
    AsyncFunction("diagnose") {
      self.session.diagnose { LocalCheck().run() }
    }.runOnQueue(queue)
    AsyncFunction("connect") { self.session.connect() }.runOnQueue(queue)
    AsyncFunction("setLocation") { (point: [String: Double]) in
      self.session.set(point)
    }.runOnQueue(queue)
    AsyncFunction("clearLocation") { self.session.clear() }.runOnQueue(queue)
    AsyncFunction("disconnect") { self.session.disconnect() }.runOnQueue(queue)
  }
}
