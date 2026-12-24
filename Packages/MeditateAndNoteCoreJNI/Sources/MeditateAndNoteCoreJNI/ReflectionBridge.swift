//
//  ReflectionBridge.swift
//  MeditateAndNoteCoreJNI
//
//  JNI entry points for the Android post-meditation reflection flow.
//
//  Division of labour, same as AIDraftBridge: Swift owns the domain — the
//  ReflectionConversation aggregate and its invariants — Kotlin owns the
//  storage (opaque conversation JSON in SharedPrefs), the transport (HTTP SSE)
//  and the orchestration (the ViewModel loop). Kotlin never mutates the
//  aggregate itself; every transition is a bridge command that decodes the
//  conversation, applies the Core mutator, and hands the re-encoded JSON back.
//
//  Every call answers with one JSON envelope:
//    {"ok": true,  "conversation": {…}}
//    {"ok": false, "error": "duplicateToolTrace"}
//  Dates cross as epoch milliseconds (Long) — the Codable Date encoding is an
//  opaque round-trip inside the stored JSON and never parsed in Kotlin.
//

import Foundation
import MeditateAndNoteCore
import SwiftJava
import SwiftJavaJNICore

// MARK: - Commands

/// Creates a fresh conversation for a completed meditation.
/// Kotlin side: ReflectionBridge.createConversation
@_cdecl("Java_com_mn_android_data_reflection_ReflectionBridge_createConversation")
public func Java_com_mn_android_data_reflection_ReflectionBridge_createConversation(
    environment: UnsafeMutablePointer<JNIEnv?>!,
    thisClass: jclass,
    jConversationId: jstring?,
    jSessionId: jstring?,
    jMeditationId: jstring?,
    jTitle: jstring?,
    jCategory: jstring?,
    completedAtMillis: jlong,
    durationSeconds: jdouble
) -> jstring? {
    let conversationId = uuid(fromJNI: jConversationId, in: environment) ?? UUID()
    let sessionId = uuid(fromJNI: jSessionId, in: environment) ?? UUID()
    let snapshot = ReflectionMeditationSnapshot(
        meditationID: MeditationID(rawValue: String(fromJNI: jMeditationId, in: environment)),
        title: String(fromJNI: jTitle, in: environment),
        category: String(fromJNI: jCategory, in: environment),
        completedAt: date(fromMillis: completedAtMillis),
        durationSeconds: TimeInterval(durationSeconds)
    )
    let conversation = ReflectionConversation(
        id: conversationId,
        meditationSessionID: SessionID(rawValue: sessionId),
        meditationSnapshot: snapshot
    )
    return successEnvelope(conversation).getJNILocalRefValue(in: environment)
}

/// The UI projection of a conversation: millis dates, raw tool traces.
@_cdecl("Java_com_mn_android_data_reflection_ReflectionBridge_conversationView")
public func Java_com_mn_android_data_reflection_ReflectionBridge_conversationView(
    environment: UnsafeMutablePointer<JNIEnv?>!,
    thisClass: jclass,
    jConversation: jstring?
) -> jstring? {
    let json = String(fromJNI: jConversation, in: environment)
    guard let conversation = decodeConversation(json) else {
        return failureEnvelope("invalidInput").getJNILocalRefValue(in: environment)
    }
    var payload: [String: Any] = ["ok": true, "view": viewObject(conversation)]
    return encodeEnvelope(payload).getJNILocalRefValue(in: environment)
}

/// Appends one user message.
@_cdecl("Java_com_mn_android_data_reflection_ReflectionBridge_appendUser")
public func Java_com_mn_android_data_reflection_ReflectionBridge_appendUser(
    environment: UnsafeMutablePointer<JNIEnv?>!,
    thisClass: jclass,
    jConversation: jstring?,
    jText: jstring?,
    atMillis: jlong
) -> jstring? {
    let json = String(fromJNI: jConversation, in: environment)
    let text = String(fromJNI: jText, in: environment)
    let envelope = mutateConversation(json) { conversation in
        try conversation.appendUserMessage(text, at: date(fromMillis: atMillis))
    }
    return envelope.getJNILocalRefValue(in: environment)
}

/// Persists one completed model response.
@_cdecl("Java_com_mn_android_data_reflection_ReflectionBridge_appendModel")
public func Java_com_mn_android_data_reflection_ReflectionBridge_appendModel(
    environment: UnsafeMutablePointer<JNIEnv?>!,
    thisClass: jclass,
    jConversation: jstring?,
    jCallId: jstring?,
    jText: jstring?,
    atMillis: jlong
) -> jstring? {
    let json = String(fromJNI: jConversation, in: environment)
    let callId = String(fromJNI: jCallId, in: environment)
    let text = String(fromJNI: jText, in: environment)
    let envelope = mutateConversation(json) { conversation in
        try conversation.appendModelMessage(callID: callId, text: text, at: date(fromMillis: atMillis))
    }
    return envelope.getJNILocalRefValue(in: environment)
}

/// Records one executed tool call. `traceJson` carries bare fields:
/// {callID, tool, arguments:{…}, result:{…}|[…] |null, sourceNoteIDs:[…],
///  thoughtSignature?} — the enum wrapping is Swift's job, here.
@_cdecl("Java_com_mn_android_data_reflection_ReflectionBridge_appendTrace")
public func Java_com_mn_android_data_reflection_ReflectionBridge_appendTrace(
    environment: UnsafeMutablePointer<JNIEnv?>!,
    thisClass: jclass,
    jConversation: jstring?,
    jTrace: jstring?,
    atMillis: jlong
) -> jstring? {
    let json = String(fromJNI: jConversation, in: environment)
    let traceJson = String(fromJNI: jTrace, in: environment)
    guard let trace = makeTrace(traceJson) else {
        return failureEnvelope("invalidInput").getJNILocalRefValue(in: environment)
    }
    let envelope = mutateConversation(json) { conversation in
        try conversation.recordToolTrace(trace, at: date(fromMillis: atMillis))
    }
    return envelope.getJNILocalRefValue(in: environment)
}

/// Sets (or replaces) the draft proposal.
@_cdecl("Java_com_mn_android_data_reflection_ReflectionBridge_setProposal")
public func Java_com_mn_android_data_reflection_ReflectionBridge_setProposal(
    environment: UnsafeMutablePointer<JNIEnv?>!,
    thisClass: jclass,
    jConversation: jstring?,
    jBody: jstring?,
    atMillis: jlong
) -> jstring? {
    let json = String(fromJNI: jConversation, in: environment)
    let body = String(fromJNI: jBody, in: environment)
    let envelope = mutateConversation(json) { conversation in
        try conversation.setProposal(body: body, at: date(fromMillis: atMillis))
    }
    return envelope.getJNILocalRefValue(in: environment)
}

/// Marks the conversation saved under the note it was saved as.
@_cdecl("Java_com_mn_android_data_reflection_ReflectionBridge_markSaved")
public func Java_com_mn_android_data_reflection_ReflectionBridge_markSaved(
    environment: UnsafeMutablePointer<JNIEnv?>!,
    thisClass: jclass,
    jConversation: jstring?,
    jNoteId: jstring?,
    atMillis: jlong
) -> jstring? {
    let json = String(fromJNI: jConversation, in: environment)
    guard let noteUuid = uuid(fromJNI: jNoteId, in: environment) else {
        return failureEnvelope("invalidInput").getJNILocalRefValue(in: environment)
    }
    let envelope = mutateConversation(json) { conversation in
        try conversation.markSaved(noteID: NoteID(rawValue: noteUuid), at: date(fromMillis: atMillis))
    }
    return envelope.getJNILocalRefValue(in: environment)
}

/// The practice summary over the last `daysBack` days, excluding one session.
/// The session payloads stay opaque in Kotlin: Swift reads them through the
/// same synchronous store core the recorder writes with.
@_cdecl("Java_com_mn_android_data_reflection_ReflectionBridge_practiceSummary")
public func Java_com_mn_android_data_reflection_ReflectionBridge_practiceSummary(
    environment: UnsafeMutablePointer<JNIEnv?>!,
    thisClass: jclass,
    jExcludeSessionId: jstring?,
    beforeMillis: jlong,
    daysBack: jint,
    currentStreak: jint
) -> jstring? {
    let exclude = String(fromJNI: jExcludeSessionId, in: environment).lowercased()
    let before = date(fromMillis: beforeMillis)
    let store = KotlinMeditationSessionStore()
    let sessions = (try? store.allSessionsSync()) ?? []
    let calendar = Calendar.current
    let start = calendar.date(byAdding: .day, value: -Int(daysBack), to: before)
        ?? before.addingTimeInterval(-TimeInterval(daysBack) * 86_400)
    let window = sessions.filter {
        $0.completedAt >= start && $0.completedAt <= before
            && $0.id.rawValue.uuidString.lowercased() != exclude
    }
    let totalMinutes = Int(window.reduce(0.0) { $0 + $1.duration.seconds } / 60)
    var payload: [String: Any] = [
        "ok": true,
        "summary": [
            "sessionCount": window.count,
            "totalMinutes": totalMinutes,
            "currentStreakDays": Int(currentStreak),
        ],
    ]
    return encodeEnvelope(payload).getJNILocalRefValue(in: environment)
}

// MARK: - Trace construction

private func makeTrace(_ json: String) -> ReflectionToolTrace? {
    guard let data = json.data(using: .utf8),
          let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let callID = fields["callID"] as? String,
          let toolName = fields["tool"] as? String,
          let tool = ReflectionToolName(rawValue: toolName) else {
        return nil
    }
    let argumentsObject = fields["arguments"] as? [String: Any] ?? [:]
    let arguments: ReflectionToolArguments
    switch tool {
    case .practiceSummary:
        let daysBack = (argumentsObject["daysBack"] as? NSNumber)?.intValue ?? 30
        arguments = .practiceSummary(PracticeSummaryQuery(daysBack: daysBack))
    case .findReflections:
        let query = argumentsObject["query"] as? String
        let limit = (argumentsObject["limit"] as? NSNumber)?.intValue ?? 3
        arguments = .findReflections(FindReflectionsQuery(query: query, limit: limit))
    }

    var result: ReflectionToolResult?
    if let rawResult = fields["result"], !(rawResult is NSNull) {
        switch tool {
        case .practiceSummary:
            guard let dict = rawResult as? [String: Any] else { return nil }
            result = .practiceSummary(PracticeSummary(
                sessionCount: (dict["sessionCount"] as? NSNumber)?.intValue ?? 0,
                totalMinutes: (dict["totalMinutes"] as? NSNumber)?.intValue ?? 0,
                currentStreakDays: (dict["currentStreakDays"] as? NSNumber)?.intValue ?? 0
            ))
        case .findReflections:
            guard let array = rawResult as? [[String: Any]] else { return nil }
            result = .reflections(array.map { item in
                ReflectionExcerpt(
                    noteID: NoteID(rawValue: UUID(uuidString: item["noteID"] as? String ?? "") ?? UUID()),
                    title: item["title"] as? String ?? "",
                    date: date(fromMillis: (item["dateMillis"] as? NSNumber)?.int64Value ?? 0),
                    text: item["text"] as? String ?? ""
                )
            })
        }
    }

    let sourceNoteIDs = (fields["sourceNoteIDs"] as? [String] ?? []).compactMap {
        UUID(uuidString: $0).map(NoteID.init(rawValue:))
    }
    let thoughtSignature = (fields["thoughtSignature"] as? String).flatMap {
        $0.isEmpty || $0.count > 2048 ? nil : $0
    }
    return ReflectionToolTrace(
        callID: callID,
        tool: tool,
        arguments: arguments,
        result: result,
        sourceNoteIDs: sourceNoteIDs,
        thoughtSignature: thoughtSignature
    )
}

// MARK: - Conversation helpers

private func decodeConversation(_ json: String) -> ReflectionConversation? {
    guard let data = json.data(using: .utf8) else { return nil }
    return try? JSONDecoder().decode(ReflectionConversation.self, from: data)
}

private func mutateConversation(
    _ json: String,
    _ transition: (inout ReflectionConversation) throws -> Void
) -> String {
    guard var conversation = decodeConversation(json) else {
        return failureEnvelope("invalidInput")
    }
    do {
        try transition(&conversation)
        return successEnvelope(conversation)
    } catch let error as ReflectionConversationError {
        return failureEnvelope(kind(error))
    } catch {
        return failureEnvelope("invalidInput")
    }
}

private func viewObject(_ conversation: ReflectionConversation) -> [String: Any] {
    let messages: [[String: Any]] = conversation.messages.map { message in
        [
            "id": message.id.uuidString,
            "role": message.role.rawValue,
            "source": message.source?.rawValue ?? NSNull(),
            "sourceCallID": message.sourceCallID ?? NSNull(),
            "text": message.text,
            "createdAtMillis": millis(message.createdAt),
        ]
    }
    let traces: [[String: Any]] = conversation.toolTraces.compactMap { trace in
        guard let data = try? JSONEncoder().encode(trace),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object
    }
    let proposal: Any = conversation.proposal.map { proposal in
        [
            "body": proposal.body,
            "createdAtMillis": millis(proposal.createdAt),
        ] as [String: Any]
    } ?? NSNull()
    return [
        "id": conversation.id.uuidString,
        "sessionId": conversation.meditationSessionID.rawValue.uuidString,
        "status": conversation.status.rawValue,
        "messages": messages,
        "toolTraces": traces,
        "proposal": proposal,
        "savedNoteID": conversation.savedNoteID?.rawValue.uuidString ?? NSNull(),
        "modelFollowUpCount": conversation.messages.count(where: { $0.source == .model }),
        "createdAtMillis": millis(conversation.createdAt),
        "updatedAtMillis": millis(conversation.updatedAt),
        "snapshot": [
            "meditationID": conversation.meditationSnapshot.meditationID.rawValue,
            "title": conversation.meditationSnapshot.title,
            "category": conversation.meditationSnapshot.category,
            "completedAtMillis": millis(conversation.meditationSnapshot.completedAt),
            "durationSeconds": conversation.meditationSnapshot.durationSeconds,
        ] as [String: Any],
    ]
}

private func kind(_ error: ReflectionConversationError) -> String {
    switch error {
    case .conversationSaved: return "conversationSaved"
    case .followUpLimitReached: return "followUpLimitReached"
    case .duplicateResponse: return "duplicateResponse"
    case .differentSavedNote: return "differentSavedNote"
    case .missingProposal: return "missingProposal"
    case .duplicateToolTrace: return "duplicateToolTrace"
    }
}

// MARK: - Envelopes and conversions

private func successEnvelope(_ conversation: ReflectionConversation) -> String {
    let object = (try? JSONSerialization.jsonObject(
        with: JSONEncoder().encode(conversation)
    )) ?? [String: Any]()
    return encodeEnvelope(["ok": true, "conversation": object])
}

private func failureEnvelope(_ error: String) -> String {
    encodeEnvelope(["ok": false, "error": error])
}

private func encodeEnvelope(_ payload: [String: Any]) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else {
        return "{\"ok\":false,\"error\":\"invalidInput\"}"
    }
    return String(decoding: data, as: UTF8.self)
}

private func uuid(fromJNI value: jstring?, in environment: UnsafeMutablePointer<JNIEnv?>!) -> UUID? {
    UUID(uuidString: String(fromJNI: value, in: environment))
}

private func date(fromMillis millis: Int64) -> Date {
    Date(timeIntervalSince1970: TimeInterval(millis) / 1000)
}

private func millis(_ date: Date) -> Int64 {
    Int64(date.timeIntervalSince1970 * 1000)
}
