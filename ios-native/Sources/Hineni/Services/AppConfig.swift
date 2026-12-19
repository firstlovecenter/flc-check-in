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

    /// Direct FLC Auth service (zero Vercel proxy).
    static var authApiBase: String {
        let raw = GeneratedConfigValues.authApiBase.trimmingCharacters(in: .whitespacesAndNewlines)
        var cleaned = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        if cleaned.lowercased().hasSuffix("/login") {
            cleaned = String(cleaned.dropLast(6))
        }
        return cleaned.isEmpty ? "https://auth.firstlovecenter.com" : cleaned
    }

    /// Direct Synago Neo4j-GraphQL v6 endpoint (zero Vercel proxy).
    static var graphqlURL: String {
        let raw = GeneratedConfigValues.graphqlURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "https://api-synago.firstlovecenter.com/graphql" : raw
    }

    /// Direct read-only Neo4j Supabase Edge Function (zero Vercel proxy).
    static var neo4jProxyURL: String {
        guard !supabaseURL.isEmpty else { return "" }
        return "\(supabaseURL)/functions/v1/flc-neo4j-read"
    }

    static var isSupabaseConfigured: Bool {
        !supabaseURL.isEmpty && !supabasePublishableKey.isEmpty
    }
}
