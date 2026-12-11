import CoreGraphics
import Foundation
import Metal
import MetalKit
import QuartzCore
import simd

public struct BookRenderStatistics {
    public let cpuMilliseconds: Double
    public let gpuMilliseconds: Double?
    public let metalAllocatedBytes: Int
}

struct BookLight {
    static let direction = simd_normalize(SIMD3<Float>(0.46, 0.82, -0.34))

    static let grazingDirection = simd_normalize(SIMD3<Float>(0.73, 0.35, -0.58))
    static let matrix = projection(direction)
    static let grazingMatrix = projection(grazingDirection)

    private static func projection(_ direction: SIMD3<Float>) -> simd_float4x4 {
        let eye = direction * 360
        let view = BookCamera.look(from: eye, at: .zero)
        let projection = simd_float4x4(rows: [SIMD4(1 / 308, 0, 0, 0), SIMD4(0, 1 / 308, 0, 0),
                                               SIMD4(0, 0, -1 / 650, 0), SIMD4(0, 0, 0, 1)])
        return projection * view
    }
}

/// Owns the Metal pipelines, artwork mipmaps and bounded in-flight frame storage.
/// Use one serial queue for a renderer's calls. Display completion runs on Metal's completion queue.
public final class BookMetalRenderer {
    public enum Quality {
        case interactive, high

        var shadowSize: Int { self == .high ? 2048 : 1536 }
        var maximumArtworkSize: Int { self == .high ? 3072 : 2048 }
    }

    public enum Error: Swift.Error {
        case metalUnavailable, missingShader, resourceAllocation, invalidTarget, rendererBusy
        case artworkConversion(String)
        case renderFailed(String)
    }

    public static let colorPixelFormat: MTLPixelFormat = .bgra8Unorm_srgb
    public let device: MTLDevice
    public let outputColorSpace: BookRenderColorSpace
    public let lighting: BookLighting

    private struct Uniforms {
        let camera: simd_float4x4
        let light: simd_float4x4
        let eye: SIMD4<Float>
        let sun: SIMD4<Float>
        let settings: SIMD4<Float>
    }

    private struct Material {
        let color: SIMD4<Float>
        var parameters: SIMD4<Float>
        let optics: SIMD4<Float>
    }

    private final class FrameSlot {
        var busy = false
        var vertices: MTLBuffer?
        var indices: MTLBuffer?
        var shadow: MTLTexture?
        var depth: MTLTexture?
        var color: MTLTexture?
    }

    private let quality: Quality
    private let samples: Int
    private let queue: MTLCommandQueue
    private let shadowPipeline: MTLRenderPipelineState
    private let pipeline: MTLRenderPipelineState
    private let depthState: MTLDepthStencilState
    private let artworkSampler: MTLSamplerState
    private let white: MTLTexture
    private let textures = NSCache<NSString, AnyObject>()
    private let slots = (0..<3).map { _ in FrameSlot() }
    private let slotLock = NSLock()
    private var artwork: [String: CGImage] = [:]

    public init(device: MTLDevice? = MTLCreateSystemDefaultDevice(), quality: Quality = .high,
                outputColorSpace: BookRenderColorSpace = .sRGB, lighting: BookLighting = .studio) throws {
        guard let device, let queue = device.makeCommandQueue() else { throw Error.metalUnavailable }
        self.device = device
        self.queue = queue
        self.quality = quality
        self.outputColorSpace = outputColorSpace
        self.lighting = lighting
        let wanted = quality == .high ? 4 : 2
        samples = device.supportsTextureSampleCount(wanted) ? wanted : 1
        guard let shader = Bundle.module.url(forResource: "Book", withExtension: "metal", subdirectory: "Shaders") else {
            throw Error.missingShader
        }
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        let library = try device.makeLibrary(source: String(contentsOf: shader, encoding: .utf8), options: options)
        let shadow = MTLRenderPipelineDescriptor()
        shadow.label = "Book shadow depth"
        shadow.vertexFunction = library.makeFunction(name: "shadowVertex")
        shadow.depthAttachmentPixelFormat = .depth32Float
        shadowPipeline = try device.makeRenderPipelineState(descriptor: shadow)
        let shaded = MTLRenderPipelineDescriptor()
        shaded.label = "Book surface and lighting"
        shaded.vertexFunction = library.makeFunction(name: "bookVertex")
        shaded.fragmentFunction = library.makeFunction(name: "bookFragment")
        shaded.colorAttachments[0].pixelFormat = Self.colorPixelFormat
        shaded.depthAttachmentPixelFormat = .depth32Float
        shaded.rasterSampleCount = samples
        pipeline = try device.makeRenderPipelineState(descriptor: shaded)
        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .lessEqual
        depth.isDepthWriteEnabled = true
        let sampler = MTLSamplerDescriptor()
        sampler.minFilter = .linear
        sampler.magFilter = .linear
        sampler.mipFilter = .linear
        sampler.maxAnisotropy = 8
        guard let depthState = device.makeDepthStencilState(descriptor: depth),
              let artworkSampler = device.makeSamplerState(descriptor: sampler),
              let white = device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb,
                                                                               width: 1, height: 1, mipmapped: false)) else {
            throw Error.resourceAllocation
        }
        self.depthState = depthState
        self.artworkSampler = artworkSampler
        self.white = white
        let texel: [UInt8] = [255, 255, 255, 255]
        white.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: texel, bytesPerRow: 4)
        textures.totalCostLimit = quality == .high ? 112 * 1024 * 1024 : 56 * 1024 * 1024
    }

    /// Register straight or premultiplied input images. Resolve neighboring face textures before a gesture with `prepareArtwork`.
    public func setArtwork(_ artwork: [String: CGImage]) {
        self.artwork = artwork
        textures.removeAllObjects()
    }

    public func prepareArtwork(ids: [String]) throws {
        for id in ids { _ = try texture(for: id) }
    }

    /// Use `colorPixelFormat` and tag the layer with `outputColorSpace.cgColorSpace`.
    /// Returns false when the renderer is saturated.
    @discardableResult
    public func draw(book: BookModel, frame: BookFrame, camera: BookCamera = BookCamera(),
                     to drawable: CAMetalDrawable, completion: ((Result<BookRenderStatistics, Swift.Error>) -> Void)? = nil) throws -> Bool {
        guard let slot = acquireSlot() else { return false }
        do {
            let start = CACurrentMediaTime()
            let command = try encode(book: book, frame: frame, camera: camera, target: drawable.texture, slot: slot)
            let elapsed = (CACurrentMediaTime() - start) * 1000
            command.addCompletedHandler { [self] command in
                release(slot)
                completion?(metrics(command, cpu: elapsed))
            }
            command.present(drawable)
            command.commit()
            return true
        } catch {
            release(slot)
            throw error
        }
    }

    /// Synchronous, deterministic offscreen output. Use a background queue for large exports.
    public func image(book: BookModel, frame: BookFrame, camera: BookCamera = BookCamera(),
                      width: Int, height: Int) throws -> (image: CGImage, statistics: BookRenderStatistics) {
        guard (1...4096).contains(width), (1...4096).contains(height) else { throw Error.invalidTarget }
        guard let slot = acquireSlot() else { throw Error.rendererBusy }
        defer { release(slot) }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.colorPixelFormat,
                                                                  width: width, height: height, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        guard let target = device.makeTexture(descriptor: descriptor) else { throw Error.resourceAllocation }
        let start = CACurrentMediaTime()
        let command = try encode(book: book, frame: frame, camera: camera, target: target, slot: slot)
        let elapsed = (CACurrentMediaTime() - start) * 1000
        command.commit()
        command.waitUntilCompleted()
        let statistics = try metrics(command, cpu: elapsed).get()
        var bytes = Data(count: width * height * 4)
        bytes.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            if let base = buffer.baseAddress {
                target.getBytes(base, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
        }
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: outputColorSpace.cgColorSpace,
                                  bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)],
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            throw Error.resourceAllocation
        }
        return (image, statistics)
    }

    private func encode(book: BookModel, frame: BookFrame, camera: BookCamera,
                        target: MTLTexture, slot: FrameSlot) throws -> MTLCommandBuffer {
        guard target.device.registryID == device.registryID, target.pixelFormat == Self.colorPixelFormat,
              target.sampleCount == 1 else { throw Error.invalidTarget }
        let mesh = try PhysicalBook(model: book, frame: frame).mesh
        let textures = try mesh.parts.map { try texture(for: $0.artwork) }
        let width = target.width, height = target.height
        let shadowSize = quality.shadowSize
        let shadow = try attachment(&slot.shadow, width: shadowSize, height: shadowSize, format: .depth32Float,
                                    samples: 1, usage: [.renderTarget, .shaderRead])
        let depth = try attachment(&slot.depth, width: width, height: height, format: .depth32Float, samples: samples)
        let color = samples == 1 ? target : try attachment(&slot.color, width: width, height: height,
                                                             format: Self.colorPixelFormat, samples: samples)
        let vertices = try upload(mesh.vertices, to: &slot.vertices)
        let indices = try upload(mesh.indices, to: &slot.indices)
        let view = camera.projection(aspect: Float(width) / Float(height))
        let glancing = lighting == .grazing
        var uniforms = Uniforms(camera: view.matrix, light: glancing ? BookLight.grazingMatrix : BookLight.matrix,
                                eye: SIMD4(view.eye, 1), sun: SIMD4(glancing ? BookLight.grazingDirection : BookLight.direction, 0),
                                settings: SIMD4(1 / Float(shadowSize), quality == .high ? 21 : 16, glancing ? 1 : 0, 0))
        guard let command = queue.makeCommandBuffer() else { throw Error.resourceAllocation }
        command.label = "Book frame"
        let shadowPass = MTLRenderPassDescriptor()
        shadowPass.depthAttachment.texture = shadow
        shadowPass.depthAttachment.loadAction = .clear
        shadowPass.depthAttachment.clearDepth = 1
        shadowPass.depthAttachment.storeAction = .store
        guard let caster = command.makeRenderCommandEncoder(descriptor: shadowPass) else { throw Error.resourceAllocation }
        caster.setRenderPipelineState(shadowPipeline)
        caster.setDepthStencilState(depthState)
        caster.setVertexBuffer(vertices, offset: 0, index: 0)
        caster.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        for part in mesh.parts where part.castsShadow { draw(part, with: caster, indices: indices) }
        caster.endEncoding()

        let pass = MTLRenderPassDescriptor()
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0.19, 0.18, 0.17, 1)
        pass.colorAttachments[0].storeAction = samples == 1 ? .store : .multisampleResolve
        if samples > 1 { pass.colorAttachments[0].resolveTexture = target }
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { throw Error.resourceAllocation }
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setVertexBuffer(vertices, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentTexture(shadow, index: 1)
        encoder.setFragmentSamplerState(artworkSampler, index: 0)
        for (part, texture) in zip(mesh.parts, textures) {
            let color = outputColorSpace.encodeLinearSubstrate(part.finish.color)
            var material = Material(color: SIMD4(color, 1), parameters: part.finish.parameters, optics: part.finish.optics)
            material.parameters.z = texture == nil ? 0 : 1
            encoder.setFragmentBytes(&material, length: MemoryLayout<Material>.stride, index: 2)
            encoder.setFragmentTexture(texture ?? white, index: 0)
            draw(part, with: encoder, indices: indices)
        }
        encoder.endEncoding()
        return command
    }

    private func draw(_ part: BookMesh.Part, with encoder: MTLRenderCommandEncoder, indices: MTLBuffer) {
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: part.indices.count, indexType: .uint32,
                                      indexBuffer: indices, indexBufferOffset: part.indices.lowerBound * MemoryLayout<UInt32>.stride)
    }

    private func texture(for id: String?) throws -> MTLTexture? {
        guard let id, let image = artwork[id] else { return nil }
        if let cached = textures.object(forKey: id as NSString) as? MTLTexture { return cached }
        let scale = min(1, Double(quality.maximumArtworkSize) / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        let colorSpace = outputColorSpace.cgColorSpace
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { throw Error.artworkConversion(id) }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let rgba = data.assumingMemoryBound(to: UInt8.self)
        for index in stride(from: 0, to: width * height * 4, by: 4) {
            let a = Int(rgba[index + 3])
            if a > 0 && a < 255 {
                for channel in index..<(index + 3) { rgba[channel] = UInt8(min(255, (Int(rgba[channel]) * 255 + a / 2) / a)) }
            }
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb,
                                                                  width: width, height: height, mipmapped: true)
        descriptor.storageMode = .shared
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw Error.resourceAllocation }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: rgba, bytesPerRow: width * 4)
        if texture.mipmapLevelCount > 1 {
            guard let command = queue.makeCommandBuffer(), let blit = command.makeBlitCommandEncoder() else {
                throw Error.resourceAllocation
            }
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            command.commit()
        }
        textures.setObject(texture, forKey: id as NSString, cost: width * height * 4 * 4 / 3)
        return texture
    }

    private func attachment(_ cached: inout MTLTexture?, width: Int, height: Int, format: MTLPixelFormat,
                            samples: Int, usage: MTLTextureUsage = .renderTarget) throws -> MTLTexture {
        if let cached, cached.width == width && cached.height == height { return cached }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        descriptor.sampleCount = samples
        descriptor.textureType = samples == 1 ? .type2D : .type2DMultisample
        descriptor.storageMode = .private
        descriptor.usage = usage
        guard let result = device.makeTexture(descriptor: descriptor) else { throw Error.resourceAllocation }
        cached = result
        return result
    }

    private func upload<T>(_ contents: [T], to cached: inout MTLBuffer?) throws -> MTLBuffer {
        try contents.withUnsafeBytes { bytes in
            if cached == nil || (cached?.length ?? 0) < bytes.count {
                cached = device.makeBuffer(length: (bytes.count + 4095) & ~4095, options: .storageModeShared)
            }
            guard let cached, let address = bytes.baseAddress else { throw Error.resourceAllocation }
            cached.contents().copyMemory(from: address, byteCount: bytes.count)
            return cached
        }
    }

    private func acquireSlot() -> FrameSlot? {
        slotLock.lock()
        defer { slotLock.unlock() }
        let slot = slots.first { !$0.busy }
        slot?.busy = true
        return slot
    }

    private func release(_ slot: FrameSlot) {
        slotLock.lock()
        slot.busy = false
        slotLock.unlock()
    }

    private func metrics(_ command: MTLCommandBuffer, cpu: Double) -> Result<BookRenderStatistics, Swift.Error> {
        guard command.status == .completed else {
            return .failure(Error.renderFailed(command.error?.localizedDescription ?? "Metal command did not complete"))
        }
        let gpu = command.gpuEndTime - command.gpuStartTime
        return .success(BookRenderStatistics(cpuMilliseconds: cpu, gpuMilliseconds: gpu > 0 ? gpu * 1000 : nil,
                                              metalAllocatedBytes: device.currentAllocatedSize))
    }
}
