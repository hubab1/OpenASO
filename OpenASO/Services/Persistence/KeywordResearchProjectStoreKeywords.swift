import Foundation
import SwiftData

/// A keyword to try in one country on one device.
struct KeywordResearchKeywordDraft: Equatable, Hashable, Sendable {
    var term: String
    var storefront: String
    var platform: AppPlatform
    var notes = ""

    /// Drafts with the same key are the same keyword.
    var queryKey: String {
        KeywordQuery.makeQueryKey(term: term, storefront: storefront, platform: platform)
    }
}

/// A project with its keywords and what is saved about them.
struct KeywordResearchProjectContents: Equatable, Sendable {
    let project: KeywordResearchProjectSnapshot
    /// Oldest first.
    let keywords: [KeywordResearchKeywordSnapshot]
    /// By query key. Keywords without any results are left out.
    let results: [String: KeywordResearchResults]
}

struct KeywordResearchKeywordsAddition: Equatable, Sendable {
    let project: KeywordResearchProjectSnapshot
    let added: [KeywordResearchKeywordSnapshot]
    /// Keywords the project had already. They keep their notes.
    let existing: [KeywordResearchKeywordSnapshot]
}

struct KeywordResearchKeywordsRemoval: Equatable, Sendable {
    let project: KeywordResearchProjectSnapshot
    let removed: [KeywordResearchKeywordSnapshot]
}

struct KeywordResearchKeywordChange: Equatable, Sendable {
    let project: KeywordResearchProjectSnapshot
    let keyword: KeywordResearchKeywordSnapshot
}

/// The keywords of a project. Every change also gives the project a new
/// revision, so that a copy that was prepared before notices it.
extension KeywordResearchProjectStore {
    func loadContents(
        of projectGeneration: KeywordResearchProjectGeneration
    ) async throws -> KeywordResearchProjectContents {
        try await modelStore.read { modelContext in
            let project = try Self.requireProject(generation: projectGeneration, in: modelContext)
            let keywords = try Self.keywords(of: project, in: modelContext).map(Self.snapshot)
            return KeywordResearchProjectContents(
                project: Self.snapshot(project),
                keywords: keywords,
                results: try KeywordResearchResults.load(for: keywords.map(\.queryKey), in: modelContext)
            )
        }
    }

    func loadResults(for queryKeys: [String]) async throws -> [String: KeywordResearchResults] {
        try await modelStore.read { try KeywordResearchResults.load(for: queryKeys, in: $0) }
    }

    /// Adds all of the keywords or, after an error, none.
    func addKeywords(
        _ drafts: [KeywordResearchKeywordDraft],
        to projectGeneration: KeywordResearchProjectGeneration
    ) async throws -> KeywordResearchKeywordsAddition {
        let drafts = try drafts.map(Self.normalized)
        let addedAt = now()
        let limit = keywordLimitPerProject

        return try await modelStore.write { modelContext in
            let project = try Self.requireProject(generation: projectGeneration, in: modelContext)
            // An earlier version could add a keyword twice, with other bytes for the same accents.
            let existing = Dictionary(
                try Self.keywords(of: project, in: modelContext).map { ($0.queryKey, $0) }
            ) { first, _ in first }
            var added: [String: KeywordResearchKeyword] = [:]
            for draft in drafts {
                // Also for an existing keyword, so that it cannot be left without its shared query.
                let query = try KeywordQuery.fetchOrInsert(
                    term: draft.term, storefront: draft.storefront, platform: draft.platform, in: modelContext
                )
                guard existing[query.queryKey] == nil, added[query.queryKey] == nil else { continue }
                guard existing.count + added.count < limit else {
                    throw KeywordResearchProjectStoreError.keywordLimitReached(projectID: project.id, maximum: limit)
                }
                added[query.queryKey] = Self.insert(
                    query, id: UUID(), notes: draft.notes, createdAt: addedAt, updatedAt: addedAt,
                    into: project, in: modelContext
                )
            }
            if !added.isEmpty {
                project.updatedAt = Self.nextRevisionDate(previous: project.updatedAt, candidate: addedAt)
            }

            var queryKeys: Set<String> = []
            let requested = drafts.map(\.queryKey).filter { queryKeys.insert($0).inserted }
            return KeywordResearchKeywordsAddition(
                project: Self.snapshot(project),
                added: requested.compactMap { added[$0] }.map(Self.snapshot),
                existing: requested.compactMap { existing[$0] }.map(Self.snapshot)
            )
        }
    }

    /// Changes a keyword. Its checks and its popularity belong to the keyword,
    /// country, and device together, so another one of these makes it a new
    /// entry with another ID. The date it was added stays the same.
    func updateKeyword(
        _ keywordGeneration: KeywordResearchKeywordGeneration,
        in projectGeneration: KeywordResearchProjectGeneration,
        to draft: KeywordResearchKeywordDraft
    ) async throws -> KeywordResearchKeywordChange {
        let draft = try Self.normalized(draft)
        let changedAt = now()

        return try await modelStore.write { modelContext in
            let project = try Self.requireProject(generation: projectGeneration, in: modelContext)
            let keywords = try Self.keywords(of: project, in: modelContext)
            guard var keyword = keywords.first(where: { $0.generation == keywordGeneration }) else {
                throw KeywordResearchProjectStoreError.keywordNotFound(keywordGeneration.id)
            }
            if draft.queryKey == keyword.queryKey {
                keyword.notes = draft.notes
                keyword.updatedAt = Self.nextRevisionDate(previous: keyword.updatedAt, candidate: changedAt)
            } else {
                if let other = keywords.first(where: { $0.queryKey == draft.queryKey }) {
                    throw KeywordResearchProjectStoreError.keywordExists(other.id)
                }
                let query = try KeywordQuery.fetchOrInsert(
                    term: draft.term, storefront: draft.storefront, platform: draft.platform, in: modelContext
                )
                let createdAt = keyword.createdAt
                modelContext.delete(keyword)
                keyword = Self.insert(
                    query, id: UUID(), notes: draft.notes, createdAt: createdAt, updatedAt: changedAt,
                    into: project, in: modelContext
                )
            }
            project.updatedAt = Self.nextRevisionDate(previous: project.updatedAt, candidate: changedAt)
            return KeywordResearchKeywordChange(
                project: Self.snapshot(project),
                keyword: Self.snapshot(keyword)
            )
        }
    }

    /// Removes the keywords that are still there and returns them for `restoreKeywords`.
    func removeKeywords(
        _ keywordGenerations: Set<KeywordResearchKeywordGeneration>,
        from projectGeneration: KeywordResearchProjectGeneration
    ) async throws -> KeywordResearchKeywordsRemoval {
        let removedAt = now()

        return try await modelStore.write { modelContext in
            let project = try Self.requireProject(generation: projectGeneration, in: modelContext)
            let keywords = try Self.keywords(of: project, in: modelContext)
                .filter { keywordGenerations.contains($0.generation) }
            let removed = keywords.map(Self.snapshot)
            for keyword in keywords {
                modelContext.delete(keyword)
            }
            if !removed.isEmpty {
                project.updatedAt = Self.nextRevisionDate(previous: project.updatedAt, candidate: removedAt)
            }
            return KeywordResearchKeywordsRemoval(project: Self.snapshot(project), removed: removed)
        }
    }

    /// Brings back removed keywords with their IDs, notes, and dates. Leaves
    /// out those that were added again in the meantime.
    func restoreKeywords(
        _ removed: [KeywordResearchKeywordSnapshot],
        to projectGeneration: KeywordResearchProjectGeneration
    ) async throws -> KeywordResearchKeywordsAddition {
        let restoredAt = now()
        let limit = keywordLimitPerProject

        return try await modelStore.write { modelContext in
            let project = try Self.requireProject(generation: projectGeneration, in: modelContext)
            let existing = Dictionary(
                uniqueKeysWithValues: try Self.keywords(of: project, in: modelContext).map { (ExactText($0.queryKey), $0) }
            )
            let missing = removed.filter { existing[$0.queryKey] == nil }
            guard existing.count + missing.count <= limit else {
                throw KeywordResearchProjectStoreError.keywordLimitReached(projectID: project.id, maximum: limit)
            }
            let added = try missing.map { try Self.insert($0, into: project, in: modelContext) }
            if !added.isEmpty {
                project.updatedAt = Self.nextRevisionDate(previous: project.updatedAt, candidate: restoredAt)
            }
            return KeywordResearchKeywordsAddition(
                project: Self.snapshot(project),
                added: added.map(Self.snapshot),
                existing: removed.compactMap { existing[$0.queryKey] }.map(Self.snapshot)
            )
        }
    }

    /// Puts a keyword back as it was. Only its generation is new.
    @discardableResult
    static func insert(
        _ keyword: KeywordResearchKeywordSnapshot,
        into project: KeywordResearchProject,
        in modelContext: ModelContext
    ) throws -> KeywordResearchKeyword {
        let query = try KeywordQuery.fetchOrInsert(
            term: keyword.term, storefront: keyword.storefront, platform: keyword.platform, in: modelContext
        )
        return insert(
            query, id: keyword.id, notes: keyword.notes, createdAt: keyword.createdAt, updatedAt: keyword.updatedAt,
            into: project, in: modelContext
        )
    }

    private static func insert(
        _ query: KeywordQuery,
        id: UUID,
        notes: String,
        createdAt: Date,
        updatedAt: Date,
        into project: KeywordResearchProject,
        in modelContext: ModelContext
    ) -> KeywordResearchKeyword {
        let keyword = KeywordResearchKeyword(
            id: id,
            term: query.term,
            storefront: query.storefront,
            platform: query.platform,
            project: project,
            notes: notes,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        project.attachKeyword(keyword)
        modelContext.insert(keyword)
        return keyword
    }

    private static func normalized(
        _ draft: KeywordResearchKeywordDraft
    ) throws -> KeywordResearchKeywordDraft {
        let term = draft.term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, term.utf8.count <= maximumTermByteCount else {
            throw KeywordResearchProjectStoreError.invalidTerm
        }
        return KeywordResearchKeywordDraft(
            term: term,
            storefront: try normalizedStorefront(draft.storefront),
            platform: draft.platform,
            notes: try validatedNotes(draft.notes)
        )
    }
}
