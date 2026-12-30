import Foundation
import Darwin
import IDevice

// Owned by the module's serial queue. The server borrows the RSD connection.
final class DeveloperTransport: DeviceTransport {
  private let store: PairingStore
  private var adapter: OpaquePointer?
  private var handshake: OpaquePointer?
  private var server: OpaquePointer?
  private var simulation: OpaquePointer?
  private(set) var family = ""

  private var connectedIndex: UInt32?
  private let progress: (String) -> Void

  init(store: PairingStore, progress: @escaping (String) -> Void) {
    self.store = store
    self.progress = progress
  }
  deinit { close() }

  func close() {
    // The location channel borrows the server for its entire lifetime.
    if let simulation { location_simulation_free(simulation) }
    simulation = nil
    if let server { remote_server_free(server) }
    if let handshake { rsd_handshake_free(handshake) }
    if let adapter { adapter_free(adapter) }
    server = nil
    handshake = nil
    adapter = nil
    family = ""
    connectedIndex = nil
  }

  private func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, _ step: String) throws {
    guard let error else { return }
    defer { idevice_error_free(error) }
    let code = error.pointee.code
    let subcode = error.pointee.sub_code
    throw SessionIssue("\(step)・\(SessionIssue.detail(code, subcode))（\(code)/\(subcode)）")
  }

  private func routeIndex(_ route: ConnectionRoute) throws -> UInt32 {
    if route == .vpn { progress("VPNの端末内折り返しを確認中") }
    return try LocalCheck().verifiedInterface(route)
  }

  func verifyRoute(_ route: ConnectionRoute) throws -> Bool {
    let index = try routeIndex(route)
    return index == connectedIndex
  }

  func connect(route: ConnectionRoute) throws {
    close()
    progress("ペアリング情報を確認中")
    guard let bytes = try store.read() else { throw SessionIssue("先にUSBで取り込んでください") }
    var file: OpaquePointer?
    let parseError = bytes.withUnsafeBytes {
      rp_pairing_file_from_bytes($0.bindMemory(to: UInt8.self).baseAddress, UInt($0.count), &file)
    }
    try check(parseError, "ペアリング情報の読込")
    guard let file else { throw SessionIssue("ペアリング情報が無効です") }
    defer { rp_pairing_file_free(file) }

    progress("Bonjourで開発者サービスを検索中")
    let port = try LocalCheck().servicePort()
    let index = try routeIndex(route)
    idevice_set_global_timeout(15)
    var failures: [String] = []
    for host in route.hosts {
      let version = host == "::1" ? "IPv6" : "IPv4"
      do {
        progress("\(version)・RemotePairing認証とRSD接続中")
        try open(host, port, file, index)
        family = version
        break
      } catch let failure as SessionIssue {
        close()
        failures.append("\(version) \(failure.message)")
      }
    }
    guard let adapter, let handshake else { throw SessionIssue(failures.joined(separator: "\n")) }
    progress("DVTに接続中")
    let result = remote_server_connect_rsd(adapter, handshake, &server)
    try check(result, "\(family) 認証・RSD成功。DVT接続（開発者モード・DDI要確認）")
    guard server != nil else { throw SessionIssue("DVTセッションを取得できません") }
    connectedIndex = index
  }

  private func open(_ host: String, _ port: UInt16, _ file: OpaquePointer, _ index: UInt32) throws {
    var hints = addrinfo()
    hints.ai_socktype = SOCK_STREAM
    hints.ai_flags = AI_NUMERICHOST | AI_NUMERICSERV
    var first: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(host, String(port), &hints, &first) == 0, let first else {
      throw SessionIssue("端末内アドレスが無効です")
    }
    defer { freeaddrinfo(first) }
    var stage: UInt8 = 0
    let error = location_verified_tunnel(first.pointee.ai_addr, first.pointee.ai_addrlen,
                                         "Location", file, index, &stage, &adapter, &handshake)
    try check(error, SessionIssue.stageName(stage))
    guard adapter != nil, handshake != nil else { throw SessionIssue("RSD未確立") }
  }

  private func locationChannel() throws -> OpaquePointer {
    if let simulation { return simulation }
    guard let server else { throw SessionIssue("DVT未接続") }
    progress("位置サービスを開始中")
    let error = location_simulation_new(server, &simulation)
    try check(error, "位置サービスの開始")
    guard let simulation else { throw SessionIssue("位置サービス未接続") }
    return simulation
  }

  func send(latitude: Double, longitude: Double) throws {
    let channel = try locationChannel()
    progress("位置設定の応答待ち")
    try check(location_simulation_set(channel, latitude, longitude), "位置設定")
  }

  func probe() -> DVTResponse {
    guard let simulation else { return .inconclusive }
    progress("DVT応答を確認中")
    switch location_dvt_probe(simulation) {
    case 1: return .replied
    case -1: return .closed
    default: return .inconclusive
    }
  }

  func clear() throws {
    let channel = try locationChannel()
    progress("位置解除の応答待ち")
    try check(location_simulation_clear(channel), "位置解除")
  }
}
