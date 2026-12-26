import SwiftUI

struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var settings: AppSettings
    @Binding var delay: Int
    let preset: FilmPreset
    var onAspect: (FrameAspect) -> Void = { _ in }

    var body: some View {
        NavigationStack {
            Form {
                Section("拍摄") {
                    Toggle("九宫格", isOn: $settings.grid)
                    Picker("定时拍摄", selection: $delay) {
                        Text("关闭").tag(0)
                        Text("3 秒").tag(3)
                        Text("10 秒").tag(10)
                    }
                    Picker("画幅", selection: Binding(
                        get: { settings.aspect },
                        set: { onAspect($0) }
                    )) {
                        ForEach(FrameAspect.allCases, id: \.self) { aspect in
                            Text(aspect.rawValue).tag(aspect)
                        }
                    }
                    LabeledContent("胶片", value: preset.title)
                }

                Section {
                    Toggle("强制离线模拟", isOn: $settings.mock)
                    Toggle("自动采用推荐胶片与摄影师", isOn: $settings.applyRecommendations)
                    Toggle("对齐后自动拍摄", isOn: $settings.autoShutter)
                } header: {
                    Text("AI 构图")
                } footer: {
                    Text("构图后会出现双环对齐引导。打开「对齐后自动拍摄」后，圆环重合并保持约 0.3 秒会自动按下快门。Romy 做人像 CCD 闪灯，Nick 做风光锐化，都在本机完成。")
                }

                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("服务地址").font(.caption).foregroundStyle(.secondary)
                        TextField("https://…/v1", text: $settings.baseURL)
                            .keyboardType(.URL)
                    }
                    SecureField("API Key", text: $settings.apiKey)
                    LabeledContent("模型") {
                        TextField("gemini-helium", text: $settings.model)
                            .multilineTextAlignment(.trailing)
                    }
                } header: {
                    Text("OpenAI 兼容视觉服务")
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if settings.client.isOffline {
                            Label("离线模拟 · 使用固定示例，不上传照片", systemImage: "icloud.slash")
                        } else {
                            Label("在线分析 · 点按「AI 构图」将发送一张压缩取景图，可能产生费用。", systemImage: "icloud")
                        }
                        Text("仅使用可信的 HTTPS 服务，切换服务前请先清除旧密钥。API Key 保存在本机 UserDefaults，未单独加密。留空时自动离线。")
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() }.fontWeight(.semibold) }
        }
        .presentationDragIndicator(.visible)
    }
}
