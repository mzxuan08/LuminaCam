import CoreImage
import MetalKit
import SwiftUI

struct LiveFilterRenderer: UIViewRepresentable {
    let image: CIImage?
    let preset: FilmPreset
    var photographer: Photographer = .off

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let renderer = context.coordinator
        if let queue = renderer.queue {
            let view = MTKView(frame: .zero, device: queue.device)
            view.framebufferOnly = false
            (view.layer as? CAMetalLayer)?.colorspace = LUTLoader.colorSpace
            view.preferredFramesPerSecond = 60
            view.isPaused = true
            view.enableSetNeedsDisplay = false
            view.delegate = renderer
            renderer.attach(view)
            return view
        }
        let view = UIView()
        view.layer.contentsGravity = .resizeAspectFill
        view.clipsToBounds = true
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.update(view, image: image, preset: preset, photographer: photographer)
    }

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        let queue: MTLCommandQueue?
        private let context: CIContext
        private var image: CIImage?
        private var preset: FilmPreset = .natural
        private var photographer: Photographer = .off
        private var mask: CIImage?
        private var masking = false
        private var lastMaskAt: TimeInterval = 0
        private var needsDraw = false
        private var renderingBitmap = false
        private weak var metalView: MTKView?
        private weak var bitmapView: UIView?

        override init() {
            queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue()
            if let queue {
                context = CIContext(mtlCommandQueue: queue, options: [.cacheIntermediates: false])
            } else {
                context = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
            }
            super.init()
        }

        func attach(_ view: MTKView) {
            metalView = view
        }

        func update(_ view: UIView, image: CIImage?, preset: FilmPreset, photographer: Photographer) {
            let lookChanged = self.preset != preset || self.photographer != photographer
            guard self.image !== image || lookChanged else { return }
            if photographer != .romy {
                mask = nil
            } else if self.photographer != .romy {
                lastMaskAt = 0
            }
            self.image = image
            self.preset = preset
            self.photographer = photographer
            view.isHidden = image == nil
            if let metal = view as? MTKView {
                needsDraw = true
                metal.isPaused = image == nil
            } else if image == nil {
                bitmapView = nil
                view.layer.contents = nil
            } else {
                bitmapView = view
                renderBitmap(in: view)
            }
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            needsDraw = true
        }

        func draw(in view: MTKView) {
            // Sample the latest camera frame on each display tick; avoid duplicate GPU
            // submissions if the camera runs below 60 fps or the mock frame is static.
            guard needsDraw, let image, !image.extent.isEmpty, let drawable = view.currentDrawable,
                  let buffer = queue?.makeCommandBuffer() else { return }
            refreshMask(from: image)
            let target = CGRect(x: 0, y: 0, width: drawable.texture.width, height: drawable.texture.height)
            let source = image.extent
            let scale = max(target.width / source.width, target.height / source.height)
            let fill = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                         tx: target.midX - source.midX * scale,
                                         ty: target.midY - source.midY * scale)
            let fitted = image.transformed(by: fill).cropped(to: target)
            let frame = graded(fitted)
            let destination = CIRenderDestination(mtlTexture: drawable.texture, commandBuffer: buffer)
            destination.colorSpace = LUTLoader.colorSpace
            destination.isFlipped = true // Metal's first row is at the top of the view.
            guard (try? context.startTask(toRender: frame, to: destination)) != nil else { return }
            buffer.present(drawable)
            buffer.commit()
            needsDraw = false
        }

        // Keep one frame in flight and one latest input. Queuing every camera frame adds
        // unbounded latency, and discarding every superseded result can starve the preview.
        private func renderBitmap(in view: UIView) {
            guard !renderingBitmap, let image, !image.extent.isEmpty else { return }
            renderingBitmap = true
            refreshMask(from: image)
            let preset = self.preset
            let photographer = self.photographer
            let mask = self.mask
            DispatchQueue.global(qos: .userInitiated).async { [context, weak self, weak view] in
                let scale = min(1, 1024 / max(image.extent.width, image.extent.height))
                let fitted = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                let frame: CIImage
                if photographer == .romy, mask == nil {
                    frame = LUTLoader.apply(to: fitted, preset: preset)
                } else {
                    frame = PostProcessPipeline.applyPreview(to: fitted, photographer: photographer,
                                                             preset: preset, mask: photographer == .romy ? mask : nil)
                }
                let bitmap = context.createCGImage(frame, from: frame.extent, format: .RGBA8,
                                                   colorSpace: LUTLoader.colorSpace, deferred: false)
                DispatchQueue.main.async { [weak self, weak view] in
                    guard let self, let view else { return }
                    self.renderingBitmap = false
                    if self.image != nil, self.preset == preset, self.photographer == photographer {
                        view.layer.contents = bitmap
                    }
                    if self.image !== image || self.preset != preset || self.photographer != photographer {
                        self.renderBitmap(in: view)
                    }
                }
            }
        }

        private func graded(_ image: CIImage) -> CIImage {
            // Hold the film look until the first person mask arrives, so Romy
            // does not flash a full-frame CCD lift on the live finder.
            if photographer == .romy, mask == nil {
                return LUTLoader.apply(to: image, preset: preset)
            }
            return PostProcessPipeline.applyPreview(to: image, photographer: photographer,
                                                    preset: preset, mask: photographer == .romy ? mask : nil)
        }

        private func refreshMask(from image: CIImage) {
            guard photographer == .romy, !masking else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastMaskAt >= 0.18 else { return }
            masking = true
            lastMaskAt = now
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let sample = PostProcessPipeline.previewSample(image)
                let mask = sample.map {
                    PostProcessPipeline.personMask(for: $0, bounds: $0.extent, quality: .fast)
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.masking = false
                    guard self.photographer == .romy else { return }
                    if let mask { self.mask = mask }
                    self.needsDraw = true
                    if let bitmap = self.bitmapView {
                        self.renderBitmap(in: bitmap)
                    }
                }
            }
        }
    }
}
