import Foundation

/// Reads and writes the saved options and the game in progress.
///
/// The real app uses UserDefaults.standard with the same option keys as the
/// macOS port. Self-test and staging runs use a separate, freshly cleared
/// "uitest" suite and never write, so they cannot disturb a real install.
final class GameStore {
    static let testSuiteName = "uitest"
    static let savedGameKey = "savedGame"
    static let savedGameBackKey = "savedGameBackID"

    private let defaults: UserDefaults
    let isEphemeral: Bool

    private init(defaults: UserDefaults, isEphemeral: Bool) {
        self.defaults = defaults
        self.isEphemeral = isEphemeral
    }

    static func standard() -> GameStore {
        GameStore(defaults: .standard, isEphemeral: false)
    }

    static func ephemeral() -> GameStore {
        let defaults = UserDefaults(suiteName: testSuiteName) ?? .standard
        if defaults !== UserDefaults.standard {
            defaults.removePersistentDomain(forName: testSuiteName)
        }
        return GameStore(defaults: defaults, isEphemeral: true)
    }

    // MARK: - Options

    func loadOptions() -> Options {
        var options = Options()
        if defaults.object(forKey: "statusBar") != nil {
            options.statusBar = defaults.bool(forKey: "statusBar")
        }
        if defaults.object(forKey: "timedGame") != nil {
            options.timedGame = defaults.bool(forKey: "timedGame")
        }
        if defaults.object(forKey: "outlineDragging") != nil {
            options.outlineDragging = defaults.bool(forKey: "outlineDragging")
        }
        if defaults.object(forKey: "cumulative") != nil {
            options.cumulative = defaults.bool(forKey: "cumulative")
        }
        if let draw = defaults.object(forKey: "drawCount") as? Int, draw == 1 || draw == 3 {
            options.drawCount = draw
        }
        if let rawScoring = defaults.object(forKey: "scoring") as? Int,
           let scoring = Scoring(rawValue: rawScoring) {
            options.scoring = scoring
        }
        if let savedBack = defaults.object(forKey: "backID") as? Int, (54...65).contains(savedBack) {
            options.backID = savedBack
        } else {
            // The original picks rand() % 12 + 53 and clamps it to 54...65.
            let raw = Int.random(in: 0..<12) + 53
            options.backID = min(max(raw, 54), 65)
        }
        return options
    }

    func saveOptions(_ options: Options) {
        guard !isEphemeral else { return }
        defaults.set(options.statusBar, forKey: "statusBar")
        defaults.set(options.timedGame, forKey: "timedGame")
        defaults.set(options.outlineDragging, forKey: "outlineDragging")
        defaults.set(options.cumulative, forKey: "cumulative")
        defaults.set(options.drawCount, forKey: "drawCount")
        defaults.set(options.scoring.rawValue, forKey: "scoring")
    }

    func saveBackID(_ backID: Int) {
        guard !isEphemeral else { return }
        defaults.set(backID, forKey: "backID")
    }

    // MARK: - Game in progress

    /// The card back a resumed game was being played with, when the player
    /// has not chosen one in the Deck dialog. Without this, the original's
    /// random back on each launch would change colour mid-game whenever iOS
    /// restarts the app in the background.
    func backIDForResumedGame() -> Int? {
        guard defaults.object(forKey: "backID") == nil,
              let back = defaults.object(forKey: Self.savedGameBackKey) as? Int,
              (54...65).contains(back) else { return nil }
        return back
    }

    /// The saved game, if there is one that decodes and is a complete deck.
    /// A won game is kept too, so a cumulative Vegas total is not lost.
    func loadSavedGame() -> SavedGame? {
        guard let data = defaults.data(forKey: Self.savedGameKey),
              let saved = try? JSONDecoder().decode(SavedGame.self, from: data),
              saved.state.hasValidLayout else { return nil }
        return saved
    }

    /// Saves the game in progress, or the won board.
    func saveGame(_ game: SolitaireGame) {
        guard !isEphemeral else { return }
        if let data = try? JSONEncoder().encode(game.savedGame()) {
            defaults.set(data, forKey: Self.savedGameKey)
            defaults.set(game.options.backID, forKey: Self.savedGameBackKey)
        }
    }
}

/// Command-line switches used for automated checks in the simulator.
struct LaunchOptions {
    enum StagedState: String {
        case initial, mid, win, anim
    }

    enum StagedDialog: String {
        case options, deck, help
    }

    var uiTest = false
    var hasStagingSwitch = false
    var seed: UInt32?
    var state: StagedState?
    var dialog: StagedDialog?
    var backID: Int?

    /// Any test or staging switch: use the throwaway store and never save.
    /// Presence alone counts, so a mistyped value never falls back to real saves.
    var isTestMode: Bool { uiTest || isStaging }
    var isStaging: Bool { hasStagingSwitch }

    init(arguments: [String] = CommandLine.arguments) {
        func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        uiTest = arguments.contains("--ui-test")
        hasStagingSwitch = arguments.contains { argument in
            ["--seed", "--state", "--dialog", "--back"].contains { argument.hasPrefix($0) }
        }
        seed = value(after: "--seed").flatMap { UInt32($0) }
        state = value(after: "--state").flatMap { StagedState(rawValue: $0) }
        dialog = value(after: "--dialog").flatMap { StagedDialog(rawValue: $0) }
        backID = value(after: "--back").flatMap { Int($0) }.flatMap { (54...65).contains($0) ? $0 : nil }
    }
}
