import ArgumentParser
import Foundation

struct TestResultsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "results",
        abstract: "Work with integration runs' results files (--results-json).",
        subcommands: [TestResultsMergeCommand.self]
    )
}

struct TestResultsMergeCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "merge",
        abstract: "Merge a sharded run's results into one table, from its plan (--plan-shards) and each run's --results-json.",
        discussion: """
        Each --result names the slot it ran in: slot=file. A slot with several runs (its plan lists them) \
        takes its files in that order. A run with no file is shown unrun, as having stopped before \
        reporting. Exits non-zero when any game failed, any run didn't report, or the plan had games no \
        slot could run (docs/testing.md#planning-shards-for-another-tool).
        """
    )

    @OptionGroup var global: GlobalOptions

    @Option(help: ArgumentHelp("The plan --plan-shards printed.", valueName: "file"))
    var plan: String

    @Option(name: .customLong("result"), help: ArgumentHelp("A run's results file, as slot=file. Repeat it for each run.",
                                                            valueName: "slot=file"))
    var results: [String] = []

    func validate() throws {
        for result in results where Self.parse(result) == nil {
            throw ValidationError("--result takes slot=file, not \(result).")
        }
    }

    static func parse(_ value: String) -> (slot: String, file: String)? {
        guard let equals = value.firstIndex(of: "="), equals != value.startIndex, value.index(after: equals) != value.endIndex else { return nil }
        return (String(value[..<equals]), String(value[value.index(after: equals)...]))
    }

    func run() async throws {
        let session = try Session.start(global)
        let decoder = JSONDecoder()
        let planURL = URL(fileURLWithPath: (plan as NSString).expandingTildeInPath)
        let planFile: ShardPlanFile
        do {
            planFile = try decoder.decode(ShardPlanFile.self, from: Data(contentsOf: planURL))
        } catch {
            throw SCError("Couldn't read the plan \(plan): \(error.localizedDescription)")
        }
        var files: [String: [URL]] = [:]
        for result in results.compactMap(Self.parse) {
            files[result.slot, default: []].append(URL(fileURLWithPath: (result.file as NSString).expandingTildeInPath))
        }
        let outcomes = Self.outcomes(plan: planFile, files: files) { url in
            try decoder.decode(ShardResult.self, from: Data(contentsOf: url))
        }
        let sources = Set(planFile.shards.flatMap { $0.runs.flatMap(\.sources) })
        try await ShardReport.report(outcomes, unrunnable: planFile.unrunnable, order: planFile.order,
                                     showSource: sources != [IntegrationSource.disk.rawValue], ui: session.ui)
    }

    /// Each planned run's outcome: its file's results, or why it has none.
    static func outcomes(plan: ShardPlanFile, files: [String: [URL]],
                         read: (URL) throws -> ShardResult) -> [ShardOutcome] {
        plan.shards.flatMap { shard in
            shard.runs.enumerated().map { index, run in
                let outcome: ShardOutcome.Result
                if let file = files[shard.slot]?.dropFirst(index).first {
                    do {
                        outcome = .reported(try read(file))
                    } catch {
                        outcome = .infrastructure("its results file \(file.path) couldn't be read: \(error.localizedDescription)")
                    }
                } else {
                    outcome = .infrastructure("it stopped before reporting (no results file given for it)")
                }
                return ShardOutcome(mac: shard.slot, session: shard.slot, planned: run.rows, result: outcome)
            }
        }
    }
}
