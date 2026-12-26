import SwiftUI

@MainActor
struct CameraView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = CameraViewModel()
    @State private var settings = false
    @State private var reviewing = false
    @State private var captureReviewArmed = false
    @State private var filters = true
    @State private var focus: CGPoint?
    @GestureState private var pinching = false
    @State private var pinchStart: Double?
    #if targetEnvironment(simulator)
    @State private var poseHUDExpanded = false
    #endif

    var body: some View {
        GeometryReader { proxy in
            let ratio = model.settings.aspect.widthOverHeight
            let compact = proxy.size.height - proxy.size.width / ratio < 245
            let size: CGFloat = compact ? 68 : 80
            #if targetEnvironment(simulator)
            let chrome: CGFloat = (compact ? 322 : 365) + (poseHUDExpanded ? 132 : 0)
            #else
            let chrome: CGFloat = compact ? 242 : 285
            #endif
            let width = max(0, min(proxy.size.width, (proxy.size.height - chrome) * ratio))
            VStack(spacing: 0) {
                toolbar.frame(height: compact ? 48 : 56)
                finder
                    .frame(width: width, height: width / ratio)
                    .clipShape(.rect(cornerRadius: 18))
                #if targetEnvironment(simulator)
                MockMotionHUD(model: model, expanded: $poseHUDExpanded)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                #endif
                Spacer(minLength: 6)
                if filters {
                    VStack(spacing: 8) {
                        PhotographerPickerBar(model: model)
                        FilmStrip(model: model, compact: compact)
                    }
                    .disabled(model.phase == .capturing || model.scanning)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                } else {
                    Text("\(model.photographer == .off ? model.preset.title : model.photographer.rawValue.capitalized) · \(model.preset.title)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.filmYellow)
                        .frame(height: compact ? 52 : 72)
                }
                Spacer(minLength: 6)
                controls(size: size)
                Spacer(minLength: 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .background(Color.graphite.ignoresSafeArea())
        .onAppear {
            captureReviewArmed = true
            resume()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { resume() }
            if phase == .inactive {
                model.cancelCountdown()
                if model.scanning { model.resetComposition() }
            }
            if phase == .background { model.stop() }
        }
        .sheet(isPresented: $settings, onDismiss: resume) {
            SettingsSheet(settings: model.settings, delay: $model.delay, preset: model.preset) { aspect in
                model.applyAspect(aspect)
            }
        }
        .sheet(isPresented: $reviewing, onDismiss: resume) {
            if let photo = model.lastPhoto {
                PhotoReviewSheet(original: model.lastOriginal ?? photo, processed: photo,
                                 look: model.lastLookTitle) {
                    reviewing = false
                }
            }
        }
        .onChange(of: model.lastPhoto) { _, photo in
            // A restored thumbnail is already present before the camera appears.
            // Only a newly captured frame should open the review sheet.
            if captureReviewArmed, photo != nil, scenePhase == .active {
                reviewing = true
                model.stop()
            }
        }
        .alert("LuminaCam", isPresented: Binding(get: { model.message != nil },
                                             set: { if !$0 { model.message = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(model.message ?? "") }
    }

    private func resume() {
        if scenePhase == .active, !reviewing { model.start() }
    }

    private var toolbar: some View {
        HStack(spacing: 7) {
            Button { model.flash.toggle() } label: {
                Image(systemName: model.flash ? "bolt.fill" : "bolt.slash")
                    .foregroundStyle(model.flash ? Color.filmYellow : .white)
                    .frame(width: 44, height: 44)
            }
            .disabled(!model.hasFlash).opacity(model.hasFlash ? 1 : 0.35)
            .accessibilityLabel(model.flash ? "关闭闪光灯" : "开启闪光灯")
            Button {
                model.delay = model.delay == 0 ? 3 : (model.delay == 3 ? 10 : 0)
            } label: {
                Group {
                    if model.delay == 0 { Image(systemName: "timer") }
                    else { Text("\(model.delay)s").font(.headline).foregroundStyle(Color.filmYellow) }
                }
                .frame(width: 44, height: 44)
            }
            .accessibilityLabel("定时拍摄，\(model.delay) 秒")
            Spacer()
            Button { model.settings.grid.toggle() } label: {
                Image(systemName: "grid")
                    .foregroundStyle(model.settings.grid ? Color.filmYellow : .white)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("九宫格")
            Button {
                settings = true
            } label: { Image(systemName: "gearshape").frame(width: 44, height: 44) }
                .accessibilityLabel("设置")
                .disabled(model.scanning)
        }
        .padding(.horizontal, 9)
        .font(.system(size: 21, weight: .medium))
        .disabled(model.phase == .capturing)
        .overlay {
            HStack(spacing: 4) {
                Image(systemName: "camera.aperture").foregroundStyle(Color.filmYellow)
                Text("Lumina").tracking(-1)
            }
            .font(.system(size: 21, weight: .heavy, design: .rounded).italic())
        }
    }

    private var finder: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                LiveFilterRenderer(image: model.preview, preset: model.preset, photographer: model.photographer)
                    .allowsHitTesting(false)
                if let crop = model.finderCrop {
                    CropGuideOverlay(crop: crop, aligned: model.aligned)
                }
                if model.suggestion != nil {
                    ARAlignmentOverlay(model: model)
                }
                if model.settings.grid {
                    Canvas { context, size in
                        var path = Path()
                        for index in 1...2 {
                            let x = size.width * CGFloat(index) / 3
                            let y = size.height * CGFloat(index) / 3
                            path.move(to: CGPoint(x: x, y: 0))
                            path.addLine(to: CGPoint(x: x, y: size.height))
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: size.width, y: y))
                        }
                        context.stroke(path, with: .color(.white.opacity(0.45)), lineWidth: 0.6)
                    }
                }
                if let focus {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.filmYellow, lineWidth: 1.5)
                        .frame(width: 64, height: 64).position(focus)
                        .task(id: focus) {
                            try? await Task.sleep(for: .seconds(1.2))
                            if !Task.isCancelled { withAnimation { self.focus = nil } }
                        }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                guard model.phase == .ready else { return }
                model.focus(at: CGPoint(x: location.x / proxy.size.width, y: location.y / proxy.size.height))
                focus = location
            }
            .simultaneousGesture(
                MagnifyGesture()
                    .updating($pinching) { _, state, _ in state = true }
                    .onChanged { value in
                        guard model.phase == .ready || model.phase == .zooming else { return }
                        let start = pinchStart ?? model.zoom
                        pinchStart = start
                        focus = nil
                        model.selectZoom(start * value.magnification)
                    }
            )
            .onChange(of: pinching) { _, active in
                if !active { pinchStart = nil }
            }
            .overlay {
                if let failure = model.failure {
                    ContentUnavailableView {
                        Label("相机不可用", systemImage: "camera")
                    } description: {
                        Text(failure)
                    } actions: {
                        Button("打开系统设置") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        Button("重试") { model.start() }
                    }
                } else if model.countdown > 0 {
                    Text("\(model.countdown)").font(.system(size: 86, weight: .bold)).shadow(radius: 4)
                } else if model.phase == .capturing {
                    Color.white.opacity(0.3)
                } else if model.preview == nil {
                    ProgressView().tint(.white)
                } else {
                    CompositionOverlay(model: model)
                }
            }
            .overlay(alignment: .bottom) {
                if !model.stops.isEmpty, model.failure == nil {
                    VStack(spacing: 8) {
                        if pinching || !model.stops.contains(model.zoom) {
                            Text(model.zoom.formatted(.number.precision(.fractionLength(1...2))) + "×")
                                .font(.subheadline.monospacedDigit().bold())
                                .foregroundStyle(Color.filmYellow)
                                .padding(.horizontal, 12).padding(.vertical, 5)
                                .background(.black.opacity(0.6), in: Capsule())
                                .allowsHitTesting(false)
                        }
                        zoomBar
                    }
                    .padding(.bottom, 17)
                }
            }
        }
    }

    private var zoomBar: some View {
        HStack(spacing: 3) {
            ForEach(model.stops, id: \.self) { stop in
                let selected = model.zoom == stop
                let label = stop.formatted(.number.precision(.fractionLength(0...1)))
                Button { model.selectZoom(stop) } label: {
                    Text(label + (selected ? "×" : ""))
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(selected ? .black : .white)
                        .frame(width: 42, height: 42)
                        .background(selected ? Color.filmYellow : .clear, in: Circle())
                        .contentShape(Circle())
                }
                .accessibilityLabel("\(label) 倍，\(model.isLensStop(stop) ? "镜头焦段" : "数码变焦")")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(.black.opacity(0.56), in: Capsule())
        .disabled(model.phase != .ready && model.phase != .zooming)
        .sensoryFeedback(.selection, trigger: model.zoom) { _, new in model.stops.contains(new) }
    }

    private func controls(size: CGFloat) -> some View {
        HStack {
            Button {
                reviewing = true
                model.stop()
            } label: {
                Group {
                    if let photo = model.lastPhoto {
                        Image(uiImage: photo).resizable().scaledToFill()
                    } else {
                        Image(systemName: "photo").font(.title2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 50, height: 50)
                .background(.white.opacity(0.09))
                .clipShape(.rect(cornerRadius: 13))
            }
            .accessibilityLabel("最近拍摄")
            .disabled(model.lastPhoto == nil || model.phase == .capturing || model.scanning)
            Spacer()
            Button { model.shoot() } label: {
                Circle().fill(.white).padding(6)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 3))
                    .overlay {
                        if model.countdown > 0 { Image(systemName: "xmark").foregroundStyle(.black) }
                    }
                    .frame(width: size, height: size)
            }
            .accessibilityLabel(model.countdown > 0 ? "取消定时" : "拍摄")
            .disabled(model.phase != .ready && model.countdown == 0)
            Spacer()
            Button { withAnimation(.snappy) { filters.toggle() } } label: {
                Image(systemName: "camera.filters").font(.system(size: 26))
                    .foregroundStyle(filters ? Color.filmYellow : .white)
                    .frame(width: 50, height: 50)
                    .background(.white.opacity(0.09), in: Circle())
            }
            .accessibilityLabel(filters ? "收起滤镜" : "展开滤镜")
        }
        .padding(.horizontal, 36)
    }

}
