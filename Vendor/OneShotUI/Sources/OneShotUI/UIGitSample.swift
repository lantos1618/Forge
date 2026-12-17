import Foundation

/// The pinned showcase's deterministic repository and fake file provider.
/// Pure data only: no Git process, filesystem, network, clipboard or wall clock.
public struct UIGitSample: Sendable {
    public struct Metadata: Sendable { public let area, subject: String, files: Int }
    public static let now = 1_794_238_200_000.0
    public let commits: [UIGitCommit], metadata: [String: Metadata]
    public init(count: Int = 300, seed: UInt32 = 7, now: Double = Self.now) {
        let builder = Builder(seed)
        builder.build(max(20, count), now: now.isFinite ? now : Self.now)
        commits = builder.out.reversed()
        metadata = builder.meta
    }
    public static let authors: [UIGitCommit.Author] = [
        .init("Ana Lima", email: "ana.lima@acme.dev"), .init("Ben Okafor", email: "ben@acme.dev"),
        .init("Chen Wei", email: "chen.wei@acme.dev"), .init("Dana Kowalski", email: "dana@acme.dev"),
        .init("Elif Demir", email: "elif.demir@acme.dev"), .init("Farid Haddad", email: "farid@acme.dev"),
        .init("Grace Park", email: "grace.park@acme.dev"), .init("Hugo Martin", email: "hugo@acme.dev"),
    ]
    private struct Area { let files, things: [String] }
    private static let areaNames = ["auth", "api", "ui", "search", "billing", "build", "i18n", "perf", "docs"]
    private static let areas: [String: Area] = [
        "auth": .init(
            files: ["src/server/auth/session.ts", "src/server/auth/oauth.ts", "src/server/auth/tokens.ts"],
            things: ["session refresh", "PKCE verifier", "token rotation", "login redirect"]),
        "api": .init(
            files: ["src/server/api/routes.ts", "src/server/api/limits.ts", "src/server/api/webhooks.ts"],
            things: ["pagination cursor", "rate limit headers", "webhook retries", "error envelope"]),
        "ui": .init(
            files: ["src/app/components/Table.tsx", "src/app/components/Sidebar.tsx", "src/app/pages/Settings.tsx"],
            things: ["empty state", "sidebar collapse", "focus ring", "table header"]),
        "search": .init(
            files: ["src/server/search/index.ts", "src/server/search/query.ts"],
            things: ["prefix matching", "index rebuild", "ranking weights"]),
        "billing": .init(
            files: ["src/server/billing/invoices.ts", "src/server/billing/plans.ts"],
            things: ["proration", "invoice PDF", "plan limits", "tax rounding"]),
        "build": .init(
            files: ["vite.config.ts", "package.json", ".github/workflows/ci.yml"],
            things: ["CI cache", "bundle size", "source maps", "Node 22"]),
        "i18n": .init(
            files: ["src/app/i18n/en.json", "src/app/i18n/de.json", "src/app/i18n/format.ts"],
            things: ["plural rules", "German strings", "RTL layout"]),
        "perf": .init(
            files: ["src/app/lib/virtual.ts", "src/server/db/pool.ts"],
            things: ["list virtualisation", "connection pool", "N+1 query"]),
        "docs": .init(
            files: ["README.md", "docs/api.md", "CHANGELOG.md"], things: ["setup guide", "API reference", "changelog"]),
    ]
    private static let featureNames = [
        "oauth-pkce", "csv-export", "dark-mode", "search-index", "rate-limits", "webhooks", "billing-v2",
        "offline-sync", "audit-log", "sso-saml", "image-cdn", "command-palette", "notifications", "bulk-edit",
        "pdf-invoices", "two-factor", "team-roles", "api-keys",
    ]
    private static let featureAreas = [
        "auth", "ui", "ui", "search", "api", "api", "billing", "perf", "api", "auth", "perf", "ui", "ui", "ui",
        "billing", "auth", "auth", "api",
    ]
    private struct Random {
        var a: UInt32
        init(_ seed: UInt32) { a = seed }
        mutating func next() -> Double {
            a &+= 0x6d2b_79f5
            var t = (a ^ (a >> 15)) &* (1 | a)
            t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
            return Double(t ^ (t >> 14)) / 4_294_967_296
        }
        mutating func pick<T>(_ xs: [T]) -> T { xs[Int(next() * Double(xs.count))] }
        mutating func hex() -> String {
            var s = ""
            for _ in 0..<5 {
                let h = String(UInt32(next() * 4_294_967_296), radix: 16)
                s += String(repeating: "0", count: 8 - h.count) + h
            }
            return s
        }
    }
    private final class Feature {
        let name, area: String
        var tip = "", count = 0
        init(_ name: String, _ area: String) {
            self.name = name
            self.area = area
        }
    }
    private final class Builder {
        var random: Random, out: [UIGitCommit] = [], meta: [String: Metadata] = [:], tags: [String: [UIGitRef]] = [:],
            time = 0.0, develop = "", featureNo = 0, features: [Feature] = []
        init(_ seed: UInt32) { random = Random(seed) }
        func mk(_ parents: [String], _ subject: String, _ area: String, body: String? = nil) -> String {
            time += 900000 + random.next() * random.next() * 32_400_000
            let hash = random.hex()
            let author = random.pick(UIGitSample.authors)
            out.append(.init(hash: hash, parents: parents, subject: subject, body: body, author: author, date: time))
            meta[hash] = .init(area: area, subject: subject, files: 1 + Int(random.next() * 3))
            return hash
        }
        func work(_ area: String, _ explicit: String? = nil) -> String {
            let kind: String
            if let explicit {
                kind = explicit
            } else if random.next() < 0.55 {
                kind = "feat"
            } else if random.next() < 0.6 {
                kind = "fix"
            } else {
                kind = random.pick(["chore", "test", "refactor"])
            }
            let thing = random.pick(UIGitSample.areas[area]!.things)
            let verb: String
            if kind == "fix" {
                verb =
                    random.pick(["fix", "guard against", "stop", "correct"]) + " "
                    + random.pick(["double", "stale", "missing", "flaky", "off-by-one"]) + " " + thing
            } else if kind == "test" {
                verb = "cover " + thing
            } else {
                verb =
                    random.pick(["add", "support", "handle", "improve", "simplify", "speed up", "tidy", "document"])
                    + " " + thing
            }
            return "\(kind)(\(area)): \(verb)"
        }
        func body(_ area: String) -> String? {
            guard random.next() < 0.3 else { return nil }
            let intro = random.pick(["Previously", "Until now", "Before this change"])
            let thing = random.pick(UIGitSample.areas[area]!.things)
            let problem = random.pick([
                "was recomputed on every render", "ignored the user locale", "leaked a timer", "could race with logout",
            ])
            let fix = random.pick(["Moves the check into", "Caches the result in", "Adds a guard to"])
            let file = random.pick(UIGitSample.areas[area]!.files).split(separator: "/").last!
            let issue = 100 + Int(random.next() * 900)
            return "\(intro) the \(thing) \(problem).\n\n- \(fix) `\(file)`\n- Adds tests\n\nRefs #\(issue)"
        }
        func addRef(_ hash: String, _ name: String, _ kind: UIGitRef.Kind) {
            tags[hash, default: []].append(.init(name, kind))
        }
        @discardableResult func start(_ name: String? = nil) -> Feature {
            let base =
                name ?? UIGitSample.featureNames[featureNo % UIGitSample.featureNames.count]
                + (featureNo >= UIGitSample.featureNames.count ? "-\(featureNo/UIGitSample.featureNames.count+1)" : "")
            featureNo += 1
            let root = base.replacingOccurrences(of: #"-\d+$"#, with: "", options: .regularExpression)
            let area = UIGitSample.featureNames.firstIndex(of: root).map { UIGitSample.featureAreas[$0] } ?? "ui"
            let f = Feature("feature/" + base, area)
            let subject = work(area, "feat")
            let detail = body(area)
            f.tip = mk([develop], subject, area, body: detail)
            f.count = 1
            features.append(f)
            return f
        }
        func build(_ n: Int, now: Double) {
            var main = mk([], "Initial commit", "docs")
            main = mk([main], "chore: scaffold app with Vite and React", "build")
            main = mk([main], "chore(build): set up CI", "build")
            develop = mk([main], "chore: start develop branch", "build")
            var minor = 0
            var patch = 0
            var sinceRelease = 0
            var sinceHotfix = 0
            var pr = 40
            var octopus = false
            var stale = false
            var cache = ""
            var reverts = 0
            var keptRefs = 0
            while out.count < n - 14 {
                let r = random.next()
                sinceRelease += 1
                sinceHotfix += 1
                if !stale, Double(out.count) > Double(n) * 0.12 {
                    stale = true
                    var s = mk([develop], "spike(api): GraphQL gateway prototype", "api")
                    s = mk([s], "spike(api): resolve users and teams", "api")
                    s = mk([s], "wip: schema stitching", "api")
                    addRef(s, "origin/spike/graphql-gateway", .remote)
                    continue
                }
                if Double(sinceRelease) > 45 + random.next() * 25, out.count < n - 20 {
                    minor += 1
                    patch = 0
                    sinceRelease = 0
                    let name = "release/1.\(minor)"
                    var rel = mk([develop], "chore(release): bump version to 1.\(minor).0", "build")
                    if random.next() < 0.7 {
                        let area = random.pick(UIGitSample.areaNames)
                        let subject = work(area, "fix")
                        rel = mk([rel], subject, "ui")
                    }
                    main = mk([main, rel], "Merge branch '\(name)' into main", "build")
                    addRef(main, "v1.\(minor).0", .tag)
                    develop = mk([develop, rel], "Merge branch '\(name)' into develop", "build")
                    continue
                }
                if minor > 0, Double(sinceHotfix) > 70 + random.next() * 30, out.count < n - 19 {
                    patch += 1
                    sinceHotfix = 0
                    let name = "hotfix/1.\(minor).\(patch)"
                    let area = random.pick(["auth", "api", "billing"])
                    let subject = work(area, "fix")
                    let incident = random.pick(["INC-", "SEV2-"]) + String(200 + Int(random.next() * 800))
                    var hf = mk([main], subject, area, body: "Production incident \(incident).")
                    if random.next() < 0.4 { hf = mk([hf], "test(\(area)): regression test for the hotfix", area) }
                    main = mk([main, hf], "Merge branch '\(name)' into main", area)
                    addRef(main, "v1.\(minor).\(patch)", .tag)
                    develop = mk([develop, hf], "Merge branch '\(name)' into develop", area)
                    continue
                }
                let done = features.filter { $0.count >= 2 }
                if !octopus, Double(out.count) > Double(n) * 0.5, done.count >= 3 {
                    octopus = true
                    let f = Array(done.prefix(3))
                    develop = mk(
                        [develop] + f.map(\.tip),
                        "Merge branches '\(f[0].name)', '\(f[1].name)' and '\(f[2].name)' into develop", "build")
                    features.removeAll { x in f.contains { $0 === x } }
                    continue
                }
                if cache.isEmpty, Double(out.count) > Double(n) * 0.28 {
                    develop = mk([develop], "feat(perf): add experimental response cache", "perf")
                    cache = develop
                    continue
                }
                if !cache.isEmpty, Double(reverts * 400) + Double(n) * 0.36 < Double(out.count),
                    Double(reverts) < 1 + Double(n) / 400
                {
                    let target = reverts == 0 ? cache : out[out.count - 1 - Int(random.next() * 20)].hash
                    let subject = out.first { $0.hash == target }!.subject
                    let reason = random.pick([
                        "It doubled memory use under load.", "It broke cache invalidation for teams.",
                        "Flaky in staging.",
                    ])
                    develop = mk(
                        [develop], "Revert \"\(subject)\"", meta[target]?.area ?? "perf",
                        body: "This reverts commit \(target).\n\n\(reason)")
                    reverts += 1
                    continue
                }
                if r < 0.42, !features.isEmpty {
                    let f = random.pick(features)
                    let subject = work(f.area)
                    let detail = body(f.area)
                    f.tip = mk([f.tip], subject, f.area, body: detail)
                    f.count += 1
                    continue
                }
                if r < 0.52, features.count < 4 {
                    start()
                    continue
                }
                if r < 0.65 {
                    var found: Feature?
                    for f in features {
                        if f.count >= 2 + Int(random.next() * 4) {
                            found = f
                            break
                        }
                    }
                    if let f = found {
                        let subject: String
                        if random.next() < 0.5 {
                            subject = "Merge branch '\(f.name)' into develop"
                        } else {
                            subject = "Merge pull request #\(pr) from acme/\(f.name)"
                            pr += 1
                        }
                        develop = mk([develop, f.tip], subject, f.area)
                        if keptRefs < 2, tags[f.tip] == nil, random.next() < 0.25 {
                            keptRefs += 1
                            addRef(f.tip, f.name, .branch)
                        }
                        features.removeAll { $0 === f }
                        continue
                    }
                }
                if r < 0.71 {
                    let area = random.pick(UIGitSample.areaNames)
                    let subject = work(area)
                    let detail = body(area)
                    develop = mk([develop], subject, area, body: detail)
                    continue
                }
                if r < 0.75, let f = features.first(where: { $0.count >= 3 }) {
                    f.tip = mk([f.tip, develop], "Merge branch 'develop' into \(f.name)", f.area)
                    f.count += 1
                    continue
                }
                if !features.isEmpty {
                    let f = random.pick(features)
                    let subject = work(f.area)
                    f.tip = mk([f.tip], subject, f.area)
                    f.count += 1
                } else {
                    start()
                }
            }
            let head = start("commit-graph")
            head.tip = mk(
                [head.tip], "feat(ui): lay out lanes for the commit graph", "ui",
                body:
                    "Lanes are assigned in one pass over the topological order.\n\n- first parents keep their lane\n- merges open the leftmost free lane"
            )
            head.tip = mk([head.tip], "feat(ui): virtualise commit rows", "ui")
            addRef(head.tip, "origin/feature/commit-graph", .remote)
            let other = features.first { $0 !== head } ?? start()
            let subject = work(other.area)
            other.tip = mk([other.tip], subject, other.area)
            develop = mk([develop], "chore(deps): bump motion to 14.2", "build")
            head.tip = mk([head.tip], "feat(ui): compare two commits", "ui")
            head.tip = mk([head.tip], "test(ui): keyboard navigation follows parents", "ui")
            let short = String(head.tip.prefix(7))
            let last = out.last!.subject
            let index = mk([head.tip], "index on feature/commit-graph: \(short) \(last)", "ui")
            let stash = mk([head.tip, index], "WIP on feature/commit-graph: \(short) \(last)", "ui")
            addRef(main, "main", .branch)
            addRef(main, "origin/main", .remote)
            addRef(develop, "develop", .branch)
            addRef(develop, "origin/develop", .remote)
            for f in features where f !== head {
                addRef(f.tip, f.name, .branch)
                if random.next() < 0.7 { addRef(f.tip, "origin/" + f.name, .remote) }
            }
            addRef(head.tip, "feature/commit-graph", .head)
            addRef(stash, "stash", .stash)
            let shift = now - 1_500_000 - time
            for i in out.indices {
                out[i].date += shift
                out[i].refs = tags[out[i].hash] ?? []
            }
        }
    }
    public static func pushed(on parent: UIGitCommit, at: Double, number: Int) -> UIGitCommit {
        let n = max(0, number)
        var rng = Random(UInt32(truncatingIfNeeded: n &* 7919 &+ 3))
        let hash = rng.hex()
        let things = areas["ui"]!.things
        return .init(
            hash: hash, parents: [parent.hash],
            subject: "feat(ui): \(["polish","animate","test","document"][n%4]) \(things[n%things.count])",
            author: authors[n % authors.count], date: at.isFinite ? at : now)
    }
    private static func seed(_ hash: String) -> UInt32 {
        UInt32(hash.prefix(8), radix: 16).flatMap { $0 == 0 ? nil : $0 } ?? 1
    }
    public func files(for hash: String, count: Int? = nil) -> [UIGitFileChange] {
        let info = metadata[hash]
        if info?.subject.hasPrefix("Merge") == true { return [] }
        let seed = Self.seed(hash)
        var rng = Random(seed)
        let area = Self.areas[info?.area ?? "ui"] ?? Self.areas["ui"]!
        let n = min(area.files.count, max(0, count ?? info?.files ?? 2))
        let start = Int(rng.next() * Double(area.files.count))
        return (0..<n).map { k in
            let path = area.files[(start + k) % area.files.count]
            let before = Self.source(path, seed: seed &+ UInt32(k))
            let roll = rng.next()
            if roll < 0.08, !path.hasSuffix(".json") {
                return .init(path: path, status: .added, before: "", after: Self.edit(before, seed: seed &+ 99))
            }
            if roll < 0.12 { return .init(path: path, status: .deleted, before: before, after: "") }
            if roll < 0.16 {
                let to = path.replacingOccurrences(of: #"(\w+)(\.\w+)$"#, with: "$1-v2$2", options: .regularExpression)
                return .init(
                    path: to, status: .renamed, oldPath: path, before: before, after: Self.edit(before, seed: seed &+ 7)
                )
            }
            return .init(
                path: path, status: .modified, before: before, after: Self.edit(before, seed: seed &+ UInt32(k) &+ 1))
        }
    }
    public func files(from: String, to: String) -> [UIGitFileChange] {
        var seen = Set<String>()
        return (files(for: to, count: 3) + files(for: from, count: 2)).compactMap { f in
            guard seen.insert(f.path).inserted else { return nil }
            return f.status == .modified
                ? .init(
                    path: f.path, status: f.status, oldPath: f.oldPath, before: f.before,
                    after: Self.edit(f.after ?? "", seed: Self.seed(to))) : f
        }
    }
    private static func source(_ path: String, seed: UInt32) -> String {
        var rng = Random(seed)
        let filename = String(path.split(separator: "/").last ?? "file")
        let name = filename.replacingOccurrences(of: #"\.\w+$"#, with: "", options: .regularExpression)
        if path.hasSuffix(".md") {
            return
                "# \(name)\n\n## Setup\n\nRun `pnpm install`, then `pnpm dev`.\n\n## Notes\n\n- Requires Node \(20+Int(rng.next()*3))\n- Set `API_URL` in `.env`\n"
        }
        if path.hasSuffix(".json") {
            return
                "{\n  \"name\": \"\(name)\",\n  \"version\": \"1.\(Int(rng.next()*9)).0\",\n  \"private\": true,\n  \"scripts\": {\n    \"dev\": \"vite\",\n    \"build\": \"vite build\",\n    \"test\": \"vitest run\"\n  }\n}"
        }
        if path.hasSuffix(".yml") {
            return
                "name: CI\non: [push, pull_request]\njobs:\n  test:\n    runs-on: ubuntu-latest\n    steps:\n      - uses: actions/checkout@v4\n      - uses: pnpm/action-setup@v4\n      - run: pnpm install --frozen-lockfile\n      - run: pnpm test\n"
        }
        let raw = name.filter { $0.isASCII && $0.isLetter }
        let id = raw.isEmpty ? "mod" : raw
        let limit = 10 + Int(rng.next() * 90)
        let timeout = 1000 * (1 + Int(rng.next() * 9))
        return
            "import { db } from '../db'\nimport { log } from '../log'\n\nconst LIMIT = \(limit)\nconst TIMEOUT_MS = \(timeout)\n\n/** \(id): load, check and save. */\nexport async function \(id)(input: { id: string; force?: boolean }) {\n  const row = await db.find('\(id)', input.id)\n  if (!row) throw new Error('not found')\n  if (row.count >= LIMIT && !input.force) {\n    log.warn('\(id): over limit', { id: input.id })\n    return { ok: false }\n  }\n  const next = { ...row, count: row.count + 1, updatedAt: Date.now() }\n  await db.save('\(id)', next, { timeout: TIMEOUT_MS })\n  return { ok: true, value: next }\n}\n"
    }
    private static func edit(_ before: String, seed: UInt32) -> String {
        var rng = Random(seed)
        var lines = before.components(separatedBy: "\n")
        let count = 1 + Int(rng.next() * 3)
        for _ in 0..<count {
            let i = 1 + Int(rng.next() * Double(max(1, lines.count - 2)))
            let kind = rng.next()
            guard lines.indices.contains(i) else { continue }
            if kind < 0.4 {
                if let range = lines[i].range(of: #"\d+"#, options: .regularExpression),
                    let value = Int(lines[i][range])
                {
                    lines[i].replaceSubrange(range, with: String(value * 2))
                } else if lines[i].isEmpty {
                    lines[i] = " // tuned"
                }
            } else if kind < 0.75 {
                let indent = String(lines[i].prefix(while: { $0.isWhitespace }))
                let added = rng.pick([
                    "// keep in sync with the API docs", "if (input.id === '') return { ok: false }",
                    "const started = performance.now()", "- Covered by tests",
                ])
                lines.insert(indent + added, at: i)
            } else if lines.count > 6 {
                lines.remove(at: i)
            }
        }
        return lines.joined(separator: "\n")
    }
}
