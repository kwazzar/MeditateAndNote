//
//  SavedReflectionHistoryProvider.swift
//  MeditateAndNote
//

import Foundation
import MeditateAndNoteCore

public protocol SavedReflectionHistoryProvidable: Sendable {
    func find(query: SearchQuery, limit: Int) async throws -> [ReflectionExcerpt]
}

public final class SavedReflectionHistoryProvider: SavedReflectionHistoryProvidable {
    private let reflections: any ReflectionProvidable

    init(reflections: any ReflectionProvidable) {
        self.reflections = reflections
    }

    public func find(query: SearchQuery, limit: Int) async throws -> [ReflectionExcerpt] {
        let boundedLimit = min(max(limit, 0), 3)
        let excerpts = try await reflections.savedReflectionExcerpts(query: query, limit: boundedLimit)
        return excerpts.sorted { $0.date > $1.date }.prefix(boundedLimit).map {
            ReflectionExcerpt(
                noteID: $0.noteID,
                title: $0.title,
                date: $0.date,
                text: String($0.text.prefix(500))
            )
        }
    }
}
