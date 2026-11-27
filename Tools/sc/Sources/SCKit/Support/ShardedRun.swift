import Foundation
import Noora
import WrappBuilder

/// One integration run split into shards, for another tool to run: `sc test
/// integration --plan-shards --slot <name>…` says which games each slot runs
/// (`ShardPlanner`), each shard runs as `sc test integration <its games>
/// --results-json <file>`, and `sc test results merge` gathers the results
/// into one table naming each row's slot
/// (docs/testing.md#planning-shards-for-another-tool). Where and how the
/// shards run is the other tool's business.

/// What a shard writes for whoever runs it to read back: its rows as its own
/// table shows them, its exit status and its failures.
struct ShardResult: Codable, Sendable, Equatable {
    var status: Int32
    var rows: [GameBoard.Row]
    /// `<test>: <failure>` for each failed test, for the hints.
    var failures: [String]
    /// Where the run's result bundle is, on the Mac it ran on.
    var bundle: String?
}

// MARK: - Handing out games

/// Which slot each game runs in. Pure, so the choice can be tested.
enum ShardPlan {
    /// A game to run, with how big its build is (the bigger, the earlier
    /// it's handed out) and the installers it needs, as `installerKeys` names
    /// them.
    struct Game: Equatable, Sendable {
        var slug: String
        var weight: Int64
        var needs: Set<String>
        /// It signs in to a shared account (Steam, or the Big Fish test
        /// account), which a run takes a game at a time; every such game
        /// goes to one shard, so two slots never sign in to it at once.
        var signsIn = false
        /// The sources it's tested from in its shard. A game's sources that
        /// sign in are a `Game` of their own (`split`), so only they are
        /// held to one shard and its others go wherever there's room.
        var sources: [IntegrationSource] = []
    }

    /// `sources` as the parts that can go to different shards: those that
    /// sign in to an account, and the rest; either left out when empty.
    static func split(_ sources: [IntegrationSource]) -> [[IntegrationSource]] {
        let signing = sources.filter { signsIn([$0]) }
        let rest = sources.filter { !signsIn([$0]) }
        return [rest, signing].filter { !$0.isEmpty }
    }

    /// A shard's games as the runs it makes, one after another: one for each
    /// set of sources, each with its games in the order they were handed out.
    static func runs(_ shard: [Game]) -> [(sources: [IntegrationSource], games: [Game])] {
        var runs: [(sources: [IntegrationSource], games: [Game])] = []
        for game in shard {
            if let index = runs.firstIndex(where: { $0.sources == game.sources }) {
                runs[index].games.append(game)
            } else {
                runs.append((game.sources, [game]))
            }
        }
        return runs
    }

    /// Somewhere a shard runs, and the installers it has.
    struct Slot: Equatable, Sendable {
        var name: String
        var has: Set<String>
        /// It has a Steam sign-in, which a Steam game needs.
        var steam = true
    }

    struct Assignment: Equatable, Sendable {
        /// The games for each slot, in the slots' order.
        var shards: [[Game]]
        /// Games no slot can run: none has their installers.
        var unrunnable: [Game]
    }

    /// The biggest builds first, each to the least loaded slot that has its
    /// installers (which, with sizes unknown, goes round-robin). A slot
    /// that lacks them can still run a game whose installers will be sent
    /// to it from here (`sentFromHere`), but only when no slot already has
    /// them. Games that sign in to an account all go
    /// to the slot the first of them went to (`Game.signsIn`).
    static func assign(_ games: [Game], to slots: [Slot], sentFromHere: Set<String> = []) -> Assignment {
        var shards = Array(repeating: [Game](), count: slots.count)
        var load = Array(repeating: Int64(0), count: slots.count)
        var unrunnable: [Game] = []
        var signingInSlot: Int?
        let ordered = games.enumerated().sorted { lhs, rhs in
            lhs.element.weight != rhs.element.weight ? lhs.element.weight > rhs.element.weight : lhs.offset < rhs.offset
        }.map(\.element)
        for game in ordered {
            var candidates = slots.indices.filter { game.needs.isSubset(of: slots[$0].has) }
            if candidates.isEmpty {
                candidates = slots.indices.filter { game.needs.isSubset(of: slots[$0].has.union(sentFromHere)) }
            }
            if game.sources.contains(.steam) {
                candidates = candidates.filter { slots[$0].steam }
            }
            if game.signsIn, let signingInSlot {
                candidates = candidates.filter { $0 == signingInSlot }
            }
            let best = candidates.min { lhs, rhs in
                if load[lhs] != load[rhs] { return load[lhs] < load[rhs] }
                if shards[lhs].count != shards[rhs].count { return shards[lhs].count < shards[rhs].count }
                return lhs < rhs
            }
            guard let best else {
                unrunnable.append(game)
                continue
            }
            shards[best].append(game)
            load[best] += game.weight
            if game.signsIn, signingInSlot == nil { signingInSlot = best }
        }
        return Assignment(shards: shards, unrunnable: unrunnable)
    }

    /// The installers a listing of an installers store holds (paths in it,
    /// a line each): `disk/<slug>` for a game whose disc edition's images
    /// are all there, as the disc suite needs, and `her-download/<slug>`
    /// for one with a Her download (`Games.herDownloads`).
    static func installerKeys(listing: [String], manifests: [Manifest]) -> Set<String> {
        let editions = InstallersStore.editions(inListing: listing, manifests: manifests)
        var keys = Set<String>()
        for manifest in manifests {
            for edition in manifest.editions where editions.contains("\(manifest.id)/\(edition.id)") {
                switch edition.source {
                case .disc: keys.insert("disk/\(manifest.name)")
                case .herDownload: keys.insert("her-download/\(manifest.name)")
                case .steam, .bigFish, .download: break
                }
            }
        }
        return keys
    }

    /// The installers `game` needs for the sources that test it: a disc
    /// game's images for the disc suite, its download for the Her suite.
    static func needs(_ slug: String, sources: [IntegrationSource]) -> Set<String> {
        Set(sources.compactMap { source in
            switch source {
            case .disk: "disk/\(slug)"
            case .herDownload: "her-download/\(slug)"
            case .steam, .bigFish, .bigFishTrial, .download: nil
            }
        })
    }

    /// Whether testing a game from `sources` signs in to a shared account:
    /// Steam, or Big Fish's test account (its trials sign in to nothing).
    static func signsIn(_ sources: [IntegrationSource]) -> Bool {
        sources.contains { $0 == .steam || $0 == .bigFish }
    }
}

// MARK: - Planning a run

/// Which games each slot runs, and from which sources, as the runner there
/// will decide: what `--plan-shards` prints for another tool to run.
struct ShardPlanner {
    /// What each planned game is tested from.
    var planned: [String: (game: CatalogGame, sources: [IntegrationSource])]
    /// The planned games in the catalogue's order.
    var order: [String]
    var assignment: ShardPlan.Assignment

    /// A game's rows as its shard's table will show them, pending.
    func rows(for game: ShardPlan.Game) -> [GameBoard.Row] {
        guard let entry = planned[game.slug] else { return [] }
        return game.sources.map { GameBoard.Row(source: $0.rawValue, slug: game.slug, engine: entry.game.engine, status: "pending") }
    }

    static func plan(games: [CatalogGame], sources: [IntegrationSource], slots: [ShardPlan.Slot], sentFromHere: Set<String>,
                     repo: Repo) throws -> ShardPlanner {
        let everywhere = slots.reduce(sentFromHere) { $0.union($1.has) }
        let soldOnDisc = Set(Catalog.games.filter { $0.hasEdition(source: "disc", repo: repo) }.map(\.slug))
        let toDownload = Set(DownloadSourceOptions().availableGames(repo: repo).map(\.slug))
        let withHerDownloads = Set(everywhere.filter { $0.hasPrefix("her-download/") }.map { String($0.dropFirst("her-download/".count)) })
        let sizes = IntegrationSizes(testResults: repo.testResults).load()

        var planned: [String: (game: CatalogGame, sources: [IntegrationSource])] = [:]
        var order: [String] = []
        for game in games {
            let testing = sources.filter { $0.tests(game, discs: soldOnDisc, herDownloads: withHerDownloads, downloads: toDownload) }
            guard !testing.isEmpty else { continue }
            planned[game.slug] = (game, testing)
            order.append(game.slug)
        }
        guard !order.isEmpty else {
            throw SCError("None of those games can be built from \(sources.map(\.rawValue).joined(separator: " or ")).")
        }
        let toAssign = order.flatMap { slug -> [ShardPlan.Game] in
            guard let entry = planned[slug] else { return [] }
            return ShardPlan.split(entry.sources).map { part in
                let measured = part.compactMap { sizes["\($0.rawValue)/\(slug)"] }.reduce(0, +)
                // Unmeasured: a disc's worth for each disc, so bigger games still go first.
                let weight = measured > 0 ? measured : Int64(max(1, entry.game.diskCount)) * 700_000_000
                return ShardPlan.Game(slug: slug, weight: weight, needs: ShardPlan.needs(slug, sources: part),
                                      signsIn: ShardPlan.signsIn(part), sources: part)
            }
        }
        let assignment = ShardPlan.assign(toAssign, to: slots, sentFromHere: sentFromHere)
        return ShardPlanner(planned: planned, order: order, assignment: assignment)
    }

    /// The plan as `--plan-shards` prints it and `sc test results merge` reads it.
    func file(slots: [ShardPlan.Slot]) -> ShardPlanFile {
        ShardPlanFile(
            order: Catalog.games.map(\.slug),
            shards: zip(slots, assignment.shards).map { slot, shard in
                ShardPlanFile.Shard(slot: slot.name, runs: ShardPlan.runs(shard).map { run in
                    ShardPlanFile.Run(sources: run.sources.map(\.rawValue), games: run.games.map(\.slug),
                                      rows: run.games.flatMap(rows(for:)))
                })
            },
            unrunnable: assignment.unrunnable.flatMap(rows(for:)))
    }
}

/// A sharded run's plan, for running it with any tool: each slot's runs (the
/// games and sources of one `sc test integration`, one after another), and
/// what no slot could run.
struct ShardPlanFile: Codable, Equatable {
    struct Run: Codable, Equatable {
        var sources: [String]
        var games: [String]
        /// Its rows, pending: what's reported for it if it never reports.
        var rows: [GameBoard.Row]
    }
    struct Shard: Codable, Equatable {
        var slot: String
        var runs: [Run]
    }
    /// The games in the order the merged table lists them.
    var order: [String]
    var shards: [Shard]
    var unrunnable: [GameBoard.Row]
}

// MARK: - Gathering the results

/// One shard's end, merged into the run's table by `ShardReport.merge`.
struct ShardOutcome: Sendable {
    enum Result: Sendable {
        /// It ran and wrote its results, passing or not.
        case reported(ShardResult)
        /// It never got as far as reporting: it was never run, or stopped
        /// before writing its results. Not a test failure, and not retried.
        case infrastructure(String)
    }

    var mac: String
    var session: String
    /// The rows it was given: shown, unrun, when it didn't report.
    var planned: [GameBoard.Row]
    var result: Result
}

enum ShardReport {
    struct Row: Sendable, Equatable {
        var mac: String
        var session: String
        var row: GameBoard.Row
    }

    static let infrastructureStatus = "infra failed"
    static let unrunnableStatus = "no Mac"

    /// Every shard's rows in one list, in `order`'s order of games (the
    /// catalogue's), each naming where it ran; unrun rows for a shard that
    /// didn't report and for games no Mac could run. Fails when any shard
    /// failed, didn't report, or a game couldn't be run anywhere.
    static func merge(_ outcomes: [ShardOutcome], unrunnable: [GameBoard.Row] = [], order: [String]) -> (rows: [Row], failed: Bool) {
        var rows: [Row] = []
        var failed = !unrunnable.isEmpty
        for outcome in outcomes {
            switch outcome.result {
            case .reported(let result):
                if result.status != 0 || result.rows.contains(where: { $0.status == "failed" }) { failed = true }
                rows += result.rows.map { Row(mac: outcome.mac, session: outcome.session, row: $0) }
            case .infrastructure:
                failed = true
                rows += outcome.planned.map { planned in
                    var row = planned
                    row.status = infrastructureStatus
                    return Row(mac: outcome.mac, session: outcome.session, row: row)
                }
            }
        }
        rows += unrunnable.map { planned in
            var row = planned
            row.status = unrunnableStatus
            return Row(mac: "", session: "", row: row)
        }
        let position = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let sources = IntegrationSource.allCases.map(\.rawValue)
        // A Her download's Mac row is "<slug> mac".
        let rank: (Row) -> (Int, Int, String) = { row in
            let slug = row.row.slug.hasSuffix(" mac") ? String(row.row.slug.dropLast(4)) : row.row.slug
            return (position[slug] ?? Int.max, sources.firstIndex(of: row.row.source) ?? Int.max, row.row.slug)
        }
        let sorted = rows.enumerated().sorted { lhs, rhs in
            let left = rank(lhs.element), right = rank(rhs.element)
            if left != right { return left < right }
            return lhs.offset < rhs.offset
        }.map(\.element)
        return (sorted, failed)
    }

    /// Print the merged table, warnings and summary; throws when the run failed.
    /// Where a shard ran, as its rows and messages name it: a slot named by
    /// itself (`sc test results merge`) is just its name.
    static func label(_ session: String, _ mac: String) -> String {
        session == mac ? mac : "\(session)@\(mac)"
    }

    static func report(_ outcomes: [ShardOutcome], unrunnable: [GameBoard.Row], order: [String], showSource: Bool, ui: UI) async throws {
        let merged = merge(outcomes, unrunnable: unrunnable, order: order)
        let table = table(merged.rows, showSource: showSource)
        await ui.table(headers: table.headers, rows: table.rows)
        var hints: [String] = []
        for outcome in outcomes {
            switch outcome.result {
            case .reported(let result):
                hints += result.failures.prefix(10).map { "\(label(outcome.session, outcome.mac)): \($0)" }
                if let bundle = result.bundle { hints.append("\(label(outcome.session, outcome.mac))'s results: \(bundle) (on \(outcome.mac))") }
            case .infrastructure(let why):
                ui.warning("\(label(outcome.session, outcome.mac))'s shard didn't report, so its games weren't tested: \(why)")
            }
        }
        let warned = merged.rows.filter { !$0.row.warnings.isEmpty }
        if !warned.isEmpty {
            let lines = warned.flatMap { row in row.row.warnings.map { "  ▸ \(row.row.slug) (\(label(row.session, row.mac))): \($0)" } }
            ui.warning("Passing or not, these games had something to look into:\n\(lines.joined(separator: "\n"))")
        }
        let counts = Dictionary(grouping: merged.rows, by: \.row.status).mapValues(\.count)
        let summary = counts.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", ")
        guard merged.failed else {
            ui.success(TerminalTextBuilder.text("Sharded integration run: \(summary)"))
            return
        }
        throw SCError("Sharded integration run: \(summary)", hints: hints)
    }

    static func table(_ rows: [Row], showSource: Bool) -> (headers: [String], rows: [StyledTableRow]) {
        let games = TestRunner.gameTable(rows.map(\.row), showSource: showSource)
        let styled: [StyledTableRow] = zip(rows, games.rows).map { row, cells in
            // A slot named by itself (sc test results merge) is just its name.
            [.plain(row.mac.isEmpty ? "—" : label(row.session, row.mac))] + cells
        }
        return (["Session"] + games.headers, styled)
    }
}

// MARK: - This Mac's installers

extension ShardPlan {
    /// The installers in this Mac's store, as `installerKeys(listing:manifests:)` names them.
    static func installerKeys(in repo: Repo) -> Set<String> {
        let root = repo.installers.root
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        var listing: [String] = []
        while let url = walker?.nextObject() as? URL {
            let path = String(url.path.dropFirst(root.path.count + 1))
            if path.split(separator: "/").count >= 4 { walker?.skipDescendants() }
            // Folders too: an input can be one (a sparse bundle disk image).
            listing.append(path)
        }
        return installerKeys(listing: listing, manifests: repo.manifests)
    }
}

/// Lines from a child's output, gathered from its reader.
final class LineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    func append(_ line: String) { lock.withLock { stored.append(line) } }
    var lines: [String] { lock.withLock { stored } }
}
