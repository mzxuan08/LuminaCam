import SwiftUI

struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var settings: AppSettings
    @Binding var delay: Int
    let preset: FilmPreset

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
                    LabeledContent("画幅", value: "3:4")
                    LabeledContent("胶片", value: preset.title)
                }

                Section {
                    Toggle("强制离线模拟", isOn: $settings.mock)
                    Toggle("自动采用推荐胶片与摄影师", isOn: $settings.applyRecommendations)
                    Toggle("对齐后自动拍摄", isOn: $settings.autoShutter)
                } header: {
                    Text("AI 构图")
                } footer: {
                    Text("当前版本可自动变焦、切换胶片并记录摄影师选择。自动拍摄和摄影师精修将在对齐引导与精修功能接入后生效。")
                }

                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("服务地址").font(.caption).foregroundStyle(.secondary)
                        TextField("https://…/v1", text: $settings.baseURL)
                            .keyboardType(.URL)
                    }
                    SecureField("API Key", text: $settings.apiKey)
                    LabeledContent("模型") {
                        TextField("gemini-2.5-flash", text: $settings.model)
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
