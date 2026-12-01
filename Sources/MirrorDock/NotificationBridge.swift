import Foundation
import Network
import UserNotifications

/// One notification that arrived from the phone.
struct PhoneNotification: Identifiable {
    let id = UUID()
    /// Android's own notification key, so an update replaces the banner instead of stacking.
    let key: String
    let app: String
    let title: String
    let text: String
    let at: Date
}

/// Carries Android notifications to macOS.
///
/// The phone app opens a socket to its own loopback address; `adb reverse` forwards that port
/// back to this Mac, so the same code path works over USB and over Wi-Fi without a server in
/// between. Notifications are posted through UNUserNotificationCenter, and are also handed to
/// the UI so they are visible even when macOS refuses to show them.
final class NotificationBridge {

    static let port: UInt16 = 8766

    var onStatus: ((String) -> Void)?
    var onNotification: ((PhoneNotification) -> Void)?
    private(set) var isRunning = false

    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var buffers: [ObjectIdentifier: Data] = [:]
    private var authorised = false
    private var serial: String?
    private var starting = false
    /// When `adb reverse` fails (for example the phone dropped off), do not retry it on every
    /// device poll: each attempt is a blocking process spawn on the same ADB channel the video
    /// uses, and the poll runs every five seconds.
    private var lastFailure: Date?
    private static let retryDelay: TimeInterval = 20

    // ----------------------------------------------------------- lifecycle

    func requestAuthorisation() {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, error in
                DispatchQueue.main.async {
                    self?.authorised = granted
                    if granted {
                        self?.onStatus?("Mac notifications allowed.")
                    } else if let error {
                        self?.onStatus?("macOS refused notifications (\(error.localizedDescription)); they still appear in the list.")
                    } else {
                        self?.onStatus?("macOS notifications are off for MirrorDock; they still appear in the list.")
                    }
                }
            }
    }

    func start(serial: String) {
        if isRunning, self.serial == serial { return }
        if starting, self.serial == serial { return }
        if self.serial == serial, let lastFailure,
           Date().timeIntervalSince(lastFailure) < Self.retryDelay { return }

        stop()
        self.serial = serial
        starting = true

        // Off the main thread: this spawns adb, and start() is called from a five-second
        // device poll that also has to keep the window responsive.
        let port = Int(Self.port)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let mapped = Adb.setReverse(serial, devicePort: port)
            DispatchQueue.main.async {
                guard let self else { return }
                self.starting = false
                guard mapped else {
                    self.lastFailure = Date()
                    self.onStatus?("Could not bridge notifications: adb reverse failed on \(serial).")
                    return
                }
                self.lastFailure = nil
                self.openListener()
            }
        }
    }

    private func openListener() {
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            parameters.requiredLocalEndpoint = .hostPort(
                host: .ipv4(.loopback),
                port: NWEndpoint.Port(rawValue: Self.port)!)

            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.onStatus?("Notification channel open - turn it on in MirrorDock Link on the phone.")
                case .failed(let error):
                    self?.onStatus?("Notification channel failed: \(error.localizedDescription)")
                default:
                    break
                }
            }
            listener.start(queue: .main)
            self.listener = listener
            isRunning = true
            requestAuthorisation()
        } catch {
            onStatus?("Notification channel failed: \(error.localizedDescription)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        buffers.removeAll()
        let previous = serial
        serial = nil
        isRunning = false
        starting = false
        guard let previous else { return }
        DispatchQueue.global(qos: .utility).async {
            Adb.removeReverse(previous, devicePort: Int(Self.port))
        }
    }

    // ------------------------------------------------------------ receiving

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        buffers[id] = Data()

        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.drop(id) }
        }
        connection.start(queue: .main)
        receive(connection, id: id)
    }

    private func drop(_ id: ObjectIdentifier) {
        connections[id]?.cancel()
        connections.removeValue(forKey: id)
        buffers.removeValue(forKey: id)
    }

    private func receive(_ connection: NWConnection, id: ObjectIdentifier) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) {
            [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.buffers[id, default: Data()].append(data)
                self.drain(id)
            }
            if isComplete || error != nil {
                self.drop(id)
                return
            }
            self.receive(connection, id: id)
        }
    }

    /// The phone writes one JSON object per line, so partial reads are gathered until a
    /// newline arrives.
    private func drain(_ id: ObjectIdentifier) {
        guard var buffer = buffers[id] else { return }
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer = buffer[buffer.index(after: newline)...]
            if let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] {
                handle(object)
            }
        }
        // A peer that never sends a newline must not grow this without limit.
        buffers[id] = buffer.count > 262_144 ? Data() : buffer
    }

    private func handle(_ object: [String: Any]) {
        let app = (object["app"] as? String) ?? "Android"
        let title = (object["title"] as? String) ?? ""
        let text = (object["text"] as? String) ?? ""
        let key = (object["key"] as? String) ?? UUID().uuidString
        guard !title.isEmpty || !text.isEmpty else { return }

        let notification = PhoneNotification(key: key, app: app, title: title,
                                             text: text, at: Date())
        onNotification?(notification)
        post(notification)
    }

    private func post(_ notification: PhoneNotification) {
        guard authorised else { return }
        let content = UNMutableNotificationContent()
        content.title = notification.title.isEmpty ? notification.app : notification.title
        if !notification.app.isEmpty { content.subtitle = notification.app }
        content.body = notification.text
        content.sound = .default
        if #available(macOS 12.0, *) { content.interruptionLevel = .active }
        // Using Android's key as the request identifier means an edited notification replaces
        // the old banner instead of adding a duplicate.
        let request = UNNotificationRequest(identifier: notification.key,
                                            content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
