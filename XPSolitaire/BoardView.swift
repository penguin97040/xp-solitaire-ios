import UIKit

@MainActor
protocol BoardViewDelegate: AnyObject {
    /// The board changed in a way that affects the status bar or menus.
    func boardViewDidChange(_ boardView: BoardView)
    func boardViewRequestsDealAgain(_ boardView: BoardView)
}

/// Draws the game and turns touches into moves.
///
/// Everything inside is laid out in the original 585-wide logical coordinate
/// space recovered from sol.exe. One container layer scales that space
/// uniformly to fit the view; each card is its own layer whose contents is
/// the card image.
final class BoardView: UIView {
    weak var delegate: BoardViewDelegate?
    let game: SolitaireGame

    private let images = CardImages.shared

    // Layout values recovered from sol.exe's layout function.
    static let cardWidth: CGFloat = 71
    static let cardHeight: CGFloat = 96
    static let topY: CGFloat = 4
    static let tableauY: CGFloat = 106
    static let stockOrigin = CGPoint(x: 11, y: 4)
    static let wasteOrigin = CGPoint(x: 93, y: 4)
    static let foundationOrigins = [
        CGPoint(x: 257, y: 4), CGPoint(x: 339, y: 4),
        CGPoint(x: 421, y: 4), CGPoint(x: 503, y: 4),
    ]
    static let tableauOrigins = [
        CGPoint(x: 11, y: 106), CGPoint(x: 93, y: 106), CGPoint(x: 175, y: 106),
        CGPoint(x: 257, y: 106), CGPoint(x: 339, y: 106), CGPoint(x: 421, y: 106),
        CGPoint(x: 503, y: 106),
    ]
    static let faceDownStep: CGFloat = 3
    static let faceUpStep: CGFloat = 15
    static let wasteFanX: CGFloat = 14
    static let wasteFanY: CGFloat = 1
    static let logicalWidth: CGFloat = 585
    /// Room for the longest possible column (six face-down cards and a
    /// king-to-ace run): 106 + 6 * 3 + 12 * 15 + 96 = 400, plus a 4 px margin.
    static let minimumLogicalHeight: CGFloat = 404
    static let boardColour = UIColor(red: 0, green: 128.0 / 255.0, blue: 0, alpha: 1)

    /// A touch that moves less than this (in points) counts as a tap.
    static let tapSlop: CGFloat = 6

    private struct DragState {
        var source: PileLocation
        var cardIndex: Int
        var cards: [Card]
        var offsets: [CGPoint]
        var anchor: CGPoint
        var currentPoint: CGPoint
    }

    private struct AnimatedCard {
        var card: Card
        var foundationIndex: Int
        var layer: Int
        var startPosition: CGPoint
        var position: CGPoint
        var velocity: CGVector
        var launched: Bool
        var active: Bool
    }

    /// Actions that wait for the finger to lift, so a two-finger tap that
    /// happens to start on the deck or a face-down card does nothing there.
    private enum PendingTap {
        case stock
        case flip(column: Int)
    }

    private struct Sprite {
        var image: CGImage?
        var rect: CGRect
        var outline: Bool
    }

    // Space the board must keep clear of, in points (safe area and so on).
    var boardInsets: UIEdgeInsets = .zero {
        didSet { if boardInsets != oldValue { setNeedsLayout() } }
    }

    private(set) var scale: CGFloat = 1
    private(set) var boardOrigin: CGPoint = .zero
    private let boardLayer = CALayer()
    private var spriteLayers: [CALayer] = []
    private var spriteContents: [CGImage?] = []
    private(set) var visibleSpriteCount = 0
    private(set) var outlineSpriteCount = 0

    private var drag: DragState?
    private var pendingTap: PendingTap?
    private var trackedTouch: UITouch?
    private var liveTouches = Set<UITouch>()
    private var multiTouchSequence = false
    private var touchStart: CGPoint = .zero
    private var touchMovedBeyondSlop = false

    private var animatedCards: [AnimatedCard] = []
    private var animationLink: CADisplayLink?
    private var launchOrder: [Int] = []
    private var nextLaunch = 0
    private var launchAccumulator: TimeInterval = 0
    private var lastAnimationTime: CFTimeInterval = 0
    private var statusMessage: String?
    private var hasHandledWin = false
    private var winPromptScheduled = false
    private var randomGenerator: SeededGenerator?

    init(frame: CGRect, game: SolitaireGame) {
        self.game = game
        super.init(frame: frame)
        backgroundColor = Self.boardColour
        clipsToBounds = true
        isMultipleTouchEnabled = true

        boardLayer.anchorPoint = .zero
        boardLayer.masksToBounds = false
        layer.addSublayer(boardLayer)

        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(twoFingerTapped(_:)))
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.cancelsTouchesInView = false
        twoFingerTap.delaysTouchesEnded = false
        addGestureRecognizer(twoFingerTap)

        let threeFingerDoubleTap = UITapGestureRecognizer(target: self,
                                                          action: #selector(threeFingerDoubleTapped(_:)))
        threeFingerDoubleTap.numberOfTouchesRequired = 3
        threeFingerDoubleTap.numberOfTapsRequired = 2
        threeFingerDoubleTap.cancelsTouchesInView = false
        threeFingerDoubleTap.delaysTouchesEnded = false
        addGestureRecognizer(threeFingerDoubleTap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    var isDragging: Bool { drag != nil }
    var isWinAnimating: Bool { animationLink != nil || !animatedCards.isEmpty }

    /// Status bar text: the win prompt while the win animation runs, otherwise
    /// the score and time.
    var statusText: String { statusMessage ?? normalStatusText() }
    var isShowingWinPrompt: Bool { statusMessage != nil }

    func resetTransientState() {
        drag = nil
        pendingTap = nil
        stopAnimationLink()
        animatedCards = []
        statusMessage = nil
        hasHandledWin = false
        winPromptScheduled = false
        refresh()
    }

    func performForceWin() {
        drag = nil
        pendingTap = nil
        stopAnimationLink()
        animatedCards = []
        statusMessage = nil
        hasHandledWin = false
        winPromptScheduled = false
        game.forceWin()
        handleAfterAction()
    }

    /// Shows a won board without the animation or the Deal Again prompt
    /// (used when staging a screenshot).
    func showWonBoardWithoutAnimation() {
        drag = nil
        pendingTap = nil
        stopAnimationLink()
        animatedCards = []
        statusMessage = nil
        hasHandledWin = true
        winPromptScheduled = true
        refresh()
    }

    /// Menu and keyboard equivalent of the two-finger tap.
    func performMoveAll() {
        guard drag == nil, !isWinAnimating, !game.isWon else { return }
        if game.autoMoveAllAvailableToFoundation() {
            handleAfterAction()
        } else {
            refresh()
        }
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let available = bounds.inset(by: boardInsets)
        let fitted = min(available.width / Self.logicalWidth, available.height / Self.minimumLogicalHeight)
        scale = max(fitted, 0.01)
        boardOrigin = CGPoint(x: available.minX + (available.width - Self.logicalWidth * scale) / 2,
                              y: available.minY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        boardLayer.transform = CATransform3DIdentity
        boardLayer.bounds = CGRect(x: 0, y: 0, width: Self.logicalWidth,
                                   height: max(available.height / scale, Self.minimumLogicalHeight))
        boardLayer.position = boardOrigin
        boardLayer.transform = CATransform3DMakeScale(scale, scale, 1)
        CATransaction.commit()
        render()
    }

    /// Converts a point in this view's coordinates to the logical board space.
    func logicalPoint(from viewPoint: CGPoint) -> CGPoint {
        CGPoint(x: (viewPoint.x - boardOrigin.x) / scale, y: (viewPoint.y - boardOrigin.y) / scale)
    }

    /// The bottom of the visible board area, in logical units.
    var logicalFloor: CGFloat {
        let floor = (bounds.height - boardInsets.bottom - boardOrigin.y) / scale
        return max(floor, Self.minimumLogicalHeight)
    }

    private var visibleLogicalXRange: ClosedRange<CGFloat> {
        let minX = -boardOrigin.x / scale
        let maxX = (bounds.width - boardOrigin.x) / scale
        return min(minX, 0)...max(maxX, Self.logicalWidth)
    }

    // MARK: - Geometry

    private func cardRect(at origin: CGPoint) -> CGRect {
        CGRect(x: origin.x, y: origin.y, width: Self.cardWidth, height: Self.cardHeight)
    }

    private func foundationPoint(_ foundation: Int, index: Int) -> CGPoint {
        let base = Self.foundationOrigins[foundation]
        let group = index / 4
        return CGPoint(x: base.x + CGFloat(group) * 2, y: base.y + CGFloat(group) * 1)
    }

    private func tableauPositions(column: Int) -> [(index: Int, card: Card, point: CGPoint)] {
        var y = Self.tableauOrigins[column].y
        var result: [(index: Int, card: Card, point: CGPoint)] = []
        for (index, card) in game.tableaus[column].enumerated() {
            result.append((index, card, CGPoint(x: Self.tableauOrigins[column].x, y: y)))
            y += card.faceUp ? Self.faceUpStep : Self.faceDownStep
        }
        return result
    }

    private func wastePositions(excluding excluded: ClosedRange<Int>? = nil) -> [(index: Int, card: Card, point: CGPoint)] {
        var entries: [(index: Int, card: Card)] = []
        for (index, card) in game.waste.enumerated() {
            if excluded?.contains(index) == true { continue }
            entries.append((index, card))
        }
        let visible = entries.suffix(3)
        var result: [(index: Int, card: Card, point: CGPoint)] = []
        for (slot, entry) in visible.enumerated() {
            let point = CGPoint(x: Self.wasteOrigin.x + CGFloat(slot) * Self.wasteFanX,
                                y: Self.wasteOrigin.y + CGFloat(slot) * Self.wasteFanY)
            result.append((entry.index, entry.card, point))
        }
        return result
    }

    private func wasteTopPoint() -> CGPoint? {
        wastePositions().last?.point
    }

    private func draggedIndices(for location: PileLocation) -> ClosedRange<Int>? {
        guard let drag = drag, drag.source == location else { return nil }
        switch location {
        case .tableau:
            let upper = drag.cardIndex + drag.cards.count - 1
            return drag.cardIndex...upper
        case .waste, .foundation:
            return drag.cardIndex...drag.cardIndex
        case .stock:
            return nil
        }
    }

    // MARK: - Rendering

    private func cardImage(_ card: Card) -> CGImage? {
        card.faceUp ? images.face(card) : images.back(game.options.backID)
    }

    private func stockSprites() -> [Sprite] {
        if game.stock.isEmpty {
            let blocked = game.options.scoring == .vegas && game.passes == game.options.drawCount - 1
            let image = blocked ? images.stockEmptyBlocked : images.stockEmptyRecycle
            return [Sprite(image: image, rect: cardRect(at: Self.stockOrigin), outline: false)]
        }
        var sprites: [Sprite] = []
        let layers = (game.stock.count - 1) / 10
        for layer in 0...layers {
            let point = CGPoint(x: Self.stockOrigin.x + CGFloat(layer) * 2,
                                y: Self.stockOrigin.y + CGFloat(layer) * 1)
            sprites.append(Sprite(image: images.back(game.options.backID), rect: cardRect(at: point),
                                  outline: false))
        }
        return sprites
    }

    private func wasteSprites() -> [Sprite] {
        wastePositions(excluding: draggedIndices(for: .waste)).map {
            Sprite(image: cardImage($0.card), rect: cardRect(at: $0.point), outline: false)
        }
    }

    private func foundationSprites() -> [Sprite] {
        var sprites: [Sprite] = []
        for foundation in 0..<4 {
            let cards = game.foundations[foundation]
            let excluded = draggedIndices(for: .foundation(foundation))
            var anyRemaining = false
            for (index, card) in cards.enumerated() {
                if excluded?.contains(index) == true { continue }
                anyRemaining = true
                sprites.append(Sprite(image: cardImage(card),
                                      rect: cardRect(at: foundationPoint(foundation, index: index)),
                                      outline: false))
            }
            if !anyRemaining {
                sprites.append(Sprite(image: images.emptyCard,
                                      rect: cardRect(at: Self.foundationOrigins[foundation]),
                                      outline: false))
            }
        }
        return sprites
    }

    private func tableauSprites() -> [Sprite] {
        var sprites: [Sprite] = []
        for column in 0..<7 {
            let excluded = draggedIndices(for: .tableau(column))
            for entry in tableauPositions(column: column) {
                if excluded?.contains(entry.index) == true { continue }
                sprites.append(Sprite(image: cardImage(entry.card), rect: cardRect(at: entry.point),
                                      outline: false))
            }
        }
        return sprites
    }

    private func draggedSprites() -> [Sprite] {
        guard let drag = drag else { return [] }
        let outline = game.options.outlineDragging
        let topLeft = CGPoint(x: drag.currentPoint.x + drag.anchor.x,
                              y: drag.currentPoint.y + drag.anchor.y)
        return drag.cards.enumerated().map { index, card in
            let offset = drag.offsets[index]
            let rect = cardRect(at: CGPoint(x: topLeft.x + offset.x, y: topLeft.y + offset.y))
            return Sprite(image: outline ? nil : cardImage(card), rect: rect, outline: outline)
        }
    }

    private func animatedSprites() -> [Sprite] {
        if animatedCards.isEmpty { return [] }
        let unlaunched = animatedCards.enumerated().filter { !$0.element.launched }
            .sorted { lhs, rhs in
                if lhs.element.foundationIndex != rhs.element.foundationIndex {
                    return lhs.element.foundationIndex < rhs.element.foundationIndex
                }
                return lhs.element.layer < rhs.element.layer
            }
        var sprites = unlaunched.map {
            Sprite(image: cardImage($0.element.card), rect: cardRect(at: $0.element.startPosition),
                   outline: false)
        }
        for entry in animatedCards where entry.active {
            sprites.append(Sprite(image: cardImage(entry.card), rect: cardRect(at: entry.position),
                                  outline: false))
        }
        return sprites
    }

    /// Redraws the cards. Draw order matches the macOS port: stock, waste,
    /// foundations (hidden while the win animation runs), tableau, animated
    /// cards, then the cards being dragged.
    func render() {
        var sprites = stockSprites()
        sprites += wasteSprites()
        if animatedCards.isEmpty {
            sprites += foundationSprites()
        }
        sprites += tableauSprites()
        sprites += animatedSprites()
        sprites += draggedSprites()
        apply(sprites)
    }

    private func makeSpriteLayer() -> CALayer {
        let layer = CALayer()
        layer.anchorPoint = .zero
        layer.contentsGravity = .resize
        layer.minificationFilter = .trilinear
        layer.magnificationFilter = .linear
        layer.borderColor = UIColor.white.cgColor
        layer.borderWidth = 0
        boardLayer.addSublayer(layer)
        spriteLayers.append(layer)
        spriteContents.append(nil)
        return layer
    }

    private func apply(_ sprites: [Sprite]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var outlines = 0
        for (index, sprite) in sprites.enumerated() {
            let layer = index < spriteLayers.count ? spriteLayers[index] : makeSpriteLayer()
            layer.isHidden = false
            if layer.bounds.size != sprite.rect.size {
                layer.bounds = CGRect(origin: .zero, size: sprite.rect.size)
            }
            if layer.position != sprite.rect.origin {
                layer.position = sprite.rect.origin
            }
            let image = sprite.outline ? nil : sprite.image
            if spriteContents[index] !== image {
                layer.contents = image
                spriteContents[index] = image
            }
            let border: CGFloat = sprite.outline ? 1 : 0
            if layer.borderWidth != border {
                layer.borderWidth = border
            }
            if sprite.outline { outlines += 1 }
        }
        if sprites.count < spriteLayers.count {
            for index in sprites.count..<spriteLayers.count where !spriteLayers[index].isHidden {
                spriteLayers[index].isHidden = true
            }
        }
        CATransaction.commit()
        visibleSpriteCount = sprites.count
        outlineSpriteCount = outlines
    }

    /// Redraws and tells the delegate so the status bar can update.
    func refresh() {
        render()
        delegate?.boardViewDidChange(self)
    }

    private func normalStatusText() -> String {
        var parts: [String] = []
        if game.options.scoring != .none {
            let scoreText: String
            if game.options.scoring == .vegas {
                let magnitude = abs(game.score)
                scoreText = (game.score < 0 ? "-$" : "$") + String(magnitude)
            } else {
                scoreText = String(game.score)
            }
            parts.append("Score: \(scoreText)")
        }
        if game.options.timedGame {
            parts.append("Time: \(game.timerSeconds)")
        }
        return parts.joined(separator: " ")
    }

    // MARK: - Drop targets

    private func destinationRect(for location: PileLocation) -> CGRect? {
        switch location {
        case .foundation(let foundation):
            if game.foundations[foundation].isEmpty {
                return cardRect(at: Self.foundationOrigins[foundation])
            }
            let point = foundationPoint(foundation, index: game.foundations[foundation].count - 1)
            return cardRect(at: point)
        case .tableau(let column):
            let positions = tableauPositions(column: column)
            if let last = positions.last {
                return cardRect(at: last.point)
            }
            return cardRect(at: Self.tableauOrigins[column])
        case .stock, .waste:
            return nil
        }
    }

    private static let destinations: [PileLocation] =
        (0..<4).map { PileLocation.foundation($0) } + (0..<7).map { PileLocation.tableau($0) }

    /// The macOS rule: the legal destination whose top card overlaps the
    /// dragged card by the largest area.
    private func dropTarget(for draggedRect: CGRect) -> PileLocation? {
        guard let drag = drag else { return nil }
        var bestLocation: PileLocation?
        var bestArea: CGFloat = 0
        for destination in Self.destinations {
            guard game.canDrop(drag.cards, from: drag.source, to: destination),
                  let targetRect = destinationRect(for: destination) else { continue }
            let intersection = draggedRect.intersection(targetRect)
            guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else { continue }
            let area = intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                bestLocation = destination
            }
        }
        return bestLocation
    }

    /// Touch fallback for when the dragged card overlaps no legal pile: a legal
    /// destination in the same row whose pile spans the finger horizontally.
    /// Letting go over the pile the cards came from always cancels, as on macOS.
    private func fallbackTarget(forFingerAt point: CGPoint) -> PileLocation? {
        guard let drag = drag else { return nil }
        let halfGap: CGFloat = 5.5
        let inTopRow = point.y < Self.tableauY

        func band(_ location: PileLocation) -> ClosedRange<CGFloat>? {
            let minX: CGFloat
            var maxX: CGFloat
            switch location {
            case .stock: return nil
            case .waste:
                minX = Self.wasteOrigin.x
                maxX = (wasteTopPoint()?.x ?? Self.wasteOrigin.x) + Self.cardWidth
            case .foundation(let i):
                minX = Self.foundationOrigins[i].x
                maxX = minX + Self.cardWidth
            case .tableau(let i):
                minX = Self.tableauOrigins[i].x
                maxX = minX + Self.cardWidth
            }
            maxX += halfGap
            return (minX - halfGap)...maxX
        }
        func isTopRow(_ location: PileLocation) -> Bool {
            if case .tableau = location { return false }
            return true
        }

        if isTopRow(drag.source) == inTopRow, band(drag.source)?.contains(point.x) == true {
            return nil
        }
        for destination in Self.destinations where isTopRow(destination) == inTopRow {
            guard band(destination)?.contains(point.x) == true,
                  game.canDrop(drag.cards, from: drag.source, to: destination) else { continue }
            return destination
        }
        return nil
    }

    // MARK: - Actions

    private func beginDrag(source: PileLocation, cardIndex: Int, at point: CGPoint) {
        guard drag == nil, !isWinAnimating, !game.isWon,
              let cards = game.dragCards(from: source, cardIndex: cardIndex) else { return }
        let touchedPoint: CGPoint
        let offsets: [CGPoint]
        switch source {
        case .waste:
            guard let topPoint = wasteTopPoint() else { return }
            touchedPoint = topPoint
            offsets = [.zero]
        case .foundation(let foundation):
            touchedPoint = foundationPoint(foundation, index: cardIndex)
            offsets = [.zero]
        case .tableau(let column):
            let positions = tableauPositions(column: column)
            guard positions.indices.contains(cardIndex) else { return }
            touchedPoint = positions[cardIndex].point
            offsets = (cardIndex..<positions.count).map { index in
                CGPoint(x: positions[index].point.x - touchedPoint.x,
                        y: positions[index].point.y - touchedPoint.y)
            }
        case .stock:
            return
        }
        let anchor = CGPoint(x: touchedPoint.x - point.x, y: touchedPoint.y - point.y)
        drag = DragState(source: source, cardIndex: cardIndex, cards: cards,
                         offsets: offsets, anchor: anchor, currentPoint: point)
        render()
    }

    private func handleAfterAction() {
        drag = nil
        if game.isWon && !hasHandledWin && !isWinAnimating {
            startWinAnimation()
        }
        refresh()
    }

    // MARK: - Touch entry points (logical coordinates; also used by the self-test)

    /// First finger down. Mirrors the macOS mouseDown, except that the deck
    /// and face-down cards act when the finger lifts.
    func handleTouchBegan(at point: CGPoint, tapCount: Int) {
        touchStart = point
        touchMovedBeyondSlop = false
        pendingTap = nil
        if isWinAnimating {
            finishWinAnimation()
            return
        }
        guard !game.isWon, drag == nil else { return }
        game.startTimer()

        if cardRect(at: Self.stockOrigin).contains(point) {
            pendingTap = .stock
            return
        }

        if let topPoint = wasteTopPoint(), cardRect(at: topPoint).contains(point) {
            beginDrag(source: .waste, cardIndex: game.waste.count - 1, at: point)
            return
        }

        for foundation in 0..<4 {
            let cards = game.foundations[foundation]
            guard !cards.isEmpty else { continue }
            let topPoint = foundationPoint(foundation, index: cards.count - 1)
            if cardRect(at: topPoint).contains(point) {
                beginDrag(source: .foundation(foundation), cardIndex: cards.count - 1, at: point)
                return
            }
        }

        for column in 0..<7 {
            let positions = tableauPositions(column: column)
            if positions.isEmpty { continue }
            for index in stride(from: positions.count - 1, through: 0, by: -1) {
                let entry = positions[index]
                guard cardRect(at: entry.point).contains(point) else { continue }
                if index == positions.count - 1 && !entry.card.faceUp {
                    pendingTap = .flip(column: column)
                    return
                }
                if entry.card.faceUp {
                    beginDrag(source: .tableau(column), cardIndex: index, at: point)
                }
                return
            }
        }
    }

    func handleTouchMoved(to point: CGPoint) {
        let distance = hypot(point.x - touchStart.x, point.y - touchStart.y) * scale
        if distance > Self.tapSlop {
            touchMovedBeyondSlop = true
        }
        guard drag != nil else { return }
        drag?.currentPoint = point
        render()
    }

    func handleTouchEnded(at point: CGPoint, tapCount: Int) {
        if hypot(point.x - touchStart.x, point.y - touchStart.y) * scale > Self.tapSlop {
            touchMovedBeyondSlop = true
        }

        if let pending = pendingTap {
            pendingTap = nil
            guard !game.isWon, !isWinAnimating else { return }
            switch pending {
            case .stock:
                // Windows sees a quick burst of clicks as click, double-click,
                // click, double-click..., and only the single clicks draw. So
                // the second tap of a double-tap is not another draw, but fast
                // tapping still flicks through the deck.
                guard !tapCount.isMultiple(of: 2),
                      cardRect(at: Self.stockOrigin).insetBy(dx: -8, dy: -8).contains(point) else { return }
                if game.drawFromStock() {
                    handleAfterAction()
                }
            case .flip(let column):
                guard let last = tableauPositions(column: column).last,
                      cardRect(at: last.point).insetBy(dx: -8, dy: -8).contains(point) else { return }
                if game.flipTopTableau(column: column) {
                    handleAfterAction()
                }
            }
            return
        }

        guard let current = drag else { return }

        if !touchMovedBeyondSlop {
            // A tap. The second tap of a double-tap on a top card sends it home.
            drag = nil
            if tapCount >= 2 && isTopCard(current.source, cardIndex: current.cardIndex)
                && game.autoMoveTopToFoundation(from: current.source) {
                handleAfterAction()
                return
            }
            refresh()
            return
        }

        drag?.currentPoint = point
        let topLeft = CGPoint(x: point.x + current.anchor.x, y: point.y + current.anchor.y)
        let target = dropTarget(for: cardRect(at: topLeft)) ?? fallbackTarget(forFingerAt: point)
        drag = nil
        if let target = target,
           game.performMove(from: current.source, cardIndex: current.cardIndex, to: target) {
            handleAfterAction()
        } else {
            refresh()
        }
    }

    func handleTouchCancelled() {
        pendingTap = nil
        if drag != nil {
            drag = nil
            refresh()
        }
    }

    /// A second finger landed. Cancel anything the first finger started
    /// unless it is already a real drag.
    func handleAdditionalTouchBegan() {
        multiTouchSequence = true
        pendingTap = nil
        if drag != nil && !touchMovedBeyondSlop {
            drag = nil
            refresh()
        }
    }

    /// The macOS right-click: move every available card to the foundations.
    func handleTwoFingerTap() {
        if isWinAnimating {
            finishWinAnimation()
            return
        }
        if drag != nil {
            if touchMovedBeyondSlop { return }
            drag = nil
        }
        pendingTap = nil
        guard !game.isWon else {
            refresh()
            return
        }
        if game.autoMoveAllAvailableToFoundation() {
            handleAfterAction()
        } else {
            refresh()
        }
    }

    private func isTopCard(_ source: PileLocation, cardIndex: Int) -> Bool {
        switch source {
        case .waste:
            return cardIndex == game.waste.count - 1
        case .tableau(let column):
            return cardIndex == game.tableaus[column].count - 1
        case .stock, .foundation:
            return false
        }
    }

    // MARK: - UIKit touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            liveTouches.insert(touch)
            if trackedTouch == nil && !multiTouchSequence {
                trackedTouch = touch
                handleTouchBegan(at: logicalPoint(from: touch.location(in: self)), tapCount: touch.tapCount)
            } else {
                handleAdditionalTouchBegan()
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracked = trackedTouch, touches.contains(tracked) else { return }
        handleTouchMoved(to: logicalPoint(from: tracked.location(in: self)))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let tracked = trackedTouch, touches.contains(tracked) {
            trackedTouch = nil
            handleTouchEnded(at: logicalPoint(from: tracked.location(in: self)), tapCount: tracked.tapCount)
        }
        forget(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let tracked = trackedTouch, touches.contains(tracked) {
            trackedTouch = nil
            handleTouchCancelled()
        }
        forget(touches)
    }

    private func forget(_ touches: Set<UITouch>) {
        liveTouches.subtract(touches)
        if liveTouches.isEmpty {
            multiTouchSequence = false
            trackedTouch = nil
        }
    }

    @objc private func twoFingerTapped(_ recogniser: UITapGestureRecognizer) {
        guard recogniser.state == .ended else { return }
        handleTwoFingerTap()
    }

    @objc private func threeFingerDoubleTapped(_ recogniser: UITapGestureRecognizer) {
        guard recogniser.state == .ended else { return }
        performForceWin()
    }

    // MARK: - Win animation

    private var winPromptText: String {
        let stop = "Tap to stop..."
        if game.options.scoring == .standard {
            return "Bonus: \(game.bonusAwarded)  \(stop)"
        }
        return stop
    }

    private func startWinAnimation() {
        hasHandledWin = true
        var cards: [AnimatedCard] = []
        for foundation in 0..<4 {
            for (layer, card) in game.foundations[foundation].enumerated() {
                let point = foundationPoint(foundation, index: layer)
                cards.append(AnimatedCard(card: card, foundationIndex: foundation, layer: layer,
                                          startPosition: point, position: point,
                                          velocity: .zero, launched: false, active: false))
            }
        }
        animatedCards = cards
        launchOrder = cards.indices.sorted { lhs, rhs in
            if cards[lhs].layer != cards[rhs].layer {
                return cards[lhs].layer > cards[rhs].layer
            }
            return cards[lhs].foundationIndex < cards[rhs].foundationIndex
        }
        nextLaunch = 0
        launchAccumulator = 0
        lastAnimationTime = CACurrentMediaTime()
        statusMessage = winPromptText
        winPromptScheduled = false
        let link = CADisplayLink(target: self, selector: #selector(displayLinkFired(_:)))
        link.add(to: .main, forMode: .common)
        animationLink = link
    }

    private func stopAnimationLink() {
        animationLink?.invalidate()
        animationLink = nil
    }

    @objc private func displayLinkFired(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = now - lastAnimationTime
        lastAnimationTime = now
        guard dt > 0 else { return }
        if stepWinAnimation(dt: min(dt, 0.1)) {
            finishWinAnimation()
        } else {
            render()
        }
    }

    private func randomValue(in range: ClosedRange<CGFloat>) -> CGFloat {
        if var generator = randomGenerator {
            let value = CGFloat.random(in: range, using: &generator)
            randomGenerator = generator
            return value
        }
        return CGFloat.random(in: range)
    }

    private func launchCard(at index: Int) {
        guard animatedCards.indices.contains(index) else { return }
        let foundation = animatedCards[index].foundationIndex
        var dx = randomValue(in: -340...340)
        if abs(dx) < 120 {
            dx = foundation < 2 ? 140 : -140
        }
        let dy = randomValue(in: -560 ... -260)
        animatedCards[index].velocity = CGVector(dx: dx, dy: dy)
        animatedCards[index].launched = true
        animatedCards[index].active = true
    }

    /// Advances the bounce physics (logical units per second) and returns
    /// true once every card has launched and left the screen.
    private func stepWinAnimation(dt: TimeInterval) -> Bool {
        let spawnInterval: TimeInterval = 0.035
        launchAccumulator += dt
        while launchAccumulator >= spawnInterval && nextLaunch < launchOrder.count {
            launchAccumulator -= spawnInterval
            launchCard(at: launchOrder[nextLaunch])
            nextLaunch += 1
        }

        let floorY = logicalFloor
        let xRange = visibleLogicalXRange
        let gravity: CGFloat = 1200
        var anyActive = false
        for index in animatedCards.indices where animatedCards[index].active {
            anyActive = true
            animatedCards[index].velocity.dy += gravity * CGFloat(dt)
            animatedCards[index].position.x += animatedCards[index].velocity.dx * CGFloat(dt)
            animatedCards[index].position.y += animatedCards[index].velocity.dy * CGFloat(dt)
            if animatedCards[index].position.y + Self.cardHeight > floorY
                && animatedCards[index].velocity.dy > 0 {
                animatedCards[index].position.y = floorY - Self.cardHeight
                animatedCards[index].velocity.dy = -animatedCards[index].velocity.dy * 0.8
            }
            if animatedCards[index].position.x < xRange.lowerBound - Self.cardWidth - 4
                || animatedCards[index].position.x > xRange.upperBound + 4 {
                animatedCards[index].active = false
            }
        }
        return nextLaunch >= launchOrder.count && !anyActive
    }

    private func finishWinAnimation() {
        stopAnimationLink()
        animatedCards = []
        statusMessage = nil
        refresh()
        guard !winPromptScheduled else { return }
        winPromptScheduled = true
        delegate?.boardViewRequestsDealAgain(self)
    }

    // MARK: - Testing and staging hooks

    /// Runs the win animation for a fixed number of 60 Hz steps, then stops
    /// the display link and leaves the cards where they are. The prompt stays
    /// in the status bar and a tap still ends the animation.
    func freezeWinAnimation(afterSteps steps: Int, seed: UInt64? = nil) {
        guard !animatedCards.isEmpty else { return }
        stopAnimationLink()
        if let seed = seed {
            randomGenerator = SeededGenerator(seed: seed)
        }
        for _ in 0..<steps {
            _ = stepWinAnimation(dt: 1.0 / 60.0)
        }
        randomGenerator = nil
        render()
    }

    /// Number of win-animation cards that have left their foundation.
    var launchedAnimationCardCount: Int {
        animatedCards.filter(\.launched).count
    }
}

/// Small deterministic generator for staged screenshots (SplitMix64).
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
