//
//  Destination.swift
//  MeditateAndNote
//
//  Created by Quasar on 20.07.2025.
//

import Foundation
import SwiftUI
import MeditateAndNoteCore

enum Destination: Hashable, Sendable {
    case tab(_ destination: TabDestination)
    case push(_ destination: PushDestination)
    case sheet(_ destination: SheetDestination)
    case fullScreen(_ destination: FullScreenDestination)
}

extension Destination: CustomStringConvertible {
    var description: String {
        switch self {
        case let .tab(destination): 
            return ".tab(\(destination))"
        case let .push(destination): 
            return ".push(\(destination))"
        case let .sheet(destination): 
            return ".sheet(\(destination))"
        case let .fullScreen(destination): 
            return ".fullScreen(\(destination))"
        }
    }
}

enum PushDestination: Hashable, Sendable, CustomStringConvertible {
    case newNote
    /// Opened from the post-meditation "Well Done" screen: closing the note
    /// goes to the home tab instead of back to that screen.
    case newNoteAfterMeditation
    case noteDetails(noteId: NoteID)
    case meditation(_ meditation: Meditation)
    case meditationCompletion(meditation: Meditation, session: MeditationSession)
    case guidedReflection(meditation: Meditation, session: MeditationSession)
    case reflection(conversationID: UUID)
    case streakDetail
    case settings

    var description: String {
        switch self {
        case .newNote:
            return ".newNote"
        case .newNoteAfterMeditation:
            return ".newNoteAfterMeditation"
        case let .noteDetails(noteId):
            return ".noteDetails(\(noteId))"
        case let .meditation(meditation):
            return ".meditation(\(meditation))"
        case let .meditationCompletion(meditation, session):
            return ".meditationCompletion(\(meditation), \(session.id.rawValue.uuidString.prefix(8)))"
        case let .guidedReflection(meditation, session):
            return ".guidedReflection(\(meditation), \(session.id.rawValue.uuidString.prefix(8)))"
        case let .reflection(conversationID):
            return ".reflection(\(conversationID.uuidString.prefix(8)))"
        case .streakDetail:
            return ".streakDetail"
        case .settings:
            return ".settings"
        }
    }
}

enum TabDestination: String, Hashable {
    case home
    case notes
    case meditations
    case settings
}

enum SheetDestination: Hashable, CustomStringConvertible {
    case newNote
    case meditationSettings
    case timeMeditation

    var description: String {
        switch self {
        case .newNote:
            return ".newNote"
        case .meditationSettings:
            return ".meditationSettings"
        case .timeMeditation:
            return ".timeMeditation"
        }
    }
}

extension SheetDestination: Identifiable {
    var id: String {
        switch self {
        case .newNote:
            return "newNote"
        case .meditationSettings:
            return "meditationSettings"
        case .timeMeditation:
            return ".timeMeditation"
        }
    }
}

enum FullScreenDestination: Hashable {
    case meditationSession(id: MeditationID)
    case fullScreenNote(id: NoteID)
    case reader(bookId: BookID)
}

extension FullScreenDestination: CustomStringConvertible {
    var description: String {
        switch self {
        case let .meditationSession(id):
            return ".meditationSession(\(id))"
        case let .fullScreenNote(id):
            return ".fullScreenNote(\(id))"
        case let .reader(bookId):
            return ".reader(\(bookId.rawValue.uuidString.prefix(8)))"
        }
    }
}

extension FullScreenDestination: Identifiable {
    var id: String {
        switch self {
        case let .meditationSession(id):
            return "meditationSession_\(id)"
        case let .fullScreenNote(id):
            return "fullScreenNote_\(id)"
        case let .reader(bookId):
            return "reader_\(bookId.rawValue)"
        }
    }
}

