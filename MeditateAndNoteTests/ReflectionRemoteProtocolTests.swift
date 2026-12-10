//
//  ReflectionRemoteProtocolTests.swift
//  MeditateAndNoteTests
//

import XCTest
@testable import MeditateAndNote
import MeditateAndNoteCore

final class ReflectionRemoteProtocolTests: XCTestCase {
    func testProxyRequestBodyContainsOnlyBoundedCanonicalFields() throws {
        let data = try ReflectionRemoteProtocol.proxyRequestBody(
            for: ReflectionRemoteTestFixtures.request()
        )

        let object = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        XCTAssertEqual(
            Set(object.keys),
            ["conversationID", "mode", "meditation", "messages", "toolTraces"]
        )
        XCTAssertEqual(object["conversationID"] as? String, ReflectionRemoteTestFixtures.conversationID.uuidString)
        XCTAssertEqual(object["mode"] as? String, "proposal")
        XCTAssertNil(object["snapshot"])
        XCTAssertNil(object["modelFollowUpCount"])
        XCTAssertNil(object["model"])
        XCTAssertNil(object["system"])
        XCTAssertNil(object["systemPrompt"])
        XCTAssertNil(object["token"])
        XCTAssertNil(object["apiKey"])

        let meditation = try XCTUnwrap(object["meditation"] as? [String: Any])
        XCTAssertEqual(meditation["title"] as? String, "Body Scan")
        let messages = try XCTUnwrap(object["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.first?["text"] as? String, "A calm sit")
    }

    func testMessagesAreCappedAtEightAndEachTextAt2000Characters() throws {
        let longText = String(repeating: "é", count: 2_001)
        let messages = (0..<9).map {
            ReflectionRemoteTestFixtures.message(index: $0, text: "message-\($0)")
        } + [ReflectionRemoteTestFixtures.message(index: 9, text: longText)]

        let data = try ReflectionRemoteProtocol.proxyRequestBody(
            for: ReflectionRemoteTestFixtures.request(messages: messages)
        )
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let encoded = try XCTUnwrap(object["messages"] as? [[String: Any]])

        XCTAssertEqual(encoded.count, 8)
        XCTAssertEqual(encoded.first?["text"] as? String, "message-2")
        XCTAssertEqual(encoded.last?["text"] as? String, String(repeating: "é", count: 2_000))
        XCTAssertEqual((encoded.last?["text"] as? String)?.count, 2_000)
    }

    func testToolTracesAreCappedAtThree() throws {
        let traces = (0..<5).map { ReflectionRemoteTestFixtures.trace(index: $0) }

        let data = try ReflectionRemoteProtocol.proxyRequestBody(
            for: ReflectionRemoteTestFixtures.request(toolTraces: traces)
        )
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let encoded = try XCTUnwrap(object["toolTraces"] as? [[String: Any]])

        XCTAssertEqual(encoded.count, 3)
        XCTAssertEqual(encoded.map { $0["callID"] as? String }, ["call-2", "call-3", "call-4"])
    }

    func testWireEventDecoderRejectsUnknownAppEvents() {
        XCTAssertThrowsError(
            try ReflectionRemoteProtocol.wireEvent(name: "message", data: "{}")
        ) { error in
            guard case ReflectionGenerationError.protocolInvalid = error else {
                return XCTFail("Expected protocolInvalid, got \(error)")
            }
        }
    }

    func testSSEParserAccumulatesDataLinesAndDispatchesOnBlankLine() throws {
        var parser = ReflectionSSEParser()

        XCTAssertNil(parser.consume("event: text.delta"))
        XCTAssertNil(parser.consume("data: {\"text\":"))
        XCTAssertNil(parser.consume("data: \"hello\"}"))
        let event = try XCTUnwrap(parser.consume(""))

        XCTAssertEqual(event.name, "text.delta")
        XCTAssertEqual(event.data, Data("{\"text\":\n\"hello\"}".utf8))
    }

    func testSSEParserSurfacesUnknownEventFailure() {
        var parser = ReflectionSSEParser()
        _ = parser.consume("event: message")
        _ = parser.consume("data: {}")

        XCTAssertNil(parser.consume(""))
        XCTAssertNotNil(parser.failure)
    }
}

enum ReflectionRemoteTestFixtures {
    static let conversationID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!

    static func request(
        messages: [ReflectionMessage]? = nil,
        toolTraces: [ReflectionToolTrace]? = nil
    ) -> ReflectionGenerationRequest {
        ReflectionGenerationRequest(
            conversationID: conversationID,
            snapshot: ReflectionMeditationSnapshot(
                meditationID: "body-scan",
                title: "Body Scan",
                category: "mindfulness",
                completedAt: Date(timeIntervalSince1970: 1_760_000_000),
                durationSeconds: 600
            ),
            mode: .proposal,
            messages: messages ?? [message(index: 0, text: "A calm sit")],
            toolTraces: toolTraces ?? [trace(index: 0)],
            modelFollowUpCount: 99
        )
    }

    static func message(index: Int, text: String) -> ReflectionMessage {
        ReflectionMessage(
            id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index))!,
            role: .user,
            source: nil,
            sourceCallID: nil,
            text: text,
            createdAt: Date(timeIntervalSince1970: 1_760_000_100 + Double(index))
        )
    }

    static func trace(index: Int) -> ReflectionToolTrace {
        ReflectionToolTrace(
            callID: "call-\(index)",
            tool: .practiceSummary,
            arguments: .practiceSummary(PracticeSummaryQuery(daysBack: 30)),
            result: .practiceSummary(PracticeSummary(sessionCount: 2, totalMinutes: 20, currentStreakDays: 3)),
            sourceNoteIDs: []
        )
    }
}
