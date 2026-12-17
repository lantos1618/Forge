import Foundation

// Mesh width is in fine cells. The section, model and probes still share
// fine-grid coordinates. Coarse tiles have a single conserved state.
enum AirGrid {
    static let supported: Set<Int> = [1, 2, 4]
    static let invalid = "Use freeAirLOD 1, 2 or 4. Coarse air needs an open planar or local 3D domain."
    static let faceShift = 20, finalPassBit: UInt32 = 1 << 24
    static let cellMask = (1 << faceShift) - 1
    static let guardTiles = 1
    static let fine = 1
    static let right = 1, left = 0, up = 2, down = 3
    static let probePadding = 2

    // Only tile air reachable from the outside via fully unobstructed blocks.
    // The geometric guard covers the entire range of each moving surface.
    // A gauge also retains its original faces, including the adjacent stencil.
    static func plan(_ d: Design, blocked: [UInt8], side n: Int) -> (mask: [Bool], keys: [UInt32]) {
        guard n > fine, let air = d.air else { return ([], []) }
        let w = d.nx, h = d.ny
        let columns = (w + n - 1) / n, rows = (h + n - 1) / n
        let lastX = columns - 1, lastY = rows - 1
        let size = columns * rows
        var clear = [Bool](repeating: true, count: size)
        for i in 0..<d.planeCount where blocked[i] != 0 || d.zone[i] != air || d.faces[i] != 0 {
            clear[(i / w / n) * columns + i % w / n] = false
        }
        for gauge in d.signals {
            guard let x = gauge.x, let y = gauge.y, let height = gauge.height,
                  (0...d.width).contains(x), (0...d.height).contains(y), (0...d.height).contains(height) else { continue }
            let col = Int(x * GasPartition.cellsPerUnit) / n
            let first = max(0, Int(y * GasPartition.cellsPerUnit) / n)
            let last = min(lastY, Int((y + height) * GasPartition.cellsPerUnit) / n)
            guard first <= last, (0...lastX).contains(col) else { continue }
            for row in first...last {
                for c in max(0, col - probePadding)...min(lastX, col + probePadding) {
                    clear[row * columns + c] = false
                }
            }
        }
        var reachable = [Bool](repeating: false, count: size)
        var queue = [Int]()
        func visit(_ j: Int) {
            if clear[j] && !reachable[j] {
                reachable[j] = true
                queue.append(j)
            }
        }
        for x in 0..<columns { visit(x); visit(lastY * columns + x) }
        for y in 0..<rows { visit(y * columns); visit(y * columns + lastX) }
        var cursor = 0
        while cursor < queue.count {
            let j = queue[cursor]
            cursor += 1
            if j % columns > 0 { visit(j - 1) }
            if j % columns < lastX { visit(j + 1) }
            if j >= columns { visit(j - columns) }
            if j < lastY * columns { visit(j + columns) }
        }
        var merged = [Bool](repeating: false, count: size)
        for y in guardTiles..<(rows - guardTiles) {
            for x in guardTiles..<(columns - guardTiles) {
                let j = y * columns + x
                guard reachable[j] else { continue }
                var safe = true
                for offset in [-columns, 0, columns] {
                    let c = j + offset
                    if !clear[c - 1] || !clear[c] || !clear[c + 1] { safe = false; break }
                }
                merged[j] = safe
            }
        }
        var mask = [Bool](repeating: false, count: d.planeCount)
        var interior = [UInt32](), interface = [UInt32]()
        for j in merged.indices where merged[j] {
            let base = n * (j / columns * w + j % columns)
            for y in 0..<n {
                for x in 0..<n { mask[base + y * w + x] = true }
            }
            var sides = 0
            if !merged[j - 1] { sides |= 1 << left }
            if !merged[j + 1] { sides |= 1 << right }
            if !merged[j - columns] { sides |= 1 << up }
            if !merged[j + columns] { sides |= 1 << down }
            if sides == 0 { interior.append(UInt32(base)) }
            else { interface.append(UInt32(base | (sides << faceShift))) }
        }
        return (mask, interior + interface)
    }
}
