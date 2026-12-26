import CoreImage
import MetalKit
import SwiftUI

struct LiveFilterRenderer: UIViewRepresentable {
    let image: CIImage?
    let preset: FilmPreset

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
            return view
        }
        let view = UIView()
        view.layer.contentsGravity = .resizeAspectFill
        view.clipsToBounds = true
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.update(view, image: image, preset: preset)
    }

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        let queue: MTLCommandQueue?
        private let context: CIContext
        private var image: CIImage?
        private var preset: FilmPreset = .natural
        private var needsDraw = false
        private var renderingBitmap = false

        override init() {
            queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue()
            if let queue {
                context = CIContext(mtlCommandQueue: queue, options: [.cacheIntermediates: false])
            } else {
                context = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
            }
            super.init()
        }

        func update(_ view: UIView, image: CIImage?, preset: FilmPreset) {
            guard self.image !== image || self.preset != preset else { return }
            self.image = image
            self.preset = preset
            view.isHidden = image == nil
            if let metal = view as? MTKView {
                needsDraw = true
                metal.isPaused = image == nil
            } else if image == nil {
                view.layer.contents = nil
            } else {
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
            let target = CGRect(x: 0, y: 0, width: drawable.texture.width, height: drawable.texture.height)
            let source = image.extent
            let scale = max(target.width / source.width, target.height / source.height)
            let fill = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                         tx: target.midX - source.midX * scale,
                                         ty: target.midY - source.midY * scale)
            let fitted = image.transformed(by: fill).cropped(to: target)
            let frame = LUTLoader.apply(to: fitted, preset: preset)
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
            let preset = self.preset
            DispatchQueue.global(qos: .userInitiated).async { [context, weak self, weak view] in
                let scale = min(1, 1024 / max(image.extent.width, image.extent.height))
                let fitted = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                let frame = LUTLoader.apply(to: fitted, preset: preset)
                let bitmap = context.createCGImage(frame, from: frame.extent, format: .RGBA8,
                                                   colorSpace: LUTLoader.colorSpace, deferred: false)
                DispatchQueue.main.async { [weak self, weak view] in
                    guard let self, let view else { return }
                    self.renderingBitmap = false
                    if self.image != nil, self.preset == preset {
                        view.layer.contents = bitmap
                    }
                    if self.image !== image || self.preset != preset {
                        self.renderBitmap(in: view)
                    }
                }
            }
        }
    }
}
