import SwiftUI

struct FilmStrip: View {
    let model: CameraViewModel
    let compact: Bool
    @State private var samples: [FilmPreset: UIImage] = [:]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(FilmPreset.allCases, id: \.self) { preset in
                let active = model.preset == preset
                Button { model.selectPreset(preset) } label: {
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
        .sensoryFeedback(.selection, trigger: model.preset)
        .task {
            // At most one render in flight. The simulator reuses its image
            // between zoom changes; don't regrade the same frame every tick.
            weak var previous: CIImage?
            var previousPhotographer: Photographer?
            while !Task.isCancelled {
                if let frame = model.preview {
                    if previous !== frame || previousPhotographer != model.photographer {
                        let photographer = model.photographer
                        let next = await LUTLoader.thumbnails(frame, photographer: photographer)
                        guard !Task.isCancelled else { return }
                        previous = frame
                        previousPhotographer = photographer
                        samples = next
                    }
                } else if !samples.isEmpty {
                    previous = nil
                    previousPhotographer = nil
                    samples = [:]
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }
}
