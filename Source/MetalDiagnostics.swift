import Foundation
import Metal

// Each Engine owns its mutable buffers. The UI and playback worker can share
// the immutable pipelines while displaying and advancing different frames.
final class MetalDiagnostics {
    let blocks, stripes: MTLComputePipelineState
    let zones, partial, results: MTLBuffer

    static func make(_ device: MTLDevice, _ lib: MTLLibrary) throws -> MetalDiagnostics? {
        guard let first = lib.makeFunction(name: "measureBlocks"),
            let second = lib.makeFunction(name: "measureStripes")
        else {
            throw EngineFailure("Missing Metal diagnostics")
        }
        let a = try device.makeComputePipelineState(function: first)
        let b = try device.makeComputePipelineState(function: second)
        guard [a, b].allSatisfy({ $0.threadExecutionWidth == 32 && $0.maxTotalThreadsPerThreadgroup >= 128 })
        else {
            return nil
        }
        return try MetalDiagnostics(device, a, b)
    }

    init(_ device: MTLDevice, _ a: MTLComputePipelineState, _ b: MTLComputePipelineState) throws {
        blocks = a
        stripes = b
        let capacity = (Engine.capacity + 127) / 128
        let stride = 11 * MemoryLayout<SIMD4<Float>>.stride
        guard let z = device.makeBuffer(length: Engine.capacity, options: .storageModeShared),
            let p = device.makeBuffer(length: capacity * stride, options: .storageModePrivate),
            let r = device.makeBuffer(length: ((capacity + 255) / 256) * stride, options: .storageModeShared)
        else { throw EngineFailure("Cannot allocate Metal diagnostic buffers") }
        zones = z
        partial = p
        results = r
    }

    func measure(_ e: Engine, sample: inout Sample, totals: inout SIMD8<Double>) throws {
        let groups = (e.count + 127) / 128
        let rows = (groups + 255) / 256
        var dims = SIMD4<UInt32>(
            UInt32(e.count), UInt32(e.design.planeCount), UInt32(e.design.gases.count), UInt32(groups))
        guard let cb = e.queue.makeCommandBuffer(), let enc = cb.makeComputeCommandEncoder() else {
            throw EngineFailure("Cannot encode Metal diagnostics")
        }
        cb.label = "Chamber and stability reduction"
        let threads = MTLSize(width: 128, height: 1, depth: 1)
        enc.setComputePipelineState(blocks)
        for (i, buffer) in [e.buffers[e.steps % 2], e.walls, e.meshBuffer, zones, partial].enumerated() {
            enc.setBuffer(buffer, offset: 0, index: i)
        }
        enc.setBytes(&dims, length: 16, index: 5)
        var (window, head) = e.cylinderWindow
        var split = SIMD4<Int32>(Int32(e.nx), head, Int32(e.headRegion ?? -1), 0)
        enc.setBytes(&window, length: 16, index: 6)
        enc.setBytes(&split, length: 16, index: 7)
        enc.setBuffer(e.outside, offset: 0, index: 8)
        enc.dispatchThreadgroups(.init(width: groups, height: 1, depth: 1), threadsPerThreadgroup: threads)
        enc.memoryBarrier(scope: .buffers)
        enc.setComputePipelineState(stripes)
        enc.setBuffer(partial, offset: 0, index: 0)
        enc.setBuffer(results, offset: 0, index: 1)
        enc.setBytes(&dims, length: 16, index: 2)
        enc.dispatchThreadgroups(.init(width: rows, height: 11, depth: 1), threadsPerThreadgroup: threads)
        enc.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        if let error = cb.error { throw error }
        let values = results.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        let volume = e.design.cellVolume
        // Convert to the same units as the scalar scan. Normalization and
        // instrument triggers are shared with that path in Engine.measure.
        for row in 0..<rows {
            let base = row * 11
            let speeds = values[base + 10]
            for j in 0..<4 { sample.speeds[j] = max(sample.speeds[j], speeds[j]) }
            let flags = values[base + 9]
            let gas = values[base + 8]
            guard flags.z == 0, flags.x.isFinite, flags.y.isFinite,
                gas.x.isFinite, gas.y.isFinite, gas.z.isFinite, gas.w.isFinite
            else {
                // Only scan the failing reduction stripe, off the hot path.
                let start = row * 256 * 128
                for i in start..<min(start + 256 * 128, e.count) where e.solid[i] == 0 {
                    let c = e.cells[i]
                    let angular = i >= e.design.planeCount ? c.s.y : 0
                    let p = c.pressure - 0.5 * c.gm1 * angular * angular / c.q.x
                    if c.s.z < 0 || !(c.q.x > 0 && p > 0 && p.isFinite && e.mesh[i].x > 0)
                        || !(c.helium + c.oxygen <= 1.0002)
                        || !(-0.0001...1.0001).contains(c.oxygen) || !(-0.0001...1.0001).contains(c.origin)
                    {
                        throw EngineFailure(
                            "Invalid gas at step \(e.steps), cell (\(i % e.nx), \(i / e.nx)). "
                                + "Pressure \(p) Pa, density \(c.q.x), O₂ \(c.oxygen), tracer \(c.origin), He density \(c.s.z), volume weight \(e.mesh[i].x)."
                        )
                    }
                }
                throw EngineFailure("Stability check failed at step \(e.steps) in mesh stripe \(row).")
            }
            sample.mass += Double(gas.x)
            sample.energy += Double(gas.y)
            sample.species += Double(gas.z)
            sample.heliumMass += Double(gas.w) * volume
            sample.taggedMass += Double(flags.x) * volume
            sample.peak = max(sample.peak, Double(flags.y))
            for k in e.design.gases.indices {
                let v = values[base + k]
                guard v.x.isFinite, v.y.isFinite, v.z.isFinite, v.w.isFinite else {
                    throw EngineFailure("Nonfinite gas measurement in region " + e.design.gases[k].name)
                }
                sample.pressure[k] += Double(v.x)
                sample.inventory[k] += Double(v.y) * volume
                sample.temperature[k] += Double(v.z)
                totals[k] += Double(v.w)
            }
        }
    }
}

extension Engine {
    var usesMetalDiagnostics: Bool {
        diagnostics != nil && design.spatial && count >= 100000 && design.gases.count <= 8
    }
}
