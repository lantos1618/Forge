import Foundation

// The renderer owns this snapshot. The solver writes a separate copy while
// these synchronous jobs scan disjoint spans of the current slice.
enum FieldRaster {
    private static let minimumSpan = 65_536
    private static let maximumJobs = 6
    private static let fixedWall: UInt32 = 0xff60_5040
    private static let movingWall: UInt32 = 0xff88_7810

    private static func spans(_ count: Int) -> [Range<Int>] {
        let jobs = max(1, min(maximumJobs, count / minimumSpan))
        let width = (count + jobs - 1) / jobs
        return (0..<jobs).map { ($0 * width)..<min(count, ($0+1) * width) }
    }

    static func sample(_ field: Field, cells: UnsafePointer<Cell>, walls: UnsafePointer<UInt8>,
                       volume: Bool, curl: [Float], values: inout [Float],
                       bounds: SIMD2<Float>) -> SIMD2<Float> {
        let ranges = spans(values.count)
        var limits = [SIMD2<Float>](repeating: bounds, count: ranges.count)
        values.withUnsafeMutableBufferPointer { buffer in
            limits.withUnsafeMutableBufferPointer { extrema in
                let output = buffer.baseAddress!
                let pairs = extrema.baseAddress!
                DispatchQueue.concurrentPerform(iterations: ranges.count) { job in
                    var lo = bounds.x, hi = bounds.y
                    for i in ranges[job] where walls[i] == 0 {
                        let v = Float(field.value(cells[i], curl: curl[i], volume: volume))
                        output[i] = v
                        lo = min(lo, v)
                        hi = max(hi, v)
                    }
                    pairs[job] = SIMD2(lo, hi)
                }
            }
        }
        return limits.reduce(bounds) { SIMD2(min($0.x, $1.x), max($0.y, $1.y)) }
    }

    static func paint(_ pixels: inout [UInt32], samples: [Float], mapping: ColourTransfer,
                      table: [UInt32], mask: [UInt8], walls: UnsafePointer<UInt8>,
                      wallPixel: UInt32, active: Bool, raw: Bool, specimen: Bool) {
        let ranges = spans(pixels.count)
        pixels.withUnsafeMutableBufferPointer { buffer in
            let output = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: ranges.count) { job in
                for i in ranges[job] {
                    if raw && walls[i] != 0 {
                        output[i] = walls[i] == 1 ? fixedWall : movingWall
                    } else if mask[i] != 0 || specimen {
                        output[i] = wallPixel
                    } else {
                        output[i] = table[active && walls[i] == 0 ? mapping.preparedIndex(samples[i]) : 0]
                    }
                }
            }
        }
    }
}

