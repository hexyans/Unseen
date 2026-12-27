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

struct MissingPrivacyPreview: LocalizedError {
    var errorDescription: String? { "无法取得当前选区的打码预览画面，请重新截图。" }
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
            let shot = try await Self.pixels(snapshot: snapshot, annotations: annotations) {
                try await surface.pixelsForRegionDelivery(rect, snapshot: snapshot)
            }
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

    /// The screen may have changed since the mask was reviewed. Both final
    /// delivery and copy-and-keep must bypass live window and area reads.
    static func pixels(
        snapshot: CapturedScreenshot?, annotations: [Annotation],
        recover: () async throws -> CapturedScreenshot
    ) async throws -> CapturedScreenshot {
        guard annotations.contains(where: \.isPrivacyMask) else { return try await recover() }
        guard let snapshot else { throw MissingPrivacyPreview() }
        return snapshot
    }

    static func render(_ shot: CapturedScreenshot, annotations: [Annotation]) throws -> CapturedScreenshot {
        guard let flattened = shot.flattened(annotations: annotations) else { throw AnnotationRenderError() }
        return flattened
    }
}
