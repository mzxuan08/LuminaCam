import SwiftUI

struct CropGuideOverlay: View {
    let crop: CGRect
    let aligned: Bool

    var body: some View {
        GeometryReader { proxy in
            let rect = CGRect(x: crop.minX * proxy.size.width,
                              y: crop.minY * proxy.size.height,
                              width: crop.width * proxy.size.width,
                              height: crop.height * proxy.size.height)
            Path { path in
                path.addRect(CGRect(origin: .zero, size: proxy.size))
                path.addRect(rect)
            }
            .fill(Color.black.opacity(0.28), style: FillStyle(eoFill: true))
            RoundedRectangle(cornerRadius: 3)
                .stroke(aligned ? Color.green : Color.filmYellow, lineWidth: 2)
                .frame(width: max(rect.width, 0), height: max(rect.height, 0))
                .position(x: rect.midX, y: rect.midY)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct ARAlignmentOverlay: View {
    let model: CameraViewModel

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let offset = model.alignmentOffset
            let aligned = model.aligned
            ZStack {
                Circle()
                    .stroke(aligned ? Color.green : Color.white.opacity(0.92), lineWidth: 2.4)
                    .frame(width: 78, height: 78)
                Circle()
                    .stroke(aligned ? Color.green : Color.filmYellow, lineWidth: 2.4)
                    .frame(width: 54, height: 54)
                    .offset(x: offset.x, y: offset.y)
                level
                    .offset(y: size.height * 0.28)
                Text(aligned ? "已对齐" : alignmentValue)
                    .font(.caption.bold())
                    .foregroundStyle(aligned ? Color.green : .white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.62), in: Capsule())
                    .offset(y: 62)
            }
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)
            .onAppear { model.updateFinderSize(size) }
            .onChange(of: size) { _, next in model.updateFinderSize(next) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.aligned ? "构图已对齐" : "对齐构图圆环")
        .accessibilityValue(alignmentValue)
    }

    private var alignmentValue: String {
        let yaw = model.alignmentYaw
        let pitch = model.alignmentPitch
        if model.aligned { return "已对齐" }
        let horizontal = yaw >= 0 ? "向右 \(fmt(yaw))°" : "向左 \(fmt(-yaw))°"
        let vertical = pitch >= 0 ? "向上 \(fmt(pitch))°" : "向下 \(fmt(-pitch))°"
        return "\(horizontal)，\(vertical)"
    }

    private var level: some View {
        Capsule()
            .fill(abs(model.alignmentRoll) < 1.5 ? Color.green : Color.white.opacity(0.85))
            .frame(width: 72, height: 3)
            .rotationEffect(.degrees(model.alignmentRoll))
            .accessibilityHidden(true)
    }

    private func fmt(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }
}

#if targetEnvironment(simulator)
struct MockMotionHUD: View {
    @Bindable var model: CameraViewModel
    @Binding var expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ForEach(MockScene.allCases, id: \.self) { scene in
                    let active = model.settings.mockScene == scene
                    Button(scene.title) { model.applyMockScene(scene) }
                        .font(.caption.bold())
                        .foregroundStyle(active ? .black : .white)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(active ? Color.filmYellow : .white.opacity(0.12), in: Capsule())
                        .accessibilityLabel("模拟\(scene.title)样张")
                        .accessibilityAddTraits(active ? .isSelected : [])
                }
                Spacer()
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    Label(expanded ? "收起姿态调试" : "姿态调试", systemImage: "gyroscope")
                        .font(.caption.bold())
                }
            }
            if expanded {
                labeledSlider("偏航", value: yawBinding, range: -40...40)
                labeledSlider("俯仰", value: pitchBinding, range: -40...40)
                Button("模拟对齐") { model.simulateAlign() }
                    .font(.caption.bold())
                    .disabled(model.suggestion == nil)
                    .accessibilityLabel("模拟对齐")
            }
        }
        .padding(10)
        .background(.black.opacity(0.72), in: .rect(cornerRadius: 14))
        .foregroundStyle(.white)
    }

    private var yawBinding: Binding<Double> {
        Binding(get: { model.mockYaw }, set: { model.setMockAttitude(yaw: $0, pitch: model.mockPitch) })
    }

    private var pitchBinding: Binding<Double> {
        Binding(get: { model.mockPitch }, set: { model.setMockAttitude(yaw: model.mockYaw, pitch: $0) })
    }

    private func labeledSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(title) \(value.wrappedValue.formatted(.number.precision(.fractionLength(1))))°")
                .font(.caption2.monospacedDigit())
            Slider(value: value, in: range)
                .tint(Color.filmYellow)
        }
    }
}
#endif
