import Foundation

enum Failure: Error { case offline }

final class Stub: DeviceTransport {
  var offline = true
  var lastRoute: ConnectionRoute?
  func connect(route: ConnectionRoute) throws {
    lastRoute = route
    if offline { throw Failure.offline }
  }
  func send(latitude: Double, longitude: Double) throws {}
  func clear() throws { if offline { throw Failure.offline } }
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
