//
//  CoreDataReflectionConversationStore.swift
//  MeditateAndNote
//
//  Core Data implementation of ReflectionConversationStore. Aggregate value
//  objects are JSON blobs; NSManagedObject never leaves this file.
//

import CoreData
import Foundation
import MeditateAndNoteCore

final class CoreDataReflectionConversationStore: ReflectionConversationStore {

    enum SaveError: Error, Equatable {
        case duplicateMeditationSession
    }

    nonisolated(unsafe) private let manager: CoreDataManager

    init(manager: CoreDataManager = .shared) {
        self.manager = manager
    }

    func fetch(id: UUID) async throws -> ReflectionConversation? {
        try await manager.viewContext.perform { [context = manager.viewContext] in
            let request = NSFetchRequest<NSManagedObject>(entityName: CDEntity.reflectionConversation)
            request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
            request.fetchLimit = 1

            return try context.fetch(request).first.map(Self.toConversation)
        }
    }

    func fetchActive() async throws -> ReflectionConversation? {
        try await manager.viewContext.perform { [context = manager.viewContext] in
            let request = NSFetchRequest<NSManagedObject>(entityName: CDEntity.reflectionConversation)
            request.predicate = NSPredicate(
                format: "statusRaw == %@",
                ReflectionConversation.Status.active.rawValue
            )
            request.sortDescriptors = [NSSortDescriptor(key: "updatedAt", ascending: false)]
            request.fetchLimit = 1

            return try context.fetch(request).first.map(Self.toConversation)
        }
    }

    func fetch(savedNoteIDs: [NoteID]) async throws -> [ReflectionConversation] {
        guard !savedNoteIDs.isEmpty else { return [] }
        return try await manager.viewContext.perform { [context = manager.viewContext] in
            let request = NSFetchRequest<NSManagedObject>(entityName: CDEntity.reflectionConversation)
            request.predicate = NSPredicate(
                format: "savedNoteID IN %@",
                savedNoteIDs.map(\.rawValue) as NSArray
            )

            return try context.fetch(request).map(Self.toConversation)
        }
    }

    func save(_ conversation: ReflectionConversation) async throws {
        try await manager.viewContext.perform { [context = manager.viewContext] in
            let request = NSFetchRequest<NSManagedObject>(entityName: CDEntity.reflectionConversation)
            request.predicate = NSPredicate(
                format: "meditationSessionID == %@",
                conversation.meditationSessionID.rawValue as CVarArg
            )
            request.fetchLimit = 1
            if let existing = try context.fetch(request).first,
               (existing.value(forKey: "id") as? UUID) != conversation.id {
                throw SaveError.duplicateMeditationSession
            }

            let object = try Self.findOrCreate(id: conversation.id, in: context)
            let isNew = object.managedObjectContext == nil
            do {
                try Self.apply(conversation, to: object)
                if isNew {
                    context.insert(object)
                }
                try context.save()
            } catch {
                if isNew {
                    if object.managedObjectContext != nil {
                        context.delete(object)
                    }
                } else {
                    context.refresh(object, mergeChanges: false)
                }
                throw error
            }
        }
    }

    func delete(id: UUID) async throws {
        try await manager.viewContext.perform { [context = manager.viewContext] in
            let request = NSFetchRequest<NSManagedObject>(entityName: CDEntity.reflectionConversation)
            request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
            request.fetchLimit = 1

            if let object = try context.fetch(request).first {
                context.delete(object)
                try context.save()
            }
        }
    }

    func deleteAll() async throws {
        try await manager.viewContext.perform { [context = manager.viewContext] in
            let request = NSFetchRequest<NSManagedObject>(entityName: CDEntity.reflectionConversation)
            for object in try context.fetch(request) {
                context.delete(object)
            }
            try context.save()
        }
    }

    // MARK: - Mapping

    private enum MappingError: Error {
        case invalidRecord
    }

    /// Mirrors the aggregate's synthesized Codable keys so its private-set
    /// state can be restored without exposing a persistence-only domain init.
    private struct StoredConversation: Codable {
        let id: UUID
        let meditationSessionID: SessionID
        let meditationSnapshot: ReflectionMeditationSnapshot
        let messages: [ReflectionMessage]
        let toolTraces: [ReflectionToolTrace]
        let status: ReflectionConversation.Status
        let proposal: NoteProposal?
        let savedNoteID: NoteID?
        let createdAt: Date
        let updatedAt: Date
    }

    private static func toConversation(_ object: NSManagedObject) throws -> ReflectionConversation {
        guard let id = object.value(forKey: "id") as? UUID,
              let sessionID = object.value(forKey: "meditationSessionID") as? UUID,
              let snapshotData = object.value(forKey: "meditationSnapshotJSON") as? Data,
              let messagesData = object.value(forKey: "messagesJSON") as? Data,
              let tracesData = object.value(forKey: "toolTracesJSON") as? Data,
              let statusRaw = object.value(forKey: "statusRaw") as? String,
              let status = ReflectionConversation.Status(rawValue: statusRaw),
              let createdAt = object.value(forKey: "createdAt") as? Date,
              let updatedAt = object.value(forKey: "updatedAt") as? Date else {
            throw MappingError.invalidRecord
        }

        let decoder = JSONDecoder()
        let proposalData = object.value(forKey: "proposalJSON") as? Data
        let proposal = try proposalData.map { try decoder.decode(NoteProposal.self, from: $0) }
        let savedNoteID = (object.value(forKey: "savedNoteID") as? UUID).map(NoteID.init(rawValue:))
        let stored = StoredConversation(
            id: id,
            meditationSessionID: SessionID(rawValue: sessionID),
            meditationSnapshot: try decoder.decode(ReflectionMeditationSnapshot.self, from: snapshotData),
            messages: try decoder.decode([ReflectionMessage].self, from: messagesData),
            toolTraces: try decoder.decode([ReflectionToolTrace].self, from: tracesData),
            status: status,
            proposal: proposal,
            savedNoteID: savedNoteID,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        return try decoder.decode(ReflectionConversation.self, from: JSONEncoder().encode(stored))
    }

    private static func apply(_ conversation: ReflectionConversation, to object: NSManagedObject) throws {
        let encoder = JSONEncoder()
        let snapshotData = try encoder.encode(conversation.meditationSnapshot)
        let messagesData = try encoder.encode(conversation.messages)
        let tracesData = try encoder.encode(conversation.toolTraces)
        let proposalData = try conversation.proposal.map { try encoder.encode($0) }

        object.setValue(conversation.id, forKey: "id")
        object.setValue(conversation.meditationSessionID.rawValue, forKey: "meditationSessionID")
        object.setValue(snapshotData, forKey: "meditationSnapshotJSON")
        object.setValue(messagesData, forKey: "messagesJSON")
        object.setValue(tracesData, forKey: "toolTracesJSON")
        object.setValue(conversation.status.rawValue, forKey: "statusRaw")
        object.setValue(proposalData, forKey: "proposalJSON")
        object.setValue(conversation.savedNoteID?.rawValue, forKey: "savedNoteID")
        object.setValue(conversation.createdAt, forKey: "createdAt")
        object.setValue(conversation.updatedAt, forKey: "updatedAt")
    }

    private static func findOrCreate(id: UUID, in context: NSManagedObjectContext) throws -> NSManagedObject {
        let request = NSFetchRequest<NSManagedObject>(entityName: CDEntity.reflectionConversation)
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        request.fetchLimit = 1

        if let existing = try context.fetch(request).first {
            return existing
        }
        // Encode new objects while detached so failures do not dirty the shared context.
        let entity = NSEntityDescription.entity(forEntityName: CDEntity.reflectionConversation, in: context)!
        return NSManagedObject(entity: entity, insertInto: nil)
    }
}
