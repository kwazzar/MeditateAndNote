//
//  ReflectionConversationStore.swift
//  MeditateAndNoteCore
//

import Foundation

// MARK: - ReflectionConversationStore (persistence boundary)

/// Persistence contract for reflection conversations.
///
/// Lives in the domain package for the same reason as `MeditationSessionStore`
/// and `NoteDataSource`: the Android build compiles `MeditateAndNoteCore`
/// only, so a Swift adapter over Kotlin's SQLite has nowhere to live if the
/// contract sits in the app target. Concrete implementations
/// (`InMemory…`, `CoreDataReflectionConversationStore`) live outside.
public protocol ReflectionConversationStore: Sendable {
    /// The conversation with this ID, or nil.
    func fetch(id: UUID) async throws -> ReflectionConversation?

    /// The single active (unsaved) conversation, or nil.
    func fetchActive() async throws -> ReflectionConversation?

    /// Conversations linked to the given saved note IDs.
    func fetch(savedNoteIDs: [NoteID]) async throws -> [ReflectionConversation]

    /// Upsert by conversation ID.
    func save(_ conversation: ReflectionConversation) async throws

    func delete(id: UUID) async throws

    func deleteAll() async throws
}
