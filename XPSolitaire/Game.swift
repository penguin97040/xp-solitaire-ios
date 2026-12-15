import Foundation

enum Suit: Int, CaseIterable, Codable {
    case clubs = 0
    case diamonds = 1
    case hearts = 2
    case spades = 3

    var isRed: Bool { self == .diamonds || self == .hearts }
}

enum Scoring: Int, Codable {
    case standard = 302
    case vegas = 303
    case none = 304
}

/// A card is encoded as rank * 4 + suit, matching cards.dll's resource layout:
/// clubs/diamonds/hearts/spades, with ace as rank 0 and king as rank 12.
struct Card: Equatable, Codable {
    var rank: Int
    var suit: Suit
    var faceUp: Bool

    init(rank: Int, suit: Suit, faceUp: Bool = false) {
        self.rank = rank
        self.suit = suit
        self.faceUp = faceUp
    }

    init(id: Int, faceUp: Bool = false) {
        self.rank = id / 4
        self.suit = Suit(rawValue: id % 4)!
        self.faceUp = faceUp
    }

    var id: Int { rank * 4 + suit.rawValue }
}

struct Options: Equatable, Codable {
    var statusBar = true
    var timedGame = true
    var outlineDragging = false
    var drawCount = 3
    var scoring: Scoring = .standard
    var cumulative = false
    var backID = 54
}

extension Options {
    /// The original Options dialog starts a new deal only when one of these
    /// three rules changes; status bar, outline and cumulative apply live.
    func changesGame(comparedTo old: Options) -> Bool {
        drawCount != old.drawCount || timedGame != old.timedGame || scoring != old.scoring
    }
}

enum PileLocation: Equatable {
    case stock
    case waste
    case foundation(Int)
    case tableau(Int)
}

struct GameState: Equatable, Codable {
    var stock: [Card]
    var waste: [Card]
    var foundations: [[Card]]
    var tableaus: [[Card]]
    var score: Int
    var passes: Int
}

extension GameState {
    /// True when the piles have the right shape and hold each of the 52 cards
    /// exactly once. Used to reject a damaged or out-of-date saved game.
    var hasValidLayout: Bool {
        guard foundations.count == 4, tableaus.count == 7, passes >= 0 else { return false }
        let ids = (stock + waste + foundations.joined() + tableaus.joined()).map(\.id)
        guard ids.count == 52, ids.allSatisfy({ (0..<52).contains($0) }) else { return false }
        return Set(ids).count == 52
    }
}

/// Everything needed to resume a game after iOS closes the app. Options are
/// saved separately, as on macOS.
struct SavedGame: Equatable, Codable {
    var state: GameState
    var timerTicks: Int
    var timerStarted: Bool
    var isWon: Bool
    var bonusAwarded: Int
    var seedUsed: UInt32
    var undoSnapshot: GameState?
}

final class SolitaireGame {
    var options: Options

    private(set) var stock: [Card] = []
    private(set) var waste: [Card] = []
    private(set) var foundations: [[Card]] = Array(repeating: [], count: 4)
    private(set) var tableaus: [[Card]] = Array(repeating: [], count: 7)
    private(set) var score = 0
    private(set) var passes = 0
    private(set) var timerTicks = 0
    private(set) var timerStarted = false
    private(set) var canUndo = false
    private var undoSnapshot: GameState?
    private(set) var isWon = false
    private(set) var bonusAwarded = 0
    private(set) var seedUsed: UInt32 = 0
    private var rngState: UInt32 = 0

    init(options: Options = Options(), seed: UInt32? = nil) {
        self.options = options
        dealNewGame(preserveCumulativeScore: true, seed: seed)
    }

    var timerSeconds: Int { timerTicks >> 2 }

    /// New deal. A Vegas cumulative score is kept across menu/F2 deals, but not
    /// when options are applied (matching the two different call sites in sol.exe).
    func dealNewGame(preserveCumulativeScore: Bool, seed: UInt32? = nil) {
        let usedSeed = seed ?? (UInt32(Date().timeIntervalSince1970) & 0x7fff)
        seedUsed = usedSeed
        let keepScore = preserveCumulativeScore && options.scoring == .vegas && options.cumulative
        if !keepScore {
            score = 0
        }
        // Event 6 is the new-deal score event.
        switch options.scoring {
        case .standard:
            score = max(score, 0)
        case .vegas:
            score -= 52
        case .none:
            break
        }
        passes = 0
        timerTicks = 0
        timerStarted = false
        canUndo = false
        undoSnapshot = nil
        isWon = false
        bonusAwarded = 0

        var deck = (0..<52).map { Card(id: $0, faceUp: false) }
        rngState = usedSeed & 0x7fff
        // The original takes five passes over the deck, swapping each card with
        // a card chosen by MSVC rand() % 52.
        for _ in 0..<5 {
            for i in 0..<52 {
                let j = nextRandom() % 52
                deck.swapAt(i, j)
            }
        }
        stock = deck
        waste = []
        foundations = Array(repeating: [], count: 4)
        tableaus = Array(repeating: [], count: 7)

        // Deal columns 0...6. In round r, columns r...6 each receive a card;
        // the first card of the round (to column r) is face up, the rest face down.
        for r in 0..<7 {
            for c in r..<7 {
                var card = stock.removeLast()
                card.faceUp = (c == r)
                tableaus[c].append(card)
            }
        }
    }

    private func nextRandom() -> Int {
        rngState = rngState &* 214013 &+ 2531011
        return Int((rngState >> 16) & 0x7fff)
    }

    /// The original timer only runs after the first left click or stock click
    /// after a deal; think-time before that does not count.
    func startTimer() {
        timerStarted = true
    }

    @discardableResult
    func timerTick() -> Bool {
        guard options.timedGame, timerStarted, !isWon else { return false }
        let next = min(timerTicks + 1, 0x7ffe)
        guard next != timerTicks else { return false }
        timerTicks = next
        return true
    }

    private func applyEvent(_ event: Int) {
        switch options.scoring {
        case .none:
            return
        case .standard:
            switch event {
            case 0: // Undo costs two points in Standard scoring.
                score = max(score - 2, 0)
            case 1: // Recycling waste back into the stock.
                if options.drawCount == 1 {
                    if passes < 1 { return }
                    score = max(score - 100, 0)
                } else {
                    if passes <= 3 { return }
                    score = max(score - 20, 0)
                }
            case 2:
                score = max(score + 10, 0)
            case 3:
                score = max(score + 5, 0)
            case 4:
                score = max(score + 5, 0)
            case 5:
                score = max(score - 15, 0)
            case 6:
                score = max(score, 0)
            default:
                break
            }
        case .vegas:
            switch event {
            case 2: score += 5
            case 5: score -= 5
            case 6: score -= 52
            default: break
            }
        }
    }

    func snapshot() -> GameState {
        GameState(stock: stock, waste: waste, foundations: foundations,
                  tableaus: tableaus, score: score, passes: passes)
    }

    private func saveUndo() {
        undoSnapshot = snapshot()
        canUndo = true
    }

    private func discardUndo() {
        undoSnapshot = nil
        canUndo = false
    }

    @discardableResult
    func undo() -> Bool {
        guard canUndo, !isWon, let snapshot = undoSnapshot else { return false }
        stock = snapshot.stock
        waste = snapshot.waste
        foundations = snapshot.foundations
        tableaus = snapshot.tableaus
        score = snapshot.score
        passes = snapshot.passes
        canUndo = false
        undoSnapshot = nil
        // The original calls the score event for undo after restoring the snapshot.
        applyEvent(0)
        return true
    }

    var canRecycleWaste: Bool {
        if stock.isEmpty {
            guard !waste.isEmpty else { return false }
            if options.scoring == .vegas && passes == options.drawCount - 1 {
                return false
            }
            return true
        }
        return true
    }

    /// drawCountOverride is used by the original Ctrl+Alt+Shift stock shortcut
    /// that draws one card even when Draw Three is selected.
    @discardableResult
    func drawFromStock(drawCountOverride: Int? = nil) -> Bool {
        guard !isWon else { return false }
        if stock.isEmpty {
            guard !waste.isEmpty else { return false }
            if options.scoring == .vegas && passes == options.drawCount - 1 {
                return false
            }
            saveUndo()
            passes += 1
            stock = waste.reversed().map { card in
                var card = card
                card.faceUp = false
                return card
            }
            waste = []
            applyEvent(1)
            return true
        }
        saveUndo()
        let countToDraw = drawCountOverride ?? options.drawCount
        let count = min(countToDraw, stock.count)
        for _ in 0..<count {
            var card = stock.removeLast()
            card.faceUp = true
            waste.append(card)
        }
        return true
    }

    @discardableResult
    func flipTopTableau(column: Int) -> Bool {
        guard !isWon, tableaus.indices.contains(column),
              let top = tableaus[column].last, !top.faceUp else { return false }
        discardUndo()
        tableaus[column][tableaus[column].count - 1].faceUp = true
        applyEvent(4)
        return true
    }

    func canPlace(card: Card, on destination: PileLocation) -> Bool {
        guard card.faceUp else { return false }
        switch destination {
        case .foundation(let i):
            guard foundations.indices.contains(i) else { return false }
            if let top = foundations[i].last {
                return card.suit == top.suit && card.rank == top.rank + 1
            }
            return card.rank == 0
        case .tableau(let i):
            guard tableaus.indices.contains(i) else { return false }
            if let top = tableaus[i].last {
                guard top.faceUp else { return false }
                return top.suit.isRed != card.suit.isRed && card.rank == top.rank - 1
            }
            return card.rank == 12
        case .stock, .waste:
            return false
        }
    }

    /// Returns the face-up card suffix that a drag starting at cardIndex would carry.
    func dragCards(from source: PileLocation, cardIndex: Int) -> [Card]? {
        switch source {
        case .stock:
            return nil
        case .waste:
            guard !waste.isEmpty, cardIndex == waste.count - 1, waste[cardIndex].faceUp else { return nil }
            return [waste[cardIndex]]
        case .foundation(let i):
            guard foundations.indices.contains(i), !foundations[i].isEmpty,
                  cardIndex == foundations[i].count - 1, foundations[i][cardIndex].faceUp else { return nil }
            return [foundations[i][cardIndex]]
        case .tableau(let i):
            guard tableaus.indices.contains(i), tableaus[i].indices.contains(cardIndex) else { return nil }
            let cards = Array(tableaus[i][cardIndex...])
            guard !cards.isEmpty, cards.allSatisfy({ $0.faceUp }) else { return nil }
            return cards
        }
    }

    func canDrop(_ cards: [Card], from source: PileLocation, to destination: PileLocation) -> Bool {
        guard !isWon, !cards.isEmpty, source != destination,
              let first = cards.first, canPlace(card: first, on: destination) else { return false }
        switch destination {
        case .foundation:
            return cards.count == 1
        case .tableau:
            return true
        case .stock, .waste:
            return false
        }
    }

    @discardableResult
    func performMove(from source: PileLocation, cardIndex: Int, to destination: PileLocation) -> Bool {
        guard !isWon, let cards = dragCards(from: source, cardIndex: cardIndex),
              canDrop(cards, from: source, to: destination) else { return false }
        saveUndo()

        switch source {
        case .waste:
            waste.removeLast()
        case .foundation(let i):
            foundations[i].removeLast()
        case .tableau(let i):
            tableaus[i].removeLast(cards.count)
        case .stock:
            return false
        }

        switch destination {
        case .foundation(let i):
            foundations[i].append(contentsOf: cards)
        case .tableau(let i):
            tableaus[i].append(contentsOf: cards)
        case .stock, .waste:
            break
        }

        switch destination {
        case .foundation:
            switch source {
            case .waste, .tableau:
                applyEvent(2)
            default:
                break
            }
        case .tableau:
            switch source {
            case .waste:
                applyEvent(3)
            case .foundation:
                applyEvent(5)
            default:
                break
            }
        default:
            break
        }

        checkForWinAndAwardBonus()
        return true
    }

    /// Right-click/double-click style move: try each foundation for the top card.
    @discardableResult
    func autoMoveTopToFoundation(from source: PileLocation) -> Bool {
        guard !isWon else { return false }
        let cardIndex: Int
        let card: Card
        switch source {
        case .waste:
            guard let top = waste.last, top.faceUp else { return false }
            card = top
            cardIndex = waste.count - 1
        case .tableau(let i):
            guard tableaus.indices.contains(i), let top = tableaus[i].last, top.faceUp else { return false }
            card = top
            cardIndex = tableaus[i].count - 1
        default:
            return false
        }
        for f in 0..<4 {
            if canPlace(card: card, on: .foundation(f)) {
                return performMove(from: source, cardIndex: cardIndex, to: .foundation(f))
            }
        }
        return false
    }

    /// The Windows game's right-click (and Ctrl+A) walks piles in the order
    /// waste, then tableaus 0...6, and moves one eligible top card from each
    /// pile in a single action.
    @discardableResult
    func autoMoveAllAvailableToFoundation() -> Bool {
        guard !isWon else { return false }
        var moved = false
        if autoMoveTopToFoundation(from: .waste) { moved = true }
        for column in 0..<7 where !isWon {
            if autoMoveTopToFoundation(from: .tableau(column)) { moved = true }
        }
        return moved
    }

    @discardableResult
    func checkForWinAndAwardBonus() -> Bool {
        guard !isWon, foundations.allSatisfy({ $0.count == 13 }) else { return false }
        isWon = true
        var bonus = 0
        if options.scoring == .standard {
            if options.timedGame && timerTicks >= 120 {
                let seconds = timerTicks >> 2
                bonus = (20000 / seconds) * 35
            }
            score = max(score + bonus, 0)
        }
        bonusAwarded = bonus
        return true
    }

    /// Hidden Alt+Shift+2 cheat from sol.exe: complete the foundations and win.
    func forceWin() {
        stock = []
        waste = []
        foundations = (0..<4).map { suitIndex in
            (0..<13).map { rank in
                Card(rank: rank, suit: Suit(rawValue: suitIndex)!, faceUp: true)
            }
        }
        tableaus = Array(repeating: [], count: 7)
        isWon = false
        bonusAwarded = 0
        discardUndo()
        checkForWinAndAwardBonus()
    }

    func savedGame() -> SavedGame {
        SavedGame(state: snapshot(), timerTicks: timerTicks, timerStarted: timerStarted,
                  isWon: isWon, bonusAwarded: bonusAwarded, seedUsed: seedUsed,
                  undoSnapshot: canUndo ? undoSnapshot : nil)
    }

    /// Resumes a saved game. Returns false, leaving the current game untouched,
    /// when the saved piles are not a complete deck or the won flag does not
    /// match the foundations. A damaged undo snapshot is dropped on its own.
    @discardableResult
    func restore(_ saved: SavedGame) -> Bool {
        let state = saved.state
        guard state.hasValidLayout, (0...0x7ffe).contains(saved.timerTicks) else { return false }
        let complete = state.foundations.allSatisfy { $0.count == 13 }
        guard saved.isWon == complete else { return false }
        stock = state.stock
        waste = state.waste
        foundations = state.foundations
        tableaus = state.tableaus
        score = state.score
        passes = state.passes
        timerTicks = saved.timerTicks
        timerStarted = saved.timerStarted
        isWon = saved.isWon
        bonusAwarded = saved.bonusAwarded
        seedUsed = saved.seedUsed
        if !saved.isWon, let undo = saved.undoSnapshot, undo.hasValidLayout {
            undoSnapshot = undo
            canUndo = true
        } else {
            undoSnapshot = nil
            canUndo = false
        }
        return true
    }

    // Used by the rule tests and the offscreen snapshot mode.
    func restoreForTesting(_ state: GameState) {
        stock = state.stock
        waste = state.waste
        foundations = state.foundations
        tableaus = state.tableaus
        score = state.score
        passes = state.passes
        timerTicks = 0
        timerStarted = false
        canUndo = false
        undoSnapshot = nil
        isWon = false
        bonusAwarded = 0
    }
}
