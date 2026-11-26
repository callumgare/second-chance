import Foundation

/// The repo's `.env` (see `.env.example`): local settings that aren't
/// committed, nor synced by `--on` — the Sentry DSN the build writes into the
/// app, the Sentry organisation and project `sc release` uploads debug
/// symbols to, and whether tests hide their windows on this Mac.
///
/// `.slot.env` beside it, when there is one, goes over it: what `sc runtime
/// prepare` writes for a copy that runs somewhere else (only the settings a
/// run there needs), and a key in both takes `.slot.env`'s value.
enum DotEnv {
    static let fileName = ".env"
    static let runtimeFileName = ".slot.env"

    /// `KEY=value` lines, as a shell would read them: blank lines and `#`
    /// comments skipped, an optional `export`, optional quotes, last one wins.
    static func parse(_ text: String) -> [String: String] {
        var values: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            if line.hasPrefix("export ") { line = String(line.dropFirst("export ".count)) }
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let first = value.first, first == value.last, first == "\"" || first == "'" {
                value = String(value.dropFirst().dropLast())
            }
            values[key] = value
        }
        return values
    }

    static func load(_ repo: Repo) -> [String: String] {
        load(repo.root.appendingPathComponent(fileName))
            .merging(load(repo.root.appendingPathComponent(runtimeFileName))) { _, runtime in runtime }
    }

    static func load(_ file: URL) -> [String: String] {
        (try? String(contentsOf: file, encoding: .utf8)).map(parse) ?? [:]
    }
}
