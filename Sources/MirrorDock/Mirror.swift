import Foundation

/// Everything the mirror needs, read from stored settings at start time.
struct MirrorOptions {
    var maxSize: Int
    var bitrateMbps: Int
    var maxFps: Int
    var audio: Bool
    var turnScreenOff: Bool
    var alwaysOnTop: Bool
    var fullscreen: Bool
    var stayAwake: Bool
}

/// Runs scrcpy and reports its output.
///
/// scrcpy is the engine rather than a hand-written decoder on purpose: its device-side
/// server speaks a socket protocol and sustains 30-60 fps. The capture tools built into
/// adb are unusable for live mirroring - `screenrecord` buffers and stalls a fixed ~36 s
/// before flushing anything, and `screencap` manages barely 1 fps.
final class Mirror {

    var onLog: ((String) -> Void)?
    var onExit: (() -> Void)?
    private(set) var isRunning = false
    private var process: Process?

    static let executable: String = {
        for candidate in ["/opt/homebrew/bin/scrcpy", "/usr/local/bin/scrcpy"]
        where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        return "/opt/homebrew/bin/scrcpy"
    }()

    static var isInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: executable)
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
            "--max-fps", String(options.maxFps)
        ]
        if !options.audio { args.append("--no-audio") }
        if options.turnScreenOff { args.append("--turn-screen-off") }
        if options.alwaysOnTop { args.append("--always-on-top") }
        if options.fullscreen { args.append("--fullscreen") }
        if options.stayAwake { args.append("--stay-awake") }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: Mirror.executable)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let text = String(decoding: data, as: UTF8.self)
            DispatchQueue.main.async { self?.onLog?(text) }
        }

        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                self?.isRunning = false
                pipe.fileHandleForReading.readabilityHandler = nil
                self?.onExit?()
            }
        }

        do {
            try p.run()
            process = p
            isRunning = true
            onLog?("scrcpy \(args.joined(separator: " "))\n")
        } catch {
            onLog?("Could not start scrcpy: \(error.localizedDescription)\n")
        }
    }

    func stop() {
        process?.terminate()
        process = nil
        isRunning = false
    }
}

/// Polls adb so the UI can follow the cable being plugged in, removed, or replaced by Wi-Fi.
final class DeviceMonitor {

    var onChange: (([Device], String) -> Void)?
    private var timer: Timer?
    private var busy = false

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func refresh() {
        guard !busy else { return }
        busy = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let serials = Adb.attachedSerials()
            let found = serials.compactMap { Adb.info($0) }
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
                self.onChange?(found, status)
                self.busy = false
            }
        }
    }

    func invalidate() {
        timer?.invalidate()
        timer = nil
    }
}
