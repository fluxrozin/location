import Foundation

struct SessionIssue: Error {
  let message: String
  init(_ message: String) { self.message = message }

  // Stage and socket detail values are shared with third_party/verify-only.patch.
  static func stageName(_ stage: UInt8) -> String {
    switch stage {
    case 0: return "TCP接続"
    case 1: return "初期ハンドシェイク（ペアリング検証前）"
    case 2: return "ペアリング検証"
    case 3: return "認証成功後のトンネル・RSD"
    default: return "接続処理"
    }
  }

  static func detail(_ code: Int32, _ subcode: Int32) -> String {
    if code == 109 { return "時間切れ" }
    guard code == 1 else { return "失敗" }
    switch subcode {
    case 1: return "応答の受信完了前に接続終了"
    case 2: return "接続リセット"
    case 3: return "送信先が切断済み"
    case 4: return "通信時間切れ"
    case 5: return "接続中断"
    case 6: return "未接続"
    case 7: return "通信の許可なし"
    case 8: return "接続拒否"
    default: return "ソケット通信エラー"
    }
  }
}

enum ConnectionRoute: String {
  case direct, vpn
  var hosts: [String] {
    switch self {
    case .direct: return ["127.0.0.1", "::1"]
    case .vpn: return ["10.7.0.1"]
    }
  }
}

protocol DeviceTransport {
  func connect(route: ConnectionRoute) throws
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

  private(set) var route = ConnectionRoute.direct
  private var results: [ConnectionRoute: String] = [:]

  var status: [String: String] {
    var info = ["state": state, "message": message, "route": route.rawValue]
    info["directResult"] = results[.direct]
    info["vpnResult"] = results[.vpn]
    return info
  }

  func selectRoute(_ value: String) {
    guard state == "disconnected", let next = ConnectionRoute(rawValue: value), next != route else { return }
    route = next
    message = next == .vpn ? "外部VPNを選択しました" : "直接接続を選択しました"
  }

  func resetResults() { results.removeAll() }

  func diagnose(_ check: () -> String) {
    guard state == "disconnected" else { return }
    message = check()
    results[route] = "診断　" + message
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
      try transport.connect(route: route)
      results[route] = "DVT接続成功"
      state = pending ? "active" : "ready"
      message = pending ? "再接続済み・解除が必要です" : "接続済み"
    } catch {
      disconnect()
      if !pending {
        message = (error as? SessionIssue)?.message ?? "接続に失敗しました"
        results[route] = "接続　" + message
      }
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
