import Foundation

/// The changing greetings of the two websites. The same person sees the same one here and there.
public struct Greetings: Decodable, Sendable {
    let guest: String
    let synago: [String: [String]]
    let hineni: [String: [[String]]]

    static let all: [String: Greetings] = {
        guard let url = Bundle.module.url(forResource: "greetings", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: Greetings].self, from: data)) ?? [:]
    }()

    /// A new one every hour, by Accra time (portal: dashboards/greetings.ts).
    public static func synago(firstName: String, fullName: String, language: AppLanguage, now: Date = Date()) -> (text: String, name: String) {
        guard let g = all[language.rawValue] else { return (firstName, firstName) }
        var accra = Calendar(identifier: .gregorian)
        accra.timeZone = TimeZone(identifier: "Africa/Accra") ?? .gmt
        let bucket: String
        switch accra.component(.hour, from: now) {
        case 4..<7: bucket = "earlyMorning"
        case 7..<11: bucket = "morning"
        case 11..<14: bucket = "midday"
        case 14..<17: bucket = "afternoon"
        case 17..<21: bucket = "evening"
        case 21..<24: bucket = "night"
        default: bucket = "lateNight"
        }
        let name = firstName.isEmpty ? g.guest : firstName
        let pool = g.synago[bucket] ?? []
        guard !pool.isEmpty else { return (name, name) }
        let index = (hash(fullName.isEmpty ? name : fullName) + Int(now.timeIntervalSince1970) / 3600) % pool.count
        return (pool[index].replacingOccurrences(of: "{name}", with: name), name)
    }

    /// Two lines, a new pair for each part of the day (website: LeaderHomeScreen.tsx).
    public static func hineni(name: String, isAdmin: Bool, language: AppLanguage, now: Date = Date(), calendar: Calendar = .current) -> (title: String, detail: String) {
        guard let g = all[language.rawValue] else { return (name, "") }
        let time = calendar.dateComponents([.year, .month, .day, .hour], from: now)
        let part: Int
        switch time.hour ?? 0 {
        case 5..<12: part = 0
        case 12..<17: part = 1
        case 17..<21: part = 2
        default: part = 3
        }
        let pool = (g.hineni[["morning", "midday", "evening", "night"][part]] ?? []) + (g.hineni[isAdmin ? "admin" : "leader"] ?? [])
        guard !pool.isEmpty else { return (name, "") }
        let day = (time.year ?? 0) * 10000 + (time.month ?? 0) * 100 + (time.day ?? 0)
        let pick = pool[(day * 4 + part) % pool.count]
        return (pick[0].replacingOccurrences(of: "{name}", with: name), pick.count > 1 ? pick[1] : "")
    }

    /// The website's hash: 32-bit, over UTF-16 units.
    static func hash(_ s: String) -> Int {
        abs(Int(s.utf16.reduce(Int32(0)) { ($0 << 5) &- $0 &+ Int32($1) }))
    }
}
