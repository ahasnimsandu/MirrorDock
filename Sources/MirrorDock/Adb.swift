import Foundation

/// A phone currently reachable over USB or Wi-Fi.
struct Device: Identifiable, Equatable {
    let serial: String
    let model: String
    let android: String
    let resolution: String
    let battery: Int

    var id: String { serial }

    /// Network transports look like "192.168.1.7:5555"; USB serials never contain a colon.
    var isWireless: Bool { serial.contains(":") }

    var transport: String { isWireless ? "Wi-Fi" : "USB" }
}

/// Thin wrapper over the adb binary. Every call is synchronous and short.
enum Adb {

    static let tool: String = {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/adb").path
        if FileManager.default.isExecutableFile(atPath: bundled) { return bundled }
        for candidate in ["/opt/homebrew/bin/adb", "/usr/local/bin/adb", "/usr/bin/adb"]
        where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        p.arguments = ["adb"]
        let pipe = Pipe()
        p.standardOutput = pipe
        try? p.run()
        p.waitUntilExit()
        let found = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(),
                           as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return found.isEmpty ? "/opt/homebrew/bin/adb" : found
    }()

    struct Result {
        let status: Int32
        let out: String
        let err: String
        var combined: String { (out + err).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Runs adb and collects both pipes without deadlocking on a full buffer.
    static func run(_ args: [String]) -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        do {
            try p.run()
        } catch {
            return Result(status: -1, out: "", err: "cannot launch adb: \(error.localizedDescription)")
        }

        let group = DispatchGroup()
        var out = Data()
        var err = Data()
        group.enter()
        DispatchQueue.global().async {
            out = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            err = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.wait()
        p.waitUntilExit()
        return Result(status: p.terminationStatus,
                      out: String(decoding: out, as: UTF8.self),
                      err: String(decoding: err, as: UTF8.self))
    }

    static func runData(_ args: [String]) -> Data {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return Data() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return data
    }

    /// A serial plus the state adb reports for it, so the UI can ask for a tap on the phone
    /// when it is "unauthorized" instead of just showing nothing.
    struct AttachedDevice {
        let serial: String
        let state: String
    }

    static func attachedStates() -> [AttachedDevice] {
        var found: [AttachedDevice] = []
        for line in run(["devices"]).out.split(separator: "\n") {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count >= 2 else { continue }
            let serial = parts[0].trimmingCharacters(in: .whitespaces)
            let state = parts[1].trimmingCharacters(in: .whitespaces)
            guard !serial.isEmpty, serial != "List of devices attached" else { continue }
            found.append(AttachedDevice(serial: serial, state: state))
        }
        return found
    }

    /// Serials of devices in the "device" state (not "unauthorized" or "offline").
    static func attachedSerials() -> [String] {
        var serials: [String] = []
        for line in run(["devices"]).out.split(separator: "\n") {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count >= 2 else { continue }
            if parts[1].trimmingCharacters(in: .whitespaces) == "device" {
                serials.append(String(parts[0]))
            }
        }
        return serials
    }

    static func info(_ serial: String) -> Device? {
        let model = run(["-s", serial, "shell", "getprop", "ro.product.model"]).out
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return nil }

        let android = run(["-s", serial, "shell", "getprop", "ro.build.version.release"]).out
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var resolution = "?"
        for line in run(["-s", serial, "shell", "wm", "size"]).out.split(separator: "\n")
        where line.contains("size:") {
            resolution = line.split(separator: ":").last?
                .trimmingCharacters(in: .whitespaces) ?? "?"
            break
        }

        var battery = -1
        for line in run(["-s", serial, "shell", "dumpsys", "battery"]).out.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("level:") {
                battery = Int(t.replacingOccurrences(of: "level:", with: "")
                    .trimmingCharacters(in: .whitespaces)) ?? -1
                break
            }
        }

        return Device(serial: serial, model: model, android: android,
                      resolution: resolution, battery: battery)
    }

    // ---------------------------------------------------------------- input

    static func key(_ serial: String, _ code: String) {
        _ = run(["-s", serial, "shell", "input", "keyevent", code])
    }

    static func rotate(_ serial: String) {
        let current = run(["-s", serial, "shell", "settings", "get", "system", "user_rotation"]).out
            .trimmingCharacters(in: .whitespacesAndNewlines)
        _ = run(["-s", serial, "shell", "settings", "put", "system", "accelerometer_rotation", "0"])
        _ = run(["-s", serial, "shell", "settings", "put", "system", "user_rotation",
                 current == "1" ? "0" : "1"])
    }

    static func volume(_ serial: String, up: Bool) {
        key(serial, up ? "KEYCODE_VOLUME_UP" : "KEYCODE_VOLUME_DOWN")
    }

    static func screenshot(_ serial: String) -> String? {
        let data = runData(["-s", serial, "exec-out", "screencap", "-p"])
        guard !data.isEmpty else { return nil }
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        let url = desktop.appendingPathComponent("MirrorDock-\(stamp).png")
        do {
            try data.write(to: url)
            return url.path
        } catch {
            return nil
        }
    }

    // ------------------------------------------------------------- wireless

    /// The phone's Wi-Fi IPv4 address, or nil when Wi-Fi is down.
    static func wifiAddress(_ serial: String) -> String? {
        let out = run(["-s", serial, "shell", "ip", "-f", "inet", "addr"]).out
        // Prefer wlan0, fall back to any non-loopback interface.
        var fallback: String?
        var currentInterface = ""
        for raw in out.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasSuffix(":") || line.contains(": <") {
                currentInterface = line
            }
            guard line.hasPrefix("inet ") else { continue }
            let address = line.split(separator: " ")[1].split(separator: "/").first.map(String.init) ?? ""
            if address.isEmpty || address.hasPrefix("127.") { continue }
            if currentInterface.contains("wlan") { return address }
            if fallback == nil { fallback = address }
        }
        return fallback
    }

    static func isWifiOn(_ serial: String) -> Bool {
        run(["-s", serial, "shell", "settings", "get", "global", "wifi_on"]).out
            .trimmingCharacters(in: .whitespacesAndNewlines) == "1"
    }

    /// Switches adbd to TCP mode. This restarts adbd, so the USB link blips.
    static func enableTcpip(_ serial: String, port: Int) -> Bool {
        let result = run(["-s", serial, "tcpip", String(port)])
        return result.combined.lowercased().contains("restarting in tcp")
            || result.combined.lowercased().contains("success")
            || result.status == 0
    }

    /// A plain TCP connect with a deadline.
    ///
    /// `adb connect` has no timeout of its own and sits for around 75 seconds on an address
    /// that never answers, which would freeze a key that carries several candidates. Probing
    /// the port first keeps every attempt under about a second.
    static func reachable(_ host: String, port: Int, timeout: TimeInterval = 1.2) -> Bool {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_STREAM,
                             ai_protocol: 0, ai_addrlen: 0, ai_canonname: nil,
                             ai_addr: nil, ai_next: nil)
        var info: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &info) == 0, let first = info else {
            return false
        }
        defer { freeaddrinfo(info) }
        guard let address = first.pointee.ai_addr, first.pointee.ai_addrlen > 0 else { return false }

        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }

        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        let result = Darwin.connect(fd, address, first.pointee.ai_addrlen)
        if result == 0 { return true }
        guard errno == EINPROGRESS else { return false }

        var writeSet = fd_set()
        // fd_set is a fixed 1024-bit bitmap on Darwin; a descriptor that large cannot be
        // tested with select(), and failing open here is harmless - adb still tries.
        guard fd < FD_SETSIZE else { return true }
        withUnsafeMutablePointer(to: &writeSet) { pointer in
            let raw = UnsafeMutableRawPointer(pointer)
            raw.initializeMemory(as: UInt8.self, repeating: 0, count: MemoryLayout<fd_set>.size)
        }
        let byteIndex = Int(fd) / 8
        withUnsafeMutablePointer(to: &writeSet) { pointer in
            let raw = UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: UInt8.self)
            raw[byteIndex] |= UInt8(1 << (Int(fd) % 8))
        }

        var timeoutValue = timeval(tv_sec: Int(timeout),
                                   tv_usec: Int32((timeout - Double(Int(timeout))) * 1_000_000))
        let ready = Darwin.select(fd + 1, nil, &writeSet, nil, &timeoutValue)
        guard ready > 0 else { return false }

        var soError: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard Darwin.getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &length) == 0 else { return false }
        return soError == 0
    }

    /// True when "host:port" answers a TCP connection right now.
    static func reachable(_ hostPort: String, timeout: TimeInterval = 1.2) -> Bool {
        let parts = hostPort.split(separator: ":")
        guard parts.count == 2, let port = Int(parts[1]) else { return false }
        return reachable(String(parts[0]), port: port, timeout: timeout)
    }

    static func connect(_ hostPort: String) -> String {
        // A phone that is off, asleep or behind a closed port would otherwise hold this call
        // for 75 seconds before adb gives up.
        guard reachable(hostPort) else {
            return "cannot reach \(hostPort) - no answer on that port"
        }
        // adb exits immediately; give adbd a moment to come back up after tcpip mode.
        Thread.sleep(forTimeInterval: 1.2)
        var firstMessage = run(["connect", hostPort]).combined

        // "already connected" is not proof of anything: adb keeps the transport from before
        // the cable was unplugged, so every later connect is a no-op and the phone never
        // appears in `adb devices`. That is exactly how a valid key looked like a dead
        // button. Drop the stale transport and connect for real.
        if firstMessage.localizedCaseInsensitiveContains("already connected"),
           !attachedSerials().contains(hostPort) {
            _ = run(["disconnect", hostPort])
            Thread.sleep(forTimeInterval: 0.6)
            firstMessage = run(["connect", hostPort]).combined
        }

        // A stale adb server can retain broken network transports and report
        // "No route to host" even when the Mac and phone are on the same LAN.
        // Restart the server once, then retry the requested address.
        if firstMessage.localizedCaseInsensitiveContains("no route to host") {
            _ = run(["kill-server"])
            _ = run(["start-server"])
            Thread.sleep(forTimeInterval: 0.5)
            let retry = run(["connect", hostPort])
            let retryMessage = retry.combined
            return retryMessage.isEmpty ? firstMessage : retryMessage
        }
        return firstMessage
    }

    static func pair(_ hostPort: String, code: String) -> String {
        run(["pair", hostPort, code]).combined
    }

    static func disconnect(_ hostPort: String) -> String {
        run(["disconnect", hostPort]).combined
    }

    /// A service advertised over mDNS, e.g. "adb-R58M66S6QHX\t_adb._tcp\t192.168.8.160:5555".
    struct MdnsService {
        let name: String
        let kind: String
        let address: String
    }

    /// Asks the mDNS backend what ADB services it has seen on the local network.
    /// This is what lets the app find the phone over Wi-Fi without a cable or a typed IP.
    static func discover() -> [MdnsService] {
        var found: [MdnsService] = []
        for line in run(["mdns", "services"]).out.split(separator: "\n") {
            let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count >= 3 else { continue }
            found.append(MdnsService(name: parts[0], kind: parts[1], address: parts[2]))
        }
        return found
    }

    /// Starts the mDNS discovery backend if it has not been used yet this session.
    static func startDiscovery() {
        _ = run(["mdns", "check"])
    }

    /// Returns adbd to USB-only mode and closes the wireless link.
    static func backToUsb() -> String {
        run(["usb"]).combined
    }

    // ---------------------------------------------------------- reverse port

    /// Maps a port on the phone's loopback to the same port on this Mac. The phone app dials
    /// 127.0.0.1 and the traffic arrives here, which is how notifications travel without any
    /// server or extra network permission.
    @discardableResult
    static func setReverse(_ serial: String, devicePort: Int) -> Bool {
        let result = run(["-s", serial, "reverse", "tcp:\(devicePort)", "tcp:\(devicePort)"])
        let combined = result.combined.lowercased()
        return result.status == 0 && !combined.contains("error") && !combined.contains("fail")
    }

    static func removeReverse(_ serial: String, devicePort: Int) {
        _ = run(["-s", serial, "reverse", "--remove", "tcp:\(devicePort)"])
    }
}
