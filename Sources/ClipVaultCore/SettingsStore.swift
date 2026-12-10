import Foundation

public final class SettingsStore: @unchecked Sendable {
    public static let didChangeNotification = Notification.Name("com.ellison.clipvault.settingsDidChange")

    private let defaults: UserDefaults
    private let key: String
    private let lock = NSLock()
    private var cached: AppSettings

    public init(defaults: UserDefaults = .standard, key: String = "clipvault.settings.v1") {
        self.defaults = defaults
        self.key = key
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            self.cached = decoded
        } else {
            self.cached = .default
        }
    }

    public var settings: AppSettings {
        lock.lock()
        defer { lock.unlock() }
        return cached
    }

    public func update(_ transform: (inout AppSettings) -> Void) {
        let updated: AppSettings
        lock.lock()
        transform(&cached)
        updated = cached
        if let data = try? JSONEncoder().encode(updated) {
            defaults.set(data, forKey: key)
        }
        lock.unlock()

        NotificationCenter.default.post(name: Self.didChangeNotification, object: updated)
    }

    public func save(_ newSettings: AppSettings) {
        update { $0 = newSettings }
    }
}
