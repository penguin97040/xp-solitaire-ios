import SwiftUI
import UIKit

/// In-process checks of the board and controller. Run with --ui-test.
/// Touches are driven through the same entry points the UIKit touch
/// handlers call, in logical board coordinates.
@MainActor
enum UISelfTest {
    private static func card(_ rank: Int, _ suit: Suit, _ faceUp: Bool = true) -> Card {
        Card(rank: rank, suit: suit, faceUp: faceUp)
    }

    private static func padded(_ piles: [[Card]]?, count: Int) -> [[Card]] {
        var result = piles ?? []
        while result.count < count { result.append([]) }
        return result
    }

    private static func state(stock: [Card] = [], waste: [Card] = [],
                              foundations: [[Card]]? = nil, tableaus: [[Card]]? = nil,
                              score: Int = 0, passes: Int = 0) -> GameState {
        GameState(stock: stock, waste: waste,
                  foundations: padded(foundations, count: 4),
                  tableaus: padded(tableaus, count: 7),
                  score: score, passes: passes)
    }

    private static func findAction(_ title: String, in elements: [UIMenuElement]) -> UIAction? {
        for element in elements {
            if let action = element as? UIAction, action.title == title { return action }
            if let menu = element as? UIMenu, let found = findAction(title, in: menu.children) {
                return found
            }
        }
        return nil
    }

    static func run(controller: GameViewController) -> Bool {
        var checks = 0
        var failures = 0
        func expect(_ condition: Bool, _ message: String) {
            if condition {
                checks += 1
            } else {
                failures += 1
                print("FAIL: \(message)")
            }
        }

        let game = controller.game
        let board: BoardView = controller.boardView

        func load(_ newState: GameState) {
            game.restoreForTesting(newState)
            board.resetTransientState()
        }

        func tap(_ point: CGPoint, tapCount: Int = 1) {
            board.handleTouchBegan(at: point, tapCount: tapCount)
            board.handleTouchEnded(at: point, tapCount: tapCount)
        }

        func drag(from: CGPoint, to: CGPoint) {
            board.handleTouchBegan(at: from, tapCount: 1)
            board.handleTouchMoved(to: CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2))
            board.handleTouchMoved(to: to)
            board.handleTouchEnded(at: to, tapCount: 1)
        }

        let stockPoint = CGPoint(x: 46, y: 52)
        let wastePoint = CGPoint(x: 128, y: 52)
        let foundationPoint = CGPoint(x: 292, y: 52)

        // Assets.
        let images = CardImages.shared
        expect(images.faces.count == 52, "all 52 card faces load from the app bundle")
        expect(images.backs.count == 12, "all 12 card backs load from the app bundle")
        expect(images.emptyCard != nil && images.stockEmptyBlocked != nil && images.stockEmptyRecycle != nil,
               "empty foundation and empty stock images load")
        expect(images.faces[0]?.width == 71 * CardImages.upscale, "card images are upscaled at load time")

        // Layout: uniform scale fitted to the area between the bars.
        let available = board.bounds.inset(by: board.boardInsets)
        let expectedScale = min(available.width / BoardView.logicalWidth,
                                available.height / BoardView.minimumLogicalHeight)
        expect(abs(board.scale - expectedScale) < 0.001, "board scale fits the available area")
        expect(board.scale > 0.3 && board.scale < 3, "board scale is in a sensible range (\(board.scale))")
        expect(BoardView.logicalWidth * board.scale <= available.width + 0.5
               && BoardView.minimumLogicalHeight * board.scale <= available.height + 0.5,
               "the whole board fits inside the safe area")
        let viewBounds = controller.view.bounds
        if viewBounds.height > viewBounds.width {
            expect(abs(board.scale - available.width / BoardView.logicalWidth) < 0.001,
                   "portrait layout is limited by width")
        } else {
            expect(abs(board.scale - available.height / BoardView.minimumLogicalHeight) < 0.001,
                   "landscape layout is limited by height")
        }

        // Tapping the stock draws three cards and starts the timer.
        load(state(stock: [card(0, .clubs, false), card(1, .clubs, false), card(2, .clubs, false)]))
        expect(!game.timerStarted, "timer waits for the first touch")
        tap(stockPoint)
        expect(game.waste.count == 3 && game.stock.isEmpty, "stock tap draws three cards")
        expect(game.timerStarted, "stock tap starts the timer")
        expect(game.timerTick() && game.timerTicks == 1, "timer ticks once started")

        // A double-tap on the stock draws only once.
        load(state(stock: [card(0, .clubs, false), card(1, .clubs, false),
                           card(2, .clubs, false), card(3, .clubs, false)]))
        tap(stockPoint, tapCount: 1)
        tap(stockPoint, tapCount: 2)
        expect(game.stock.count == 1 && game.waste.count == 3, "double-tapping the stock draws once")
        load(state(stock: (0..<7).map { card($0, .clubs, false) }))
        for count in 1...3 { tap(stockPoint, tapCount: count) }
        expect(game.stock.count == 1 && game.waste.count == 6,
               "quick taps on the stock draw on every other tap, as on Windows")

        // A second finger cancels a pending stock tap.
        load(state(stock: [card(0, .clubs, false)]))
        board.handleTouchBegan(at: stockPoint, tapCount: 1)
        board.handleAdditionalTouchBegan()
        board.handleTouchEnded(at: stockPoint, tapCount: 1)
        expect(game.stock.count == 1 && game.waste.isEmpty, "a second finger cancels the stock tap")

        // Tapping a face-down tableau card turns it over and scores.
        load(state(tableaus: [[card(5, .spades, false)]]))
        tap(CGPoint(x: 46, y: 154))
        expect(game.tableaus[0][0].faceUp && game.score == 5, "tapping a face-down card flips it and scores")

        // Dragging the waste top card to a foundation.
        load(state(waste: [card(0, .spades)]))
        drag(from: wastePoint, to: foundationPoint)
        expect(game.foundations[0].count == 1 && game.waste.isEmpty && game.score == 10,
               "waste drag to foundation succeeds and scores")

        // Dragging a face-up tableau card to another column.
        load(state(tableaus: [
            [card(12, .clubs, false), card(6, .diamonds)],
            [card(7, .spades)],
        ]))
        drag(from: CGPoint(x: 46, y: 169), to: CGPoint(x: 128, y: 154))
        expect(game.tableaus[1].count == 2 && game.tableaus[0].count == 1,
               "tableau drag to another column succeeds")
        expect(game.tableaus[0].last?.faceUp == false, "moving a card does not flip the card below")

        // Undo is offered after a move.
        expect(controller.canUndoNow, "Undo is available after a move")
        let undoAction = findAction("Undo", in: controller.gameMenuElements())
        expect(undoAction != nil && !undoAction!.attributes.contains(.disabled), "Undo menu item is enabled")

        // Dragging onto an invalid target snaps back.
        load(state(tableaus: [
            [card(6, .diamonds)],
            [card(5, .clubs)],
        ]))
        let beforeInvalid = game.snapshot()
        drag(from: CGPoint(x: 46, y: 154), to: CGPoint(x: 128, y: 154))
        expect(game.snapshot() == beforeInvalid && !board.isDragging, "invalid tableau drag snaps back")

        // Touch fallback: dropping with the finger well below an empty column.
        load(state(waste: [card(12, .spades)], tableaus: [[card(4, .hearts)], [card(4, .clubs)]]))
        drag(from: wastePoint, to: CGPoint(x: 210, y: 700))
        expect(game.tableaus[2].count == 1 && game.waste.isEmpty,
               "a drop with the finger over a column's span uses that column")

        // Letting go over the source pile cancels, even when a pile nearby would accept.
        load(state(waste: [card(4, .hearts)], tableaus: [[], [card(5, .clubs)]]))
        let beforeShortDrag = game.snapshot()
        // 25 logical points is beyond the tap slop at any phone scale, yet still over the waste.
        drag(from: wastePoint, to: CGPoint(x: wastePoint.x + 25, y: wastePoint.y))
        expect(game.snapshot() == beforeShortDrag && !board.isDragging,
               "a short drag released over the waste snaps back")
        load(state(tableaus: [[], [], [], [card(0, .hearts)]]))
        let beforeOwnColumn = game.snapshot()
        drag(from: CGPoint(x: 292, y: 154), to: CGPoint(x: 292, y: 320))
        expect(game.snapshot() == beforeOwnColumn,
               "a card released over its own column does not jump to the foundation above")

        // A single tap on a face-up card does not move it.
        load(state(waste: [card(0, .hearts)]))
        let beforeTap = game.snapshot()
        tap(wastePoint)
        expect(game.snapshot() == beforeTap && !board.isDragging, "a single tap on a face-up card leaves it")

        // Double-tapping the waste top card sends it to a foundation.
        load(state(waste: [card(0, .hearts)]))
        tap(wastePoint, tapCount: 1)
        tap(wastePoint, tapCount: 2)
        expect(game.foundations[0].count == 1 && game.waste.isEmpty && game.score == 10,
               "double-tap sends the waste card to a foundation")

        // Double-tapping a tableau top card sends it to a foundation.
        load(state(tableaus: [[card(5, .clubs, false), card(0, .diamonds)]]))
        tap(CGPoint(x: 46, y: 160), tapCount: 1)
        tap(CGPoint(x: 46, y: 160), tapCount: 2)
        expect(game.foundations[0].count == 1 && game.tableaus[0].count == 1,
               "double-tap sends the tableau top card to a foundation")

        // A two-finger tap moves one eligible top card from every pile.
        load(state(waste: [card(0, .hearts)],
                   tableaus: [[card(0, .clubs)], [card(0, .diamonds)]]))
        board.handleTwoFingerTap()
        expect(game.foundations.map(\.count) == [1, 1, 1, 0] && game.score == 30,
               "two-finger tap moves every eligible top card")

        // The menu item does the same.
        load(state(waste: [card(0, .hearts)], tableaus: [[card(0, .clubs)]]))
        board.performMoveAll()
        expect(game.foundations.map(\.count) == [1, 1, 0, 0], "Move All to Foundations moves every eligible card")

        // Tapping an empty stock recycles the waste.
        load(state(waste: [card(0, .clubs)]))
        tap(stockPoint)
        expect(game.stock.count == 1 && game.waste.isEmpty, "empty stock tap recycles the waste")

        // A cancelled touch snaps a drag back.
        load(state(waste: [card(0, .spades)]))
        let beforeCancel = game.snapshot()
        board.handleTouchBegan(at: wastePoint, tapCount: 1)
        board.handleTouchMoved(to: foundationPoint)
        expect(board.isDragging, "touch down on a face-up card starts a drag")
        board.handleTouchCancelled()
        expect(game.snapshot() == beforeCancel && !board.isDragging, "a cancelled touch snaps the drag back")

        // Outline dragging draws outlines instead of card images.
        var outlineOptions = game.options
        outlineOptions.outlineDragging = true
        game.options = outlineOptions
        load(state(waste: [card(0, .spades)]))
        board.handleTouchBegan(at: wastePoint, tapCount: 1)
        board.handleTouchMoved(to: CGPoint(x: 200, y: 300))
        expect(board.outlineSpriteCount == 1, "outline dragging draws an outline")
        board.handleTouchCancelled()
        outlineOptions.outlineDragging = false
        game.options = outlineOptions

        // Forcing a win starts the animation; a tap stops it and asks to deal again.
        let requestsBefore = controller.dealAgainRequestCount
        board.performForceWin()
        expect(game.isWon && game.foundations.allSatisfy { $0.count == 13 }, "force win fills the foundations")
        expect(board.isWinAnimating, "force win starts the win animation")
        board.freezeWinAnimation(afterSteps: 30, seed: 1)
        expect(board.launchedAnimationCardCount > 0, "win animation launches cards")
        expect(board.isShowingWinPrompt && board.statusText.hasPrefix("Bonus: ")
               && board.statusText.hasSuffix("Tap to stop..."), "win prompt shows in the status bar")
        expect(!controller.canUndoNow, "Undo is unavailable during the win")
        tap(CGPoint(x: 300, y: 300))
        expect(!board.isWinAnimating && !board.isShowingWinPrompt, "a tap stops the win animation")
        expect(controller.dealAgainRequestCount == requestsBefore + 1, "stopping the animation asks to deal again")
        let wonUndo = findAction("Undo", in: controller.gameMenuElements())
        expect(wonUndo?.attributes.contains(.disabled) == true, "Undo menu item is disabled after a win")

        // Saved game JSON round trip and validation.
        controller.newDeal(preserveCumulativeScore: true, seed: 4321)
        tap(stockPoint)
        let saved = game.savedGame()
        let data = try? JSONEncoder().encode(saved)
        let decoded = data.flatMap { try? JSONDecoder().decode(SavedGame.self, from: $0) }
        expect(decoded == saved, "saved game survives a JSON round trip")
        let resumed = SolitaireGame(options: game.options, seed: 99)
        expect(decoded.map { resumed.restore($0) } == true && resumed.snapshot() == game.snapshot()
               && resumed.timerStarted == game.timerStarted && resumed.canUndo == game.canUndo,
               "restoring a saved game reproduces the board")
        var damaged = saved
        damaged.state.stock[0] = damaged.state.waste.last ?? damaged.state.stock[1]
        expect(!resumed.restore(damaged), "a saved game with a duplicate card is rejected")
        controller.store.saveGame(game)
        expect(controller.store.isEphemeral && controller.store.loadSavedGame() == nil,
               "test runs never write a saved game")

        // Options that change the rules start a new deal; others apply live.
        var drawOne = game.options
        drawOne.drawCount = 1
        controller.applyOptions(drawOne)
        expect(game.options.drawCount == 1 && game.stock.count == 24 && game.waste.isEmpty,
               "changing Draw starts a new deal")
        tap(stockPoint)
        let boardHeightWithStatus = board.bounds.height
        var noStatus = game.options
        noStatus.statusBar = false
        controller.applyOptions(noStatus)
        expect(game.waste.count == 1 && board.bounds.height > boardHeightWithStatus,
               "hiding the status bar keeps the game and enlarges the board")
        var restored = game.options
        restored.statusBar = true
        restored.drawCount = 3
        controller.applyOptions(restored)

        // The SwiftUI dialogs build.
        let optionsHost = UIHostingController(rootView: OptionsView(options: game.options,
                                                                    onCancel: {}, onOK: { _ in }))
        expect(optionsHost.sizeThatFits(in: CGSize(width: 400, height: 800)).height > 0, "options dialog lays out")
        let deckHost = UIHostingController(rootView: DeckView(currentBackID: 54, onCancel: {}, onOK: { _ in }))
        expect(deckHost.sizeThatFits(in: CGSize(width: 400, height: 800)).height > 0, "deck dialog lays out")
        let helpHost = UIHostingController(rootView: HelpView(onDone: {}))
        expect(helpHost.sizeThatFits(in: CGSize(width: 400, height: 800)).height > 0, "help screen lays out")

        if failures == 0 {
            print("PASS: \(checks) UI checks")
            return true
        }
        print("FAIL: \(failures) of \(checks + failures) UI checks failed")
        return false
    }
}
