import SwiftUI

struct CompositionOverlay: View {
    let model: CameraViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if model.phase == .analyzing && !reduceMotion {
                ScanLight().allowsHitTesting(false)
            }
            if let suggestion = model.suggestion {
                tip(suggestion)
            } else {
                Button {
                    if model.scanning { model.resetComposition() }
                    else { model.compose(reduceMotion: reduceMotion) }
                } label: {
                    HStack(spacing: 6) {
                        if model.scanning {
                            ProgressView().controlSize(.small).tint(.white)
                            Text(model.phase == .analyzing ? "分析中" : "调整焦距")
                            Image(systemName: "xmark.circle.fill")
                        } else {
                            Image(systemName: "sparkles").foregroundStyle(Color.filmYellow)
                            Text("AI 构图")
                            if model.settings.client.isOffline {
                                Text("离线").font(.caption2.bold()).foregroundStyle(Color.filmYellow)
                            }
                        }
                    }
                    .font(.subheadline.bold())
                    .padding(.horizontal, 15).frame(minHeight: 44)
                    .background(.black.opacity(0.62), in: Capsule())
                }
                .accessibilityLabel(model.scanning ? "取消构图" : "AI 构图")
                .accessibilityValue(model.settings.client.isOffline ? "离线模拟" : "在线分析")
                .disabled(!model.scanning && model.phase != .ready)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, 14).padding(.top, 14)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.phase)
    }

    private func tip(_ suggestion: CameraViewModel.Suggestion) -> some View {
        let result = suggestion.composition
        let photographer = result.photographer.rawValue.capitalized
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                    if suggestion.offline { Text("模拟") }
                    Text(result.scene == "landscape" ? "风光" : result.scene)
                    Text("·")
                    if !suggestion.applied { Text("推荐") }
                    if result.photographer != .off { Text(photographer) }
                    Text(result.lut.title)
                }
                .lineLimit(1).minimumScaleFactor(0.75)
                .font(.caption.bold()).foregroundStyle(Color.filmYellow)
                Text(result.tip)
                    .font(.subheadline.weight(.medium)).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 15)
            Button { model.resetComposition() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel("取消构图并恢复焦距")
            .disabled(model.phase != .ready)
        }
        .padding(.vertical, 9)
        .background(.black.opacity(0.68), in: .rect(cornerRadius: 20))
    }
}

private struct ScanLight: View {
    @State private var scanning = false

    var body: some View {
        GeometryReader { proxy in
            LinearGradient(colors: [.clear, .filmYellow.opacity(0.28), .filmYellow.opacity(0.9)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 64)
                .offset(y: scanning ? proxy.size.height : -64)
                .onAppear {
                    withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: false)) {
                        scanning = true
                    }
                }
        }
        .clipped()
    }
}
