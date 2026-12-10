//
//  CoreDataManager.swift
//  MeditateAndNote
//
//  Programmatic Core Data stack — no .xcdatamodeld file.
//

import CoreData
import Foundation
import MeditateAndNoteCore

// MARK: - Entity Names (constants for KVC / fetch requests)

enum CDEntity {
    static let note = "CDNote"
    static let session = "CDMeditationSession"
    static let dailyActivity = "CDDailyActivity"
    static let streakMeta = "CDStreakMeta"
    static let aiDraftSession = "CDAIDraftSession"
    static let aiDraftMetric = "CDAIDraftMetric"
    static let noteInsight = "CDNoteInsight"
    static let noteEmbedding = "CDNoteEmbedding"
    static let book = "CDBook"
    static let bookmark = "CDBookmark"
    static let reflectionConversation = "CDReflectionConversation"
}

// MARK: - CoreDataManager

final class CoreDataManager: @unchecked Sendable {

    static let shared = CoreDataManager()

    private let logger = Logger(subsystem: Config.bundleID, category: "CoreData")

    let container: NSPersistentContainer

    var viewContext: NSManagedObjectContext { container.viewContext }

    convenience init() {
        self.init(inMemory: false)
    }

    /// Creates a Core Data stack.
    /// - Parameter inMemory: when `true`, uses an in-memory store (tests, previews).
    init(inMemory: Bool = false, storeURL: URL? = nil) {
        let model = Self.buildModel()
        container = NSPersistentContainer(name: "MeditateAndNote", managedObjectModel: model)

        if inMemory {
            let description = NSPersistentStoreDescription()
            description.type = NSInMemoryStoreType
            container.persistentStoreDescriptions = [description]
        } else if let storeURL {
            let description = NSPersistentStoreDescription(url: storeURL)
            description.type = NSSQLiteStoreType
            container.persistentStoreDescriptions = [description]
        }
        for description in container.persistentStoreDescriptions {
            description.shouldMigrateStoreAutomatically = true
            description.shouldInferMappingModelAutomatically = true
        }

        container.loadPersistentStores { [logger] storeDescription, error in
            if let error {
                logger.error("Core Data store failed to load — \(error.localizedDescription)")

                // Fall back to an in-memory store so the app stays usable
                // for the current session instead of crashing at launch.
                let description = NSPersistentStoreDescription()
                description.type = NSInMemoryStoreType
                self.container.persistentStoreDescriptions = [description]

                self.container.loadPersistentStores { description, fallbackError in
                    if let fallbackError {
                        logger.error("In-memory fallback also failed — \(fallbackError.localizedDescription)")
                        fatalError("Unresolved Core Data error: \(fallbackError)")
                    }
                }
            }
        }

        container.viewContext.automaticallyMergesChangesFromParent = true
        container.viewContext.mergePolicy = NSMergePolicy(merge: .mergeByPropertyObjectTrumpMergePolicyType)
    }

    // MARK: - Background context helper

    func newBackgroundContext() -> NSManagedObjectContext {
        let context = container.newBackgroundContext()
        context.mergePolicy = NSMergePolicy(merge: .mergeByPropertyObjectTrumpMergePolicyType)
        return context
    }

    // MARK: - Programmatic Model Builder

    private static func buildModel() -> NSManagedObjectModel {
        let model = NSManagedObjectModel()

        // ── CDNote ──────────────────────────────────────────────
        let noteEntity = NSEntityDescription()
        noteEntity.name = CDEntity.note
        noteEntity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        let noteID = NSAttributeDescription()
        noteID.name = "id"
        noteID.attributeType = .UUIDAttributeType
        noteID.isOptional = false

        let noteTitle = NSAttributeDescription()
        noteTitle.name = "title"
        noteTitle.attributeType = .stringAttributeType
        noteTitle.isOptional = false
        noteTitle.defaultValue = ""

        let noteContent = NSAttributeDescription()
        noteContent.name = "content"
        noteContent.attributeType = .stringAttributeType
        noteContent.isOptional = false
        noteContent.defaultValue = ""

        let noteDate = NSAttributeDescription()
        noteDate.name = "date"
        noteDate.attributeType = .dateAttributeType
        noteDate.isOptional = false
        noteDate.defaultValue = Date.distantPast

        noteEntity.properties = [noteID, noteTitle, noteContent, noteDate]

        // ── CDMeditationSession ─────────────────────────────────
        let sessionEntity = NSEntityDescription()
        sessionEntity.name = CDEntity.session
        sessionEntity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        let sessionID = NSAttributeDescription()
        sessionID.name = "id"
        sessionID.attributeType = .UUIDAttributeType
        sessionID.isOptional = false

        let sessionMeditationID = NSAttributeDescription()
        sessionMeditationID.name = "meditationId"
        sessionMeditationID.attributeType = .stringAttributeType
        sessionMeditationID.isOptional = false
        sessionMeditationID.defaultValue = ""

        let sessionCompletedAt = NSAttributeDescription()
        sessionCompletedAt.name = "completedAt"
        sessionCompletedAt.attributeType = .dateAttributeType
        sessionCompletedAt.isOptional = false
        sessionCompletedAt.defaultValue = Date.distantPast

        let sessionDuration = NSAttributeDescription()
        sessionDuration.name = "duration"
        sessionDuration.attributeType = .doubleAttributeType
        sessionDuration.isOptional = false
        sessionDuration.defaultValue = 0.0

        sessionEntity.properties = [sessionID, sessionMeditationID, sessionCompletedAt, sessionDuration]

        // ── CDDailyActivity ─────────────────────────────────────
        let activityEntity = NSEntityDescription()
        activityEntity.name = CDEntity.dailyActivity
        activityEntity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        let activityDate = NSAttributeDescription()
        activityDate.name = "date"
        activityDate.attributeType = .dateAttributeType
        activityDate.isOptional = false
        activityDate.defaultValue = Date.distantPast

        let activityHasMeditation = NSAttributeDescription()
        activityHasMeditation.name = "hasMeditation"
        activityHasMeditation.attributeType = .booleanAttributeType
        activityHasMeditation.isOptional = false
        activityHasMeditation.defaultValue = false

        let activityHasNote = NSAttributeDescription()
        activityHasNote.name = "hasNote"
        activityHasNote.attributeType = .booleanAttributeType
        activityHasNote.isOptional = false
        activityHasNote.defaultValue = false

        let activityMeditationTime = NSAttributeDescription()
        activityMeditationTime.name = "meditationTime"
        activityMeditationTime.attributeType = .dateAttributeType
        activityMeditationTime.isOptional = true

        let activityNoteTime = NSAttributeDescription()
        activityNoteTime.name = "noteTime"
        activityNoteTime.attributeType = .dateAttributeType
        activityNoteTime.isOptional = true

        activityEntity.properties = [activityDate, activityHasMeditation, activityHasNote, activityMeditationTime, activityNoteTime]

        // Uniqueness constraint: one row per calendar day
        activityEntity.uniquenessConstraints = [[activityDate]]

        // ── CDStreakMeta ────────────────────────────────────────
        // Singleton entity: stores streak counters as a single row.
        let streakEntity = NSEntityDescription()
        streakEntity.name = CDEntity.streakMeta
        streakEntity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        let streakCurrent = NSAttributeDescription()
        streakCurrent.name = "currentStreak"
        streakCurrent.attributeType = .integer32AttributeType
        streakCurrent.isOptional = false
        streakCurrent.defaultValue = 0

        let streakLongest = NSAttributeDescription()
        streakLongest.name = "longestStreak"
        streakLongest.attributeType = .integer32AttributeType
        streakLongest.isOptional = false
        streakLongest.defaultValue = 0

        let streakLastDay = NSAttributeDescription()
        streakLastDay.name = "lastCountedDay"
        streakLastDay.attributeType = .dateAttributeType
        streakLastDay.isOptional = true

        streakEntity.properties = [streakCurrent, streakLongest, streakLastDay]

        // ── CDAIDraftSession ───────────────────────────────────
        // Persisted AI-draft aggregate for cold-start recovery.
        let aiDraftEntity = NSEntityDescription()
        aiDraftEntity.name = CDEntity.aiDraftSession
        aiDraftEntity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        let aiDraftID = NSAttributeDescription()
        aiDraftID.name = "id"
        aiDraftID.attributeType = .UUIDAttributeType
        aiDraftID.isOptional = false

        let aiDraftNoteID = NSAttributeDescription()
        aiDraftNoteID.name = "noteID"
        aiDraftNoteID.attributeType = .UUIDAttributeType
        aiDraftNoteID.isOptional = false

        let aiDraftPrompt = NSAttributeDescription()
        aiDraftPrompt.name = "promptJSON"
        aiDraftPrompt.attributeType = .binaryDataAttributeType
        aiDraftPrompt.isOptional = false

        let aiDraftSuggestions = NSAttributeDescription()
        aiDraftSuggestions.name = "suggestionsJSON"
        aiDraftSuggestions.attributeType = .binaryDataAttributeType
        aiDraftSuggestions.isOptional = false

        let aiDraftAccepted = NSAttributeDescription()
        aiDraftAccepted.name = "acceptedSuggestionsJSON"
        aiDraftAccepted.attributeType = .binaryDataAttributeType
        aiDraftAccepted.isOptional = false
        aiDraftAccepted.defaultValue = Data()

        let aiDraftState = NSAttributeDescription()
        aiDraftState.name = "stateRaw"
        aiDraftState.attributeType = .stringAttributeType
        aiDraftState.isOptional = false
        aiDraftState.defaultValue = ""

        let aiDraftCreatedAt = NSAttributeDescription()
        aiDraftCreatedAt.name = "createdAt"
        aiDraftCreatedAt.attributeType = .dateAttributeType
        aiDraftCreatedAt.isOptional = false
        aiDraftCreatedAt.defaultValue = Date.distantPast

        aiDraftEntity.properties = [
            aiDraftID, aiDraftNoteID, aiDraftPrompt,
            aiDraftSuggestions, aiDraftAccepted, aiDraftState, aiDraftCreatedAt,
        ]

        // ── CDAIDraftMetric ────────────────────────────────────
        // Append-only telemetry rows. The kind scalar allows cheap rollups
        // (per-day counts, error breakdown) without decoding every payload.
        let aiDraftMetricEntity = NSEntityDescription()
        aiDraftMetricEntity.name = CDEntity.aiDraftMetric
        aiDraftMetricEntity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        let metricID = NSAttributeDescription()
        metricID.name = "id"
        metricID.attributeType = .UUIDAttributeType
        metricID.isOptional = false

        let metricKind = NSAttributeDescription()
        metricKind.name = "kind"
        metricKind.attributeType = .stringAttributeType
        metricKind.isOptional = false
        metricKind.defaultValue = ""

        let metricPayload = NSAttributeDescription()
        metricPayload.name = "payloadJSON"
        metricPayload.attributeType = .binaryDataAttributeType
        metricPayload.isOptional = false

        let metricRecordedAt = NSAttributeDescription()
        metricRecordedAt.name = "recordedAt"
        metricRecordedAt.attributeType = .dateAttributeType
        metricRecordedAt.isOptional = false
        metricRecordedAt.defaultValue = Date.distantPast

        aiDraftMetricEntity.properties = [metricID, metricKind, metricPayload, metricRecordedAt]

        // ── CDNoteInsight ──────────────────────────────────────
        // One row per note: background analysis result (Sprint 3).
        let noteInsightEntity = NSEntityDescription()
        noteInsightEntity.name = CDEntity.noteInsight
        noteInsightEntity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        let insightNoteID = NSAttributeDescription()
        insightNoteID.name = "noteID"
        insightNoteID.attributeType = .UUIDAttributeType
        insightNoteID.isOptional = false

        let insightThemes = NSAttributeDescription()
        insightThemes.name = "themesJSON"
        insightThemes.attributeType = .binaryDataAttributeType
        insightThemes.isOptional = false

        let insightSummary = NSAttributeDescription()
        insightSummary.name = "summary"
        insightSummary.attributeType = .stringAttributeType
        insightSummary.isOptional = false
        insightSummary.defaultValue = ""

        let insightTags = NSAttributeDescription()
        insightTags.name = "tagsJSON"
        insightTags.attributeType = .binaryDataAttributeType
        insightTags.isOptional = false

        let insightGeneratedAt = NSAttributeDescription()
        insightGeneratedAt.name = "generatedAt"
        insightGeneratedAt.attributeType = .dateAttributeType
        insightGeneratedAt.isOptional = false
        insightGeneratedAt.defaultValue = Date.distantPast

        noteInsightEntity.properties = [
            insightNoteID, insightThemes, insightSummary,
            insightTags, insightGeneratedAt,
        ]
        noteInsightEntity.uniquenessConstraints = [[insightNoteID]]

        // ── CDNoteEmbedding ────────────────────────────────────
        // One row per note: dense semantic-search vector + staleness marker.
        let noteEmbeddingEntity = NSEntityDescription()
        noteEmbeddingEntity.name = CDEntity.noteEmbedding
        noteEmbeddingEntity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        let embeddingNoteID = NSAttributeDescription()
        embeddingNoteID.name = "noteID"
        embeddingNoteID.attributeType = .UUIDAttributeType
        embeddingNoteID.isOptional = false

        let embeddingVector = NSAttributeDescription()
        embeddingVector.name = "vector"
        embeddingVector.attributeType = .binaryDataAttributeType
        embeddingVector.isOptional = false

        let embeddingHash = NSAttributeDescription()
        embeddingHash.name = "contentHash"
        embeddingHash.attributeType = .integer64AttributeType
        embeddingHash.isOptional = false
        embeddingHash.defaultValue = 0

        let embeddingUpdatedAt = NSAttributeDescription()
        embeddingUpdatedAt.name = "updatedAt"
        embeddingUpdatedAt.attributeType = .dateAttributeType
        embeddingUpdatedAt.isOptional = false
        embeddingUpdatedAt.defaultValue = Date.distantPast

        noteEmbeddingEntity.properties = [
            embeddingNoteID, embeddingVector, embeddingHash, embeddingUpdatedAt,
        ]
        noteEmbeddingEntity.uniquenessConstraints = [[embeddingNoteID]]

        // ── CDBook ─────────────────────────────────────────────
        // One row per imported book + its reading position + cover.
        let bookEntity = NSEntityDescription()
        bookEntity.name = CDEntity.book
        bookEntity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        let bookID = NSAttributeDescription()
        bookID.name = "id"
        bookID.attributeType = .UUIDAttributeType
        bookID.isOptional = false

        let bookTitle = NSAttributeDescription()
        bookTitle.name = "title"
        bookTitle.attributeType = .stringAttributeType
        bookTitle.isOptional = false
        bookTitle.defaultValue = ""

        let bookAuthor = NSAttributeDescription()
        bookAuthor.name = "author"
        bookAuthor.attributeType = .stringAttributeType
        bookAuthor.isOptional = true

        let bookFormat = NSAttributeDescription()
        bookFormat.name = "formatRaw"
        bookFormat.attributeType = .stringAttributeType
        bookFormat.isOptional = false
        bookFormat.defaultValue = ""

        let bookFileName = NSAttributeDescription()
        bookFileName.name = "fileName"
        bookFileName.attributeType = .stringAttributeType
        bookFileName.isOptional = false
        bookFileName.defaultValue = ""

        let bookAddedAt = NSAttributeDescription()
        bookAddedAt.name = "addedAt"
        bookAddedAt.attributeType = .dateAttributeType
        bookAddedAt.isOptional = false
        bookAddedAt.defaultValue = Date.distantPast

        let bookLastOpenedAt = NSAttributeDescription()
        bookLastOpenedAt.name = "lastOpenedAt"
        bookLastOpenedAt.attributeType = .dateAttributeType
        bookLastOpenedAt.isOptional = true

        let positionChapter = NSAttributeDescription()
        positionChapter.name = "positionChapter"
        positionChapter.attributeType = .integer32AttributeType
        positionChapter.isOptional = false
        positionChapter.defaultValue = 0

        let positionBlock = NSAttributeDescription()
        positionBlock.name = "positionBlock"
        positionBlock.attributeType = .integer32AttributeType
        positionBlock.isOptional = false
        positionBlock.defaultValue = 0

        let positionOffset = NSAttributeDescription()
        positionOffset.name = "positionOffset"
        positionOffset.attributeType = .integer32AttributeType
        positionOffset.isOptional = false
        positionOffset.defaultValue = 0

        let bookCoverData = NSAttributeDescription()
        bookCoverData.name = "coverData"
        bookCoverData.attributeType = .binaryDataAttributeType
        bookCoverData.isOptional = true

        bookEntity.properties = [
            bookID, bookTitle, bookAuthor, bookFormat, bookFileName,
            bookAddedAt, bookLastOpenedAt, positionChapter, positionBlock,
            positionOffset, bookCoverData,
        ]
        bookEntity.uniquenessConstraints = [[bookID]]

        // ── CDBookmark ──────────────────────────────────────────
        // The reader's marks: page bookmarks and passage highlights,
        // optionally linked to a note.
        let bookmarkEntity = NSEntityDescription()
        bookmarkEntity.name = CDEntity.bookmark
        bookmarkEntity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        let bookmarkID = NSAttributeDescription()
        bookmarkID.name = "id"
        bookmarkID.attributeType = .UUIDAttributeType
        bookmarkID.isOptional = false

        let bookmarkBookID = NSAttributeDescription()
        bookmarkBookID.name = "bookID"
        bookmarkBookID.attributeType = .UUIDAttributeType
        bookmarkBookID.isOptional = false

        let bookmarkPositionChapter = NSAttributeDescription()
        bookmarkPositionChapter.name = "positionChapter"
        bookmarkPositionChapter.attributeType = .integer32AttributeType
        bookmarkPositionChapter.isOptional = false
        bookmarkPositionChapter.defaultValue = 0

        let bookmarkPositionBlock = NSAttributeDescription()
        bookmarkPositionBlock.name = "positionBlock"
        bookmarkPositionBlock.attributeType = .integer32AttributeType
        bookmarkPositionBlock.isOptional = false
        bookmarkPositionBlock.defaultValue = 0

        let bookmarkPositionOffset = NSAttributeDescription()
        bookmarkPositionOffset.name = "positionOffset"
        bookmarkPositionOffset.attributeType = .integer32AttributeType
        bookmarkPositionOffset.isOptional = false
        bookmarkPositionOffset.defaultValue = 0

        let bookmarkText = NSAttributeDescription()
        bookmarkText.name = "text"
        bookmarkText.attributeType = .stringAttributeType
        bookmarkText.isOptional = true

        let bookmarkNoteID = NSAttributeDescription()
        bookmarkNoteID.name = "noteID"
        bookmarkNoteID.attributeType = .UUIDAttributeType
        bookmarkNoteID.isOptional = true

        let bookmarkCreatedAt = NSAttributeDescription()
        bookmarkCreatedAt.name = "createdAt"
        bookmarkCreatedAt.attributeType = .dateAttributeType
        bookmarkCreatedAt.isOptional = false
        bookmarkCreatedAt.defaultValue = Date.distantPast

        bookmarkEntity.properties = [
            bookmarkID, bookmarkBookID, bookmarkPositionChapter, bookmarkPositionBlock,
            bookmarkPositionOffset, bookmarkText, bookmarkNoteID, bookmarkCreatedAt,
        ]
        bookmarkEntity.uniquenessConstraints = [[bookmarkID]]

        // ── CDReflectionConversation ─────────────────────────────
        let reflectionEntity = NSEntityDescription()
        reflectionEntity.name = CDEntity.reflectionConversation
        reflectionEntity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        let reflectionID = NSAttributeDescription()
        reflectionID.name = "id"
        reflectionID.attributeType = .UUIDAttributeType
        reflectionID.isOptional = false

        let reflectionSessionID = NSAttributeDescription()
        reflectionSessionID.name = "meditationSessionID"
        reflectionSessionID.attributeType = .UUIDAttributeType
        reflectionSessionID.isOptional = false

        let reflectionSnapshot = NSAttributeDescription()
        reflectionSnapshot.name = "meditationSnapshotJSON"
        reflectionSnapshot.attributeType = .binaryDataAttributeType
        reflectionSnapshot.isOptional = false

        let reflectionMessages = NSAttributeDescription()
        reflectionMessages.name = "messagesJSON"
        reflectionMessages.attributeType = .binaryDataAttributeType
        reflectionMessages.isOptional = false

        let reflectionToolTraces = NSAttributeDescription()
        reflectionToolTraces.name = "toolTracesJSON"
        reflectionToolTraces.attributeType = .binaryDataAttributeType
        reflectionToolTraces.isOptional = false

        let reflectionStatus = NSAttributeDescription()
        reflectionStatus.name = "statusRaw"
        reflectionStatus.attributeType = .stringAttributeType
        reflectionStatus.isOptional = false

        let reflectionProposal = NSAttributeDescription()
        reflectionProposal.name = "proposalJSON"
        reflectionProposal.attributeType = .binaryDataAttributeType
        reflectionProposal.isOptional = true

        let reflectionSavedNoteID = NSAttributeDescription()
        reflectionSavedNoteID.name = "savedNoteID"
        reflectionSavedNoteID.attributeType = .UUIDAttributeType
        reflectionSavedNoteID.isOptional = true

        let reflectionCreatedAt = NSAttributeDescription()
        reflectionCreatedAt.name = "createdAt"
        reflectionCreatedAt.attributeType = .dateAttributeType
        reflectionCreatedAt.isOptional = false

        let reflectionUpdatedAt = NSAttributeDescription()
        reflectionUpdatedAt.name = "updatedAt"
        reflectionUpdatedAt.attributeType = .dateAttributeType
        reflectionUpdatedAt.isOptional = false

        reflectionEntity.properties = [
            reflectionID, reflectionSessionID, reflectionSnapshot, reflectionMessages,
            reflectionToolTraces, reflectionStatus, reflectionProposal, reflectionSavedNoteID,
            reflectionCreatedAt, reflectionUpdatedAt,
        ]
        reflectionEntity.uniquenessConstraints = [[reflectionID], [reflectionSessionID]]

        // ── Register ─────────────────────────────────────────────
        model.entities = [
            noteEntity, sessionEntity, activityEntity, streakEntity,
            aiDraftEntity, aiDraftMetricEntity, noteInsightEntity,
            noteEmbeddingEntity, bookEntity, bookmarkEntity, reflectionEntity,
        ]

        return model
    }
}
