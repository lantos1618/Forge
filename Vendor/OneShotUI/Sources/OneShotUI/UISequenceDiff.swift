enum UISequenceDiff {
    enum ChangeOrder { case removalsFirst, additionsFirst }
    enum Edit {
        case equal(before: Int, after: Int)
        case remove(Int)
        case add(Int)
    }

    static func forEachEdit<Element: Equatable>(
        before: [Element], after: [Element], maxCells: Int, order: ChangeOrder, emit: (Edit) -> Void
    ) {
        var start = 0
        var endBefore = before.count
        var endAfter = after.count
        while start < endBefore, start < endAfter, before[start] == after[start] {
            emit(.equal(before: start, after: start))
            start += 1
        }
        while endBefore > start, endAfter > start, before[endBefore - 1] == after[endAfter - 1] {
            endBefore -= 1
            endAfter -= 1
        }
        defer {
            for offset in 0..<(before.count - endBefore) {
                emit(.equal(before: endBefore + offset, after: endAfter + offset))
            }
        }

        let m = endBefore - start
        let n = endAfter - start
        let width = n + 1
        let removalsFirst = order == .removalsFirst
        guard m > 0, n > 0, m + 1 <= max(0, maxCells) / width else {
            let removals = (start..<endBefore).lazy.map(Edit.remove)
            let additions = (start..<endAfter).lazy.map(Edit.add)
            let (first, second) = removalsFirst ? (removals, additions) : (additions, removals)
            for edit in first { emit(edit) }
            for edit in second { emit(edit) }
            return
        }

        var table = [Int32](repeating: 0, count: (m + 1) * width)
        for i in stride(from: m - 1, through: 0, by: -1) {
            for j in stride(from: n - 1, through: 0, by: -1) {
                table[i * width + j] =
                    before[start + i] == after[start + j]
                    ? table[(i + 1) * width + j + 1] + 1
                    : max(table[(i + 1) * width + j], table[i * width + j + 1])
            }
        }
        var i = 0
        var j = 0
        while i < m, j < n {
            if before[start + i] == after[start + j] {
                emit(.equal(before: start + i, after: start + j))
                i += 1
                j += 1
                continue
            }
            let removing = table[(i + 1) * width + j]
            let adding = table[i * width + j + 1]
            if removing > adding || (removalsFirst && removing == adding) {
                emit(.remove(start + i))
                i += 1
            } else {
                emit(.add(start + j))
                j += 1
            }
        }
        for remaining in i..<m { emit(.remove(start + remaining)) }
        for remaining in j..<n { emit(.add(start + remaining)) }
    }
}
