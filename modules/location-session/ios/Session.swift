import Foundation

struct SessionIssue: Error {
  let message: String
  init(_ message: String) { self.message = message }
}

protocol DeviceTransport {
  func connect() throws
  func send(latitude: Double, longitude: Double) throws
  func clear() throws
  func close()
}

final class Session {
  private let transport: DeviceTransport?
  private var state = "disconnected"
  private var message = "Swift応答あり・未接続"
  private var pending = false

  init(transport: DeviceTransport? = nil) {
    self.transport = transport
    if transport == nil {
      message = "Swift応答あり・端末内の接続を診断できます"
    }
  }

  var status: [String: String] { ["state": state, "message": message] }

  func diagnose(_ check: () -> String) {
    guard state == "disconnected" else { return }
    message = check()
  }

  func pairing(_ operation: () throws -> String) {
    guard state == "disconnected" else { return }
    do { message = try operation() }
    catch let error as SessionIssue { message = error.message }
    catch { message = "取込操作に失敗しました。準備からやり直してください" }
  }

  func connect() {
    guard state != "ready" && state != "active" else { return }
    guard let transport else { state = "error"; return }
    do {
      try transport.connect()
      state = pending ? "active" : "ready"
      message = pending ? "再接続済み・解除が必要です" : "接続済み"
    } catch {
      disconnect()
      if !pending { message = (error as? SessionIssue)?.message ?? "接続に失敗しました" }
    }
  }

  func set(_ point: [String: Double]) {
    guard let lat = point["latitude"], let lon = point["longitude"],
          (-90...90).contains(lat), (-180...180).contains(lon),
          let transport, state == "ready" || state == "active" else { return }
    pending = true
    do {
      try transport.send(latitude: lat, longitude: lon)
      state = "active"
      message = "設定を送信しました。マップで反映を確認してください"
    } catch { disconnect() }
  }

  func clear() {
    guard let transport, state == "ready" || state == "active" else { return }
    do {
      try transport.clear()
      pending = false
      state = "ready"
      message = "解除を送信しました。マップで復帰を確認してください"
    } catch { disconnect() }
  }

  func disconnect() {
    guard let transport else { return }
    transport.close()
    state = pending ? "unknown" : "disconnected"
    message = pending ? "復帰は未確認です。再接続して解除してください" : "切断しました"
  }
}
