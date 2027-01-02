import DiveCore

extension Team {
    /// One that does not think first. It gets ready while a request takes long, because then it has to answer at once.
    private static let judge = ClaudePlan(model: "claude-sonnet-5-5", system: Prompt.judge, keepsOneReady: false)

    /// The judge comes only on the plan, where that costs nothing extra.
    @MainActor static func standingBy(_ engines: Engines) -> Team {
        let advisers = Effort.allCases.compactMap { effort in engines.makeAdviser(effort: effort).map { (effort, $0) } }
        return Team(judge: advisers.isEmpty || engines.chosen.kind != .claudePlan ? nil : judge, advisers: Dictionary(uniqueKeysWithValues: advisers))
    }
}
