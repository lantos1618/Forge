import Accelerate
import Foundation

extension Field {
    var supportsCurve: Bool {
        switch self {
        case .origin, .oxygen, .helium: return false
        default: return true
        }
    }
}

// asinh has a linear neighbourhood around the reference value and
// logarithmic tails. Both the legend and the vector contrast use this map.
struct ColourTransfer {
    let reference, width, start, factor: Float
    let curved: Bool
    init(_ field: Field, _ scale: (Double, Double, String), _ curved: Bool) {
        let center: Float
        let span: Float
        switch field {
        case .pressure: (center, span) = (1.01325, 0.08)
        case .density: (center, span) = (1.18, 0.1)
        case .temperature: (center, span) = (300, 8)
        case .mach: (center, span) = (0, 0.03)
        case .curl: (center, span) = (0, 500)
        default: (center, span) = (0, 1)
        }
        self.curved = curved
        reference = center
        width = span
        let lo = Float(scale.0)
        let hi = Float(scale.1)
        let a = curved ? asinh((lo - center) / span) : lo
        let b = curved ? asinh((hi - center) / span) : hi
        start = a
        factor = 1023 / max(1e-9, b - a)
    }
    func index(_ value: Float) -> Int {
        let x = curved ? asinh((value - reference) / width) : value
        return Int(max(0, min(1023, ((x - start) * factor).rounded())))
    }
    // Vectorize the nonlinear function in place for a full field.
    func prepare(_ values: inout [Float]) {
        guard curved else { return }
        var n = Int32(values.count)
        values.withUnsafeMutableBufferPointer { buffer in
            let p = buffer.baseAddress!
            var shift = -reference
            var gain = 1 / width
            vDSP_vsadd(p, 1, &shift, p, 1, vDSP_Length(n))
            vDSP_vsmul(p, 1, &gain, p, 1, vDSP_Length(n))
            vvasinhf(p, p, &n)
        }
    }
    func preparedIndex(_ value: Float) -> Int {
        Int(max(0, min(1023, ((value - start) * factor).rounded())))
    }
    var midpoint: Double {
        let mid = start + 511.5 / factor
        return Double(curved ? reference + width * sinh(mid) : mid)
    }
}
