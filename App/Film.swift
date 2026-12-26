import CoreImage
import Foundation
import Metal
import UIKit

struct Film: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var rgb: [Float]
    var shadows: [Float]
    var contrast: Float
    var fade: Float
    var saturation: Float
    var grain: Float
    var halo: Float
    var bloom: Float
    var amount: Float? = nil
    // Studio v2 embeds one 33³ SDR table, RGB16 little endian, red fastest.
    var cube16: Data? = nil
    static let maxBytes = 8 * 1024 * 1024
    static let cubeBytes = 33 * 33 * 33 * 6

    static func decode(_ data: Data) throws -> [Film] {
        guard data.count <= maxBytes else { throw CocoaError(.fileReadTooLarge) }
        let films = try JSONDecoder().decode([Film].self, from: data)
        guard (1...40).contains(films.count), Set(films.map(\.id)).count == films.count,
              films.allSatisfy({ f in
                  (1...12).contains(f.id.count) && (1...24).contains(f.title.count) &&
                  f.rgb.count == 3 && f.shadows.count == 3 &&
                  f.rgb.allSatisfy { (0.5...1.5).contains($0) } &&
                  f.shadows.allSatisfy { (-0.25...0.25).contains($0) } &&
                  (0.4...2).contains(f.contrast) && (0...0.25).contains(f.fade) &&
                  (0...2).contains(f.saturation) &&
                  (0...1).contains(f.amount ?? 1) &&
                  (f.cube16 == nil || f.cube16?.count == cubeBytes) &&
                  [f.grain, f.halo, f.bloom].allSatisfy { (0...1).contains($0) }
              }) else { throw CocoaError(.fileReadCorruptFile) }
        return films
    }

    static let stock: [Film] = {
        guard let url = Bundle.main.url(forResource: "films", withExtension: "json"),
              let films = try? decode(Data(contentsOf: url)) else {
            return [Film(id: "STD", title: "标准", rgb: [1,1,1], shadows: [0,0,0],
                         contrast: 1, fade: 0, saturation: 1, grain: 0, halo: 0, bloom: 0)]
        }
        return films
    }()

    // SDR cube in perceptual sRGB. Red index changes fastest.
    func makeCube() -> Data {
        var samples = [Float]()
        samples.reserveCapacity(33 * 33 * 33 * 4)
        if let bytes = cube16, bytes.count == Self.cubeBytes {
            for i in stride(from: 0, to: bytes.count, by: 6) {
                for j in [i, i+2, i+4] {
                    let value = UInt16(bytes[j]) | (UInt16(bytes[j+1]) << 8)
                    samples.append(Float(value) / 65535)
                }
                samples.append(1)
            }
            return samples.withUnsafeBytes { Data($0) }
        }
        for b in 0...32 {
            for g in 0...32 {
                for r in 0...32 {
                    let channels = [Float(r)/32, Float(g)/32, Float(b)/32]
                    let y = 0.299 * channels[0] + 0.587 * channels[1] + 0.114 * channels[2]
                    let shadow = (1-y) * (1-y)
                    for i in 0..<3 {
                        let c = (y + (channels[i]-y) * saturation) * rgb[i]
                        let t = max(0, (c-0.45) * contrast + 0.45 + shadows[i] * shadow)
                        let shoulder: Float = t > 0.76 ? 0.76 + 0.24 * (1 - exp(-(t-0.76)/0.24)) : t
                        samples.append(fade + (1-fade) * shoulder)
                    }
                    samples.append(1)
                }
            }
        }
        return samples.withUnsafeBytes { Data($0) }
    }
}

struct Look {
    let film: Film
    let cube: Data
    var amount: Float = 1
    var grain: Float
    var halo: Float
    var bloom: Float

    init(_ film: Film) {
        self.film = film
        amount = film.amount ?? 1
        cube = film.makeCube()
        grain = film.grain
        halo = film.halo
        bloom = film.bloom
    }

    var recipe: Film {
        var f = film
        f.amount = amount
        f.grain = grain
        f.halo = halo
        f.bloom = bloom
        return f
    }
}

final class Lab {
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    static let shared = Lab()
    let device = MTLCreateSystemDefaultDevice()
    let context: CIContext

    // Opaque monochrome noise. Center the field at neutral gray before overlay.
    private static let grainTile: CIImage = {
        var state: UInt32 = 0x5eeda135
        var pixels = [UInt8]()
        pixels.reserveCapacity(512 * 512 * 4)
        for _ in 0..<(512 * 512) {
            state = state &* 1664525 &+ 1013904223
            let v = UInt8(state >> 24)
            pixels.append(contentsOf: [v, v, v, 255])
        }
        return CIImage(bitmapData: Data(pixels), bytesPerRow: 512*4,
                       size: CGSize(width: 512, height: 512), format: .RGBA8, colorSpace: nil)
    }()

    private init() {
        let options: [CIContextOption: Any] = [.workingColorSpace: Self.space,
            .outputColorSpace: Self.space, .cacheIntermediates: false]
        if let gpu = device {
            context = CIContext(mtlDevice: gpu, options: options)
        } else {
            context = CIContext(options: options)
        }
    }

    private func tint(_ image: CIImage, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat,
                      bias: CGFloat = 0) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0),
            "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 0)])
    }

    func render(_ source: CIImage, look: Look, seed: Int, lite: Bool = false) -> CIImage {
        guard look.amount > 0 else { return source }
        let rect = source.extent
        let side = min(rect.width, rect.height)
        var image = source.applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": 33, "inputCubeData": look.cube])
        if !lite && look.halo + look.bloom > 0 {
            let s = min(0.25, 360 / side)
            let small = source.transformed(by: CGAffineTransform(scaleX: s, y: s))
            let mask = small.applyingFilter("CIColorControls", parameters: [
                "inputSaturation": 0, "inputContrast": 5, "inputBrightness": -1.35])
                .applyingFilter("CIColorClamp")
            func diffuse(_ fraction: CGFloat) -> CIImage {
                mask.clampedToExtent().applyingGaussianBlur(sigma: Double(max(1, side*s*fraction)))
                    .transformed(by: CGAffineTransform(scaleX: 1/s, y: 1/s)).cropped(to: rect)
            }
            let h = CGFloat(look.halo)
            let b = CGFloat(look.bloom)
            if h > 0 {
                let red = tint(diffuse(0.009), h*0.65, h*0.085, h*0.015)
                image = red.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: image])
            }
            if b > 0 {
                image = tint(diffuse(0.024), b, b, b).applyingFilter("CIScreenBlendMode",
                    parameters: [kCIInputBackgroundImageKey: image])
            }
        }
        if !lite && look.grain > 0 {
            let scale = max(1, side / 2100)
            let tiled = Self.grainTile.applyingFilter("CIAffineTile",
                parameters: [kCIInputTransformKey: NSValue(cgAffineTransform: .identity)])
            func layer(_ factor: CGFloat, _ shift: CGFloat) -> CIImage {
                let t = CGAffineTransform(scaleX: scale*factor, y: scale*factor)
                    .translatedBy(x: CGFloat(seed % 509) + shift, y: CGFloat(seed % 503))
                return tiled.transformed(by: t).cropped(to: rect)
            }
            let field = layer(1, 0).applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: layer(1.93, 137), kCIInputTimeKey: 0.24])
            let strength = CGFloat(look.grain) * 0.24
            let noise = tint(field, strength, strength, strength, bias: 0.5 - strength/2)
            image = noise.applyingFilter("CIOverlayBlendMode", parameters: [kCIInputBackgroundImageKey: image])
        }
        if look.amount < 1 {
            image = source.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: image, kCIInputTimeKey: look.amount])
        }
        return image.cropped(to: rect)
    }
}
