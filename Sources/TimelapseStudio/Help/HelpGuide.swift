import Foundation

/// The user guide from docs/HELP.md, split into sections so only the relevant ones go to the model.
enum HelpGuide {
    struct Section: Equatable {
        var title: String
        var body: String
        var text: String { "## \(title)\n\(body)" }
    }

    static var markdown: String { HelpGuideText.markdown }
    static let sections = parse(HelpGuideText.markdown)

    /// Splits markdown at its `## ` headings. Text before the first heading is the "About" section.
    static func parse(_ markdown: String) -> [Section] {
        var out: [Section] = [], title = "About", lines: [String] = []
        func flush() {
            let body = lines.filter { !$0.hasPrefix("# ") }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty { out.append(Section(title: title, body: body)) }
            lines = []
        }
        for line in markdown.components(separatedBy: "\n") {
            if line.hasPrefix("## ") { flush(); title = String(line.dropFirst(3)) } else { lines.append(line) }
        }
        flush()
        return out
    }

    private static let ignored: Set<String> = ["the", "and", "how", "can", "does", "what", "why", "with", "for", "from", "that", "this",
                                               "you", "your", "are", "fix", "get", "make", "use", "doe", "there", "into", "about", "when", "its"]

    /// Lowercased words of three letters or more, with a plural "s" dropped.
    static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter }.map { w in w.count > 3 && w.hasSuffix("s") ? String(w.dropLast()) : String(w) }
            .filter { $0.count >= 3 && !ignored.contains($0) }
    }

    /// The sections that best match a question, best first. Falls back to Common problems.
    static func relevant(to question: String, in sections: [Section] = sections, limit: Int = 2) -> [Section] {
        let asked = Set(words(question))
        let scored = sections.map { s -> (Section, Int) in
            let title = words(s.title), body = words(s.body)
            return (s, asked.reduce(0) { n, w in n + 4 * title.filter { $0 == w }.count + body.filter { $0 == w }.count })
        }
        let best = scored.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
        return best.isEmpty ? sections.filter { $0.title == "Common problems" } : Array(best)
    }

    /// searchHelp: the best sections for a query, cut to fit the model's small context.
    static func search(_ query: String, limit: Int = 2, maxCharacters: Int = 1400) -> String {
        let asked = Set(words(query))
        let matched = sections.contains { s in !asked.isDisjoint(with: words(s.title + " " + s.body)) }
        var text = relevant(to: query, limit: limit).map(\.text).joined(separator: "\n\n")
        if text.count > maxCharacters { text = String(text.prefix(maxCharacters - 1)) + "…" }
        return matched ? text : "Nothing in the guide matches “\(query)”. The closest help is:\n\(text)"
    }
}
