import SwiftUI

/// Switches between iPhone, iPad and Mac.
struct DevicePicker: View {
    @Binding var selection: AppPlatform

    var body: some View {
        Picker("Device", selection: $selection) {
            ForEach(AppPlatform.allCases) { platform in
                Label(platform.displayName, systemImage: platform.systemImage)
                    .tag(platform)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}
