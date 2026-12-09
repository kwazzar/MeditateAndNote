//
//  InMemoryReflectionConversationStore.swift
//  MeditateAndNote
//
//

import Foundation
import MeditateAndNoteCore

// MARK: - In-Memory Implementation

/// Actor: its mutable array is shared across isolation domains (the
/// ReflectionManager actor), so the actor serializes access instead of relying
/// on unsafe concurrent mutation.
final actor InMemoryReflectionConversationStore: ReflectionConversationStore {
    private var conversations: [ReflectionConversation]

    /// Production starts empty; tests and previews seed explicitly.
    init(seedConversations: [ReflectionConversation] = []) {
        self.conversations = seedConversations
    }

    func fetch(id: UUID) async throws -> ReflectionConversation? {
        conversations.first { $0.id == id }
    }

    func fetchActive() async throws -> ReflectionConversation? {
        // Most recently touched active conversation wins.
        conversations
            .filter { $0.status == .active }
            .max { $0.updatedAt < $1.updatedAt }
    }

    func fetch(savedNoteIDs: [NoteID]) async throws -> [ReflectionConversation] {
        let ids = Set(savedNoteIDs)
        return conversations.filter { conversation in
            guard let savedNoteID = conversation.savedNoteID else { return false }
            return ids.contains(savedNoteID)
        }
    }

    func save(_ conversation: ReflectionConversation) async throws {
        if let index = conversations.firstIndex(where: { $0.id == conversation.id }) {
            conversations[index] = conversation
        } else {
            conversations.append(conversation)
        }
    }

    func delete(id: UUID) async throws {
        conversations.removeAll { $0.id == id }
    }

    func deleteAll() async throws {
        conversations.removeAll()
    }
}
