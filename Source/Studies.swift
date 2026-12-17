import Metal
import SwiftUI

struct Venturi {
    let throat: Double
    let inletMach: Double
    static func area(_ x: Double) -> Double { 1 - 0.65 * pow(sin(Double.pi * x), 4) }
    // Constant stagnation conditions, gamma = 1.4. Invert the
    // nondimensional mass flux on the subsonic branch.
    static func flux(_ m: Double) -> Double { m / pow(1 + 0.2 * m * m, 3) }
    static func solve(_ goal: Double) -> Double {
        var l = 0.0
        var h = 1.0
        for _ in 0..<44 {
            let m = (l + h) / 2
            if flux(m) < goal { l = m } else { h = m }
        }
        return (l + h) / 2
    }
    init(_ mach: Double) {
        throat = mach
        inletMach = Self.solve(Self.flux(mach) * 0.35)
    }
    func at(_ x: Double) -> (speed: Double, fixed: Double, pressure: Double, density: Double, mach: Double) {
        let area = Self.area(x)
        let m = x == 0.5 ? throat : Self.solve(Self.flux(throat) * 0.35 / area)
        let t = (1 + 0.2 * inletMach * inletMach) / (1 + 0.2 * m * m)
        return (m * sqrt(t) / inletMach, 1 / area, pow(t, 3.5), pow(t, 2.5), m)
    }
    func check() throws {
        for i in 0...100 {
            let x = Double(i) / 100
            let p = at(x)
            guard abs(p.speed * p.density * Self.area(x) - 1) < 1e-8, abs(p.fixed * Self.area(x) - 1) < 1e-8,
                abs(pow(p.density, 1.4) - p.pressure) < 1e-9, p.mach <= 1
            else { throw EngineFailure("Venturi continuity") }
        }
    }
}
enum FlowGrid {
    static let w = 224, h = 96, n = w * h
    static func probe(_ a: Experiment) -> Int { (a.kind == "wake" ? 48 : 42) * w + 93 }
    static func obstacle(_ i: Int, _ a: Experiment) -> Bool {
        let x = i % w - 43
        let y = i / w - 48
        if a.kind == "jet" { return x <= 0 && (7...10).contains(abs(y)) }
        if a.kind == "wake" { return x * x + y * y <= 81 }
        return x <= 0 && y == 0
    }
}
extension Engine {
    func latticeValue(_ i: Int) -> SIMD3<Float> {
        let p = buffers[steps % 2].contents().assumingMemoryBound(to: Float.self)
        let n = FlowGrid.n
        let w = FlowGrid.w
        func vel(_ j: Int) -> SIMD2<Float> {
            let a = p[j + n]
            let b = p[j + 2 * n]
            let c = p[j + 3 * n]
            let d = p[j + 4 * n]
            let e = p[j + 5 * n]
            let f = p[j + 6 * n]
            let g = p[j + 7 * n]
            let h = p[j + 8 * n]
            let mass = p[j] + a + b + c + d + e + f + g + h
            return SIMD2(a - c + e - f - g + h, b - d + e + f - g - h) / mass
        }
        let uv = vel(i)
        let curl =
            i < w || i >= n - w || i % w == 0 || i % w == w - 1
            ? 0 : ((vel(i + w).x - vel(i - w).x) - (vel(i + 1).y - vel(i - 1).y)) * 0.5
        return SIMD3(uv.x, uv.y, curl)
    }
    func advanceLattice(_ a: Experiment, _ iterations: Int) {
        precondition(FlowGrid.n * 9 * 4 <= count * MemoryLayout<Cell>.stride)
        let mode: UInt32 = a.kind == "jet" ? 1 : (a.kind == "wake" ? 2 : 3)
        var todo = iterations
        repeat {
            let chunk = min(16 - steps % 16, todo)
            guard let cb = queue.makeCommandBuffer(), let enc = cb.makeComputeCommandEncoder() else {
                failure = "Cannot create lattice pass"
                return
            }
            enc.setComputePipelineState(latticePipeline)
            for k in 0..<max(1, chunk) {
                let index = chunk == 0 ? 0 : steps + k + 1
                var info = SIMD4<UInt32>(mode, UInt32(truncatingIfNeeded: index), 0, 0)
                enc.setBytes(&info, length: 16, index: 2)
                enc.setBuffer(buffers[1 - index % 2], offset: 0, index: 0)
                enc.setBuffer(buffers[index % 2], offset: 0, index: 1)
                enc.dispatchThreads(
                    .init(width: FlowGrid.w, height: FlowGrid.h, depth: 1),
                    threadsPerThreadgroup: .init(width: 16, height: 8, depth: 1))
                if k + 1 < chunk { enc.memoryBarrier(scope: .buffers) }
            }
            enc.endEncoding()
            cb.commit()
            cb.waitUntilCompleted()
            guard cb.status == .completed else {
                failure = "Lattice kernel failed"
                return
            }
            steps += chunk
            todo -= chunk
            diagramState(a)
            guard sample.channels[0].isFinite, sample.channels[0] < 0.35 else {
                failure = "Flow left the low-speed regime"
                return
            }
            if steps > 0 && steps % 16 == 0 { recordSample() }
        } while todo > 0
    }
}
extension Studio {
    func renderLattice(_ a: Experiment) {
        let w = FlowGrid.w
        let h = FlowGrid.h
        var pixels = [UInt32](repeating: 0, count: w * h)
        let table = palette.table
        for i in pixels.indices {
            if FlowGrid.obstacle(i, a) {
                pixels[i] = 0xff55_4438
                continue
            }
            let v = e.latticeValue(i)
            guard v.x.isFinite && v.y.isFinite && v.z.isFinite && hypot(v.x, v.y) < 0.35 else {
                message = "Flow left the low-speed regime"
                playing = false
                return
            }
            let value = field == .curl ? 0.5 + Double(v.z) * 60 : Double(hypot(v.x, v.y)) * 10
            pixels[i] = table[Int(clamp(value) * 1023)]
        }
        let data = pixels.withUnsafeBytes { Data($0) } as CFData
        image = CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: .init(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: CGDataProvider(data: data)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
