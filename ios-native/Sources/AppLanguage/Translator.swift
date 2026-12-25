import Foundation

/// Translates finished English text, so screens keep plain English in their code. Keys are lower-case
/// English; `{0}` stands for any value and `{#}` for a number. Kept the same as Tr.kt in FLC One Android.
/// Text it does not know, such as people's names, comes back unchanged.
public final class Translator: @unchecked Sendable {
    private struct Template {
        let parts: [[Character]]
        let number: Bool
        let value: String
        let size: Int
    }

    private let phrases: [String: String]
    private let templates: [Template]
    private var cache: [String: String] = [:]
    private let lock = NSLock()

    public init(_ entries: [String: String]) {
        var phrases: [String: String] = [:]
        var found: [Template] = []
        for (key, value) in entries {
            let k = Self.bare(key), v = Self.bare(value)
            if k.contains("{") {
                let parts = Self.split(k)
                found.append(Template(parts: parts, number: k.contains("{#}"), value: v, size: parts.reduce(0) { $0 + $1.count }))
            } else {
                phrases[k] = v
            }
        }
        self.phrases = phrases
        // Ties are broken by text so that every launch picks the same one.
        templates = found.sorted { $0.size != $1.size ? $0.size > $1.size : $0.value < $1.value }
    }

    public convenience init?(json: Data) {
        guard let entries = try? JSONDecoder().decode([String: String].self, from: json) else { return nil }
        self.init(entries)
    }

    public func translate(_ text: String) -> String {
        guard Self.hasWord(text) else { return text }
        lock.lock()
        let known = cache[text]
        lock.unlock()
        if let known { return known }
        let result = find(text, 0) ?? text
        lock.lock()
        if cache.count > 4000 { cache.removeAll() }
        cache[text] = result
        lock.unlock()
        return result
    }

    private func find(_ text: String, _ depth: Int) -> String? {
        let core = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !core.isEmpty, depth <= 3, Self.hasWord(core), let range = text.range(of: core) else { return nil }
        let base = Self.bare(core)
        let end = core.dropFirst(base.count)
        var result: String
        if let found = phrase(base) ?? template(base, depth) {
            let shouted = base.contains(where: \.isLetter) && base == base.uppercased()
            result = (shouted ? found.uppercased() : found) + end
        } else if let found = parts(core, depth) {
            result = found
        } else {
            return nil
        }
        result = text[..<range.lowerBound] + result + text[range.upperBound...]
        return result
    }

    private func phrase(_ base: String) -> String? {
        // Two capitals are somebody's initials.
        if base.count <= 2, base == base.uppercased(), base != "OK" { return nil }
        return phrases[base.lowercased()]
    }

    private func template(_ base: String, _ depth: Int) -> String? {
        let lower = Array(base.lowercased()), original = Array(base)
        guard lower.count == original.count, original.count <= 500 else { return nil }
        for t in templates {
            guard let values = match(t, lower, original) else { continue }
            var out = t.value
            for (i, v) in values.enumerated() { out = out.replacingOccurrences(of: "{\(i)}", with: find(v, depth + 1) ?? v) }
            return out
        }
        return nil
    }

    private func match(_ t: Template, _ lower: [Character], _ original: [Character]) -> [String]? {
        let first = t.parts[0], last = t.parts[t.parts.count - 1]
        guard lower.count > t.size, lower.starts(with: first), lower.suffix(last.count).elementsEqual(last) else { return nil }
        let stop = lower.count - last.count
        var at = first.count
        var values: [String] = []
        for part in t.parts.dropFirst().dropLast() {
            var next = at + 1
            while next + part.count <= stop, !lower[next..<(next + part.count)].elementsEqual(part) { next += 1 }
            guard next + part.count <= stop else { return nil }
            values.append(String(original[at..<next]))
            at = next + part.count
        }
        guard at < stop else { return nil }
        values.append(String(original[at..<stop]))
        return !t.number || values[0].contains(where: \.isNumber) ? values : nil
    }

    /// "Council · 5 members": each part on its own.
    private func parts(_ text: String, _ depth: Int) -> String? {
        guard let separator = ["\n", " · ", " — ", " → "].first(where: text.contains) else { return nil }
        let pieces = text.components(separatedBy: separator)
        let done = pieces.map { find($0, depth + 1) }
        guard done.contains(where: { $0 != nil }) else { return nil }
        return zip(done, pieces).map { $0 ?? $1 }.joined(separator: separator)
    }

    private static func bare(_ s: String) -> String {
        var end = s.endIndex
        while end > s.startIndex, ".…:* ".contains(s[s.index(before: end)]) { end = s.index(before: end) }
        return String(s[..<end])
    }

    /// The fixed text around `{0}`, `{1}` and `{#}`.
    private static func split(_ s: String) -> [[Character]] {
        var parts: [[Character]] = [[]]
        var inside = false
        for c in s {
            switch c {
            case "{": inside = true
            case "}": inside = false; parts.append([])
            default: if !inside { parts[parts.count - 1].append(c) }
            }
        }
        return parts
    }

    private static func hasWord(_ s: String) -> Bool {
        var previous = false
        for c in s {
            let letter = c.isLetter
            if letter && previous { return true }
            previous = letter
        }
        return false
    }
}
