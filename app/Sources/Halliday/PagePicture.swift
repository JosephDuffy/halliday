import AppKit
import Metal
import QuartzCore

// One of Halliday's own windows drawn from its own layers, with no screen capture
// (docs/COMFORT.md F17, C8).
//
// Why: a window shown in VR was captured from the screen, and any capture puts macOS's recording
// indicator on every display, the headset's too. With it there the headset's picture goes
// through the window server, and with a window for it to keep as well every frame reaches the
// panel one to two refreshes later, unevenly: the page, the dock and everything else lagged and
// stuttered as the head moved (the orientation 32 to 36 ms old when seen, 19 with nothing
// captured). Another program's window can only be had by capturing it. Halliday's own need not
// be: a web view's page is a tree of layers in Halliday's own process, the tiles holding their
// pictures, and Core Animation can draw a tree of layers into a Metal texture (`CARenderer`).
//
// How: the window's content view's layer is the renderer's layer, where it is (it stays in its
// window, which stays on the virtual display for the mouse and the keyboard). Its sublayers are
// scaled to the texture's pixels and turned upright by the layer's `sublayerTransform` (the
// renderer draws a point a pixel, with rows the other way up than a texture's); nobody sees that
// window, and the transform is taken off when the window is to be captured after all (an
// immersive page: `setActive`). The renderer says what changed since it last drew
// (`updateBounds`): nothing is drawn, and no mipmaps made, for a page that stands still.
@MainActor
final class PagePicture {
    /// `--capture-pages`: Halliday's own windows captured from the screen, as before.
    static let enabled = !CommandLine.arguments.contains("--capture-pages")

    private let view: NSView
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private var renderer: CARenderer?
    private(set) var texture: MTLTexture?
    private var active = false
    private var drawnOnce = false
    private var handedOver = 0.0
    /// Pictures drawn since `takeCount` (the `[stat]` line).
    private var count = 0

    init(view: NSView, device: MTLDevice, queue: MTLCommandQueue) {
        self.view = view
        self.device = device
        self.queue = queue
    }

    /// Off: the window is as AppKit has it (to be captured). On: drawn from here.
    func setActive(_ on: Bool) {
        guard on != active else { return }
        active = on
        if !on {
            renderer?.layer = nil
            renderer = nil
            view.layer?.sublayerTransform = CATransform3DIdentity
            drawnOnce = false
        }
    }

    func takeCount() -> Int { defer { count = 0 }; return count }

    /// Draws the window's layers if they changed. The texture to show (nil until the first
    /// picture), and whether it was drawn into just now: its mipmaps are then made in `blit`.
    func update(blit: () -> MTLBlitCommandEncoder?) -> MTLTexture? {
        guard active, let layer = view.layer else { return nil }
        let scale: CGFloat = 2
        let w = Int(layer.bounds.width * scale), h = Int(layer.bounds.height * scale)
        guard w > 0, h > 0 else { return nil }
        if texture?.width != w || texture?.height != h || renderer == nil {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: true)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            guard let made = device.makeTexture(descriptor: d) else { return nil }
            // On the frames' own queue: what the renderer draws is then done before the frame
            // that reads it.
            let renderer = CARenderer(mtlTexture: made, options: [kCARendererMetalCommandQueue: queue])
            renderer.layer = layer
            renderer.bounds = CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h))
            // A point (x, y) of the layer at pixel (2x, 2 × height − 2y). The transform is about
            // the layer's anchor point (its corner, for a view's layer).
            let ax = layer.bounds.width * layer.anchorPoint.x, ay = layer.bounds.height * layer.anchorPoint.y
            layer.sublayerTransform = CATransform3DConcat(
                CATransform3DMakeScale(scale, -scale, 1),
                CATransform3DMakeTranslation((scale - 1) * ax, scale * layer.bounds.height - (1 + scale) * ay, 0))
            self.renderer = renderer
            let old = texture
            texture = made
            drawnOnce = false
            handedOver = CACurrentMediaTime()
            // The picture before stays until the new one is drawn.
            return old
        }
        // A renderer draws nothing of a layer it was given in the same turn (measured: an
        // empty picture; a moment later, the page).
        guard let renderer, let texture, CACurrentMediaTime() - handedOver > 0.1 else { return drawnOnce ? self.texture : nil }
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        if !drawnOnce { renderer.addUpdate(renderer.bounds) }
        let changed = renderer.updateBounds()
        if !changed.isEmpty {
            renderer.render()
            count += 1
        }
        renderer.endFrame()
        if !changed.isEmpty {
            drawnOnce = true
            blit()?.generateMipmaps(for: texture)
        }
        return drawnOnce ? texture : nil
    }
}
