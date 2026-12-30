import Foundation
import Darwin
import dnssd

// Called only on the module's serial background queue. DNS-SD callbacks run
// synchronously inside DNSServiceProcessResult, never on the main thread.
final class LocalCheck {
  private var name: String?
  private var port: UInt16?
  private var failure: Int32?
  private var ioFailure: String?

  private func discover() -> (String, UInt16?) {
    // DNS-SD LocalOnly (-1) includes registrations invisible on lo0.
    let local = LocalCheck()
    let direct = local.lookup(interface: UInt32.max)
    let loopback = if_nametoindex("lo0")
    let scoped = LocalCheck()
    let legacy = loopback == 0 ? "経路なし" : scoped.lookup(interface: loopback)
    let summary = "Bonjour LocalOnly　\(direct)\nBonjour lo0　\(legacy)"
    guard let port = local.port ?? scoped.port else {
      return (summary + "\nTCP未実施。ローカルネットワークの許可とWi-Fiを確認してください。", nil)
    }
    if let other = scoped.port, other != port {
      return (summary + "\nポートが一致しないためTCP未実施", nil)
    }
    return (summary, port)
  }

  func servicePort() throws -> UInt16 {
    let (summary, port) = discover()
    guard let port else { throw SessionIssue(summary) }
    return port
  }

  func run(route: ConnectionRoute) -> String {
    let (summary, port) = discover()
    guard let port else { return summary }
    do {
      let index = try verifiedInterface(route)
      let results = route.hosts.map { host in
        let family = host == "::1" ? "IPv6" : "IPv4"
        do {
          let fd = try openTCP(host, port, index)
          close(fd)
          return "\(family) TCP　成功"
        } catch {
          return "\(family) TCP　" + ((error as? SessionIssue)?.message ?? "失敗")
        }
      }
      let proof = index == 0 ? "" : "\nVPN端末内折り返し成功"
      return summary + proof + "\n" + results.joined(separator: "\n") + "\n認証・位置変更は未実施"
    } catch {
      return summary + "\n" + ((error as? SessionIssue)?.message ?? "VPN確認失敗")
    }
  }

  // UDP connect selects a local source without transmitting a datagram.
  private func vpnIndex(_ host: String) throws -> UInt32 {
    let missing = SessionIssue("VPN経路なし。ループバックVPNを開始してください")
    let fd = socket(AF_INET, SOCK_DGRAM, 0)
    guard fd >= 0 else { throw missing }
    defer { close(fd) }
    var target = sockaddr_in()
    target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    target.sin_family = sa_family_t(AF_INET)
    target.sin_port = UInt16(9).bigEndian
    guard inet_pton(AF_INET, host, &target.sin_addr) == 1 else { throw missing }
    let result = withUnsafePointer(to: &target) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard result == 0 else { throw missing }
    let source = try localAddress(fd).sin_addr.s_addr
    var head: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&head) == 0, let head else { throw missing }
    defer { freeifaddrs(head) }
    var current: UnsafeMutablePointer<ifaddrs>? = head
    while let item = current?.pointee {
      current = item.ifa_next
      guard item.ifa_flags & UInt32(IFF_UP) != 0,
            let addr = item.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_INET),
            String(cString: item.ifa_name).hasPrefix("utun") else { continue }
      let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
      let index = if_nametoindex(item.ifa_name)
      if ip == source && index != 0 { return index }
    }
    throw missing
  }

  private func localAddress(_ fd: Int32) throws -> sockaddr_in {
    var local = sockaddr_in()
    var size = socklen_t(MemoryLayout<sockaddr_in>.size)
    let result = withUnsafeMutablePointer(to: &local) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) }
    }
    guard result == 0 else { throw SessionIssue("VPN経路の取得失敗") }
    return local
  }

  // A VPN interface alone is insufficient. Prove a round trip to a temporary
  // listener before opening the Bonjour service. Never send pairing data here.
  func verifiedInterface(_ route: ConnectionRoute) throws -> UInt32 {
    do { return try proveInterface(route) }
    catch {
      let detail = (error as? SessionIssue)?.message ?? "VPN確認失敗"
      throw SessionIssue(detail + "。Clash Miを停止し、ループバック設定で再接続してください")
    }
  }

  private func proveInterface(_ route: ConnectionRoute) throws -> UInt32 {
    guard route == .vpn else { return 0 }
    let host = route.hosts[0]
    let index = try vpnIndex(host)
    let failure = SessionIssue("VPN端末内折り返し失敗。ループバック設定を確認してください")
    let listener = socket(AF_INET, SOCK_STREAM, 0)
    guard listener >= 0 else { throw failure }
    defer { close(listener) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    let bound = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard bound == 0, listen(listener, 1) == 0, fcntl(listener, F_SETFL, O_NONBLOCK) == 0 else { throw failure }
    let port = try localAddress(listener).sin_port.bigEndian
    guard let client = try? openTCP(host, port, index) else { throw failure }
    defer { close(client) }
    var incoming = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
    guard poll(&incoming, 1, 3000) > 0 else { throw failure }
    let peer = accept(listener, nil, nil)
    guard peer >= 0 else { throw failure }
    defer { close(peer) }
    var enabled: Int32 = 1
    let nonce = Array(UUID().uuidString.utf8)
    guard setsockopt(peer, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0,
          send(peer, nonce, nonce.count, 0) == nonce.count else { throw failure }
    var received = [UInt8](repeating: 0, count: nonce.count)
    var offset = 0
    let deadline = ProcessInfo.processInfo.systemUptime + 3
    while offset < nonce.count {
      var fd = pollfd(fd: client, events: Int16(POLLIN), revents: 0)
      let ms = Int32((deadline - ProcessInfo.processInfo.systemUptime) * 1000)
      guard ms > 0, poll(&fd, 1, ms) > 0 else { throw failure }
      let count = received.withUnsafeMutableBytes { bytes in
        recv(client, bytes.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
      }
      guard count > 0 else { throw failure }
      offset += count
    }
    guard received == nonce else { throw failure }
    return index
  }

  private func lookup(interface: UInt32) -> String {
    let context = Unmanaged.passUnretained(self).toOpaque()
    var browse: DNSServiceRef?
    let start = DNSServiceBrowse(&browse, 0, interface, "_remotepairing._tcp", "local.", {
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
    waitForResult(browse, seconds: 5) { self.name != nil }
    guard let name, failure == nil, ioFailure == nil else { return problem("検出", failure) }

    var resolve: DNSServiceRef?
    let result = DNSServiceResolve(&resolve, 0, interface, name, "_remotepairing._tcp", "local.", {
      _, _, _, error, _, _, networkPort, _, _, raw in
      guard let raw else { return }
      let check = Unmanaged<LocalCheck>.fromOpaque(raw).takeUnretainedValue()
      if error != 0 { check.failure = error; return }
      check.port = UInt16(bigEndian: networkPort)
    }, context)
    guard result == 0, let resolve else { return problem("ポート解決", result) }
    defer { DNSServiceRefDeallocate(resolve) }
    waitForResult(resolve, seconds: 4) { self.port != nil }
    guard let port, port != 0, failure == nil, ioFailure == nil else {
      self.port = nil
      return problem("ポート解決", failure)
    }
    return "検出・解決成功"
  }

  private func problem(_ stage: String, _ error: Int32?) -> String {
    let detail = ioFailure ?? error.map { "DNS-SD \($0)" } ?? "時間切れ"
    return "\(stage)失敗（\(detail)）"
  }

  private func waitForResult(_ ref: DNSServiceRef, seconds: Double, done: () -> Bool) {
    var fd = pollfd(fd: DNSServiceRefSockFD(ref), events: Int16(POLLIN), revents: 0)
    let deadline = ProcessInfo.processInfo.systemUptime + seconds
    while failure == nil && !done() {
      let ms = Int32((deadline - ProcessInfo.processInfo.systemUptime) * 1000)
      guard ms > 0 else { return }
      let count = poll(&fd, 1, ms)
      if count == 0 { return }
      if count < 0 {
        if errno == EINTR { continue }
        ioFailure = "poll errno \(errno)"
        return
      }
      guard fd.revents & Int16(POLLIN) != 0 else {
        ioFailure = "受信不可 \(fd.revents)"
        return
      }
      let error = DNSServiceProcessResult(ref)
      if error != 0 { failure = error }
    }
  }

  private func openTCP(_ host: String, _ port: UInt16, _ index: UInt32) throws -> Int32 {
    var hints = addrinfo()
    hints.ai_flags = AI_NUMERICHOST | AI_NUMERICSERV
    hints.ai_socktype = SOCK_STREAM
    var first: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(host, String(port), &hints, &first) == 0, let first else {
      throw SessionIssue("アドレス変換失敗")
    }
    defer { freeaddrinfo(first) }
    let address = first.pointee
    let socketFD = socket(address.ai_family, SOCK_STREAM, 0)
    guard socketFD >= 0 else { throw SessionIssue("ソケット作成失敗") }
    var connected = false
    defer { if !connected { close(socketFD) } }
    if index != 0 {
      var scope = index
      guard setsockopt(socketFD, Int32(IPPROTO_IP), IP_BOUND_IF, &scope,
                       socklen_t(MemoryLayout<UInt32>.size)) == 0 else {
        throw SessionIssue("VPN経路の固定失敗")
      }
    }
    guard fcntl(socketFD, F_SETFL, O_NONBLOCK) == 0 else { throw SessionIssue("初期化失敗") }
    if Darwin.connect(socketFD, address.ai_addr, address.ai_addrlen) == 0 { connected = true; return socketFD }
    var code = errno
    if code == EINPROGRESS {
      var fd = pollfd(fd: socketFD, events: Int16(POLLOUT), revents: 0)
      let count = poll(&fd, 1, 3000)
      if count == 0 { throw SessionIssue("時間切れ") }
      var size = socklen_t(MemoryLayout<Int32>.size)
      guard count > 0, getsockopt(socketFD, SOL_SOCKET, SO_ERROR, &code, &size) == 0 else {
        throw SessionIssue("応答確認失敗")
      }
    }
    switch code {
    case 0: connected = true; return socketFD
    case ECONNREFUSED: throw SessionIssue("接続拒否")
    case ETIMEDOUT: throw SessionIssue("時間切れ")
    default: throw SessionIssue("失敗（errno \(code)）")
    }
  }
}
