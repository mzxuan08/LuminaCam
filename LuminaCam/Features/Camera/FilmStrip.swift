import SwiftUI

struct FilmStrip: View {
    @Binding var selected: FilmPreset
    let compact: Bool
    @State private var samples: [FilmPreset: UIImage] = [:]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(FilmPreset.allCases, id: \.self) { preset in
                let active = selected == preset
                Button { selected = preset } label: {
                    VStack(spacing: 5) {
                        Color(white: 0.16)
                            .frame(height: compact ? 33 : 48)
                            .overlay {
                                if let image = samples[preset] {
                                    Image(uiImage: image).resizable().scaledToFill()
                                }
                            }
                            .clipShape(.rect(cornerRadius: 9))
                            .padding(3)
                            .overlay {
                                if active {
                                    RoundedRectangle(cornerRadius: 12).strokeBorder(Color.filmYellow, lineWidth: 2)
                                }
                            }
                        Text(preset.title)
                            .font(.system(size: 13, weight: .semibold))
                            .minimumScaleFactor(0.7).lineLimit(1)
                            .foregroundStyle(active ? Color.filmYellow : .white.opacity(0.78))
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(.horizontal, 16)
        .sensoryFeedback(.selection, trigger: selected)
        .task {
            guard samples.isEmpty, let url = Bundle.main.url(forResource: "Sample", withExtension: "jpg") else { return }
            samples = await Task.detached {
                guard let scene = CIImage(contentsOf: url) else { return [FilmPreset: UIImage]() }
                let scale = 240 / scene.extent.width
                let small = scene.transformed(by: .init(scaleX: scale, y: scale))
                return FilmPreset.allCases.reduce(into: [:]) { result, preset in
                    result[preset] = LUTLoader.render(small, preset: preset)
                }
            }.value
        }
    }
}
