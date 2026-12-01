import Foundation

/// Where the mirror window should sit, in scrcpy's top-left origin screen coordinates.
struct MirrorFrame {
    var x: Int
    var y: Int
    var width: Int
    var height: Int
}

/// Everything the mirror needs, read from stored settings at start time.
struct MirrorOptions {
    var maxSize: Int
    var bitrateMbps: Int
    var maxFps: Int
    var audio: Bool
    /// How much audio the player buffers before playing it. scrcpy's default is 50 ms, which
    /// underruns on a weak phone (the SM-A205F's software Opus encoder cannot keep up) and
    /// that underrun is exactly what a listener hears as crackling.
    var audioBufferMs: Int
    /// "aac" uses the phone's hardware encoder on Samsung; "opus" is software-only.
    var audioCodec: String
    var turnScreenOff: Bool
    var alwaysOnTop: Bool
    var fullscreen: Bool
    /// When set, the mirror opens borderless and fitted to this rectangle (the phone frame).
    var frame: MirrorFrame?
}

/// Runs scrcpy and reports its output.
///
/// scrcpy is the engine rather than a hand-written decoder on purpose: its device-side
/// server speaks a socket protocol and sustains 30-60 fps. The capture tools built into
/// adb are unusable for live mirroring - `screenrecord` buffers and stalls a fixed ~36 s
/// before flushing anything, and `screencap` manages barely 1 fps.
final class Mirror {

    var onLog: ((String) -> Void)?
    var onExit: ((Bool) -> Void)?
    /// Live framerate and dropped-frame count from scrcpy's own counter (--print-fps).
    var onFPS: ((Double, Int) -> Void)?
    private(set) var isRunning = false
    private var process: Process?
    private var intentionalStops = Set<ObjectIdentifier>()

    static let executable: String = {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/scrcpy").path
        if FileManager.default.isExecutableFile(atPath: bundled) { return bundled }
        for candidate in ["/opt/homebrew/bin/scrcpy", "/usr/local/bin/scrcpy"]
        where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        return "/opt/homebrew/bin/scrcpy"
    }()

    static var isInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: executable)
    }

    /// True when the mirror window is pinned to the phone frame.
    private(set) var fitted = false

    private static let fpsExpression = try? NSRegularExpression(
        pattern: "([0-9]+(?:\\.[0-9]+)?)\\s*fps", options: [.caseInsensitive])

    private static let skippedExpression = try? NSRegularExpression(
        pattern: "\\(\\+([0-9]+) frames skipped\\)", options: [.caseInsensitive])

    /// Frames scrcpy had to drop because the link could not carry them.
    private static func skippedCount(in text: String) -> Int {
        guard let expression = skippedExpression else { return 0 }
        let range = NSRange(text.startIndex..., in: text)
        var total = 0
        for match in expression.matches(in: text, range: range) {
            guard let captured = Range(match.range(at: 1), in: text),
                  let value = Int(text[captured]) else { continue }
            total = value
        }
        return total
    }

    func start(serial: String, model: String, options: MirrorOptions) {
        guard !isRunning else { return }
        guard Mirror.isInstalled else {
            onLog?("scrcpy not found at \(Mirror.executable)\nInstall it with:  brew install scrcpy\n")
            return
        }

        var args = [
            "--serial", serial,
            "--window-title", "\(model) - MirrorDock",
            "--max-size", String(options.maxSize),
            "--video-bit-rate", "\(options.bitrateMbps)M",
            "--max-fps", String(options.maxFps),
            "--print-fps"
        ]
        if options.audio {
            args.append("--audio-codec=\(options.audioCodec)")
            args.append("--audio-buffer=\(options.audioBufferMs)")
        } else {
            args.append("--no-audio")
        }
        if options.turnScreenOff { args.append("--turn-screen-off") }
        if options.alwaysOnTop { args.append("--always-on-top") }
        // Deliberately no --stay-awake: it works by setting Android's "stay on while plugged
        // in" to 7, which lights the phone's screen whenever a cable is attached - the exact
        // opposite of what this app is for - and it survives the end of the session.

        // Fitted mode: a normal window (title bar and borders kept, so it can be dragged
        // and closed) sized and placed over the phone frame.
        // A fullscreen request and a fitted frame are mutually exclusive.
        if let frame = options.frame {
            args.append("--window-x"); args.append(String(frame.x))
            args.append("--window-y"); args.append(String(frame.y))
            args.append("--window-width"); args.append(String(frame.width))
            args.append("--window-height"); args.append(String(frame.height))
        } else if options.fullscreen {
            args.append("--fullscreen")
        }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: Mirror.executable)
        p.arguments = args
        var environment = ProcessInfo.processInfo.environment
        let adbDirectory = URL(fileURLWithPath: Adb.tool).deletingLastPathComponent().path
        let searchPath = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["PATH"] = ([adbDirectory] + searchPath.split(separator: ":").map(String.init))
            .reduce(into: [String]()) { paths, path in
                if !paths.contains(path) { paths.append(path) }
            }.joined(separator: ":")
        let bundledServer = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/share/scrcpy/scrcpy-server").path
        if FileManager.default.isReadableFile(atPath: bundledServer) {
            environment["SCRCPY_SERVER_PATH"] = bundledServer
        }
        p.environment = environment
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let text = String(decoding: data, as: UTF8.self)
            DispatchQueue.main.async { self?.onLog?(text) }
            // scrcpy prints "INFO: 60 fps" every second once playback starts; that number is
            // what the quality controller watches.
            guard let expression = Mirror.fpsExpression else { return }
            let range = NSRange(text.startIndex..., in: text)
            let skipped = Mirror.skippedCount(in: text)
            for match in expression.matches(in: text, range: range) {
                guard let captured = Range(match.range(at: 1), in: text),
                      let value = Double(text[captured]) else { continue }
                DispatchQueue.main.async { self?.onFPS?(value, skipped) }
            }
        }

        let processID = ObjectIdentifier(p)
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                let intentional = self?.intentionalStops.remove(processID) != nil
                self?.isRunning = false
                pipe.fileHandleForReading.readabilityHandler = nil
                self?.onExit?(intentional)
            }
        }

        do {
            try p.run()
            process = p
            isRunning = true
            fitted = options.frame != nil
            onLog?("scrcpy \(args.joined(separator: " "))\n")
        } catch {
            onLog?("Could not start scrcpy: \(error.localizedDescription)\n")
        }
    }

    func stop() {
        if let process { intentionalStops.insert(ObjectIdentifier(process)) }
        process?.terminate()
        process = nil
        isRunning = false
    }
}

/// Polls adb so the UI can follow the cable being plugged in, removed, or replaced by Wi-Fi.
final class DeviceMonitor {

    var onChange: (([Device], String, [Adb.AttachedDevice]) -> Void)?
    private var timer: Timer?
    private var busy = false
    /// Device details are cached by serial. Re-reading them costs four adb shell round trips
    /// per device, and those share the ADB channel with the video stream - polling them every
    /// few seconds was stealing bandwidth from the mirror and showing up as stutter.
    private var cached: [String: Device] = [:]

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func refresh() {
        guard !busy else { return }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let states = Adb.attachedStates()
            let serials = states.filter { $0.state == "device" }.map(\.serial)
            var found: [Device] = []
            for serial in serials {
                if let known = self?.cached[serial] {
                    found.append(known)
                } else if let info = Adb.info(serial) {
                    self?.cached[serial] = info
                    found.append(info)
                }
            }
            // Forget phones that went away, so a replacement is read fresh.
            let present = Set(serials)
            self?.cached = self?.cached.filter { present.contains($0.key) } ?? [:]
            DispatchQueue.main.async {
                guard let self else { return }
                let status: String
                if !found.isEmpty {
                    status = "Connected"
                } else if serials.isEmpty {
                    status = "No device - plug the phone in, or connect over Wi-Fi."
                } else {
                    status = "Device present but unauthorized - check the phone screen."
                }
                self.onChange?(found, status, states)
                self.busy = false
            }
        }
    }

    func invalidate() {
        timer?.invalidate()
        timer = nil
    }
}
