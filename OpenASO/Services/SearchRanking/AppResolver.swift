import Foundation

protocol AppResolver: Sendable {
    func resolve(appStoreID: Int64, storefrontCode: String) async throws -> ResolvedApp
    func searchApps(named query: String, storefrontCode: String, limit: Int) async throws -> [ResolvedApp]
    func searchApps(
        named query: String, storefrontCode: String, platform: AppPlatform, limit: Int
    ) async throws -> [ResolvedApp]
}

extension AppResolver {
    /// For resolvers that find the same apps for all devices.
    func searchApps(
        named query: String, storefrontCode: String, platform: AppPlatform, limit: Int
    ) async throws -> [ResolvedApp] {
        try await searchApps(named: query, storefrontCode: storefrontCode, limit: limit)
    }
}
