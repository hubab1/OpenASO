import SwiftUI

/// Switches between iPhone, iPad and Mac. It is grey, so that the main button is the only purple control.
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
        .tint(Color(white: 0.45))
    }
}
