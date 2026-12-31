//
//  BookManager.swift
//  MeditateAndNote
//
//  Application Service: orchestrates Book use cases
//  (import, library, reading position, content loading).
//

import Foundation
import MeditateAndNoteCore

// MARK: - Errors

enum BookImportError: Error {
    case unsupportedFile
    case unreadable(String)
}

enum BookOperationError: Error {
    case loadFailed
    case saveFailed
    case deleteFailed
}

// MARK: - Protocols for ViewModels

protocol BookProvidable: Sendable {
    func refresh() async
    var currentBooks: [Book] { get async }
    func book(with id: BookID) async throws -> Book?
    func coverData(for id: BookID) async -> Data?
    func loadContent(for id: BookID) async throws -> (Book, BookContent, ReadingPosition)
}

protocol BookManageable: Sendable {
    func importBook(from url: URL) async throws -> Book
    func delete(with id: BookID) async throws
    func saveReadingPosition(_ position: ReadingPosition, for id: BookID) async throws
    func markOpened(_ id: BookID) async throws
}

// MARK: - Book Manager (Application Service)

final actor BookManager: BookProvidable, BookManageable {
    private let logger = Logger(subsystem: Config.bundleID, category: "BookManager")
    private let store: any BookStore
    private let fileStorage: BookFileStorage
    private let eventBus: DomainEventPublisher

    private var library: [Book] = []

    init(store: any BookStore, fileStorage: BookFileStorage = BookFileStorage(), eventBus: DomainEventPublisher = DomainEventBus.shared) {
        self.store = store
        self.fileStorage = fileStorage
        self.eventBus = eventBus
    }

    // MARK: - BookProvidable

    func refresh() async {
        do {
            library = try await store.fetchAll()
        } catch {
            logger.error("Failed to fetch books — \(error.localizedDescription)")
        }
    }

    var currentBooks: [Book] { library }

    func book(with id: BookID) async throws -> Book? {
        try await store.fetch(id: id)
    }

    func coverData(for id: BookID) async -> Data? {
        (try? await store.coverData(for: id)) ?? nil
    }

    // MARK: - BookManageable

    func importBook(from url: URL) async throws -> Book {
        let format = Self.detectFormat(url: url)
        guard let format else { throw BookImportError.unsupportedFile }

        let bookID = BookID()
        let tempFileName = "\(bookID.rawValue.uuidString).tmp.\(format.rawValue)"
        let tempDestination = fileStorage.directory.appendingPathComponent(tempFileName)

        // Copy to a temporary file first so we can parse/validate it.
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        // Check source file size before copying (reject oversized uploads).
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int, size > MAX_BOOK_UNCOMPRESSED {
            throw BookImportError.unreadable("file exceeds size limit")
        }

        do {
            if FileManager.default.fileExists(atPath: tempDestination.path) {
                try FileManager.default.removeItem(at: tempDestination)
            }
            try FileManager.default.copyItem(at: url, to: tempDestination)
        } catch {
            throw BookImportError.unreadable("could not copy file for validation")
        }

        // Parse and validate the temporary file.
        let tempBook = Book(
            id: bookID,
            title: Self.humanizeFileName(url.deletingPathExtension().lastPathComponent),
            format: format,
            fileName: tempFileName
        )
        let parsed: (content: BookContent, coverData: Data?)
        do {
            parsed = try Self.parseContent(for: tempBook, fileStorage: fileStorage)
        } catch {
            // Clean up temp file on parse failure.
            try? FileManager.default.removeItem(at: tempDestination)
            throw BookImportError.unreadable("could not parse \(format.rawValue) file: \(error)")
        }
        // Reject books with no readable chapters/blocks (e.g. whitespace-only TXT,
        // FB2 with title-only sections). They would crash on open via clamped().
        guard !parsed.content.chapters.isEmpty,
              parsed.content.chapters.contains(where: { !$0.blocks.isEmpty }) else {
            try? FileManager.default.removeItem(at: tempDestination)
            throw BookImportError.unreadable("book has no readable content")
        }

        // Rename temp file to final UUID-based name.
        let finalFileName = "\(bookID.rawValue.uuidString).\(format.rawValue)"
        let finalDestination = fileStorage.directory.appendingPathComponent(finalFileName)
        do {
            try FileManager.default.moveItem(at: tempDestination, to: finalDestination)
        } catch {
            try? FileManager.default.removeItem(at: tempDestination)
            throw BookImportError.unreadable("could not finalize import")
        }

        var book = Book(
            id: bookID,
            title: Self.humanizeFileName(url.deletingPathExtension().lastPathComponent),
            format: format,
            fileName: finalFileName
        )
        if let title = parsed.content.title, !title.isEmpty { book.title = title }
        book.author = parsed.content.author
        try await store.save(book)
        if let cover = parsed.coverData {
            do {
                try await store.saveCoverData(cover, for: bookID)
            } catch {
                // Cover is non-critical; log but don't fail the import.
                print("BookManager: failed to save cover for \(bookID): \(error)")
            }
        }
        await refresh()
        eventBus.publish(.bookImported(format: format))
        return book
    }

    func delete(with id: BookID) async throws {
        guard let book = try await store.fetch(id: id) else {
            throw BookOperationError.deleteFailed
        }
        // Delete DB row first; if that fails, the file remains (safer than orphan row).
        try await store.delete(id: id)
        fileStorage.deleteBook(book)
        await refresh()
    }

    func saveReadingPosition(_ position: ReadingPosition, for id: BookID) async throws {
        try await store.saveReadingPosition(position, for: id)
    }

    func markOpened(_ id: BookID) async throws {
        guard var book = try await store.fetch(id: id) else { return }
        book.lastOpenedAt = Date()
        try await store.save(book)
        await refresh()
        eventBus.publish(.readerOpened(bookID: id))
    }

    // MARK: - Content loading (reader support)

    /// Parses the full book content for the reader.
    /// `position` restores the saved position clamped to the parsed content.
    func loadContent(for id: BookID) async throws -> (Book, BookContent, ReadingPosition) {
        guard let book = try await store.fetch(id: id) else {
            throw BookOperationError.loadFailed
        }
        guard let parsed = try? Self.parseContent(for: book, fileStorage: fileStorage) else {
            throw BookOperationError.loadFailed
        }
        let saved = (try? await store.readingPosition(for: id)) ?? ReadingPosition()
        let restored = saved.clamped(to: parsed.content)
        return (book, parsed.content, restored)
    }

    // MARK: - Helpers

    static func detectFormat(url: URL) -> BookFormat? {
        BookFormat(rawValue: url.pathExtension.lowercased())
    }

    /// Fallback title derived from a file name: books without an internal
    /// title would otherwise show raw path segments ("Marcus_Aurelius",
    /// "import."). Splits on separators, drops the known extension, tidies
    /// trailing dots/case. Mirrors Kotlin `displayTitleForLibrary`.
    static func humanizeFileName(_ raw: String) -> String {
        let known = ["fb2", "epub", "txt", "md", "markdown"]
        let nsRaw = raw as NSString
        let stem = known.contains(nsRaw.pathExtension.lowercased())
            ? nsRaw.deletingPathExtension
            : raw
        let spaced = stem
            .replacingOccurrences(of: "[.]+", with: " ", options: String.CompareOptions.regularExpression)
            .replacingOccurrences(of: "[-]+", with: " ", options: String.CompareOptions.regularExpression)
            .replacingOccurrences(of: "[_]+", with: " ", options: String.CompareOptions.regularExpression)
            .replacingOccurrences(of: " +", with: " ", options: String.CompareOptions.regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespaces)
        return spaced.isEmpty ? "Book" : spaced.prefix(1).uppercased() + spaced.dropFirst()
    }

    private static func parseContent(for book: Book, fileStorage: BookFileStorage) throws -> (content: BookContent, coverData: Data?) {
        switch book.format {
        case .fb2:
            let data = try fileStorage.loadData(for: book)
            let result = try FB2Parser().parse(data)
            return (result.content, result.coverData)
        case .epub:
            let loader = fileStorage.entryLoader(for: book)
            let result = try EPUBParser().parse(fileAccessor: loader)
            return (result.content, result.coverData)
        case .txt:
            let data = try fileStorage.loadData(for: book)
            let content = TXTParser().parse(data, title: book.title)
            return (content, nil)
        }
    }
}
