import SwiftUI

/// The menu for the period that a page shows.
struct PeriodPicker: View {
    @Binding var period: Period

    var body: some View {
        Picker("Period", selection: $period) {
            ForEach(Period.allCases) { period in
                Text(period.title).tag(period)
            }
        }
        .labelsHidden()
        .fixedSize()
        .help("Choose Period")
    }
}

#Preview {
    @Previewable @State var period = Period.last7Days
    PeriodPicker(period: $period)
        .padding()
}
