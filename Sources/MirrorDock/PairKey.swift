import Foundation

/// Decodes the short key the Android companion app shows on screen.
///
/// A key has to be easy to read off a phone and type on a Mac, so the addresses are packed
/// as bytes, not text:
///
///   [0]      format version (2)
///   [1...4]  LAN address      (0.0.0.0 when absent)
///   [5...8]  private VPN address, e.g. Tailscale (0.0.0.0 when absent)
///   [9][10]  ADB port, big endian
///   [11]     CRC-8 of the first eleven bytes
///
/// Twelve bytes is exactly 20 characters of base32, shown as `MD-XXXX-…` in five groups.
/// Nothing is stored on a server: the key is a self-contained description of where the
/// phone can be reached, and it is decoded locally.
enum PairKey {

    struct Endpoints {
        /// Address on the phone's own Wi-Fi network.
        let lan: String
        /// Address on a private VPN (Tailscale hands out 100.64.0.0/10 addresses).
        let vpn: String
        let port: Int

        /// A private VPN address is reachable from anywhere; the LAN address answers
        /// instantly when both devices share a network, so it is the fallback. Every
        /// candidate is probed with a short TCP connect first, because `adb connect` itself
        /// waits about 75 seconds on an address that never answers.
        var candidates: [String] {
            [vpn, lan]
                .filter { !$0.isEmpty && $0 != "0.0.0.0" }
                .map { "\($0):\(port)" }
        }
    }

    // ------------------------------------------------------------- alphabet

    /// 32 symbols with no lookalikes: no 0 (looks like O), no 1 (looks like I or L).
    /// Crockford's alphabet used the digits 0 and 1, which is technically unambiguous
    /// because O, I and L are excluded - but on a phone screen "0" still reads as "O", so
    /// this set drops those digits entirely.
    private static let alphabet = Array("23456789ABCDEFGHJKLMNPQRSTUVWXYZ")

    /// The alphabet used by earlier keys, kept so a key copied before the update still works.
    private static let legacyAlphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    private static func base32(_ bytes: [UInt8]) -> String {
        var out = ""
        var buffer = 0
        var bits = 0
        for byte in bytes {
            buffer = (buffer << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                out.append(alphabet[(buffer >> bits) & 31])
            }
            buffer &= (1 << bits) - 1
        }
        if bits > 0 {
            out.append(alphabet[(buffer << (5 - bits)) & 31])
        }
        return out
    }

    private static func unbase32(_ text: String, alphabet table: [Character]) -> [UInt8]? {
        let forgiving = table == legacyAlphabet
        var bytes: [UInt8] = []
        var buffer = 0
        var bits = 0
        for raw in text.uppercased() {
            var character = raw
            if forgiving {
                switch raw {
                case "O": character = "0"
                case "I", "L": character = "1"
                default: break
                }
            }
            guard let value = table.firstIndex(of: character) else { return nil }
            buffer = (buffer << 5) | value
            bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8((buffer >> bits) & 0xFF))
                buffer &= (1 << bits) - 1
            }
        }
        return bytes.isEmpty ? nil : bytes
    }

    /// CRC-8/ATM, enough to catch a mistyped character without making the key longer.
    private static func crc8(_ bytes: ArraySlice<UInt8>) -> UInt8 {
        var value: UInt8 = 0
        for byte in bytes {
            value ^= byte
            for _ in 0..<8 {
                value = (value & 0x80) != 0 ? (value << 1) ^ 0x07 : (value << 1)
            }
        }
        return value
    }

    // ---------------------------------------------------------------- octets

    private static func octets(_ address: String) -> [UInt8] {
        let parts = address.split(separator: ".").compactMap { UInt8($0) }
        return parts.count == 4 ? parts : [0, 0, 0, 0]
    }

    private static func address(_ bytes: ArraySlice<UInt8>) -> String {
        bytes.map(String.init).joined(separator: ".")
    }

    // --------------------------------------------------------------- decode

    static func decode(_ raw: String) -> Endpoints? {
        var text = raw.uppercased().filter { $0.isLetter || $0.isNumber }
        if text.hasPrefix("MD") { text.removeFirst(2) }

        if let bytes = unbase32(text, alphabet: alphabet), let endpoints = binary(bytes) {
            return endpoints
        }
        // A key printed before the alphabet changed is 40 bytes of packed text, never the
        // 12-byte binary form, so trying the old table second cannot shadow a new key.
        if let bytes = unbase32(text, alphabet: legacyAlphabet) {
            if let endpoints = binary(bytes) { return endpoints }
            return legacyText(bytes)
        }
        return nil
    }

    private static func binary(_ bytes: [UInt8]) -> Endpoints? {
        guard bytes.count == 12, bytes[0] == 2 else { return nil }
        guard crc8(bytes[0...10]) == bytes[11] else { return nil }
        let port = Int(bytes[9]) << 8 | Int(bytes[10])
        guard port > 0 else { return nil }
        return Endpoints(lan: address(bytes[1...4]),
                         vpn: address(bytes[5...8]),
                         port: port)
    }

    /// Version 1 keys were base32 text (`1|lan|vpn|wan|port|crc`) and ran to 68 characters.
    private static func legacyText(_ bytes: [UInt8]) -> Endpoints? {
        guard let text = String(bytes: bytes, encoding: .utf8) else { return nil }
        let fields = text.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 6, fields[0] == "1" else { return nil }
        let payload = fields[0...3].joined(separator: "|")
        let table = (0..<256).map { index -> UInt32 in
            var value = UInt32(index)
            for _ in 0..<8 {
                value = (value & 1) != 0 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
            }
            return value
        }
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in Array(payload.utf8) {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        guard fields[5].uppercased() == String(format: "%08X", crc ^ 0xFFFF_FFFF) else {
            return nil
        }
        let port = Int(fields[4]) ?? 5555
        guard port > 0, port < 65_536 else { return nil }
        return Endpoints(lan: fields[1], vpn: fields[2], port: port)
    }

    // --------------------------------------------------------------- encode

    static func encode(_ endpoints: Endpoints) -> String {
        var bytes: [UInt8] = [2]
        bytes += octets(endpoints.lan)
        bytes += octets(endpoints.vpn)
        bytes += [UInt8(endpoints.port >> 8), UInt8(endpoints.port & 0xFF)]
        bytes.append(crc8(bytes[0...10]))

        let encoded = base32(bytes)
        var grouped: [String] = []
        var index = encoded.startIndex
        while index < encoded.endIndex {
            let end = encoded.index(index, offsetBy: 4, limitedBy: encoded.endIndex) ?? encoded.endIndex
            grouped.append(String(encoded[index..<end]))
            index = end
        }
        return "MD-" + grouped.joined(separator: "-")
    }

    /// A readable summary for the log, e.g. "2 addresses, port 5555".
    static func describe(_ endpoints: Endpoints) -> String {
        let count = endpoints.candidates.count
        return "\(count) address\(count == 1 ? "" : "es"), port \(endpoints.port)"
    }
}
