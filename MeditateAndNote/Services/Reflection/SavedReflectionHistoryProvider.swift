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
        try await reflections.savedReflectionExcerpts(query: query, limit: min(max(limit, 0), 3))
    }
}
