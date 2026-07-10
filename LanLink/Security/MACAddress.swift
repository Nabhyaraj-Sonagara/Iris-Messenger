import Foundation
import CryptoKit
import Darwin

/// Retrieves the local device's hardware MAC address to use as LanLink's
/// user ID.
///
/// IMPORTANT NETWORKING NOTE: application-layer sockets ride on IP, not on
/// MAC addresses — you cannot dial a MAC. LanLink therefore uses the MAC
/// purely as a stable *identity*: it is advertised in the Bonjour TXT record
/// and exchanged during the E2EE handshake, while the actual transport
/// resolves peers to IP endpoints via mDNS (or manual entry).
enum MACAddress {

    /// The identity this device broadcasts. Falls back to a persisted,
    /// locally-administered random MAC if the hardware address is
    /// unavailable (so the ID stays stable across launches either way).
    static func current() -> String {
        primary() ?? stableFallback()
    }

    /// Reads the primary Ethernet/Wi-Fi interface's hardware address via
    /// `getifaddrs` + `AF_LINK` (sockaddr_dl). Unlike iOS, macOS apps —
    /// including sandboxed ones — may read real interface MAC addresses.
    static func primary() -> String? {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return nil }
        defer { freeifaddrs(ifaddrPtr) }

        var candidates: [String: String] = [:] // interface name -> MAC
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cursor {
            defer { cursor = ifa.pointee.ifa_next }
            guard let sa = ifa.pointee.ifa_addr,
                  sa.pointee.sa_family == UInt8(AF_LINK) else { continue }

            let name = String(cString: ifa.pointee.ifa_name)
            let dlPtr = UnsafeRawPointer(sa).assumingMemoryBound(to: sockaddr_dl.self)
            let nameLength = Int(dlPtr.pointee.sdl_nlen)
            let addrLength = Int(dlPtr.pointee.sdl_alen)
            guard addrLength == 6 else { continue }

            // sockaddr_dl is variable-length: the link-layer address bytes
            // live immediately after the interface name inside sdl_data.
            let raw = UnsafeRawPointer(dlPtr)
            let dataOffset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data)!
            let totalLength = Int(dlPtr.pointee.sdl_len)
            guard dataOffset + nameLength + addrLength <= totalLength else { continue }

            let bytes = (0..<addrLength).map {
                raw.load(fromByteOffset: dataOffset + nameLength + $0, as: UInt8.self)
            }
            guard bytes.contains(where: { $0 != 0 }) else { continue }
            candidates[name] = bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
        }

        // en0 is the built-in Wi-Fi/Ethernet on effectively every Mac.
        for preferred in ["en0", "en1"] {
            if let mac = candidates[preferred] { return mac }
        }
        return candidates
            .filter { $0.key.hasPrefix("en") }
            .sorted { $0.key < $1.key }
            .first?.value ?? candidates.values.sorted().first
    }

    /// Locally-administered random MAC (first octet 0x02), generated once
    /// and persisted so the device keeps a stable identity even when the
    /// hardware address can't be read.
    static func stableFallback() -> String {
        let key = "LanLink.fallbackMAC"
        if let saved = UserDefaults.standard.string(forKey: key) { return saved }
        var bytes = (0..<6).map { _ in UInt8.random(in: 0...255) }
        bytes[0] = 0x02
        let mac = bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
        UserDefaults.standard.set(mac, forKey: key)
        return mac
    }

    /// Privacy-preserving alternative identity: a SHA-256 digest of the MAC.
    /// To avoid broadcasting the raw hardware address on the LAN, swap this
    /// in for `current()` when building `LocalIdentity` — everything else
    /// (discovery, handshake, key derivation) works unchanged because the
    /// ID is treated as an opaque string throughout.
    static func hashedIdentifier(for mac: String) -> String {
        let digest = SHA256.hash(data: Data(normalize(mac).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func isValid(_ string: String) -> Bool {
        let pattern = "^([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}$"
        return string.range(of: pattern, options: .regularExpression) != nil
    }

    /// Canonical form: uppercase, colon-separated.
    static func normalize(_ string: String) -> String {
        string
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: ":")
            .uppercased()
    }
}

/// The local device's identity, built once at startup.
struct LocalIdentity {
    /// Formatted hardware MAC — LanLink's user ID (e.g. "A4:83:E7:2B:19:F0").
    let macAddress: String
    /// SHA-256 of the MAC; see `MACAddress.hashedIdentifier(for:)`.
    let hashedID: String
    /// Human-readable machine name shown to peers ("Nabhya's MacBook Pro").
    let displayName: String

    init() {
        let mac = MACAddress.normalize(MACAddress.current())
        self.macAddress = mac
        self.hashedID = MACAddress.hashedIdentifier(for: mac)
        self.displayName = Host.current().localizedName ?? "Mac"
    }
}
