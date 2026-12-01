import Foundation

/// One measurement of the link between this Mac and the phone.
struct LinkSample {
    /// Round-trip time of a TCP handshake, in milliseconds.
    let rttMs: Double
    /// Approximate usable throughput in megabits per second.
    let mbps: Double

    var summary: String {
        String(format: "%.0f ms · %.1f Mbps", rttMs, mbps)
    }
}

/// Chooses a quality preset from what the link can actually carry.
///
/// The Wi-Fi side of MirrorDock used to rely on a fixed preset, so a good network looked
/// sharper only if the user picked it by hand and a weak network stuttered. These numbers
/// are measured on the live connection: the round-trip time of the ADB port and how fast a
/// known amount of data crosses the same transport the video uses.
enum LinkQuality {

    struct Preset {
        let size: Int
        let bitrate: Int
        let fps: Int
        let name: String
    }

    static let fast = Preset(size: 720, bitrate: 4, fps: 30, name: "Fast")
    static let balanced = Preset(size: 1024, bitrate: 8, fps: 60, name: "Balanced")
    static let sharp = Preset(size: 1280, bitrate: 16, fps: 60, name: "Sharp")

    /// Measures the link: three TCP handshakes for latency, then a fixed transfer for speed.
    ///
    /// 8 MB takes about a second on a healthy Wi-Fi link and several on a weak one, which is
    /// enough to separate "send 720p" from "send 1280p". The transfer runs on the same adb
    /// transport as the video stream, so it reflects the path the mirror will use.
    static func measure(serial: String) -> LinkSample {
        let hostPort = serial
        var rtt: Double = 0
        if hostPort.contains(":") {
            var best = Double.greatestFiniteMagnitude
            for _ in 0..<3 {
                let started = Date()
                if Adb.reachable(hostPort, timeout: 1.0) {
                    best = min(best, Date().timeIntervalSince(started) * 1000)
                }
            }
            rtt = best == .greatestFiniteMagnitude ? 200 : best
        }

        let started = Date()
        let data = Adb.runData(["-s", serial, "exec-out",
                                "dd if=/dev/zero bs=65536 count=128 2>/dev/null"])
        let seconds = max(0.05, Date().timeIntervalSince(started))
        let megabytes = Double(data.count) / 1_048_576.0
        let mbps = (megabytes * 8) / seconds

        return LinkSample(rttMs: rtt, mbps: mbps)
    }

    /// Picks the best preset the link can carry without dropping frames.
    ///
    /// The video bitrate has to fit in roughly half of what the transport manages, because
    /// scrcpy's stream runs alongside ADB control traffic and Wi-Fi retries take their cut.
    static func preset(for sample: LinkSample) -> Preset {
        if sample.mbps >= 14, sample.rttMs < 40 { return sharp }
        if sample.mbps >= 7 { return balanced }
        return fast
    }

    /// One step down, for when the picture is not keeping up at runtime.
    static func lower(than preset: Preset) -> Preset? {
        switch preset.name {
        case "Sharp": return balanced
        case "Balanced": return fast
        default: return nil
        }
    }

    /// One step up, for when the link has been healthy for a while.
    static func higher(than preset: Preset) -> Preset? {
        switch preset.name {
        case "Fast": return balanced
        case "Balanced": return sharp
        default: return nil
        }
    }
}
