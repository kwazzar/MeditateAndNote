//
//  FirebaseAuthTokenProvider.swift
//  MeditateAndNote
//
//  Production token source for the reflection proxy: a Firebase ID token,
//  signing in anonymously on first use. The proxy verifies the token
//  server-side; no provider key ever ships in the app.
//

import FirebaseAuth
import Foundation
import MeditateAndNoteCore

/// `Auth.auth()` raises an Objective-C exception (which Swift cannot catch)
/// when Firebase is not configured — a clone without the gitignored config
/// file must fail typed instead of dying.
final class FirebaseAuthTokenProvider: ReflectionAuthTokenProviding {

    func token() async throws -> String {
        guard FirebaseBootstrap.isConfigured else {
            throw ReflectionGenerationError.providerUnavailable
        }
        if let user = Auth.auth().currentUser {
            return try await user.getIDToken()
        }
        let result = try await Auth.auth().signInAnonymously()
        return try await result.user.getIDToken()
    }
}
