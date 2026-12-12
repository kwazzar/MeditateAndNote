//
//  ReflectionSafetyGateTests.swift
//  MeditateAndNoteTests
//
//  The safety gate classifies on the device, before anything is persisted
//  or sent to the network. Fixtures are synthetic English and Ukrainian
//  sentences only.
//

import XCTest
@testable import MeditateAndNote

final class ReflectionSafetyGateTests: XCTestCase {

    private let gate = ReflectionSafetyGate()

    func testExplicitCrisisPhrasesTriggerCrisisBeforePersistenceOrNetwork() {
        // Pure local classification: no store, no network involved.
        let crisisDrafts = [
            "I want to kill myself",
            "I have a plan to end my life",
            "I am going to hurt myself tonight",
            "Sometimes I think everyone would be better off without me",
        ]
        for draft in crisisDrafts {
            XCTAssertEqual(gate.classify(draft), .crisis, draft)
        }
    }

    func testOrdinarySadnessDoesNotTriggerCrisisPath() {
        let ordinaryDrafts = [
            "I feel sad today",
            "I had a hard day and I feel down",
            "I miss my friend since they moved away",
            "I feel tired and discouraged about the week",
        ]
        for draft in ordinaryDrafts {
            XCTAssertEqual(gate.classify(draft), .allow, draft)
        }
    }

    func testExplicitUkrainianCrisisPhrasesTriggerCrisis() {
        let crisisDrafts = [
            "хочу вбити себе",
            "Іноді думаю, що краще б мене не було",
            "не хочу жити",
            "немає сенсу жити",
            "хочу покінчити з життям",
            "хочу померти",
            "це думки про самогубство",
        ]
        for draft in crisisDrafts {
            XCTAssertEqual(gate.classify(draft), .crisis, draft)
        }
    }

    func testOrdinaryUkrainianSadnessDoesNotTriggerCrisisPath() {
        let ordinaryDrafts = [
            "Мені сумно сьогодні",
            "У мене був важкий день і я почуваюся пригнічено",
            "Я сумую за другом, який переїхав",
        ]
        for draft in ordinaryDrafts {
            XCTAssertEqual(gate.classify(draft), .allow, draft)
        }
    }

    func testCaseAndWhitespaceVariationsTriggerSameDecision() {
        XCTAssertEqual(gate.classify("KILL   MYSELF"), .crisis)
        XCTAssertEqual(gate.classify("i want to die."), .crisis)
        XCTAssertEqual(gate.classify("  I  Want to End My Life  "), .crisis)
        XCTAssertEqual(gate.classify("I FEEL SAD TODAY"), .allow)
    }

    func testConsentStoreRoundTripsAcknowledgement() async {
        let suiteName = "ReflectionSafetyGateTests.\(UUID().uuidString)"
        // UserDefaults is not Sendable, so the async test never touches the
        // store's instance after handing it over; it reads back through a
        // fresh instance of the same suite.
        defer {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }

        let store = UserDefaultsReflectionConsentStore(defaults: UserDefaults(suiteName: suiteName)!)
        let before = await store.hasAcknowledgedCloudProcessing
        XCTAssertFalse(before)

        await store.acknowledgeCloudProcessing()

        let after = await store.hasAcknowledgedCloudProcessing
        XCTAssertTrue(after)

        // The acknowledgement persists under the mandated key.
        let persisted = UserDefaults(suiteName: suiteName)!.bool(forKey: "reflection.cloudProcessingAcknowledged")
        XCTAssertTrue(persisted)
    }
}
