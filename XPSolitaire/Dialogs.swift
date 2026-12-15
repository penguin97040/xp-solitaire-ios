import SwiftUI
import UIKit

// MARK: - Options

struct OptionsView: View {
    @State private var options: Options
    let onCancel: () -> Void
    let onOK: (Options) -> Void

    init(options: Options, onCancel: @escaping () -> Void, onOK: @escaping (Options) -> Void) {
        _options = State(initialValue: options)
        self.onCancel = onCancel
        self.onOK = onOK
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Draw", selection: $options.drawCount) {
                    Text("Draw One").tag(1)
                    Text("Draw Three").tag(3)
                }
                .pickerStyle(.inline)

                Picker("Scoring", selection: $options.scoring) {
                    Text("Standard").tag(Scoring.standard)
                    Text("Vegas").tag(Scoring.vegas)
                    Text("None").tag(Scoring.none)
                }
                .pickerStyle(.inline)

                Section {
                    Toggle("Timed game", isOn: $options.timedGame)
                    Toggle("Status bar", isOn: $options.statusBar)
                    Toggle("Outline dragging", isOn: $options.outlineDragging)
                    Toggle("Cumulative Score", isOn: $options.cumulative)
                        .disabled(options.scoring != .vegas)
                }
            }
            .navigationTitle("Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { onOK(options) }
                }
            }
        }
    }
}

// MARK: - Deck

struct DeckView: View {
    /// The macOS dialog's order: two rows of six.
    static let backOrder = [54, 55, 60, 61, 58, 59, 56, 57, 62, 63, 64, 65]

    @State private var selectedBackID: Int
    let onCancel: () -> Void
    let onOK: (Int) -> Void

    init(currentBackID: Int, onCancel: @escaping () -> Void, onOK: @escaping (Int) -> Void) {
        _selectedBackID = State(initialValue: currentBackID)
        self.onCancel = onCancel
        self.onOK = onOK
    }

    private let columns = Array(repeating: GridItem(.fixed(79), spacing: 8), count: 4)

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(Self.backOrder, id: \.self) { backID in
                        backChoice(backID)
                    }
                }
                .padding(.vertical, 16)
            }
            .navigationTitle("Select Card Back")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { onOK(selectedBackID) }
                }
            }
        }
    }

    private func backChoice(_ backID: Int) -> some View {
        let selected = backID == selectedBackID
        return Group {
            if let image = CardImages.shared.backImage(backID) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                Color.gray
            }
        }
        .frame(width: 71, height: 96)
        .padding(4)
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(selected ? Color.accentColor : Color(white: 0.62),
                              lineWidth: selected ? 3 : 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { selectedBackID = backID }
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            selectedBackID = backID
            onOK(backID)
        })
        .accessibilityLabel("Card back \(backID - 53)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Help

struct HelpView: View {
    let onDone: () -> Void

    private static let sections: [(title: String, body: String)] = [
        ("Object",
         "Move every card to the four foundations at the top right, starting with aces and finishing with kings in suit order."),
        ("Controls",
         """
         Tap the deck to draw cards. Tap the empty deck space to turn the waste pile back over.
         Drag cards with your finger. Tableau columns build down in alternating colours; only kings can go on an empty column.
         Tap a face-down top card to turn it over.
         Double-tap a top card to send it to a foundation.
         Tap with two fingers anywhere on the board to move one top card from every waste or tableau pile that can go to a foundation, as a right-click did on Windows. Game > Move All to Foundations does the same.
         Undo reverses one move. In Standard scoring it costs two points.
         """),
        ("Menus",
         """
         Game: Deal starts a new game, Undo reverses the last move, Deck... chooses the card back and Options... changes the rules.
         Help: Contents shows this guide; About Solitaire shows a short note about this port.
         """),
        ("Scoring",
         """
         Standard: +10 to a foundation, +5 for waste to tableau or turning a card over, -15 from foundation to tableau, -100 for recycling in Draw One, and -20 after three free recycles in Draw Three. A time bonus applies to wins of at least 30 seconds.
         Vegas: every new deal costs $52, each card sent to a foundation earns $5, and each card moved off a foundation costs $5. Cumulative Score keeps the running total between deals.
         None: no score.
         """),
        ("Keyboard",
         "With a hardware keyboard: F2 Deal, ⌘Z Undo, F1 Help, and Control+A or ⌘A moves every available card to a foundation. The original hidden cheat Option+Shift+2 completes the game."),
        ("About this guide",
         "The original Windows help file was not supplied, so this is a short replacement guide."),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Self.sections, id: \.title) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(section.title)
                                .font(.headline)
                            Text(section.body)
                                .font(.body)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle("Solitaire Help")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK", action: onDone)
                }
            }
        }
    }
}
