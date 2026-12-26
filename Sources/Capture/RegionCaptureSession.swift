import AppKit

@MainActor
protocol RegionCaptureSurface: AnyObject {
    func pixelsForRegionDelivery(_ rect: CGRect, snapshot: CapturedScreenshot?) async throws -> CapturedScreenshot
    func restoreRegionEditing()
    func close()
}

extension CaptureOverlayController: RegionCaptureSurface {}

struct AnnotationRenderError: LocalizedError {
    var errorDescription: String? { "无法将标注合成到图片。请释放一些内存后重试。" }
}

/// One confirmation of an editable region. Pixel recovery, delivery and modal
/// error reporting can all yield control to a different selection.
@MainActor
struct RegionCaptureSession {
    enum Outcome { case delivered, resumed, abandoned }

    let surface: any RegionCaptureSurface
    let isCurrent: () -> Bool

    func confirm(
        _ rect: CGRect, annotations: [Annotation], snapshot: CapturedScreenshot?,
        deliver: (CapturedScreenshot) async throws -> Void,
        onError: (Error) -> Void
    ) async -> Outcome {
        guard isCurrent() else { return .abandoned }
        do {
            let shot = try await surface.pixelsForRegionDelivery(rect, snapshot: snapshot)
            guard isCurrent() else { return .abandoned }
            let flattened = try Self.render(shot, annotations: annotations)
            try await deliver(flattened)
            guard isCurrent() else { return .abandoned }
            surface.close()
            return .delivered
        } catch {
            guard isCurrent() else { return .abandoned }
            onError(error)
            guard isCurrent() else { return .abandoned }
            surface.restoreRegionEditing()
            return .resumed
        }
    }

    static func render(_ shot: CapturedScreenshot?, annotations: [Annotation]) throws -> CapturedScreenshot {
        guard let shot else { throw CaptureError.shareableContentUnavailable("无法取得选区的像素") }
        guard let flattened = shot.flattened(annotations: annotations) else { throw AnnotationRenderError() }
        return flattened
    }
}
