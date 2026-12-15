import Foundation

var checks = 0

func check(_ condition: Bool, _ message: String, file: StaticString = #file, line: UInt = #line) {
    if !condition {
        fputs("FAIL: \(message) (line \(line))\n", stderr)
        exit(1)
    }
    checks += 1
}

func card(_ rank: Int, _ suit: Suit, _ up: Bool = true) -> Card {
    Card(rank: rank, suit: suit, faceUp: up)
}

func padded(_ piles: [[Card]]?, count: Int) -> [[Card]] {
    var result = piles ?? []
    while result.count < count { result.append([]) }
    return result
}

func state(stock: [Card] = [], waste: [Card] = [],
           foundations: [[Card]]? = nil, tableaus: [[Card]]? = nil,
           score: Int = 0, passes: Int = 0) -> GameState {
    GameState(stock: stock, waste: waste,
              foundations: padded(foundations, count: 4),
              tableaus: padded(tableaus, count: 7),
              score: score, passes: passes)
}

func baseGame(_ options: Options = Options()) -> SolitaireGame {
    let game = SolitaireGame(options: options, seed: 1)
    return game
}

// Card encoding follows cards.dll.
check(Card(id: 0) == Card(rank: 0, suit: .clubs), "card 0 is ace of clubs")
check(Card(id: 51) == Card(rank: 12, suit: .spades), "card 51 is king of spades")
check(card(12, .spades).id == 51, "king of spades encodes as 51")
check(Suit.clubs.isRed == false && Suit.diamonds.isRed && Suit.hearts.isRed && Suit.spades.isRed == false,
      "red and black suits")

// Applying options only deals a new game for the three rule changes.
let defaultOptions = Options()
var changedOptions = defaultOptions
changedOptions.statusBar = false
check(!changedOptions.changesGame(comparedTo: defaultOptions), "status bar toggle keeps the game")
changedOptions = defaultOptions
changedOptions.outlineDragging = true
check(!changedOptions.changesGame(comparedTo: defaultOptions), "outline toggle keeps the game")
changedOptions = defaultOptions
changedOptions.cumulative = true
check(!changedOptions.changesGame(comparedTo: defaultOptions), "cumulative toggle keeps the game")
changedOptions = defaultOptions
changedOptions.drawCount = 1
check(changedOptions.changesGame(comparedTo: defaultOptions), "draw count change starts a new deal")
changedOptions = defaultOptions
changedOptions.timedGame = false
check(changedOptions.changesGame(comparedTo: defaultOptions), "timed game change starts a new deal")
changedOptions = defaultOptions
changedOptions.scoring = .vegas
check(changedOptions.changesGame(comparedTo: defaultOptions), "scoring change starts a new deal")

// Deal shape and uniqueness.
var options = Options()
options.scoring = .standard
let dealt = SolitaireGame(options: options, seed: 12345)
check(dealt.stock.count == 24, "24 cards remain in stock")
check(dealt.waste.isEmpty, "waste starts empty")
check(dealt.foundations.allSatisfy { $0.isEmpty }, "foundations start empty")
check(dealt.tableaus.map(\.count) == [1, 2, 3, 4, 5, 6, 7], "tableau counts are 1...7")
for (index, column) in dealt.tableaus.enumerated() {
    check(column.last?.faceUp == true, "top card of column \(index) is face up")
    check(column.dropLast().allSatisfy { !$0.faceUp }, "cards under top of column \(index) are face down")
}
let allCards = dealt.stock + dealt.waste + dealt.foundations.flatMap { $0 } + dealt.tableaus.flatMap { $0 }
check(allCards.count == 52, "52 cards dealt")
check(Set(allCards.map(\.id)).count == 52, "all cards are unique")

let dealtAgain = SolitaireGame(options: options, seed: 12345)
let cardsA = dealt.stock.map(\.id) + dealt.tableaus.flatMap { $0.map(\.id) }
let cardsB = dealtAgain.stock.map(\.id) + dealtAgain.tableaus.flatMap { $0.map(\.id) }
check(cardsA == cardsB, "same seed gives the same deal")
let otherSeed = SolitaireGame(options: options, seed: 54321)
let cardsC = otherSeed.stock.map(\.id) + otherSeed.tableaus.flatMap { $0.map(\.id) }
check(cardsA != cardsC, "different seed gives a different deal")

// Foundation acceptance.
let g1 = baseGame()
g1.restoreForTesting(state(foundations: [[card(0, .clubs)]]))
check(g1.canPlace(card: card(1, .clubs), on: .foundation(0)), "two of clubs goes on ace of clubs")
check(!g1.canPlace(card: card(1, .diamonds), on: .foundation(0)), "wrong suit cannot go on foundation")
check(!g1.canPlace(card: card(2, .clubs), on: .foundation(0)), "rank must increase by one")
check(g1.canPlace(card: card(0, .spades), on: .foundation(1)), "empty foundation takes an ace")
check(!g1.canPlace(card: card(1, .spades), on: .foundation(1)), "empty foundation rejects non-ace")
check(!g1.canPlace(card: card(1, .clubs, false), on: .foundation(0)), "face-down card cannot move")

// Tableau acceptance.
let g2 = baseGame()
g2.restoreForTesting(state(tableaus: [[card(7, .hearts)]])) // 8 hearts
check(g2.canPlace(card: card(6, .clubs), on: .tableau(0)), "seven black goes on eight red")
check(!g2.canPlace(card: card(6, .diamonds), on: .tableau(0)), "same colour cannot go on tableau")
check(!g2.canPlace(card: card(8, .clubs), on: .tableau(0)), "rank must decrease by one")
check(g2.canPlace(card: card(12, .spades), on: .tableau(1)), "king goes on empty tableau")
check(!g2.canPlace(card: card(11, .spades), on: .tableau(1)), "queen cannot go on empty tableau")
g2.restoreForTesting(state(tableaus: [[card(7, .hearts, false)]]))
check(!g2.canPlace(card: card(6, .clubs), on: .tableau(0)), "cannot stack on a face-down card")

// Waste -> tableau scores +5 in Standard.
let g3 = baseGame()
g3.restoreForTesting(state(waste: [card(6, .clubs)], tableaus: [[card(7, .hearts)]]))
check(g3.performMove(from: .waste, cardIndex: 0, to: .tableau(0)), "waste to tableau move is legal")
check(g3.score == 5, "waste to tableau scores +5")
check(g3.waste.isEmpty && g3.tableaus[0].count == 2, "waste card moved to tableau")
check(g3.canUndo, "move enables undo")

// Tableau/waste -> foundation scores +10 in Standard.
let g4 = baseGame()
g4.restoreForTesting(state(foundations: [[card(0, .clubs)]], tableaus: [[card(1, .clubs)]]))
check(g4.performMove(from: .tableau(0), cardIndex: 0, to: .foundation(0)), "tableau to foundation move is legal")
check(g4.score == 10, "moving to foundation scores +10")
g4.restoreForTesting(state(waste: [card(1, .hearts)], foundations: [[card(0, .hearts)]]))
check(g4.performMove(from: .waste, cardIndex: 0, to: .foundation(0)), "waste to foundation move is legal")
check(g4.score == 10, "waste to foundation scores +10")

// Flipping a tableau card scores +5 and clears undo.
let g5 = baseGame()
g5.restoreForTesting(state(tableaus: [[card(5, .spades, false)]]))
check(g5.flipTopTableau(column: 0), "face-down top card flips")
check(g5.tableaus[0][0].faceUp, "flipped card is face up")
check(g5.score == 5, "flip scores +5")
check(!g5.canUndo, "flip clears undo")
check(!g5.flipTopTableau(column: 0), "cannot flip an already face-up card")

// Foundation -> tableau costs 15 and is clamped at zero in Standard.
let g6 = baseGame()
g6.restoreForTesting(state(foundations: [[card(0, .clubs), card(1, .clubs)]],
                           tableaus: [[card(2, .diamonds)]], score: 20))
check(g6.performMove(from: .foundation(0), cardIndex: 1, to: .tableau(0)), "foundation card can return to tableau")
check(g6.score == 5, "foundation to tableau scores -15")
check(g6.tableaus[0].last?.rank == 1, "card landed on tableau")
g6.restoreForTesting(state(foundations: [[card(0, .clubs), card(1, .clubs)]],
                           tableaus: [[card(2, .diamonds)]], score: 5))
check(g6.performMove(from: .foundation(0), cardIndex: 1, to: .tableau(0)), "second foundation-to-tableau move")
check(g6.score == 0, "Standard score clamps at zero")

// Foundation to foundation relocation has no score event in the original.
let g6b = baseGame()
g6b.restoreForTesting(state(foundations: [[card(0, .clubs)], []], score: 30))
check(g6b.performMove(from: .foundation(0), cardIndex: 0, to: .foundation(1)), "ace can be moved to another foundation")
check(g6b.score == 30, "foundation-to-foundation relocation does not change score")

// Stock draw, undo, recycle penalties.
let g7 = baseGame()
g7.restoreForTesting(state(stock: [card(0, .clubs, false), card(1, .clubs, false), card(2, .clubs, false)]))
check(g7.drawFromStock(), "draw three from non-empty stock")
check(g7.waste.count == 3 && g7.stock.isEmpty, "three cards moved to waste")
check(g7.waste.last?.id == card(0, .clubs).id, "third card drawn is on top")
check(g7.waste.allSatisfy { $0.faceUp }, "drawn cards are face up")
check(g7.undo(), "undo stock draw")
check(g7.stock.count == 3 && g7.waste.isEmpty, "undo restores stock and waste")
check(g7.score == 0, "undo from zero does not go negative")
check(!g7.undo(), "only one undo level")

// The hidden Ctrl+Alt+Shift stock shortcut draws one card even in Draw Three.
let g7b = baseGame()
g7b.restoreForTesting(state(stock: [card(0, .clubs, false), card(1, .clubs, false), card(2, .clubs, false)]))
check(g7b.drawFromStock(drawCountOverride: 1), "forced draw-one stock draw")
check(g7b.waste.count == 1 && g7b.stock.count == 2, "forced draw-one moves one card")

options = Options()
options.drawCount = 1
let g8 = SolitaireGame(options: options, seed: 1)
g8.restoreForTesting(state(waste: [card(0, .clubs)], score: 150, passes: 0))
check(g8.drawFromStock(), "recycle waste in draw-one mode")
check(g8.passes == 1, "recycle increments pass count")
check(g8.stock.count == 1 && g8.waste.isEmpty, "waste returns to stock")
check(g8.score == 50, "first draw-one recycle loses 100")
check(g8.stock[0].faceUp == false, "recycled stock cards are face down")

options = Options()
options.drawCount = 3
let g9 = SolitaireGame(options: options, seed: 1)
g9.restoreForTesting(state(waste: [card(0, .clubs)], score: 100, passes: 0))
check(g9.drawFromStock(), "first draw-three recycle")
check(g9.score == 100, "first draw-three recycle is free")
g9.restoreForTesting(state(waste: [card(0, .clubs)], score: 100, passes: 3))
check(g9.drawFromStock(), "fourth draw-three recycle")
check(g9.passes == 4, "pass count reaches four")
check(g9.score == 80, "fourth draw-three recycle loses 20")

// Undo restores pass count and costs two points in Standard.
let g10 = baseGame()
g10.restoreForTesting(state(waste: [card(6, .clubs)], tableaus: [[card(7, .hearts)]], score: 100))
check(g10.performMove(from: .waste, cardIndex: 0, to: .tableau(0)), "move before undo penalty test")
check(g10.score == 105, "move added five")
check(g10.undo(), "undo after move")
check(g10.score == 98, "undo restores then deducts two in Standard")
check(g10.passes == 0, "undo restores passes")

// Standard recycle undo restores pass count.
let g11 = baseGame()
g11.restoreForTesting(state(waste: [card(0, .clubs)], score: 200, passes: 0))
check(g11.drawFromStock(), "recycle before undo")
check(g11.passes == 1 && g11.score == 200, "draw-three first recycle state")
check(g11.undo(), "undo recycle")
check(g11.passes == 0, "undo recycle restores passes")
check(g11.score == 198, "undo costs two after restoring score")

// Vegas scoring.
options = Options()
options.scoring = .vegas
let g12 = SolitaireGame(options: options, seed: 1)
check(g12.score == -52, "Vegas deal starts at -52")
g12.restoreForTesting(state(waste: [card(1, .clubs)], foundations: [[card(0, .clubs)]], score: -52))
check(g12.performMove(from: .waste, cardIndex: 0, to: .foundation(0)), "Vegas foundation move")
check(g12.score == -47, "Vegas foundation move adds five")
g12.restoreForTesting(state(foundations: [[card(0, .clubs), card(1, .clubs)]],
                            tableaus: [[card(2, .diamonds)]], score: 10))
check(g12.performMove(from: .foundation(0), cardIndex: 1, to: .tableau(0)), "Vegas foundation-to-tableau move")
check(g12.score == 5, "Vegas foundation-to-tableau costs five")
g12.restoreForTesting(state(waste: [card(6, .clubs)], tableaus: [[card(7, .hearts)]], score: 10))
check(g12.performMove(from: .waste, cardIndex: 0, to: .tableau(0)), "Vegas waste-to-tableau move")
check(g12.score == 10, "Vegas waste-to-tableau does not score")
g12.restoreForTesting(state(tableaus: [[card(5, .spades, false)]], score: 10))
check(g12.flipTopTableau(column: 0), "Vegas flip")
check(g12.score == 10, "Vegas flip does not score")

options = Options()
options.scoring = .vegas
options.cumulative = true
let g13 = SolitaireGame(options: options, seed: 1)
check(g13.score == -52, "Vegas cumulative first deal is -52")
g13.restoreForTesting(state(score: 10))
g13.dealNewGame(preserveCumulativeScore: true, seed: 2)
check(g13.score == -42, "cumulative Vegas deal preserves score then stakes 52")
g13.restoreForTesting(state(score: 10))
g13.dealNewGame(preserveCumulativeScore: false, seed: 2)
check(g13.score == -52, "options-triggered deal resets cumulative Vegas score")
options = Options()
options.scoring = .standard
let g13b = SolitaireGame(options: options, seed: 1)
check(g13b.score == 0, "Standard deal starts at zero")
g13b.restoreForTesting(state(score: 10))
g13b.dealNewGame(preserveCumulativeScore: true, seed: 2)
check(g13b.score == 0, "Standard deal resets score")

// Vegas recycle limit: draw-one may not recycle; draw-three allows two recycles.
options = Options()
options.scoring = .vegas
options.drawCount = 1
let g14 = SolitaireGame(options: options, seed: 1)
g14.restoreForTesting(state(waste: [card(0, .clubs)], passes: 0))
check(!g14.drawFromStock(), "Vegas draw-one cannot recycle")
options.drawCount = 3
let g15 = SolitaireGame(options: options, seed: 1)
g15.restoreForTesting(state(waste: [card(0, .clubs)], passes: 0))
check(g15.drawFromStock() && g15.passes == 1, "Vegas draw-three first recycle allowed")
g15.restoreForTesting(state(waste: [card(0, .clubs)], passes: 1))
check(g15.drawFromStock() && g15.passes == 2, "Vegas draw-three second recycle allowed")
g15.restoreForTesting(state(waste: [card(0, .clubs)], passes: 2))
check(!g15.drawFromStock() && g15.passes == 2, "Vegas draw-three third recycle blocked")

// Undo scoring in Vegas is free.
options = Options()
options.scoring = .vegas
let g16 = SolitaireGame(options: options, seed: 1)
g16.restoreForTesting(state(waste: [card(6, .clubs)], tableaus: [[card(7, .hearts)]], score: 10))
check(g16.performMove(from: .waste, cardIndex: 0, to: .tableau(0)), "Vegas move before undo")
check(g16.undo(), "Vegas undo")
check(g16.score == 10, "Vegas undo has no score penalty")

// None scoring leaves score untouched.
options = Options()
options.scoring = .none
let g17 = SolitaireGame(options: options, seed: 1)
check(g17.score == 0, "None deal starts at zero")
g17.restoreForTesting(state(waste: [card(6, .clubs)], tableaus: [[card(7, .hearts)]], score: 0))
check(g17.performMove(from: .waste, cardIndex: 0, to: .tableau(0)), "None move")
check(g17.score == 0, "None scoring does not change score")

// Auto-move and the Windows right-click order.
let g18 = baseGame()
g18.restoreForTesting(state(foundations: [[card(0, .clubs)]],
                            tableaus: [[card(1, .clubs)], [card(0, .hearts)]]))
check(g18.autoMoveAllAvailableToFoundation(), "auto-move finds available top cards")
check(g18.foundations[0].count == 2 && g18.foundations[1].count == 1,
      "auto-move moves every eligible top card")
check(g18.tableaus.allSatisfy { $0.isEmpty }, "auto-move empties both eligible columns")
check(g18.score == 20, "auto-move scores each foundation card")

// Win detection, Standard bonus and Vegas win.
var winOptions = Options()
winOptions.scoring = .standard
winOptions.timedGame = true
let g19 = SolitaireGame(options: winOptions, seed: 1)
let fullClubs = (0..<13).map { card($0, .clubs) }
let fullDiamonds = (0..<13).map { card($0, .diamonds) }
let fullHearts = (0..<13).map { card($0, .hearts) }
let almostSpades = (0..<12).map { card($0, .spades) }
g19.restoreForTesting(state(foundations: [fullClubs, fullDiamonds, fullHearts, almostSpades],
                             tableaus: [[card(12, .spades)]], score: 0))
// The timer waits for the first left action after a deal.
check(!g19.timerTick(), "timer does not tick before the first action")
g19.startTimer()
// restoreForTesting resets timer ticks, so advance 400 ticks.
for _ in 0..<400 { g19.timerTick() }
check(g19.timerSeconds == 100, "timer displays seconds as ticks / 4")
check(!g19.isWon, "not won before final king")
check(g19.performMove(from: .tableau(0), cardIndex: 0, to: .foundation(3)), "final king move")
check(g19.isWon, "game is won when all foundations have 13 cards")
check(g19.score == 7010, "Standard win adds +10 move and 7000 time bonus")
check(g19.bonusAwarded == 7000, "bonus is recorded")
check(!g19.performMove(from: .tableau(0), cardIndex: 0, to: .foundation(0)), "no moves after win")

let g20 = SolitaireGame(options: winOptions, seed: 1)
g20.restoreForTesting(state(foundations: [fullClubs, fullDiamonds, fullHearts, almostSpades],
                            tableaus: [[card(12, .spades)]], score: 0))
g20.startTimer()
for _ in 0..<100 { g20.timerTick() }
check(g20.timerSeconds == 25, "short timer")
check(g20.performMove(from: .tableau(0), cardIndex: 0, to: .foundation(3)), "win under thirty seconds")
check(g20.bonusAwarded == 0, "no time bonus under thirty seconds")
check(g20.score == 10, "only foundation points under thirty seconds")

var noTimeOptions = Options()
noTimeOptions.scoring = .standard
noTimeOptions.timedGame = false
let g21 = SolitaireGame(options: noTimeOptions, seed: 1)
g21.restoreForTesting(state(foundations: [fullClubs, fullDiamonds, fullHearts, almostSpades],
                            tableaus: [[card(12, .spades)]], score: 0))
check(!g21.timerTick(), "untimed game timer does not advance")
check(g21.performMove(from: .tableau(0), cardIndex: 0, to: .foundation(3)), "untimed win")
check(g21.bonusAwarded == 0, "untimed win has no bonus")
check(g21.score == 10, "untimed Standard win still scores foundation points")

var vegasWinOptions = Options()
vegasWinOptions.scoring = .vegas
let g22 = SolitaireGame(options: vegasWinOptions, seed: 1)
g22.restoreForTesting(state(foundations: [fullClubs, fullDiamonds, fullHearts, almostSpades],
                            tableaus: [[card(12, .spades)]], score: -52))
g22.startTimer()
for _ in 0..<400 { g22.timerTick() }
check(g22.performMove(from: .tableau(0), cardIndex: 0, to: .foundation(3)), "Vegas win")
check(g22.bonusAwarded == 0, "Vegas win has no bonus")
check(g22.score == -47, "Vegas win only adds foundation fiver")

// Force win cheat.
let g23 = baseGame()
g23.forceWin()
check(g23.isWon && g23.foundations.allSatisfy { $0.count == 13 }, "force win completes all foundations")
check(g23.foundations.map { $0.first?.suit } == [.clubs, .diamonds, .hearts, .spades], "force win fits suits to foundations")
check(g23.stock.isEmpty && g23.waste.isEmpty && g23.tableaus.allSatisfy { $0.isEmpty }, "force win clears other piles")

// Invalid move leaves state and undo untouched.
let g24 = baseGame()
g24.restoreForTesting(state(tableaus: [[card(7, .hearts)], [card(5, .clubs)]], score: 12))
let before = g24.snapshot()
check(!g24.performMove(from: .tableau(0), cardIndex: 0, to: .tableau(1)), "invalid tableau move is rejected")
check(g24.snapshot() == before, "invalid move leaves state unchanged")
check(!g24.canUndo, "invalid move does not enable undo")

// Saved game: JSON round trip and restore validation (iOS resume after close).
let g25 = SolitaireGame(options: Options(), seed: 777)
g25.startTimer()
for _ in 0..<10 { g25.timerTick() }
check(g25.drawFromStock(), "draw before saving")
let saved25 = g25.savedGame()
check(saved25.state == g25.snapshot(), "saved game holds the current piles")
check(saved25.timerTicks == 10 && saved25.timerStarted, "saved game holds the timer")
check(saved25.seedUsed == 777, "saved game holds the seed")
check(saved25.undoSnapshot != nil, "saved game holds the undo snapshot")
let encoded25 = try! JSONEncoder().encode(saved25)
let decoded25 = try! JSONDecoder().decode(SavedGame.self, from: encoded25)
check(decoded25 == saved25, "saved game survives a JSON round trip")
check(decoded25.state.hasValidLayout, "saved deal has a valid layout")

let r25 = SolitaireGame(options: Options(), seed: 1)
check(r25.restore(decoded25), "valid saved game restores")
check(r25.snapshot() == g25.snapshot(), "restored piles match")
check(r25.timerTicks == 10 && r25.timerStarted && r25.timerSeconds == 2, "restored timer matches")
check(r25.seedUsed == 777 && !r25.isWon && r25.bonusAwarded == 0, "restored flags match")
check(r25.canUndo, "restored game keeps its undo")
check(r25.undo(), "undo works after restore")
check(r25.stock.count == 24 && r25.waste.isEmpty, "undo after restore reverses the draw")
check(r25.score == 0, "undo after restore still applies the Standard penalty clamp")

// Restore rejects damaged saves and leaves the current game alone.
let target = SolitaireGame(options: Options(), seed: 5)
let targetBefore = target.snapshot()
var duplicate = saved25
duplicate.state.stock[0] = duplicate.state.waste[0]
check(!duplicate.state.hasValidLayout, "duplicate card makes the layout invalid")
check(!target.restore(duplicate), "duplicate card is rejected")
check(target.snapshot() == targetBefore, "rejected restore leaves the game unchanged")
var missing = saved25
missing.state.stock.removeLast()
check(!target.restore(missing), "51-card save is rejected")
var wrongShape = saved25
wrongShape.state.foundations.removeLast()
check(!target.restore(wrongShape), "save with three foundations is rejected")
var wrongColumns = saved25
wrongColumns.state.tableaus.append([])
check(!target.restore(wrongColumns), "save with eight columns is rejected")
var badTimer = saved25
badTimer.timerTicks = -1
check(!target.restore(badTimer), "negative timer is rejected")
var falseWin = saved25
falseWin.isWon = true
check(!target.restore(falseWin), "won flag without full foundations is rejected")
check(target.snapshot() == targetBefore, "game unchanged after all rejected restores")
let badJSON = Data("{\"state\":{}}".utf8)
check((try? JSONDecoder().decode(SavedGame.self, from: badJSON)) == nil, "malformed JSON does not decode")

// A damaged undo snapshot is dropped rather than rejecting the whole save.
var badUndo = saved25
badUndo.undoSnapshot?.waste.append(card(0, .clubs))
check(target.restore(badUndo), "save with a damaged undo snapshot still restores")
check(!target.canUndo, "damaged undo snapshot is dropped")

// A saved win round-trips but restores without undo.
let g26 = SolitaireGame(options: Options(), seed: 1)
g26.forceWin()
let savedWin = g26.savedGame()
check(savedWin.isWon, "won game saves as won")
let r26 = SolitaireGame(options: Options(), seed: 2)
check(r26.restore(savedWin) && r26.isWon && !r26.canUndo, "won game restores as won without undo")

// A game with no undo available saves no snapshot.
let g27 = SolitaireGame(options: Options(), seed: 3)
check(g27.savedGame().undoSnapshot == nil, "fresh deal saves no undo snapshot")

print("PASS: \(checks) game logic checks")
