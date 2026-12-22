import Foundation

/// Keeps the settings the same on every device signed in to the same iCloud account, through iCloud's key-value store.
///
/// Each setting is stored under its own key, so iCloud settles changes setting by setting, the latest winning. A device
/// syncs only the settings it has: one it doesn't offer, like the Mac's player engine on an iPhone, stays in iCloud for
/// the devices that do. Whether to sync is up to each device, so that choice isn't synced itself.
@MainActor
final class SettingsSync {
    static let shared = SettingsSync()

    /// Posted after settings changed on another device were applied to this one.
    static let didApplyChangesNotification = Notification.Name("SettingsSyncDidApplyChanges")

    /// A synced setting: how to read its value, and how to apply one from iCloud.
    struct Setting {
        /// The key in iCloud.
        let key: String
        /// The key in `UserDefaults` that only exists once the setting was changed on this device.
        let localKey: String
        let value: @MainActor () -> Any
        /// Applies a value from iCloud, unless it's of the wrong type or not offered here, and returns whether the
        /// setting changed.
        let apply: @MainActor (Any) -> Bool
    }

    private static let enabledKey = "syncsSettingsWithICloud"

    /// Whether this device syncs its settings. On unless turned off on this device.
    private(set) var isEnabled: Bool
    private let store = NSUbiquitousKeyValueStore.default
    private var settings: [String: Setting] = [:]
    /// Set while values from iCloud are applied, so applying them doesn't write them back.
    private var isApplying = false
    private var observer: NSObjectProtocol?

    private init() {
        // Read here rather than registered, since the Mac's updater registers its settings before `AppSettings` exists.
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    /// Adds settings to sync. While syncing is on, they take the values from iCloud right away.
    func register(_ settings: [Setting]) {
        for setting in settings {
            self.settings[setting.key] = setting
        }
        if isEnabled {
            merge(settings)
        }
    }

    /// Turns syncing on or off for this device. Turning it on takes the values from iCloud.
    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else {
            return
        }
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if enabled {
            merge(Array(settings.values))
        } else if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
    }

    /// Saves a setting changed on this device to iCloud, if it's synced.
    func push(_ key: String) {
        guard isEnabled, !isApplying, let setting = settings[key] else {
            return
        }
        store.set(setting.value(), forKey: key)
    }

    /// Takes the values iCloud has, and saves this device's own for the settings iCloud doesn't have yet. Settings never
    /// changed on this device stay out of iCloud, so a new device doesn't replace them with its defaults before the
    /// values from iCloud arrive.
    private func merge(_ settings: [Setting]) {
        observe()
        let customized = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
        var changed = false
        isApplying = true
        for setting in settings {
            if let value = store.object(forKey: setting.key) {
                changed = setting.apply(value) || changed
            } else if customized[setting.localKey] != nil {
                store.set(setting.value(), forKey: setting.key)
            }
        }
        isApplying = false
        if changed {
            NotificationCenter.default.post(name: Self.didApplyChangesNotification, object: self)
        }
    }

    private func observe() {
        guard observer == nil else {
            return
        }
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: store,
            queue: .main
        ) { [weak self] notification in
            // Also lists every key after the first download and after switching iCloud accounts.
            let keys = notification.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
            MainActor.assumeIsolated {
                guard let self, self.isEnabled else {
                    return
                }
                self.merge(keys.compactMap { self.settings[$0] })
            }
        }
        store.synchronize()
    }
}

extension SettingsSync.Setting {
    /// A setting saved as itself: a Boolean, a number, a string, or a list of strings.
    init<Root: AnyObject, Value: Equatable>(
        _ key: String,
        localKey: String? = nil,
        of root: Root,
        _ keyPath: ReferenceWritableKeyPath<Root, Value>,
        isValid: @escaping (Value) -> Bool = { _ in true }
    ) {
        self.init(key: key, localKey: localKey ?? key) {
            root[keyPath: keyPath]
        } apply: { stored in
            guard let value = stored as? Value, isValid(value), root[keyPath: keyPath] != value else {
                return false
            }
            root[keyPath: keyPath] = value
            return true
        }
    }

    /// A choice from a list, saved as its raw value.
    init<Root: AnyObject, Value: RawRepresentable & Equatable>(
        _ key: String,
        localKey: String? = nil,
        of root: Root,
        _ keyPath: ReferenceWritableKeyPath<Root, Value>
    ) where Value.RawValue == String {
        self.init(key: key, localKey: localKey ?? key) {
            root[keyPath: keyPath].rawValue
        } apply: { stored in
            guard let raw = stored as? String, let value = Value(rawValue: raw), root[keyPath: keyPath] != value else {
                return false
            }
            root[keyPath: keyPath] = value
            return true
        }
    }
}
