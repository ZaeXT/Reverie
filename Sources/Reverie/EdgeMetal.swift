import Foundation
import Metal

struct EdgeMetalPipelines {
    let vertexFunction: MTLFunction
    let featureExtract: MTLRenderPipelineState
    let bloomDownsample: MTLRenderPipelineState
    let bloomBlur: MTLRenderPipelineState
    let overlayComposite: MTLRenderPipelineState
    let postComposite: MTLRenderPipelineState
    let motionLuma: MTLRenderPipelineState
    let motionMask: MTLRenderPipelineState
    let luminancePrefilter: MTLRenderPipelineState
    let debugView: MTLRenderPipelineState
}

enum MetalEdgeFactory {
    static func loadLibrary(device: MTLDevice) throws -> MTLLibrary {
        guard let shaderURL = Bundle.main.url(forResource: "Shaders", withExtension: "metal") else {
            throw RendererError.missingShaderLibrary("Shaders.metal is missing from the app bundle")
        }
        do {
            let source = try String(contentsOf: shaderURL, encoding: .utf8)
            return try device.makeLibrary(source: source, options: nil)
        } catch {
            throw RendererError.missingShaderLibrary(error.localizedDescription)
        }
    }

    static func makeEdgePipelines(
        device: MTLDevice,
        library: MTLLibrary,
        outputPixelFormat: MTLPixelFormat = .bgra8Unorm
    ) throws -> EdgeMetalPipelines {
        guard let vertexFunction = library.makeFunction(name: "pulseEdgeFullscreenVertex") else {
            throw RendererError.missingFunction("pulseEdgeFullscreenVertex")
        }
        func makePipeline(
            label: String,
            fragmentName: String,
            pixelFormat: MTLPixelFormat
        ) throws -> MTLRenderPipelineState {
            guard let fragment = library.makeFunction(name: fragmentName) else {
                throw RendererError.missingFunction(fragmentName)
            }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = label
            descriptor.vertexFunction = vertexFunction
            descriptor.fragmentFunction = fragment
            descriptor.colorAttachments[0].pixelFormat = pixelFormat
            descriptor.colorAttachments[0].isBlendingEnabled = false
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }

        return EdgeMetalPipelines(
            vertexFunction: vertexFunction,
            featureExtract: try makePipeline(
                label: "FX Feature Extract (Scharr + Highlight + Source Glow)",
                fragmentName: "pulseEdgeFeatureFragment",
                pixelFormat: .rgba16Float
            ),
            bloomDownsample: try makePipeline(
                label: "FX Bloom Downsample RGBA16F",
                fragmentName: "pulseEdgeBloomDownsampleFragment",
                pixelFormat: .rgba16Float
            ),
            bloomBlur: try makePipeline(
                label: "FX Bloom Separable Gaussian RGBA16F",
                fragmentName: "pulseEdgeBloomBlurFragment",
                pixelFormat: .rgba16Float
            ),
            overlayComposite: try makePipeline(
                label: "FX Overlay Composite (premultiplied BGRA8)",
                fragmentName: "pulseEdgeOverlayCompositeFragment",
                pixelFormat: outputPixelFormat
            ),
            postComposite: try makePipeline(
                label: "FX Full-frame Post Composite (BGRA8)",
                fragmentName: "pulseEdgePostCompositeFragment",
                pixelFormat: outputPixelFormat
            ),
            motionLuma: try makePipeline(
                label: "FX Motion Luma Snapshot (r8Unorm)",
                fragmentName: "pulseEdgeMotionLumaFragment",
                pixelFormat: .r8Unorm
            ),
            motionMask: try makePipeline(
                label: "FX Motion Difference Mask (r8Unorm)",
                fragmentName: "pulseEdgeMotionMaskFragment",
                pixelFormat: .r8Unorm
            ),
            luminancePrefilter: try makePipeline(
                label: "FX Luminance Stats Prefilter (RGBA16F)",
                fragmentName: "pulseEdgeLuminancePrefilterFragment",
                pixelFormat: .rgba16Float
            ),
            debugView: try makePipeline(
                label: "FX Diagnostic View (BGRA8, opaque)",
                fragmentName: "pulseEdgeDebugViewFragment",
                pixelFormat: outputPixelFormat
            )
        )
    }
}
