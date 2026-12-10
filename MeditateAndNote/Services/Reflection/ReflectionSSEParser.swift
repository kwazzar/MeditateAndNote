//
//  ReflectionSSEParser.swift
//  MeditateAndNote
//

import Foundation
import MeditateAndNoteCore

struct ReflectionSSEParser {
    private(set) var failure: ReflectionGenerationError?
    private var eventName = ""
    private var dataLines: [String] = []

    mutating func consume(_ line: String) -> ReflectionSSEWireEvent? {
        guard failure == nil else { return nil }

        if line.isEmpty || line == "\r" {
            defer { reset() }
            guard !eventName.isEmpty else { return nil }
            do {
                return try ReflectionRemoteProtocol.wireEvent(
                    name: eventName,
                    data: dataLines.joined(separator: "\n")
                )
            } catch let error as ReflectionGenerationError {
                failure = error
            } catch {
                failure = .protocolInvalid("Malformed app event")
            }
            return nil
        }

        if line.hasPrefix("event:") {
            eventName = Self.value(from: String(line.dropFirst(6)))
        } else if line.hasPrefix("data:") {
            dataLines.append(Self.value(from: String(line.dropFirst(5))))
        }
        return nil
    }

    private static func value(from field: String) -> String {
        field.first == " " ? String(field.dropFirst()) : field
    }

    private mutating func reset() {
        eventName = ""
        dataLines = []
    }
}
