import Foundation
import SwiftData

/// The countries that come with the app. The list never changes while the app
/// runs, so it is decoded once and shared.
final class StorefrontCatalog: Sendable {
    private static let bundled = Result { try loadBundledStorefronts() }

    static let definitions: [StorefrontDefinition] = ((try? bundled.get()) ?? []).map {
        StorefrontDefinition(
            code: $0.code.lowercased(),
            name: $0.name,
            flagEmoji: $0.flagEmoji,
            title: "\($0.flagEmoji) \($0.name)"
        )
    }

    static let definitionsByCode = Dictionary(definitions.map { ($0.code, $0) }) { first, _ in first }

    private static let alpha2CodesByAlpha3: [String: String] = ((try? bundled.get()) ?? []).reduce(into: [:]) {
        guard let alpha3Code = $1.alpha3Code?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !alpha3Code.isEmpty
        else { return }
        $0[alpha3Code] = $1.code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static let aliasesByCode = Dictionary(grouping: alpha2CodesByAlpha3.keys) { alpha2CodesByAlpha3[$0] ?? $0 }

    func bundledStorefronts() throws -> [BundledStorefront] {
        try Self.bundled.get()
    }

    func seedIfNeeded(in modelContext: ModelContext) throws {
        try Self.seed(bundledStorefronts(), in: modelContext)
        if modelContext.hasChanges { try modelContext.save() }
    }

    /// The stored list only changes with an update of the app. Every other
    /// launch finds nothing to do and does not wait for another OpenASO process
    /// that is saving.
    func seedIfNeeded(using backgroundModelStore: BackgroundModelStore) async throws {
        let seeds = try bundledStorefronts()
        let isNeeded = try await backgroundModelStore.read { modelContext in
            try Self.seed(seeds, in: modelContext)
            return modelContext.hasChanges
        }
        guard isNeeded else { return }
        try await backgroundModelStore.write { try Self.seed(seeds, in: $0) }
    }

    private static func loadBundledStorefronts() throws -> [BundledStorefront] {
        guard let url = Bundle.main.url(forResource: "storefronts", withExtension: "json") else {
            throw OpenASOError.providerUnavailable("The bundled storefront list is missing.")
        }

        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode([BundledStorefront].self, from: data)
    }

    static func normalizedStorefrontCode(_ code: String?) -> String {
        let code = code?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        guard !code.isEmpty else {
            return "app-store-connect"
        }
        return alpha2CodesByAlpha3[code] ?? code
    }

    /// The code itself and every other code stored for the same country.
    static func storefrontCodeAliases(for code: String) -> [String] {
        let code = normalizedStorefrontCode(code)
        return Set([code] + aliasesByCode[code, default: []]).sorted()
    }

    /// Changes only what differs, so a context without changes afterwards
    /// already had the whole list.
    private static func seed(_ seeds: [BundledStorefront], in modelContext: ModelContext) throws {
        let existingStorefronts = try modelContext.fetch(FetchDescriptor<Storefront>())
        let existingByCode = Dictionary(uniqueKeysWithValues: existingStorefronts.map { ($0.code, $0) })
        let seedCodes = Set(seeds.map { $0.code.lowercased() })

        for existing in existingStorefronts where !seedCodes.contains(existing.code) {
            modelContext.delete(existing)
        }

        for seed in seeds {
            let normalizedCode = seed.code.lowercased()

            if let existing = existingByCode[normalizedCode] {
                if existing.name != seed.name {
                    existing.name = seed.name
                }

                if existing.flagEmoji != seed.flagEmoji {
                    existing.flagEmoji = seed.flagEmoji
                }

                if existing.languageCode != seed.languageCode {
                    existing.languageCode = seed.languageCode
                }

                continue
            }

            modelContext.insert(
                Storefront(
                    code: normalizedCode,
                    name: seed.name,
                    flagEmoji: seed.flagEmoji,
                    languageCode: seed.languageCode
                )
            )
        }
    }
}

struct StorefrontDefinition: Identifiable, Hashable, Sendable {
    let code: String
    let name: String
    let flagEmoji: String
    let title: String

    var id: String { code }
}

struct BundledStorefront: Decodable, Hashable, Sendable {
    let code: String
    let name: String
    let alpha3Code: String?
    let flagEmoji: String
    let languageCode: String
}
