#if UNSEEN_SELFTEST
import AVFoundation
import CoreMedia
import CoreVideo
import ScreenCaptureKit

@MainActor
enum RecordingFrameSelfTest {
    static func run(_ check: (String, Bool) -> Void) async {
        checkSourceRect(check)
        var pixels: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, nil, &pixels) == kCVReturnSuccess,
              let pixels else {
            check("recording: allocate synthetic screen pixels", false)
            return
        }
        CVPixelBufferLockBaseAddress(pixels, [])
        if let base = CVPixelBufferGetBaseAddress(pixels) {
            memset(base, 0x66, CVPixelBufferGetBytesPerRow(pixels) * CVPixelBufferGetHeight(pixels))
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        do {
            let timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
            let format = try CMVideoFormatDescription(imageBuffer: pixels)
            let image = try CMSampleBuffer(imageBuffer: pixels, formatDescription: format, sampleTiming: timing)
            let statusKey = CMSampleBuffer.PerSampleAttachmentsDictionary.Key(rawValue: SCStreamFrameInfo.status.rawValue as CFString)
            check("recording: an image without status metadata remains usable", ScreenRecorder.isUsableScreenFrame(image))
            for status: SCFrameStatus in [.started, .complete, .idle, .blank, .suspended, .stopped] {
                image.sampleAttachments[0][statusKey] = status.rawValue
                let shouldWrite = status == .started || status == .complete
                check("recording: screen image with frame status \(status.rawValue) is handled",
                      ScreenRecorder.isUsableScreenFrame(image) == shouldWrite)
            }
            let marker = try CMSampleBuffer(dataBuffer: nil, formatDescription: nil, numSamples: 1,
                                            sampleTimings: [timing], sampleSizes: [0])
            for status: SCFrameStatus in [.started, .complete] {
                marker.sampleAttachments[0][statusKey] = status.rawValue
                check("recording: a marker without pixels (status \(status.rawValue)) cannot seed a static recording",
                      !ScreenRecorder.isUsableScreenFrame(marker))
            }
            // A resume can place a sample 1/600 s after the previous image, surrounded
            // by half-second static updates. The longer case also crosses two fragments.
            let short: [Int64] = [0, 300, 301, 375]
            let long: [Int64] = Array(stride(from: 0, through: 1_800, by: 300))
                + [1_801] + Array(stride(from: 2_100, through: 8_100, by: 300)) + [8_175]
            for container in RecordingFormat.allCases {
                for (length, ticks) in [("short", short), ("fragmented", long)] {
                    let label = "recording: \(length) static \(container.rawValue) preserves all frame timestamps and duration"
                    do { check(label, try await roundTrips(pixels, format: format, ticks: ticks, container: container)) }
                    catch { check("\(label) (\(error))", false) }
                }
            }
        } catch {
            check("recording: build synthetic screen samples (\(error))", false)
        }
    }

    private static func checkSourceRect(_ check: (String, Bool) -> Void) {
        let screen = CGRect(x: -800, y: 100, width: 800, height: 600)
        for (name, region) in [
            ("one Retina pixel", CGRect(x: -500, y: 200, width: 200, height: 0.5)),
            ("an unbounded region", CGRect.infinite),
            ("outside the screen", CGRect(x: 100, y: 200, width: 100, height: 100)),
            ("one point after clipping", CGRect(x: -1, y: 200, width: 100, height: 100))
        ] {
            let label = "recording: reject \(name) before starting a full-screen stream"
            do {
                _ = try ScreenRecorder.recordingSourceRect(region: region, screenFrame: screen)
                check(label, false)
            } catch {
                check(label, error as? RecordingError == .invalidRegion)
            }
        }
        do {
            let full = try ScreenRecorder.recordingSourceRect(region: nil, screenFrame: screen)
            check("recording: an omitted region still records the full screen", full == nil)
            let region = CGRect(x: -2, y: 680, width: 200, height: 40)
            let crop = try ScreenRecorder.recordingSourceRect(region: region, screenFrame: screen)
            check("recording: a two-point strip stays cropped", crop == CGRect(x: 798, y: 0, width: 2, height: 20))
        } catch {
            check("recording: accept valid recording geometry (\(error))", false)
        }
    }

    private static func roundTrips(
        _ pixels: CVPixelBuffer, format: CMVideoFormatDescription, ticks: [Int64], container: RecordingFormat
    ) async throws -> Bool {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension(container.fileExtension)
        defer { try? FileManager.default.removeItem(at: url) }
        let size = CGSize(width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels))
        let settings = ScreenRecorder.videoSettings(pixelSize: size, configuration: RecordingConfiguration(format: container))
        let writer = try AVAssetWriter(outputURL: url, fileType: container.avFileType)
        RecordingRecovery.prepareWriter(writer)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        for tick in ticks {
            let time = CMTime(value: tick, timescale: 600)
            let timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
            let sample = try CMSampleBuffer(imageBuffer: pixels, formatDescription: format, sampleTiming: timing)
            let deadline = ContinuousClock.now + .seconds(3)
            while !input.isReadyForMoreMediaData, writer.status == .writing, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(2))
            }
            guard input.isReadyForMoreMediaData, input.append(sample) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }

        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return false }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        var decoded: [Int64] = []
        while let sample = output.copyNextSampleBuffer() {
            guard sample.imageBuffer != nil else { return false }
            decoded.append(sample.presentationTimeStamp.convertScale(600, method: .roundHalfAwayFromZero).value)
        }
        guard reader.status == .completed else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        let duration = try await asset.load(.duration)
        let expectedEnd = ticks[ticks.count - 1] * 2 - ticks[ticks.count - 2]
        return decoded == ticks && abs(duration.seconds - Double(expectedEnd) / 600) < 0.004
    }
}
#endif
