import SwiftUI
import UIKit

/// Hosts the XP-style menu bar, the board and the status bar, and owns the
/// game timer, menus, dialogs and saved state.
final class GameViewController: UIViewController, BoardViewDelegate {
    static let menuBarHeight: CGFloat = 30
    static let statusBarHeight: CGFloat = 22
    static let menuColour = UIColor(red: 0xEC / 255.0, green: 0xE9 / 255.0, blue: 0xD8 / 255.0, alpha: 1)

    let launchOptions: LaunchOptions
    let store: GameStore
    let game: SolitaireGame
    private(set) var boardView: BoardView!

    private let menuBar = UIView()
    private let gameButton = UIButton(type: .system)
    private let helpButton = UIButton(type: .system)
    private let statusBarView = UIView()
    private let statusBorder = UIView()
    private let statusLabel = UILabel()

    private var gameTimer: Timer?
    private var isSceneActive = true
    private var didRunStartupTasks = false

    /// Deal Again prompts requested while running the self-test (which does
    /// not show the alert).
    private(set) var dealAgainRequestCount = 0

    init(launchOptions: LaunchOptions) {
        self.launchOptions = launchOptions
        store = launchOptions.isTestMode ? GameStore.ephemeral() : GameStore.standard()
        var options = store.loadOptions()
        if launchOptions.isTestMode {
            options.backID = launchOptions.backID ?? 54
        }
        if launchOptions.uiTest {
            game = SolitaireGame(options: options, seed: 1)
        } else if launchOptions.isStaging {
            game = SolitaireGame(options: options, seed: launchOptions.seed ?? 12345)
        } else {
            game = SolitaireGame(options: options)
            if let saved = store.loadSavedGame(), game.restore(saved),
               let back = store.backIDForResumedGame() {
                game.options.backID = back
            }
        }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    // MARK: - View lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = BoardView.boardColour

        boardView = BoardView(frame: view.bounds, game: game)
        boardView.delegate = self
        view.addSubview(boardView)

        menuBar.backgroundColor = Self.menuColour
        view.addSubview(menuBar)
        configureMenuButton(gameButton, title: "Game") { [weak self] in self?.gameMenuElements() ?? [] }
        configureMenuButton(helpButton, title: "Help") { [weak self] in self?.helpMenuElements() ?? [] }
        menuBar.addSubview(gameButton)
        menuBar.addSubview(helpButton)

        statusBarView.backgroundColor = .white
        statusBorder.backgroundColor = UIColor(white: 0.55, alpha: 1)
        statusLabel.font = .systemFont(ofSize: 13)
        statusLabel.textColor = .black
        statusLabel.lineBreakMode = .byTruncatingTail
        statusBarView.addSubview(statusBorder)
        statusBarView.addSubview(statusLabel)
        view.addSubview(statusBarView)

        if launchOptions.state == .mid {
            game.restoreForTesting(Self.makeMidState())
        } else if launchOptions.state == .win {
            game.forceWin()
            boardView.showWonBoardWithoutAnimation()
        } else if game.isWon {
            // A won game restored after iOS closed the app: show the finished
            // board quietly. Game > Deal starts the next one.
            boardView.showWonBoardWithoutAnimation()
        }

        updateStatus()
        startGameTimer()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
        guard !didRunStartupTasks else { return }
        didRunStartupTasks = true
        view.layoutIfNeeded()
        runStartupTasks()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .darkContent }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        let insets = view.safeAreaInsets

        // The menu bar's colour runs up behind the system status bar; its
        // buttons sit below the top safe-area inset.
        menuBar.frame = CGRect(x: 0, y: 0, width: bounds.width, height: insets.top + Self.menuBarHeight)
        var x = insets.left + 4
        for button in [gameButton, helpButton] {
            let width = button.sizeThatFits(CGSize(width: 200, height: Self.menuBarHeight)).width
            button.frame = CGRect(x: x, y: insets.top, width: max(width, 44), height: Self.menuBarHeight)
            x = button.frame.maxX
        }

        let showStatus = game.options.statusBar
        statusBarView.isHidden = !showStatus
        let boardBottom: CGFloat
        if showStatus {
            // The white bar runs down behind the home indicator; its text sits
            // above the bottom safe-area inset.
            let top = bounds.height - insets.bottom - Self.statusBarHeight
            statusBarView.frame = CGRect(x: 0, y: top, width: bounds.width,
                                         height: Self.statusBarHeight + insets.bottom)
            let hairline = 1 / max(traitCollection.displayScale, 1)
            statusBorder.frame = CGRect(x: 0, y: 0, width: bounds.width, height: hairline)
            statusLabel.frame = CGRect(x: insets.left + 6, y: 0,
                                       width: bounds.width - insets.left - insets.right - 12,
                                       height: Self.statusBarHeight)
            boardBottom = top
        } else {
            boardBottom = bounds.height
        }

        boardView.frame = CGRect(x: 0, y: menuBar.frame.maxY, width: bounds.width,
                                 height: max(boardBottom - menuBar.frame.maxY, 0))
        boardView.boardInsets = UIEdgeInsets(top: 0, left: insets.left,
                                             bottom: showStatus ? 0 : insets.bottom,
                                             right: insets.right)
        boardView.layoutIfNeeded()
    }

    private func configureMenuButton(_ button: UIButton, title: String,
                                     elements: @escaping () -> [UIMenuElement]) {
        var configuration = UIButton.Configuration.plain()
        configuration.attributedTitle = AttributedString(
            title, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 15),
                                                   .foregroundColor: UIColor.black]))
        configuration.baseForegroundColor = .black
        button.tintColor = .black
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        button.configuration = configuration
        button.showsMenuAsPrimaryAction = true
        button.preferredMenuElementOrder = .fixed
        // Built each time the menu opens, so enablement is always current.
        button.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { completion in
                completion(elements())
            },
        ])
    }

    // MARK: - Menus

    var canUndoNow: Bool {
        game.canUndo && !game.isWon && !boardView.isDragging && !boardView.isWinAnimating
    }

    func gameMenuElements() -> [UIMenuElement] {
        let dragging = boardView.isDragging
        let deal = UIAction(title: "Deal", attributes: dragging ? .disabled : []) { [weak self] _ in
            self?.newDeal(preserveCumulativeScore: true)
        }
        let undo = UIAction(title: "Undo", attributes: canUndoNow ? [] : .disabled) { [weak self] _ in
            self?.performUndo()
        }
        let deck = UIAction(title: "Deck...", attributes: dragging ? .disabled : []) { [weak self] _ in
            self?.showDeckDialog()
        }
        let options = UIAction(title: "Options...") { [weak self] _ in
            self?.showOptionsDialog()
        }
        let moveAllDisabled = dragging || game.isWon || boardView.isWinAnimating
        let moveAll = UIAction(title: "Move All to Foundations",
                               attributes: moveAllDisabled ? .disabled : []) { [weak self] _ in
            self?.boardView.performMoveAll()
        }
        return [
            UIMenu(options: .displayInline, children: [deal]),
            UIMenu(options: .displayInline, children: [undo, deck, options]),
            UIMenu(options: .displayInline, children: [moveAll]),
        ]
    }

    func helpMenuElements() -> [UIMenuElement] {
        let contents = UIAction(title: "Contents") { [weak self] _ in
            self?.showHelp()
        }
        let about = UIAction(title: "About Solitaire",
                             attributes: boardView.isDragging ? .disabled : []) { [weak self] _ in
            self?.showAbout()
        }
        return [
            UIMenu(options: .displayInline, children: [contents]),
            UIMenu(options: .displayInline, children: [about]),
        ]
    }

    // MARK: - Hardware keyboard

    override var canBecomeFirstResponder: Bool { true }

    /// The board is not editable text. Without this, iOS's three-finger
    /// undo/redo gestures can claim the hidden three-finger double tap.
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    override var keyCommands: [UIKeyCommand]? {
        var commands = [
            UIKeyCommand(title: "Undo", action: #selector(undoKey), input: "z", modifierFlags: .command),
            UIKeyCommand(title: "Deal", action: #selector(dealKey), input: UIKeyCommand.f2, modifierFlags: []),
            UIKeyCommand(title: "Help", action: #selector(helpKey), input: UIKeyCommand.f1, modifierFlags: []),
            UIKeyCommand(title: "Move All to Foundations", action: #selector(moveAllKey),
                         input: "a", modifierFlags: .control),
            UIKeyCommand(title: "Move All to Foundations", action: #selector(moveAllKey),
                         input: "a", modifierFlags: .command),
        ]
        // The original hidden Alt+Shift+2 accelerator. Depending on the
        // keyboard layout the key may arrive as "2" or "@".
        for input in ["2", "@"] {
            let command = UIKeyCommand(action: #selector(forceWinKey), input: input,
                                       modifierFlags: [.alternate, .shift])
            commands.append(command)
        }
        for command in commands {
            command.wantsPriorityOverSystemBehavior = true
        }
        return commands
    }

    @objc private func undoKey() {
        if canUndoNow { performUndo() }
    }

    @objc private func dealKey() {
        guard !boardView.isDragging else { return }
        newDeal(preserveCumulativeScore: true)
    }

    @objc private func helpKey() {
        showHelp()
    }

    @objc private func moveAllKey() {
        boardView.performMoveAll()
    }

    @objc private func forceWinKey() {
        boardView.performForceWin()
    }

    // MARK: - Board delegate

    func boardViewDidChange(_ boardView: BoardView) {
        updateStatus()
    }

    func boardViewRequestsDealAgain(_ boardView: BoardView) {
        if launchOptions.uiTest {
            dealAgainRequestCount += 1
            return
        }
        if launchOptions.isStaging { return }
        let alert = UIAlertController(title: "Deal Again?", message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "No", style: .cancel))
        let yes = UIAlertAction(title: "Yes", style: .default) { [weak self] _ in
            self?.newDeal(preserveCumulativeScore: true)
        }
        alert.addAction(yes)
        alert.preferredAction = yes
        topPresenter().present(alert, animated: true)
    }

    private func updateStatus() {
        guard let boardView = boardView else { return }
        statusLabel.text = boardView.statusText
        statusLabel.textAlignment = boardView.isShowingWinPrompt ? .left : .right
    }

    // MARK: - Timer and scene state

    private func startGameTimer() {
        let timer = Timer(timeInterval: 0.25, target: self, selector: #selector(gameTimerFired),
                          userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        gameTimer = timer
    }

    @objc private func gameTimerFired() {
        guard isSceneActive else { return }
        if game.timerTick() {
            updateStatus()
        }
    }

    func sceneWillResignActive() {
        isSceneActive = false
        saveGame()
    }

    func sceneDidBecomeActive() {
        isSceneActive = true
    }

    func sceneDidEnterBackground() {
        saveGame()
    }

    private func saveGame() {
        guard !launchOptions.isTestMode else { return }
        store.saveGame(game)
    }

    // MARK: - Game actions

    func newDeal(preserveCumulativeScore: Bool, seed: UInt32? = nil) {
        game.dealNewGame(preserveCumulativeScore: preserveCumulativeScore, seed: seed)
        boardView.resetTransientState()
    }

    func performUndo() {
        if game.undo() {
            boardView.resetTransientState()
        }
    }

    /// Applies the Options dialog result exactly as the macOS port does.
    func applyOptions(_ chosen: Options) {
        var newOptions = chosen
        let oldOptions = game.options
        newOptions.backID = oldOptions.backID
        game.options = newOptions
        store.saveOptions(newOptions)
        if newOptions.changesGame(comparedTo: oldOptions) {
            newDeal(preserveCumulativeScore: false)
            saveGame()
        } else {
            boardView.refresh()
        }
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    func applyBackID(_ backID: Int) {
        game.options.backID = backID
        store.saveBackID(backID)
        boardView.refresh()
    }

    // MARK: - Dialogs

    private func topPresenter() -> UIViewController {
        var presenter: UIViewController = self
        while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
            presenter = presented
        }
        return presenter
    }

    private func presentSheet<Content: View>(_ content: Content) {
        let host = UIHostingController(rootView: content)
        host.modalPresentationStyle = .pageSheet
        topPresenter().present(host, animated: true)
    }

    func showOptionsDialog() {
        presentSheet(OptionsView(options: game.options, onCancel: { [weak self] in
            self?.dismiss(animated: true)
        }, onOK: { [weak self] options in
            self?.dismiss(animated: true)
            self?.applyOptions(options)
        }))
    }

    func showDeckDialog() {
        presentSheet(DeckView(currentBackID: game.options.backID, onCancel: { [weak self] in
            self?.dismiss(animated: true)
        }, onOK: { [weak self] backID in
            self?.dismiss(animated: true)
            self?.applyBackID(backID)
        }))
    }

    func showHelp() {
        presentSheet(HelpView(onDone: { [weak self] in
            self?.dismiss(animated: true)
        }))
    }

    func showAbout() {
        let alert = UIAlertController(title: "Solitaire",
                                      message: "A personal port of the Windows XP Solitaire game for iPhone.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        topPresenter().present(alert, animated: true)
    }

    // MARK: - Self-test and staging

    private func runStartupTasks() {
        if launchOptions.uiTest {
            let passed = UISelfTest.run(controller: self)
            fflush(stdout)
            exit(passed ? 0 : 1)
        }
        if launchOptions.state == .anim {
            boardView.performForceWin()
            boardView.freezeWinAnimation(afterSteps: 45, seed: 7)
        }
        switch launchOptions.dialog {
        case .options: showOptionsDialog()
        case .deck: showDeckDialog()
        case .help: showHelp()
        case nil: break
        }
    }

    /// The macOS port's mid-game snapshot board.
    static func makeMidState() -> GameState {
        var used = Set<Int>()
        func take(_ rank: Int, _ suit: Suit, _ faceUp: Bool) -> Card {
            let card = Card(rank: rank, suit: suit, faceUp: faceUp)
            used.insert(card.id)
            return card
        }
        var foundations = Array(repeating: [Card](), count: 4)
        for rank in 0..<5 { foundations[0].append(take(rank, .clubs, true)) }
        for rank in 0..<2 { foundations[1].append(take(rank, .diamonds, true)) }
        foundations[2].append(take(0, .hearts, true))

        var waste: [Card] = []
        for rank in 5..<10 { waste.append(take(rank, .hearts, true)) }

        var tableaus = Array(repeating: [Card](), count: 7)
        tableaus[1] = [take(12, .spades, false), take(11, .diamonds, false),
                       take(10, .spades, true), take(9, .diamonds, true), take(8, .spades, true)]
        tableaus[2] = [take(11, .clubs, false), take(10, .diamonds, false),
                       take(7, .spades, true), take(6, .diamonds, true), take(5, .spades, true)]
        tableaus[3] = [take(10, .clubs, false), take(4, .spades, true), take(3, .diamonds, true)]
        tableaus[4] = [take(3, .spades, true), take(2, .diamonds, false), take(1, .spades, true)]
        tableaus[5] = [take(11, .hearts, false), take(10, .hearts, false), take(2, .clubs, true)]
        tableaus[6] = [take(12, .clubs, false), take(12, .hearts, false), take(3, .hearts, true), take(4, .hearts, true)]

        let stock = (0..<52).filter { !used.contains($0) }.map { Card(id: $0, faceUp: false) }
        return GameState(stock: stock, waste: waste, foundations: foundations,
                         tableaus: tableaus, score: 15, passes: 0)
    }
}
