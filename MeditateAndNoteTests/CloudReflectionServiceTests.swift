//
//  CloudReflectionServiceTests.swift
//  MeditateAndNoteTests
//

import XCTest
@testable import MeditateAndNote
import MeditateAndNoteCore

private final class ReflectionStubURLProtocol: URLProtocol {
    struct Stub {
        let status: Int
        let body: Data
        let finishes: Bool
    }

    nonisolated(unsafe) static var next: Stub?
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) static var onStop: (() -> Void)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.append(request)
        guard let stub = Self.next else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: stub.status,
            httpVersion: nil,
            headerFields: ["Content-Type": "text/event-stream"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.body)
        if stub.finishes {
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {
        Self.onStop?()
    }

    static func reset() {
        next = nil
        requests = []
        onStop = nil
    }
}

private struct ReflectionStubTokenProvider: ReflectionAuthTokenProviding {
    let value: String

    func token() async throws -> String { value }
}

final class CloudReflectionServiceTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ReflectionStubURLProtocol.reset()
    }

    override func tearDown() {
        ReflectionStubURLProtocol.reset()
        super.tearDown()
    }

    func testAuthorizationUsesTokenProviderAndEmitsTextDeltas() async throws {
        stubSSE("""
        event: text.delta
        data: {"text":"Hello"}

        event: text.delta
        data: {"text":" world"}

        event: completed
        data: {"callID":"response-1"}

        event: done
        data: {}

        """)

        let events = try await collectEvents(from: makeService())

        XCTAssertEqual(events, ["text:Hello", "text: world", "completed:response-1:Hello world"])
        let request = try XCTUnwrap(ReflectionStubURLProtocol.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "text/event-stream")
        XCTAssertEqual(request.url?.absoluteString, "https://example.com/api/reflection")
        // URLSession may hand the protocol a stream instead of httpBody.
        let body = try XCTUnwrap(Self.requestBody(of: request))
        let decoded = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(
            Set(decoded.keys),
            ["conversationID", "mode", "meditation", "messages", "toolTraces"]
        )
        XCTAssertNil(decoded["apiKey"])
        XCTAssertNil(decoded["token"])
        XCTAssertNil(decoded["model"])
        XCTAssertNil(decoded["system"])
    }

    func testToolRequestBecomesToolEventAndCompletesRequestWithoutText() async throws {
        stubSSE("""
        event: tool.request
        data: {"callID":"call-1","tool":"practiceSummary","arguments":{}}

        event: text.delta
        data: {"text":"must not be emitted"}

        event: completed
        data: {"callID":"response-1"}

        event: done
        data: {}

        """)

        let events = try await collectEvents(from: makeService())

        XCTAssertEqual(events, ["tool:call-1:practiceSummary"])
    }

    func testProviderErrorMapsToTypedFailure() async {
        stubSSE("""
        event: error
        data: {"error":"provider_unavailable"}

        event: done
        data: {}

        """)

        await assertFailure(from: makeService(), equals: .providerUnavailable)
    }

    func testQuotaResponseMapsToQuotaExceeded() async {
        stub(status: 429, body: Data("{\"error\":\"quota_exceeded\"}".utf8))

        await assertFailure(from: makeService(), equals: .quotaExceeded)
    }

    func testCancellationStopsConsumingEvents() async {
        stub(
            status: 200,
            body: Data("event: text.delta\ndata: {\"text\":\"partial\"}\n\n".utf8),
            finishes: false
        )
        let (eventStream, eventContinuation) = AsyncStream<ReflectionStreamEvent>.makeStream()
        let receivedDelta = expectation(description: "Received first delta")
        let stoppedLoading = expectation(description: "URL loading stopped")
        ReflectionStubURLProtocol.onStop = { stoppedLoading.fulfill() }
        let stream = makeService().stream(ReflectionRemoteTestFixtures.request())

        // Raw events are forwarded through a stream and described outside the
        // Task: Swift 6's region-isolation checker rejects calling a static
        // method of this class inside a Task closure in batch compiles.
        let task = Task {
            do {
                for try await event in stream {
                    eventContinuation.yield(event)
                    receivedDelta.fulfill()
                }
            } catch {
                // Cancellation ends collection without a completed event.
            }
            eventContinuation.finish()
        }

        await fulfillment(of: [receivedDelta], timeout: 2)
        task.cancel()
        await fulfillment(of: [stoppedLoading], timeout: 2)
        var events: [String] = []
        for await event in eventStream { events.append(Self.describe(event)) }

        XCTAssertEqual(events, ["text:partial"])
        XCTAssertFalse(events.contains { $0.hasPrefix("completed:") })
    }

    func testDoneWithoutCompletedResponseIsProtocolInvalid() async {
        stubSSE("""
        event: text.delta
        data: {"text":"partial"}

        event: done
        data: {}

        """)

        await assertProtocolInvalid(from: makeService())
    }

    func testToolRequestRejectsExtraWireFields() async {
        stubSSE("""
        event: tool.request
        data: {"callID":"call-1","tool":"practiceSummary","arguments":{"noteID":"injected"}}

        event: done
        data: {}

        """)

        await assertProtocolInvalid(from: makeService())
    }

    private func makeService() -> CloudReflectionService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReflectionStubURLProtocol.self]
        return CloudReflectionService(
            endpoint: "https://example.com/api/reflection",
            tokenProvider: ReflectionStubTokenProvider(value: "test-token"),
            session: URLSession(configuration: configuration)
        )
    }

    private func stubSSE(_ body: String) {
        stub(status: 200, body: Data(body.utf8))
    }

    private func stub(status: Int, body: Data, finishes: Bool = true) {
        ReflectionStubURLProtocol.next = .init(status: status, body: body, finishes: finishes)
    }

    private func collectEvents(from service: CloudReflectionService) async throws -> [String] {
        var events: [String] = []
        for try await event in service.stream(ReflectionRemoteTestFixtures.request()) {
            events.append(Self.describe(event))
        }
        return events
    }

    private static func requestBody(of request: URLRequest) -> Data? {
        if let httpBody = request.httpBody {
            return httpBody
        }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

    private static func describe(_ event: ReflectionStreamEvent) -> String {
        switch event {
        case .textDelta(let text):
            return "text:\(text)"
        case .toolRequest(let request):
            return "tool:\(request.callID):\(request.tool.rawValue)"
        case .completed(let response):
            return "completed:\(response.callID):\(response.text)"
        }
    }

    private func assertFailure(
        from service: CloudReflectionService,
        equals expected: ReflectionGenerationError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await collectEvents(from: service)
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch let error as ReflectionGenerationError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("Expected \(expected), got \(error)", file: file, line: line)
        }
    }

    private func assertProtocolInvalid(
        from service: CloudReflectionService,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await collectEvents(from: service)
            XCTFail("Expected protocolInvalid", file: file, line: line)
        } catch ReflectionGenerationError.protocolInvalid {
            // Expected.
        } catch {
            XCTFail("Expected protocolInvalid, got \(error)", file: file, line: line)
        }
    }
}
