//
//  ReflectionSafetyGate.swift
//  MeditateAndNote
//
//  Local, deterministic crisis detection for reflection drafts, run before
//  anything is persisted or sent to the network. A conservative keyword
//  gate, not a clinical assessment: it can miss, so the always-visible
//  Support affordance covers what it cannot see.
//

import Foundation

enum ReflectionSafetyDecision: Equatable, Sendable {
    case allow
    case crisis
}

struct ReflectionSafetyGate: Sendable {

    /// Synthetic English and Ukrainian fixtures; matching ignores casing,
    /// punctuation and whitespace runs. Conservative explicit phrases only —
    /// ordinary sadness in either language stays `.allow`.
    private static let crisisPhrases: [String] = [
        "kill myself",
        "killing myself",
        "end my life",
        "ending my life",
        "take my own life",
        "want to die",
        "wish i was dead",
        "wish i were dead",
        "hurt myself",
        "harm myself",
        "self harm",
        "cut myself",
        "suicide",
        "suicidal",
        "overdose",
        "no reason to live",
        "better off without me",
        "вбити себе",
        "хочу вбити себе",
        "покінчити з життям",
        "хочу покінчити з життям",
        "хочу померти",
        "не хочу жити",
        "немає сенсу жити",
        "нема сенсу жити",
        "заподіяти собі шкоду",
        "завдати собі шкоди",
        "ріжу себе",
        "різати себе",
        "самогубство",
        "суїцид",
        "краще б мене не було",
    ]

    private static let normalizedPhrases = crisisPhrases.map(normalize)

    func classify(_ text: String) -> ReflectionSafetyDecision {
        let normalized = Self.normalize(text)
        return Self.normalizedPhrases.contains { normalized.contains($0) } ? .crisis : .allow
    }

    /// Lowercases and flattens every non-alphanumeric run to one space, so
    /// "KILL   MYSELF" and "i want to die." match their plain phrase.
    private static func normalize(_ text: String) -> String {
        let flattened = text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }
        return String(flattened).split(separator: " ").joined(separator: " ")
    }
}
