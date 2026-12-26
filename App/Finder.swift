import SwiftUI
import MetalKit
import CoreImage

final class Finder: NSObject, MTKViewDelegate {
    private let lock = NSLock()
    private var latest: CIImage?
    private var look = Look(Film.stock[0])
    private var seed = 0
    private let queue = Lab.shared.device?.makeCommandQueue()

    func update(_ image: CIImage) {
        lock.lock()
        latest = image
        seed = (seed + 73) % 100000
        lock.unlock()
    }

    func set(_ look: Look) {
        lock.lock()
        self.look = look
        lock.unlock()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        lock.lock()
        let frame = latest
        let settings = look
        let n = seed
        lock.unlock()
        guard let frame, let command = queue?.makeCommandBuffer(),
              let drawable = view.currentDrawable else { return }
        let bounds = CGRect(origin: .zero, size: view.drawableSize)
        let scale = max(bounds.width / frame.extent.width, bounds.height / frame.extent.height)
        let scaled = frame.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let centered = scaled.transformed(by: CGAffineTransform(
            translationX: bounds.midX - scaled.extent.midX, y: bounds.midY - scaled.extent.midY))
        let hot = ProcessInfo.processInfo.thermalState.rawValue >= 2
        let result = Lab.shared.render(centered.cropped(to: bounds), look: settings, seed: n, lite: hot)
        Lab.shared.context.render(result, to: drawable.texture, commandBuffer: command,
                                  bounds: bounds, colorSpace: Lab.space)
        command.present(drawable)
        command.commit()
    }
}

struct Viewfinder: UIViewRepresentable {
    let finder: Finder

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: Lab.shared.device)
        view.delegate = finder
        view.framebufferOnly = false
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 30
        view.isPaused = false
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}
}
