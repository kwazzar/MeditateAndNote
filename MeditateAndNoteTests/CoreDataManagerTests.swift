//
//  CoreDataManagerTests.swift
//  MeditateAndNoteTests
//

import CoreData
import XCTest
@testable import MeditateAndNote
import MeditateAndNoteCore

final class CoreDataManagerTests: XCTestCase {

    func testModelContainsAllExpectedEntities() {
        let model = CoreDataManager(inMemory: true).container.managedObjectModel

        XCTAssertNotNil(model.entitiesByName[CDEntity.note])
        XCTAssertNotNil(model.entitiesByName[CDEntity.session])
        XCTAssertNotNil(model.entitiesByName[CDEntity.dailyActivity])
        XCTAssertNotNil(model.entitiesByName[CDEntity.streakMeta])
    }

    func testNoteEntityHasExpectedAttributes() {
        let model = CoreDataManager(inMemory: true).container.managedObjectModel
        let entity = model.entitiesByName[CDEntity.note]!

        XCTAssertEqual(entity.attributesByName["id"]?.attributeType, .UUIDAttributeType)
        XCTAssertEqual(entity.attributesByName["title"]?.attributeType, .stringAttributeType)
        XCTAssertEqual(entity.attributesByName["content"]?.attributeType, .stringAttributeType)
        XCTAssertEqual(entity.attributesByName["date"]?.attributeType, .dateAttributeType)

        XCTAssertEqual(entity.attributesByName["id"]?.isOptional, false)
        XCTAssertEqual(entity.attributesByName["title"]?.isOptional, false)
        XCTAssertEqual(entity.attributesByName["content"]?.isOptional, false)
        XCTAssertEqual(entity.attributesByName["date"]?.isOptional, false)
    }

    func testSessionEntityHasExpectedAttributes() {
        let model = CoreDataManager(inMemory: true).container.managedObjectModel
        let entity = model.entitiesByName[CDEntity.session]!

        XCTAssertEqual(entity.attributesByName["id"]?.attributeType, .UUIDAttributeType)
        XCTAssertEqual(entity.attributesByName["meditationId"]?.attributeType, .stringAttributeType)
        XCTAssertEqual(entity.attributesByName["completedAt"]?.attributeType, .dateAttributeType)
        XCTAssertEqual(entity.attributesByName["duration"]?.attributeType, .doubleAttributeType)
    }

    func testDailyActivityUniqueConstraintOnDate() {
        let model = CoreDataManager(inMemory: true).container.managedObjectModel
        let entity = model.entitiesByName[CDEntity.dailyActivity]!

        let hasDateConstraint = entity.uniquenessConstraints.contains { constraint in
            (constraint as? [Any])?.contains { $0 as? String == "date" } == true
        }
        XCTAssertTrue(hasDateConstraint, "CDDailyActivity must declare date as a uniqueness constraint")
    }

    func testStreakMetaEntityHasExpectedAttributes() {
        let model = CoreDataManager(inMemory: true).container.managedObjectModel
        let entity = model.entitiesByName[CDEntity.streakMeta]!

        XCTAssertEqual(entity.attributesByName["currentStreak"]?.attributeType, .integer32AttributeType)
        XCTAssertEqual(entity.attributesByName["longestStreak"]?.attributeType, .integer32AttributeType)
        XCTAssertEqual(entity.attributesByName["lastCountedDay"]?.attributeType, .dateAttributeType)
        XCTAssertEqual(entity.attributesByName["lastCountedDay"]?.isOptional, true)
    }

    func testInMemoryStoreLoadsPersistentStores() {
        let manager = CoreDataManager(inMemory: true)

        XCTAssertEqual(manager.container.persistentStoreCoordinator.persistentStores.count, 1)
        XCTAssertEqual(
            manager.container.persistentStoreCoordinator.persistentStores.first?.type,
            NSInMemoryStoreType
        )
    }

    func testAddingReflectionEntityMigratesExistingSQLiteData() async throws {
        let storeDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: storeDirectory, withIntermediateDirectories: true)
        let storeURL = storeDirectory.appendingPathComponent("ExistingData.sqlite")

        let currentModel = CoreDataManager(inMemory: true).container.managedObjectModel
        let oldModel = try XCTUnwrap(currentModel.copy() as? NSManagedObjectModel)
        oldModel.entities = oldModel.entities.filter { $0.name != CDEntity.reflectionConversation }

        let oldCoordinator = NSPersistentStoreCoordinator(managedObjectModel: oldModel)
        var coordinator = oldCoordinator
        defer {
            try? coordinator.destroyPersistentStore(at: storeURL, ofType: NSSQLiteStoreType)
            try? FileManager.default.removeItem(at: storeDirectory)
        }
        _ = try oldCoordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: storeURL)

        let noteID = UUID()
        let sessionID = UUID()
        let completedAt = Date(timeIntervalSince1970: 1_760_000_060)
        let oldContext = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        oldContext.persistentStoreCoordinator = oldCoordinator
        try await oldContext.perform {
            let note = NSEntityDescription.insertNewObject(forEntityName: CDEntity.note, into: oldContext)
            note.setValue(noteID, forKey: "id")
            note.setValue("Existing note", forKey: "title")
            note.setValue("Keep me", forKey: "content")
            note.setValue(Date(timeIntervalSince1970: 1_760_000_000), forKey: "date")

            let session = NSEntityDescription.insertNewObject(forEntityName: CDEntity.session, into: oldContext)
            session.setValue(sessionID, forKey: "id")
            session.setValue("body-scan", forKey: "meditationId")
            session.setValue(completedAt, forKey: "completedAt")
            session.setValue(600.0, forKey: "duration")
            try oldContext.save()
            oldContext.reset()
        }
        for store in oldCoordinator.persistentStores {
            try oldCoordinator.remove(store)
        }

        let manager = CoreDataManager(storeURL: storeURL)
        coordinator = manager.container.persistentStoreCoordinator
        XCTAssertEqual(coordinator.persistentStores.first?.type, NSSQLiteStoreType)

        let (notes, sessions) = try await manager.viewContext.perform {
            let notes = try manager.viewContext.fetch(NSFetchRequest<NSManagedObject>(entityName: CDEntity.note))
            let sessions = try manager.viewContext.fetch(NSFetchRequest<NSManagedObject>(entityName: CDEntity.session))
            return (notes, sessions)
        }
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(notes.first?.value(forKey: "id") as? UUID, noteID)
        XCTAssertEqual(notes.first?.value(forKey: "title") as? String, "Existing note")
        XCTAssertEqual(notes.first?.value(forKey: "content") as? String, "Keep me")
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions.first?.value(forKey: "id") as? UUID, sessionID)
        XCTAssertEqual(sessions.first?.value(forKey: "completedAt") as? Date, completedAt)
    }
}