//
//  UserDefaultsReflectionConsentStore.swift
//  MeditateAndNote
//
//  Whether the user acknowledged that reflection drafts are processed in
//  the cloud. Asked once before the first cloud reflection, remembered
//  afterwards.
//

import Foundation

protocol ReflectionConsentStore: Sendable {
    var hasAcknowledgedCloudProcessing: Bool { get async }
    func acknowledgeCloudProcessing() async
}

/// Persists the acknowledgement in `UserDefaults`, mirroring the
/// `UserDefaultsReminderSettingsStore` style.
final actor UserDefaultsReflectionConsentStore: ReflectionConsentStore {

    private static let storageKey = "reflection.cloudProcessingAcknowledged"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var hasAcknowledgedCloudProcessing: Bool {
        defaults.bool(forKey: Self.storageKey)
    }

    func acknowledgeCloudProcessing() {
        defaults.set(true, forKey: Self.storageKey)
    }
}
