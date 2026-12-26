import SwiftUI

struct PhotographerPickerBar: View {
    let model: CameraViewModel

    var body: some View {
        HStack(spacing: 8) {
            ForEach([Photographer.off, .romy, .nick], id: \.self) { photographer in
                let active = model.photographer == photographer
                Button { model.selectPhotographer(photographer) } label: {
                    Text(title(photographer))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(active ? .black : .white)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(active ? Color.filmYellow : .white.opacity(0.1), in: Capsule())
                }
                .accessibilityLabel(title(photographer))
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .disabled(model.phase == .capturing || model.scanning)
    }

    private func title(_ photographer: Photographer) -> String {
        switch photographer {
        case .off: "原片"
        case .romy: "Romy"
        case .nick: "Nick"
        }
    }
}
