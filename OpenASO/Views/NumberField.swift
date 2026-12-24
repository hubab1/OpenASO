import SwiftUI

/// A field for a whole number. It takes typing and the arrow keys. An empty
/// field stands for no number.
struct NumberField: View {
    /// What VoiceOver calls the field.
    let title: String
    @Binding var number: Int?
    let input: NumberInput

    @FocusState private var isFocused: Bool
    @State private var text = ""

    /// - Parameters:
    ///   - bounds: The lowest and the highest number that make sense.
    ///   - start: Shown in pale letters while the field is empty. The arrow keys begin there.
    init(_ title: String, number: Binding<Int?>, in bounds: ClosedRange<Int>, startingAt start: Int) {
        self.title = title
        _number = number
        input = NumberInput(bounds: bounds, start: start)
    }

    var body: some View {
        TextField(title, text: $text, prompt: Text(verbatim: "\(input.start)"))
            .textFieldStyle(.roundedBorder)
            .monospacedDigit()
            .accessibilityLabel(title)
            .focused($isFocused)
            .onChange(of: number, initial: true) { show(number) }
            .onChange(of: text) {
                text = input.text(for: text)
                number = input.number(in: text)
            }
            .onChange(of: isFocused) {
                if !isFocused { show(number) }
            }
            .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
                let step = press.modifiers.contains(.shift) ? 10 : 1
                number = input.number(after: number, step: press.key == .upArrow ? step : -step)
                return .handled
            }
    }

    /// Leaves a text alone that already stands for the number, such as "05".
    private func show(_ number: Int?) {
        if !isFocused || input.number(in: text) != number {
            text = number.map(String.init) ?? ""
        }
    }
}

/// Turns what a person types into a number between two others.
struct NumberInput {
    let bounds: ClosedRange<Int>
    let start: Int

    /// Only the digits, and never more than the highest number.
    func text(for typed: String) -> String {
        let digits = typed.filter { ("0"..."9").contains($0) }
        guard digits.count <= 9, let number = Int(digits) else {
            return digits.isEmpty ? "" : String(bounds.upperBound)
        }
        return number > bounds.upperBound ? String(bounds.upperBound) : digits
    }

    func number(in text: String) -> Int? {
        Int(text).map { min(max($0, bounds.lowerBound), bounds.upperBound) }
    }

    /// What an arrow key makes of a number.
    func number(after number: Int?, step: Int) -> Int {
        guard let number else { return start }
        return min(max(number + step, bounds.lowerBound), bounds.upperBound)
    }
}

#Preview("Number Field") {
    @Previewable @State var number: Int?
    NumberField("Rank from", number: $number, in: 1...200, startingAt: 1)
        .frame(width: 60)
        .padding()
}
