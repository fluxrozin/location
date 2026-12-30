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

enum DVTResponse: String { case replied, inconclusive, closed }

protocol DeviceTransport {
  func probe() -> DVTResponse
  func verifyRoute(_ route: ConnectionRoute) throws -> Bool
  func connect(route: ConnectionRoute) throws
  func send(latitude: Double, longitude: Double) throws
  func clear() throws
  func close()
}

final class Session {
  private let transport: DeviceTransport?
  var onPositionEnd: (() -> Void)?
  private var state = "disconnected" {
    didSet {
      if oldValue == "active" && state != "active" { onPositionEnd?() }
    }
  }
  private var message = "Swift応答あり・未接続"
  private var pending = false

  private let defaults: UserDefaults?
  private(set) var inBackground = false
  var lastTrial: String { timeline["trial"] ?? "" }
  func saveTrial(_ value: String) {
    timeline["trial"] = value
    defaults?.set(timeline, forKey: timelineKey)
  }

  private var timeline: [String: String] = [:]
  private let timelineKey = "location.lastSessionTimes"
  private let recoveryKey = "location.pendingRoute"

  init(transport: DeviceTransport? = nil, defaults: UserDefaults? = nil) {
    self.transport = transport
    self.defaults = defaults
    timeline = defaults?.dictionary(forKey: timelineKey) as? [String: String] ?? [:]
    if let saved = defaults?.string(forKey: recoveryKey), let previous = ConnectionRoute(rawValue: saved) {
      route = previous
      pending = true
      state = "unknown"
      message = "前回の位置解除は未確認です。接続環境を戻し、解除してください"
    }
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
    for key in ["sentAt", "backgroundAt", "foregroundAt", "checkedAt", "replyAt", "lostAt", "health", "clearStartedAt", "clearedAt", "confirmedAt"] {
      info[key] = timeline[key]
    }
    return info
  }

  func selectRoute(_ value: String) {
    guard state == "disconnected" || state == "unknown", let next = ConnectionRoute(rawValue: value), next != route else { return }
    route = next
    if pending {
      defaults?.set(route.rawValue, forKey: recoveryKey)
      message = "接続方式を変更しました。位置の解除が必要です"
      return
    }
    message = next == .vpn ? "外部VPNを選択しました" : "直接接続を選択しました"
  }

  func resetResults() {
    results.removeAll()
    resetTimeline()
  }

  func resetTimeline() {
    timeline.removeAll()
    defaults?.removeObject(forKey: timelineKey)
  }

  private func stamp(_ key: String, at date: Date = Date()) {
    timeline[key] = String(Int64(date.timeIntervalSince1970 * 1000))
    defaults?.set(timeline, forKey: timelineKey)
  }

  func foreground(at date: Date) {
    inBackground = false
    if pending { stamp("foregroundAt", at: date) }
  }

  func diagnose(_ check: () -> String) {
    guard state == "disconnected" || state == "unknown" else { return }
    message = check()
    if pending { message += "\n位置解除は未確認です。再接続して解除してください" }
    results[route] = "診断　" + message
  }

  func pairing(_ operation: () throws -> String) {
    guard state == "disconnected" else { return }
    do { message = try operation() }
    catch let error as SessionIssue { message = error.message }
    catch { message = "取込操作に失敗しました。準備からやり直してください" }
  }

  func connect(_ description: () -> String = { "接続済み" }) {
    guard state != "ready" && state != "active" else { return }
    guard let transport else { state = "error"; return }
    do {
      try transport.connect(route: route)
      results[route] = "DVT接続成功"
      state = pending ? "active" : "ready"
      message = pending ? "再接続済み・解除が必要です" : description()
    } catch {
      disconnect()
      message = (error as? SessionIssue)?.message ?? "接続に失敗しました"
      results[route] = "接続　" + message
      if pending { message += "。復帰未確認・解除を再試行してください" }
    }
  }

  @discardableResult
  func set(_ point: [String: Double]) -> Bool {
    guard let lat = point["latitude"], let lon = point["longitude"],
          (-90...90).contains(lat), (-180...180).contains(lon),
          let transport, state == "ready" || state == "active" else { return false }
    pending = true
    timeline.removeValue(forKey: "clearedAt")
    timeline.removeValue(forKey: "confirmedAt")
    timeline.removeValue(forKey: "clearStartedAt")
    defaults?.set(timeline, forKey: timelineKey)
    defaults?.set(route.rawValue, forKey: recoveryKey)
    do {
      try transport.send(latitude: lat, longitude: lon)
      state = "active"
      timeline.removeAll()
      stamp("sentAt")
      message = "設定送信済み（\(lat), \(lon)）。マップで反映を確認してください"
      return true
    } catch { failedCommand(error); return false }
  }

  // Keep the original recovery marker and start time for the whole route.
  func move(to point: Waypoint, arrived: Bool) -> Bool {
    guard pending, state == "active", let transport else { return false }
    do {
      try transport.send(latitude: point.latitude, longitude: point.longitude)
      message = arrived ? "終点を送信しました。使用後は解除してください" : "移動地点を送信しました"
      return true
    } catch { failedCommand(error); return false }
  }

  // A surviving DVT handle can still refer to a previous VPN interface.
  // A successful probe only proves the route, not the DVT session or GPS state.
  func resume() {
    guard state == "active", let transport else { return }
    do {
      guard try transport.verifyRoute(route) else {
        failedCommand(SessionIssue("VPN経路が変わりました"))
        return
      }
      checkDVT()
    } catch { failedCommand(error) }
  }

  // The probe shares DVT with the position channel and never sends coordinates.
  @discardableResult
  func checkDVT() -> DVTResponse {
    guard state == "active", let transport else { return .inconclusive }
    let reply = transport.probe()
    timeline["health"] = reply.rawValue
    stamp("checkedAt")
    switch reply {
    case .replied:
      stamp("replyAt")
      message = "DVT応答あり。位置の反映はマップで確認してください"
    case .inconclusive:
      message = "DVT応答未確認。位置はマップで確認し、必要なら解除してください"
    case .closed:
      failedCommand(SessionIssue("DVT切断を検知しました"))
    }
    return reply
  }

  func clear() {
    guard let transport, ["unknown", "ready", "active"].contains(state) else { return }
    pending = true
    timeline.removeValue(forKey: "clearedAt")
    timeline.removeValue(forKey: "confirmedAt")
    stamp("clearStartedAt")
    defaults?.set(route.rawValue, forKey: recoveryKey)
    if state != "unknown" {
      let current: Bool
      do { current = try transport.verifyRoute(route) }
      catch { failedCommand(error); return }
      if current {
        do {
          try transport.clear()
          cleared()
          return
        } catch {
          // A stale channel can time out even when the VPN still works.
          // Fall through to a single reconnect for this explicit stop only.
        }
      }
      disconnect()
    }
    connect()
    guard state == "active" else { return }
    do {
      try transport.clear()
      cleared()
    } catch { failedCommand(error) }
  }

  // Only the explicit timed option may stop a simulation at the deadline.
  // Background cleanup uses the existing authenticated channel, never a new pairing.
  func clearAtDeadline() -> Bool {
    guard pending, state == "active", let transport else { return false }
    stamp("clearStartedAt")
    do {
      guard try transport.verifyRoute(route) else { throw SessionIssue("接続経路が変わりました") }
      try transport.clear()
      cleared()
      message = "自動解除の応答を受信しました。マップで復帰を確認してください"
      return true
    } catch {
      failedCommand(error)
      return false
    }
  }

  private func cleared() {
    defaults?.removeObject(forKey: recoveryKey)
    pending = false
    state = "ready"
    stamp("clearedAt")
    message = "解除を送信しました。マップで復帰を確認してください"
  }

  // A DVT reply cannot prove where Maps placed the blue dot.
  func confirmReturn(at date: Date = Date()) {
    guard !pending, timeline["confirmedAt"] == nil,
          let raw = timeline["clearedAt"], let cleared = Int64(raw),
          Int64(date.timeIntervalSince1970 * 1000) >= cleared else { return }
    stamp("confirmedAt", at: date)
    message = "マップでの復帰確認を記録しました"
  }

  private func failedCommand(_ error: Error) {
    disconnect()
    let detail = (error as? SessionIssue)?.message ?? "通信失敗"
    message = detail + "。復帰は未確認です。接続環境を確認し、解除を再試行してください"
  }

  func background(at date: Date = Date()) {
    inBackground = true
    if pending { stamp("backgroundAt", at: date) }
    if state == "ready" { disconnect() }
    if state == "active" {
      message = "設定送信済み・現在の反映は未確認です。終了時は解除してください"
    }
  }

  func disconnect() {
    guard let transport else { return }
    if pending && state == "active" { stamp("lostAt") }
    transport.close()
    state = pending ? "unknown" : "disconnected"
    message = pending ? "復帰は未確認です。再接続して解除してください" : "切断しました"
  }
}

enum TrialLength: Int {
  case short = 5
  case long = 30
  case hour = 60
  case threeHours = 180
  var seconds: Int { rawValue * 60 }
  var count: Int { seconds / 15 + 1 }
  var label: String { rawValue >= 60 ? "\(rawValue / 60)時間" : "\(rawValue)分" }
  func remaining(_ elapsed: Int) -> Int { max(0, seconds - max(0, elapsed)) }
  func countdown(_ elapsed: Int) -> String {
    let left = remaining(elapsed)
    return String(format: "%02d:%02d:%02d", left / 3600, left / 60 % 60, left % 60)
  }
}

// Initial observation followed by one sample every 15 seconds. A late wake-up cannot fill missing slots.
struct TrialSamples {
  let length: TrialLength
  init(length: TrialLength = .short) { self.length = length }
  private(set) var total = 0
  private var replies = 0
  private var backgroundReplies = 0
  private var elapsed = 0
  private var gap = false

  mutating func add(elapsed seconds: Int, background: Bool, replied: Bool) {
    if abs(seconds - total * 15) > 5 { gap = true }
    elapsed = seconds
    total += 1
    if replied {
      replies += 1
      if background { backgroundReplies += 1 }
    }
  }

  var complete: Bool { !gap && total == length.count && replies == total && elapsed >= length.seconds }
  var summary: String {
    "\(length.label)・\(elapsed)秒経過・応答\(replies)/\(length.count)回（背景で\(backgroundReplies)回）"
  }
}
