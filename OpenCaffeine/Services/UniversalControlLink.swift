import AppKit
import os

/// The devices Universal Control links to this Mac, and a way to reach the app there.
///
/// There is no API for the link: Universal Control's agent holds TCP connections to the
/// other device while linked. Reading the sockets of the user's own process needs no
/// permission. The app talks over the same direct link, in datagrams of a few bytes, and
/// listens only to the addresses the agent is connected to. Sending first needs the Local
/// Network permission; answering doesn't, so it is enough on one of two Macs.
final class UniversalControlLink: DeviceLinking {
    static let port: UInt16 = 47823
    /// `SO_RECV_ANYIF`: without it nothing arrives over the direct link (awdl0).
    private static let receiveOnAnyInterface: Int32 = 0x1104
    private static let log = Logger(subsystem: "com.opencaffeine", category: "link")

    // The monitor owns its link. Receiving must not keep either one alive.
    weak var receiver: LinkedUseMonitor?
    private var source: DispatchSourceRead?
    private var descriptor: Int32 = -1

    deinit { close() }

    func open() {
        guard source == nil else { return }
        let new = socket(AF_INET6, SOCK_DGRAM, 0)
        guard new >= 0 else { return }
        var enabled: Int32 = 1
        let length = socklen_t(MemoryLayout<Int32>.size)
        setsockopt(new, SOL_SOCKET, Self.receiveOnAnyInterface, &enabled, length)
        setsockopt(new, IPPROTO_IPV6, IPV6_V6ONLY, &enabled, length)
        _ = fcntl(new, F_SETFL, O_NONBLOCK)
        _ = fcntl(new, F_SETFD, FD_CLOEXEC)
        var address = Self.address(in6addr_any, scope: 0)
        guard withUnsafePointer(to: &address, { Self.withSockaddr($0) { bind(new, $0, $1) } }) == 0 else {
            Self.log.error("Can't listen for linked Macs: \(errno, privacy: .public)")
            Darwin.close(new)
            return
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: new, queue: .main)
        source.setEventHandler { [weak self] in self?.receive() }
        source.setCancelHandler { Darwin.close(new) }
        source.resume()
        self.source = source
        descriptor = new
    }

    func close() {
        source?.cancel()
        source = nil
        descriptor = -1
    }

    func peers() -> Set<String> {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.universalcontrol")
            .reduce(into: []) { $0.formUnion(Self.connections(of: $1.processIdentifier)) }
    }

    func send(_ data: Data, to peer: String) {
        let parts = peer.split(separator: "%")
        var host = in6_addr()
        guard descriptor >= 0, parts.count == 2, let scope = UInt32(parts[1]),
              inet_pton(AF_INET6, String(parts[0]), &host) == 1 else { return }
        var address = Self.address(host, scope: scope)
        let sent = data.withUnsafeBytes { bytes in
            withUnsafePointer(to: &address) {
                Self.withSockaddr($0) { sendto(descriptor, bytes.baseAddress, bytes.count, 0, $0, $1) }
            }
        }
        // EHOSTUNREACH is also how macOS refuses without the Local Network permission.
        if sent < 0 { Self.log.info("Can't reach a linked device: \(errno, privacy: .public)") }
    }

    func traffic(_ completion: @escaping (UInt64?) -> Void) {
        let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.universalcontrol").first
        guard let pid = agent?.processIdentifier else { return completion(nil) }
        DispatchQueue.global(qos: .utility).async {
            let bytes = Self.traffic(of: pid)
            DispatchQueue.main.async { completion(bytes) }
        }
    }

    /// Only a system tool can read another process's byte counts.
    private static func traffic(of pid: pid_t) -> UInt64? {
        let tool = Process()
        let output = Pipe()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        tool.arguments = ["-P", "-L", "1", "-x", "-J", "bytes_in,bytes_out", "-p", String(pid)]
        tool.standardOutput = output
        tool.standardError = FileHandle.nullDevice
        tool.standardInput = FileHandle.nullDevice
        guard (try? tool.run()) != nil else { return nil }
        // It takes 5 s to answer.
        let deadline = DispatchWorkItem { tool.terminate() }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10, execute: deadline)
        let text = String(bytes: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        tool.waitUntilExit()
        deadline.cancel()
        guard let line = text.split(separator: "\n").first(where: { $0.contains(".\(pid),") }) else { return nil }
        let counts = line.split(separator: ",").dropFirst().compactMap { UInt64($0) }
        return counts.count == 2 ? counts[0] &+ counts[1] : nil
    }

    private func receive() {
        var buffer = [UInt8](repeating: 0, count: 64)
        // Bounded: a flood must not hold up the main thread; the rest comes with the next event.
        for _ in 0..<8 where descriptor >= 0 {
            var address = sockaddr_in6()
            var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
            let count = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(descriptor, &buffer, buffer.count, 0, $0, &length)
                }
            }
            guard count >= 0 else { return }
            guard count == LinkMessage.size, address.sin6_port == Self.port.bigEndian else { continue }
            let peer = Self.name(address.sin6_addr, scope: address.sin6_scope_id)
            receiver?.received(Data(buffer.prefix(count)), from: peer)
        }
    }

    private static func address(_ host: in6_addr, scope: UInt32) -> sockaddr_in6 {
        sockaddr_in6(
            sin6_len: UInt8(MemoryLayout<sockaddr_in6>.size), sin6_family: sa_family_t(AF_INET6),
            sin6_port: port.bigEndian, sin6_flowinfo: 0, sin6_addr: host, sin6_scope_id: scope
        )
    }

    private static func withSockaddr<T>(
        _ address: UnsafePointer<sockaddr_in6>, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T
    ) -> T {
        address.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            body($0, socklen_t(MemoryLayout<sockaddr_in6>.size))
        }
    }

    private static func name(_ host: in6_addr, scope: UInt32) -> String {
        var host = host
        var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        inet_ntop(AF_INET6, &host, &text, socklen_t(text.count))
        return "\(String(cString: text))%\(scope)"
    }

    private static func connections(of pid: pid_t) -> Set<String> {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let wanted = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard wanted > 0 else { return [] }
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(wanted) / stride)
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * stride))
        return files.prefix(Int(max(bytes, 0)) / stride).reduce(into: []) { found, file in
            guard file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else { return }
            var socket = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &socket, size) == size,
                  socket.psi.soi_kind == Int32(SOCKINFO_TCP),
                  socket.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_ESTABLISHED) else { return }
            if let name = linkedName(socket.psi.soi_proto.pri_tcp.tcpsi_ini) { found.insert(name) }
        }
    }

    /// The kernel keeps a link-local address's interface inside the address itself.
    /// `nil` for any other connection: linked devices are always reached directly.
    private static func linkedName(_ info: in_sockinfo) -> String? {
        guard info.insi_vflag & UInt8(INI_IPV6) != 0 else { return nil }
        var host = info.insi_faddr.ina_6
        let scope = withUnsafeMutableBytes(of: &host) { bytes -> UInt32 in
            guard bytes[0] == 0xfe, bytes[1] & 0xc0 == 0x80 else { return 0 }
            defer { bytes[2] = 0; bytes[3] = 0 }
            return UInt32(bytes[2]) << 8 | UInt32(bytes[3])
        }
        return scope == 0 ? nil : name(host, scope: scope)
    }
}
