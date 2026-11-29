import SwiftUI

// MARK: - Pinboard Color Swatch Picker

struct PinboardColorSwatchGrid: View {
    @Binding var selectedColor: PinboardColor

    private let columns = Array(repeating: GridItem(.fixed(24), spacing: 10), count: 5)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(PinboardColor.allCases) { color in
                Button {
                    selectedColor = color
                } label: {
                    ZStack {
                        Circle()
                            .fill(color.color)
                            .frame(width: 22, height: 22)

                        if selectedColor == color {
                            Circle()
                                .strokeBorder(Color.white, lineWidth: 2)
                                .frame(width: 18, height: 18)

                            Circle()
                                .strokeBorder(color.color, lineWidth: 1.5)
                                .frame(width: 26, height: 26)
                        }
                    }
                    .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help(color.displayName)
                .accessibilityLabel(color.displayName)
            }
        }
    }
}

// MARK: - Create Pinboard Modal View

struct CreatePinboardPopover: View {
    var initialItemSummary: String? = nil
    let onCreate: (String, PinboardColor) -> Void
    let onCancel: () -> Void

    @State private var name: String = ""
    @State private var selectedColor: PinboardColor = .blue
    @FocusState private var isNameFocused: Bool

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("New Pinboard")
                    .font(.system(size: 14, weight: .semibold))

                if let initialItemSummary, !initialItemSummary.isEmpty {
                    Text("Saves \"\(initialItemSummary)\" into this list.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            HStack(spacing: 8) {
                Circle()
                    .fill(selectedColor.color)
                    .frame(width: 11, height: 11)

                TextField("Pinboard Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
                    .focused($isNameFocused)
                    .onSubmit {
                        submitIfValid()
                    }
            }

            PinboardColorSwatchGrid(selectedColor: $selectedColor)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)

            Spacer(minLength: 0)

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.escape, modifiers: [])

                Button("Create") {
                    submitIfValid()
                }
                .buttonStyle(.borderedProminent)
                .disabled(trimmedName.isEmpty)
                .keyboardShortcut(.return, modifiers: [])
            }
        }
        .padding(18)
        .frame(width: 300)
        .onAppear {
            isNameFocused = true
            DispatchQueue.main.async {
                isNameFocused = true
            }
        }
    }

    private func submitIfValid() {
        guard !trimmedName.isEmpty else { return }
        onCreate(trimmedName, selectedColor)
    }
}

// MARK: - Edit Pinboard Modal View

struct RenamePinboardPopover: View {
    let pinboard: Pinboard
    let onSave: (String, PinboardColor) -> Void
    let onCancel: () -> Void

    @State private var name: String
    @State private var selectedColor: PinboardColor
    @FocusState private var isNameFocused: Bool

    init(
        pinboard: Pinboard,
        onSave: @escaping (String, PinboardColor) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.pinboard = pinboard
        self.onSave = onSave
        self.onCancel = onCancel
        _name = State(initialValue: pinboard.name)
        _selectedColor = State(initialValue: pinboard.pinboardColor)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Edit Pinboard")
                .font(.system(size: 14, weight: .semibold))

            HStack(spacing: 8) {
                Circle()
                    .fill(selectedColor.color)
                    .frame(width: 11, height: 11)

                TextField("Pinboard Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
                    .focused($isNameFocused)
                    .onSubmit {
                        submitIfValid()
                    }
            }

            PinboardColorSwatchGrid(selectedColor: $selectedColor)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)

            Spacer(minLength: 0)

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.escape, modifiers: [])

                Button("Save") {
                    submitIfValid()
                }
                .buttonStyle(.borderedProminent)
                .disabled(trimmedName.isEmpty)
                .keyboardShortcut(.return, modifiers: [])
            }
        }
        .padding(18)
        .frame(width: 300)
        .onAppear {
            isNameFocused = true
            DispatchQueue.main.async {
                isNameFocused = true
            }
        }
    }

    private func submitIfValid() {
        guard !trimmedName.isEmpty else { return }
        onSave(trimmedName, selectedColor)
    }
}
