import Photos
import SwiftUI

struct PhotoReviewSheet: View {
    let original: UIImage
    let processed: UIImage
    var look: String = ""
    var onRetake: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var split = 0.5
    @State private var saving = false
    @State private var saved = false
    @State private var saveError: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                GeometryReader { proxy in
                    let fitted = fittedSize(in: proxy.size)
                    ZStack(alignment: .leading) {
                        Image(uiImage: processed).resizable().scaledToFit()
                        Image(uiImage: original).resizable().scaledToFit()
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: fitted.width * split)
                            }
                        Rectangle()
                            .fill(.white)
                            .frame(width: 2, height: fitted.height)
                            .offset(x: fitted.width * split - 1)
                    }
                    .frame(width: fitted.width, height: fitted.height)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0).onChanged { value in
                            let originX = (proxy.size.width - fitted.width) / 2
                            split = min(1, max(0, (value.location.x - originX) / max(fitted.width, 1)))
                        }
                    )
                    .accessibilityLabel("前后对比")
                    .accessibilityValue("原片显示 \(Int(split * 100))%")
                }
                if !look.isEmpty {
                    Text(look)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.filmYellow)
                }
                Text("左右拖动对比原片与成片")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button {
                    Task { await save() }
                } label: {
                    Text(saved ? "已保存到相册" : "保存到相册")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .disabled(saving || saved)
                .padding(.horizontal, 20)
                Button("再拍一张") {
                    onRetake()
                    dismiss()
                }
                .font(.headline)
                .accessibilityLabel("再拍一张")
            }
            .padding(.bottom, 16)
            .background(Color.graphite.ignoresSafeArea())
            .navigationTitle("拍摄结果")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    let image = Image(uiImage: processed)
                    ShareLink(item: image, preview: SharePreview("LuminaCam", image: image))
                }
            }
            .alert("无法保存", isPresented: Binding(get: { saveError != nil },
                                              set: { if !$0 { saveError = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(saveError ?? "") }
        }
    }

    private func fittedSize(in bounds: CGSize) -> CGSize {
        let image = processed.size
        guard image.width > 0, image.height > 0, bounds.width > 0, bounds.height > 0 else { return bounds }
        let scale = min(bounds.width / image.width, bounds.height / image.height)
        return CGSize(width: image.width * scale, height: image.height * scale)
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            saveError = "请在系统设置中允许 LuminaCam 添加照片。"
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: processed)
            }
            saved = true
        } catch {
            saveError = "保存失败，请稍后重试。"
        }
    }
}
