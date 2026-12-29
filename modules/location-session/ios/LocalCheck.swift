import Foundation
import Darwin
import dnssd

// Called only on the module's serial background queue. DNS-SD callbacks run
// synchronously inside DNSServiceProcessResult, never on the main thread.
final class LocalCheck {
  private var name: String?
  private var port: UInt16?
  private var failure: Int32?

  func run() -> String {
    let loopback = if_nametoindex("lo0")
    guard loopback != 0 else { return "端末内の通信経路を確認できません" }
    let context = Unmanaged.passUnretained(self).toOpaque()
    var browse: DNSServiceRef?
    let start = DNSServiceBrowse(&browse, 0, loopback, "_remotepairing._tcp", "local.", {
      _, flags, _, error, instance, _, _, raw in
      guard let raw else { return }
      let check = Unmanaged<LocalCheck>.fromOpaque(raw).takeUnretainedValue()
      if error != 0 { check.failure = error; return }
      if flags & UInt32(kDNSServiceFlagsAdd) != 0, let instance {
        check.name = String(cString: instance)
      }
    }, context)
    guard start == 0, let browse else { return problem("検出", start) }
    defer { DNSServiceRefDeallocate(browse) }
    waitForResult(browse, seconds: 10) { self.name != nil }
    guard let name, failure == nil else { return problem("検出", failure) }

    var resolve: DNSServiceRef?
    let result = DNSServiceResolve(&resolve, 0, loopback, name, "_remotepairing._tcp", "local.", {
      _, _, _, error, _, _, networkPort, _, _, raw in
      guard let raw else { return }
      let check = Unmanaged<LocalCheck>.fromOpaque(raw).takeUnretainedValue()
      if error != 0 { check.failure = error; return }
      check.port = UInt16(bigEndian: networkPort)
    }, context)
    guard result == 0, let resolve else { return problem("ポート解決", result) }
    defer { DNSServiceRefDeallocate(resolve) }
    waitForResult(resolve, seconds: 4) { self.port != nil }
    guard let port, port != 0, failure == nil else { return problem("ポート解決", failure) }

    let v4 = tcp("127.0.0.1", port)
    let v6 = tcp("::1", port)
    return "Bonjour 検出・ポート解決成功\nIPv4 TCP　\(v4)\nIPv6 TCP　\(v6)\n認証・位置変更は未実施"
  }

  private func problem(_ stage: String, _ error: Int32?) -> String {
    let detail = error.map { "DNS-SD \($0)" } ?? "時間切れ"
    return "Bonjour \(stage)失敗（\(detail)）\nTCP未実施。ローカルネットワークの許可とWi-Fiを確認して再試行してください。"
  }

  private func waitForResult(_ ref: DNSServiceRef, seconds: Double, done: () -> Bool) {
    var fd = pollfd(fd: DNSServiceRefSockFD(ref), events: Int16(POLLIN), revents: 0)
    let deadline = ProcessInfo.processInfo.systemUptime + seconds
    while failure == nil && !done() {
      let ms = Int32((deadline - ProcessInfo.processInfo.systemUptime) * 1000)
      guard ms > 0, poll(&fd, 1, ms) > 0 else { return }
      let error = DNSServiceProcessResult(ref)
      if error != 0 { failure = error }
    }
  }

  // No service-supplied hostnames, fallback ports or application data.
  private func tcp(_ host: String, _ port: UInt16) -> String {
    var hints = addrinfo()
    hints.ai_flags = AI_NUMERICHOST | AI_NUMERICSERV
    hints.ai_socktype = SOCK_STREAM
    var first: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(host, String(port), &hints, &first) == 0, let first else {
      return "アドレス変換失敗"
    }
    defer { freeaddrinfo(first) }
    let address = first.pointee
    let socketFD = socket(address.ai_family, SOCK_STREAM, 0)
    guard socketFD >= 0 else { return "ソケット作成失敗" }
    defer { close(socketFD) }
    guard fcntl(socketFD, F_SETFL, O_NONBLOCK) == 0 else { return "初期化失敗" }
    if Darwin.connect(socketFD, address.ai_addr, address.ai_addrlen) == 0 { return "成功" }
    var code = errno
    if code == EINPROGRESS {
      var fd = pollfd(fd: socketFD, events: Int16(POLLOUT), revents: 0)
      let count = poll(&fd, 1, 3000)
      if count == 0 { return "時間切れ" }
      var size = socklen_t(MemoryLayout<Int32>.size)
      guard count > 0, getsockopt(socketFD, SOL_SOCKET, SO_ERROR, &code, &size) == 0 else {
        return "応答確認失敗"
      }
    }
    switch code {
    case 0: return "成功"
    case ECONNREFUSED: return "接続拒否"
    case ETIMEDOUT: return "時間切れ"
    default: return "失敗（errno \(code)）"
    }
  }
}
