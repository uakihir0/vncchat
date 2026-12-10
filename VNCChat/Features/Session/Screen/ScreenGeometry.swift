import CoreGraphics

/// Maps between view coordinates and remote framebuffer pixels, with zoom and pan.
struct ScreenGeometry: Equatable {
    var bounds: CGRect = .zero
    var framebufferSize: CGSize = .zero
    /// 1 = aspect fit.
    var zoom: CGFloat = 1
    /// Top-left of the displayed content in view coordinates.
    var origin: CGPoint = .zero

    static let maximumZoom: CGFloat = 6

    /// Aspect-fit rectangle at zoom 1.
    var fittedRect: CGRect {
        guard framebufferSize.width > 0, framebufferSize.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let scale = min(bounds.width / framebufferSize.width, bounds.height / framebufferSize.height)
        let size = CGSize(width: framebufferSize.width * scale, height: framebufferSize.height * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
    }

    var contentRect: CGRect {
        let fitted = fittedRect
        return CGRect(origin: origin, size: CGSize(width: fitted.width * zoom, height: fitted.height * zoom))
    }

    /// View points per framebuffer pixel.
    var pointsPerPixel: CGFloat {
        framebufferSize.width > 0 ? contentRect.width / framebufferSize.width : 1
    }

    mutating func reset() {
        zoom = 1
        origin = fittedRect.origin
    }

    /// Framebuffer pixel under a view point (clamped to the framebuffer).
    func framebufferPoint(for viewPoint: CGPoint) -> CGPoint {
        let rect = contentRect
        guard rect.width > 0, rect.height > 0 else { return .zero }
        let x = (viewPoint.x - rect.minX) / rect.width * framebufferSize.width
        let y = (viewPoint.y - rect.minY) / rect.height * framebufferSize.height
        return CGPoint(x: min(max(x, 0), framebufferSize.width - 1), y: min(max(y, 0), framebufferSize.height - 1))
    }

    func viewPoint(for framebufferPoint: CGPoint) -> CGPoint {
        let rect = contentRect
        guard framebufferSize.width > 0, framebufferSize.height > 0 else { return .zero }
        return CGPoint(x: rect.minX + framebufferPoint.x / framebufferSize.width * rect.width,
                       y: rect.minY + framebufferPoint.y / framebufferSize.height * rect.height)
    }

    /// Zooms by `factor` keeping `anchor` (view point) fixed.
    mutating func zoom(by factor: CGFloat, around anchor: CGPoint) {
        let newZoom = min(max(zoom * factor, 1), Self.maximumZoom)
        let applied = newZoom / zoom
        origin = CGPoint(x: anchor.x - (anchor.x - origin.x) * applied, y: anchor.y - (anchor.y - origin.y) * applied)
        zoom = newZoom
        clamp()
    }

    mutating func pan(by delta: CGPoint) {
        origin.x += delta.x
        origin.y += delta.y
        clamp()
    }

    /// Keeps the content covering the view, or centred when smaller.
    mutating func clamp() {
        let size = contentRect.size
        if size.width <= bounds.width {
            origin.x = bounds.midX - size.width / 2
        } else {
            origin.x = min(max(origin.x, bounds.maxX - size.width), bounds.minX)
        }
        if size.height <= bounds.height {
            origin.y = bounds.midY - size.height / 2
        } else {
            origin.y = min(max(origin.y, bounds.maxY - size.height), bounds.minY)
        }
    }
}
