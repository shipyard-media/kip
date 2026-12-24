import Foundation
import Observation
#if canImport(Security)
import Security
#endif

/// The keys behind Allow on an iPhone or iPad (kip#226), in this device's own Keychain: on the
/// iPhone, one for each Mac whose code it scanned; on a Mac, one for each iPhone or iPad that
/// may allow commands there. They never go to the agent.
@MainActor
@Observable
public final class CommandKeys {
    public static let shared = CommandKeys()

    /// The Macs this device may allow commands on.
    public private(set) var macs: [CommandLink]
    /// The devices that may allow commands on this Mac.
    public private(set) var devices: [LinkedCommandDevice]

    private init() {
        macs = Self.read("macs")
        devices = Self.read("devices")
    }

    /// A second scan of the same Mac's code replaces the first. False when it couldn't be kept.
    @discardableResult
    public func add(_ link: CommandLink) -> Bool {
        let next = macs.filter { $0.mac != link.mac } + [link]
        guard Self.write(next, "macs") else { return false }
        macs = next
        return true
    }

    public func remove(_ link: CommandLink) {
        macs.removeAll { $0.mac == link.mac }
        Self.write(macs, "macs")
    }

    @discardableResult
    public func add(_ device: LinkedCommandDevice) -> Bool {
        guard Self.write(devices + [device], "devices") else { return false }
        devices.append(device)
        return true
    }

    public func remove(_ device: LinkedCommandDevice) {
        devices.removeAll { $0.id == device.id }
        Self.write(devices, "devices")
    }

    #if canImport(Security)
    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.toddw.Kip.commands",
            kSecAttrAccount as String: account,
        ]
    }

    private static func read<T: Decodable>(_ account: String) -> [T] {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data
        else { return [] }
        return (try? JSONDecoder().decode([T].self, from: data)) ?? []
    }

    @discardableResult
    private static func write<T: Encodable>(_ items: [T], _ account: String) -> Bool {
        let q = query(account)
        SecItemDelete(q as CFDictionary)
        guard !items.isEmpty else { return true }
        guard let data = try? JSONEncoder().encode(items) else { return false }
        var add = q
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
    #else
    private static func read<T: Decodable>(_ account: String) -> [T] { [] }
    @discardableResult
    private static func write<T: Encodable>(_ items: [T], _ account: String) -> Bool { false }
    #endif
}
