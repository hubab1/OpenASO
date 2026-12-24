import SwiftUI

/// The menu for the period that a page shows.
struct PeriodPicker: View {
    @Binding var period: Period
    /// Writes "7 Days" instead of "Last 7 Days", for a place with little room.
    var isCompact = false

    var body: some View {
        Picker("Period", selection: $period) {
            ForEach(Period.allCases) { period in
                Text(isCompact ? period.shortTitle : period.title).tag(period)
            }
        }
        .labelsHidden()
        .fixedSize()
        .help("Choose Period")
    }
}

#Preview {
    @Previewable @State var period = Period.last7Days
    VStack {
        PeriodPicker(period: $period)
        PeriodPicker(period: $period, isCompact: true)
    }
    .padding()
}
