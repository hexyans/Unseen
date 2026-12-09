import CoreMedia
import Foundation

struct RecordingAudioLevels: Equatable {
    /// `nil` means this input is off or unavailable. Zero means no audible signal.
    var system: Float?
    var microphone: Float?
}

struct RecordingAudioMeter {
    private var level: Float = 0
    private var updatedAt: TimeInterval = 0

    mutating func observe(peak: Float, at time: TimeInterval) {
        level = max(value(at: time), Self.scale(peak))
        updatedAt = time
    }

    func value(at time: TimeInterval) -> Float {
        max(0, level - Float(max(0, time - updatedAt)) * 3)
    }

    static func scale(_ amplitude: Float) -> Float {
        guard amplitude.isFinite, amplitude > 0 else { return 0 }
        return min(1, max(0, 1 + 20 * log10(amplitude) / 54))
    }

    /// ScreenCaptureKit supplies PCM, either interleaved or with a buffer per channel.
    static func peak(in sample: CMSampleBuffer) -> Float {
        guard let format = sample.formatDescription,
              let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              description.mFormatID == kAudioFormatLinearPCM,
              description.mFormatFlags & kAudioFormatFlagIsBigEndian == 0 else { return 0 }

        return (try? sample.withAudioBufferList { buffers, _ in
            var peak: Float = 0
            for buffer in buffers {
                guard let data = buffer.mData else { continue }
                let bytes = UnsafeRawBufferPointer(start: data, count: Int(buffer.mDataByteSize))
                if description.mFormatFlags & kAudioFormatFlagIsFloat != 0 {
                    switch description.mBitsPerChannel {
                    case 32: peak = max(peak, maximum(in: bytes, as: Float.self) { abs($0) })
                    case 64: peak = max(peak, maximum(in: bytes, as: Double.self) { Float(abs($0)) })
                    default: break
                    }
                } else if description.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0 {
                    switch description.mBitsPerChannel {
                    case 16: peak = max(peak, maximum(in: bytes, as: Int16.self) { abs(Float($0)) / 32_768 })
                    case 32: peak = max(peak, maximum(in: bytes, as: Int32.self) { abs(Float($0)) / 2_147_483_648 })
                    default: break
                    }
                }
            }
            return peak
        }) ?? 0
    }

    private static func maximum<T>(
        in bytes: UnsafeRawBufferPointer, as type: T.Type, amplitude: (T) -> Float
    ) -> Float {
        let width = MemoryLayout<T>.stride
        var peak: Float = 0
        for offset in stride(from: 0, to: bytes.count - (width - 1), by: width) {
            let sample = amplitude(bytes.loadUnaligned(fromByteOffset: offset, as: type))
            if sample.isFinite { peak = max(peak, sample) }
        }
        return peak
    }
}
