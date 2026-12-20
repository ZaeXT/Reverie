import CoreAudio
import CoreMedia
import Foundation

struct DecodedPCM {
    let samples: [Float]
    let sampleRate: Double
    let channels: Int
    let bitsPerChannel: Int
    let formatFlags: UInt32
    let nonInterleaved: Bool
}

enum AudioDecodeError: LocalizedError {
    case missingFormatDescription
    case missingStreamDescription
    case invalidFormat(String)
    case emptySample
    case bufferListFailed(OSStatus)
    case unsupportedFormat(bits: UInt32, flags: UInt32)

    var errorDescription: String? {
        switch self {
        case .missingFormatDescription: return "Audio sample buffer has no format description"
        case .missingStreamDescription: return "Audio format description has no stream description"
        case .invalidFormat(let reason): return "Invalid PCM format: \(reason)"
        case .emptySample: return "Audio sample buffer has zero samples"
        case .bufferListFailed(let status): return "CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer failed (\(status))"
        case .unsupportedFormat(let bits, let flags):
            return "Unsupported audio PCM format bits=\(bits) flags=\(flags)"
        }
    }
}

/// Converts a ScreenCaptureKit audio CMSampleBuffer (LPCM) into mono Float32
/// samples. ScreenCaptureKit normally delivers non-interleaved Float32 stereo
/// when channelCount=2; interleaved Float32 and 16-bit signed PCM are also
/// handled defensively. No resampling is performed.
enum AudioSampleDecoder {
    static func decode(_ sampleBuffer: CMSampleBuffer) -> Result<DecodedPCM, AudioDecodeError> {
        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer) else {
            return .failure(.missingFormatDescription)
        }
        guard let asbdPointer = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription) else {
            return .failure(.missingStreamDescription)
        }
        let asbd = asbdPointer.pointee
        let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
        let channels = Int(asbd.mChannelsPerFrame)
        guard frameCount > 0 else { return .failure(.emptySample) }
        guard asbd.mSampleRate > 0, channels > 0 else {
            return .failure(.invalidFormat("sampleRate=\(asbd.mSampleRate) channels=\(channels)"))
        }

        let flags = asbd.mFormatFlags
        let isFloat = (flags & kAudioFormatFlagIsFloat) != 0
        let isSignedInteger = (flags & kAudioFormatFlagIsSignedInteger) != 0
        let isNonInterleaved = (flags & kAudioFormatFlagIsNonInterleaved) != 0
        let bits = asbd.mBitsPerChannel
        let supportedFloat = isFloat && (bits == 32 || bits == 64)
        let supportedInt16 = isSignedInteger && bits == 16
        guard supportedFloat || supportedInt16 else {
            return .failure(.unsupportedFormat(bits: bits, flags: flags))
        }

        let bufferCount = isNonInterleaved ? channels : 1
        let audioBufferList = AudioBufferList.allocate(maximumBuffers: max(bufferCount, 1))
        let requiredSize = MemoryLayout<AudioBufferList>.size
            + max(bufferCount - 1, 0) * MemoryLayout<AudioBuffer>.size
        var blockBuffer: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: audioBufferList.unsafeMutablePointer,
            bufferListSize: requiredSize,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else {
            return .failure(.bufferListFailed(status))
        }

        let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList.unsafeMutablePointer)
        guard buffers.count >= bufferCount else {
            return .failure(.invalidFormat("AudioBufferList has \(buffers.count) buffers; expected \(bufferCount)"))
        }

        var mono = [Float](repeating: 0, count: frameCount)
        if isFloat && bits == 32 {
            if isNonInterleaved {
                let usedBuffers = min(channels, buffers.count)
                for channel in 0..<usedBuffers {
                    guard let raw = buffers[channel].mData else { continue }
                    let availableFloats = Int(buffers[channel].mDataByteSize) / MemoryLayout<Float>.size
                    let pointer = raw.assumingMemoryBound(to: Float.self)
                    let count = min(frameCount, availableFloats)
                    for frame in 0..<count { mono[frame] += pointer[frame] }
                }
                let divisor = Float(max(usedBuffers, 1))
                for frame in 0..<frameCount { mono[frame] /= divisor }
            } else {
                guard let raw = buffers[0].mData else { return .failure(.invalidFormat("missing interleaved audio data")) }
                let available = Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.size
                let pointer = raw.assumingMemoryBound(to: Float.self)
                for frame in 0..<frameCount {
                    var sum: Float = 0
                    for channel in 0..<channels {
                        let index = frame * channels + channel
                        if index < available { sum += pointer[index] }
                    }
                    mono[frame] = sum / Float(channels)
                }
            }
        } else if isFloat && bits == 64 {
            if isNonInterleaved {
                let usedBuffers = min(channels, buffers.count)
                for channel in 0..<usedBuffers {
                    guard let raw = buffers[channel].mData else { continue }
                    let available = Int(buffers[channel].mDataByteSize) / MemoryLayout<Double>.size
                    let pointer = raw.assumingMemoryBound(to: Double.self)
                    let count = min(frameCount, available)
                    for frame in 0..<count { mono[frame] += Float(pointer[frame]) }
                }
                let divisor = Float(max(usedBuffers, 1))
                for frame in 0..<frameCount { mono[frame] /= divisor }
            } else {
                guard let raw = buffers[0].mData else { return .failure(.invalidFormat("missing interleaved audio data")) }
                let available = Int(buffers[0].mDataByteSize) / MemoryLayout<Double>.size
                let pointer = raw.assumingMemoryBound(to: Double.self)
                for frame in 0..<frameCount {
                    var sum = 0.0
                    for channel in 0..<channels {
                        let index = frame * channels + channel
                        if index < available { sum += pointer[index] }
                    }
                    mono[frame] = Float(sum / Double(channels))
                }
            }
        } else {
            // 16-bit signed PCM (interleaved or planar).
            if isNonInterleaved {
                let usedBuffers = min(channels, buffers.count)
                for channel in 0..<usedBuffers {
                    guard let raw = buffers[channel].mData else { continue }
                    let available = Int(buffers[channel].mDataByteSize) / MemoryLayout<Int16>.size
                    let pointer = raw.assumingMemoryBound(to: Int16.self)
                    let count = min(frameCount, available)
                    for frame in 0..<count { mono[frame] += Float(pointer[frame]) / 32_768.0 }
                }
                let divisor = Float(max(usedBuffers, 1))
                for frame in 0..<frameCount { mono[frame] /= divisor }
            } else {
                guard let raw = buffers[0].mData else { return .failure(.invalidFormat("missing interleaved audio data")) }
                let available = Int(buffers[0].mDataByteSize) / MemoryLayout<Int16>.size
                let pointer = raw.assumingMemoryBound(to: Int16.self)
                for frame in 0..<frameCount {
                    var sum: Float = 0
                    for channel in 0..<channels {
                        let index = frame * channels + channel
                        if index < available { sum += Float(pointer[index]) / 32_768.0 }
                    }
                    mono[frame] = sum / Float(channels)
                }
            }
        }

        return .success(
            DecodedPCM(
                samples: mono,
                sampleRate: asbd.mSampleRate,
                channels: channels,
                bitsPerChannel: Int(bits),
                formatFlags: flags,
                nonInterleaved: isNonInterleaved
            )
        )
    }
}
