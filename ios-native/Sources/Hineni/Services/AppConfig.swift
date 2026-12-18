import Foundation

enum AppConfig {
    static var apiOrigin: String {
        let trimmed = GeneratedConfigValues.apiOrigin.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        return cleaned.isEmpty ? "https://hineni.firstlovecenter.com" : cleaned
    }

    static var supabaseURL: String {
        let trimmed = GeneratedConfigValues.supabaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }

    static var supabasePublishableKey: String {
        GeneratedConfigValues.supabasePublishableKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var useSupabaseTokenExchange: Bool {
        GeneratedConfigValues.useSupabaseTokenExchange
    }

    static var authApiBase: String { "\(apiOrigin)/api/flc-auth" }
    static var graphqlURL: String { "\(apiOrigin)/flc-graphql" }
    static var neo4jProxyURL: String { "\(apiOrigin)/api/neo4j-members" }
    static var isSupabaseConfigured: Bool {
        !supabaseURL.isEmpty && !supabasePublishableKey.isEmpty
    }
}
