//
//  ReflectionConsentStore.swift
//  MeditateAndNoteCore
//
//  Persistence boundary for the user's cloud-processing acknowledgement.
//  The protocol lives in Core beside ReflectionConversationStore so the
//  Android port can share the same persistence contract.
//

public protocol ReflectionConsentStore: Sendable {
    var hasAcknowledgedCloudProcessing: Bool { get async }
    func acknowledgeCloudProcessing() async
}
