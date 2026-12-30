// EngineTests.swift - usage: EngineTests <path to 7zz>

import Foundation

@main struct EngineTests {
    static var failures = 0
    static func check(_ ok: Bool, _ name: String) {
        print((ok ? "PASS " : "FAIL ") + name)
        if !ok { failures += 1 }
    }
    static func error(_ body: () throws -> Void) -> SevenZipError? {
        do { try body(); return nil } catch { return error as? SevenZipError ?? .failed("\(error)") }
    }

    static func main() throws {
        setbuf(stdout, nil)
        let fm = FileManager.default
        let engine = Engine(tool: URL(fileURLWithPath: CommandLine.arguments[1]))
        let root = fm.temporaryDirectory.appendingPathComponent("engine-tests-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let src = root.appendingPathComponent("src"), deep = src.appendingPathComponent("a b/é")
        try fm.createDirectory(at: deep, withIntermediateDirectories: true)
        let odd = ["@[1]*.txt", "-q.txt", " lead.txt", "trail ", "nfd-e\u{301}.txt", "日本🎉.txt", "\"quoted\".txt", "Case.txt"]
        for n in odd { try Data(n.utf8).write(to: deep.appendingPathComponent(n)) }
        try Data("top".utf8).write(to: src.appendingPathComponent("top.txt"))
        try Data().write(to: src.appendingPathComponent(".DS_Store"))
        try fm.createSymbolicLink(atPath: src.appendingPathComponent("link").path, withDestinationPath: "top.txt")
        func out(_ n: String) throws -> URL {
            let u = root.appendingPathComponent("out-" + n)
            try fm.createDirectory(at: u, withIntermediateDirectories: true)
            return u
        }
        func hidden(_ u: URL) -> Bool { ((try? fm.contentsOfDirectory(atPath: u.path)) ?? []).contains { $0.hasPrefix(".7zip-") } }

        for f in ArchiveFormat.allCases {
            var o = CreateOptions(); o.format = f
            let arc = root.appendingPathComponent("t." + f.fileExtension)
            try engine.create(arc, from: [src], options: o, job: Job())
            var opened = arc
            if f == .tarGz || f == .tarXz {
                opened = try engine.extract(arc, paths: nil, to: out("inner-\(f)"), password: nil, job: Job()).urls[0]
            }
            let l = try engine.list(opened, password: nil, job: Job())
            check(l.items.filter { !$0.isFolder }.count == odd.count + 2, "\(f) list")
            check(!l.items.contains { $0.path.hasSuffix(".DS_Store") }, "\(f) skips .DS_Store")
            let d = try out("\(f)")
            let r = try engine.extract(opened, paths: nil, to: d, password: nil, job: Job())
            let got = r.urls[0]
            let same = odd.allSatisfy { (try? String(contentsOf: got.appendingPathComponent("a b/é/" + $0))) == $0 }
            check(same && r.warning == nil && got.lastPathComponent == "src", "\(f) round trip")
            check((try? fm.destinationOfSymbolicLink(atPath: got.appendingPathComponent("link").path)) == "top.txt", "\(f) symlink")
            let again = try engine.extract(opened, paths: nil, to: d, password: nil, job: Job())
            check(again.urls[0].lastPathComponent == "src 2", "\(f) never overwrites")
            check(!hidden(d), "\(f) no leftovers")
        }

        let arc = root.appendingPathComponent("t.7z")
        let stored = try engine.list(arc, password: nil, job: Job()).items.map { $0.path }
        for n in odd {
            let path = stored.first { $0 == "src/a b/é/" + n } ?? "?"
            let r = try? engine.extract(arc, paths: [path], to: out("one"), password: nil, job: Job())
            check(r?.urls.count == 1 && (try? String(contentsOf: r!.urls[0])) == n, "extract by name: [\(n)]")
        }
        let folder = try engine.extract(arc, paths: ["src/a b"], to: out("folder"), password: nil, job: Job())
        check((try? fm.contentsOfDirectory(atPath: folder.urls[0].appendingPathComponent("é").path).count) == odd.count, "extract folder")

        try engine.add([src.appendingPathComponent("top.txt")], to: arc, folder: "src/a b", password: nil, encryptNames: false, job: Job())
        try engine.add([src.appendingPathComponent("top.txt")], to: arc, folder: "", password: nil, encryptNames: false, job: Job())
        var names = try engine.list(arc, password: nil, job: Job()).items.map { $0.path }
        check(names.contains("src/a b/top.txt") && names.contains("top.txt"), "add to folder and top")
        let before = names.count
        try engine.delete(["top.txt"], from: arc, password: nil, encryptNames: false, job: Job())
        names = try engine.list(arc, password: nil, job: Job()).items.map { $0.path }
        check(names.count == before - 1 && names.contains("src/top.txt") && !names.contains("top.txt"), "delete only the exact path")
        let caseName = stored.first { $0.hasSuffix("/Case.txt") }!
        try engine.delete([caseName.replacingOccurrences(of: "Case", with: "case")], from: arc, password: nil, encryptNames: false, job: Job())
        check(try engine.list(arc, password: nil, job: Job()).items.count == names.count, "delete is case-sensitive")
        try engine.delete([caseName], from: arc, password: nil, encryptNames: false, job: Job())
        check(try engine.list(arc, password: nil, job: Job()).items.count == names.count - 1, "delete in accented folder")

        for name in ["caf\u{e9}", "cafe\u{301}"] {
            let a = root.appendingPathComponent("norm\(name.utf8.count).zip")
            let dir = root.appendingPathComponent("norm\(name.utf8.count)").path
            mkdir(dir, 0o755); mkdir(dir + "/" + name, 0o755)
            var o = CreateOptions(); o.format = .zip
            // the URL has decomposed name, so only the name from listing is checked
            try engine.create(a, from: [URL(fileURLWithPath: dir)], options: o, job: Job())
            let folder = try engine.list(a, password: nil, job: Job()).items.map { $0.path }.first { $0.hasSuffix(name) }!
            try engine.add([src.appendingPathComponent("top.txt")], to: a, folder: folder, password: nil, encryptNames: false, job: Job())
            let added = try engine.list(a, password: nil, job: Job()).items.map { $0.path }.first { $0.hasSuffix("top.txt") } ?? ""
            check(Array(added.utf8) == Array((folder + "/top.txt").utf8), "add keeps folder bytes")
        }

        for f in [ArchiveFormat.sevenZip, .zip] {
            var o = CreateOptions(); o.format = f; o.password = f == .zip ? "p w -x" : "p é \"w"; o.encryptNames = f == .sevenZip
            let e = root.appendingPathComponent("enc." + f.fileExtension)
            try engine.create(e, from: [src], options: o, job: Job())
            let d = try out("enc\(f)")
            func ex(_ p: String?) -> SevenZipError? { error { _ = try engine.extract(e, paths: nil, to: d, password: p, job: Job()) } }
            if case .passwordRequired? = ex(nil) { check(true, "\(f) asks password") } else { check(false, "\(f) asks password") }
            if case .wrongPassword? = ex("no") { check(true, "\(f) wrong password") } else { check(false, "\(f) wrong password") }
            check(try fm.contentsOfDirectory(atPath: d.path).isEmpty, "\(f) nothing left after wrong password")
            check(ex(o.password) == nil, "\(f) right password")
            if f == .sevenZip {
                if case .passwordRequired? = error({ _ = try engine.list(e, password: nil, job: Job()) }) { check(true, "7z hidden names") } else { check(false, "7z hidden names") }
                try engine.add([src.appendingPathComponent("top.txt")], to: e, folder: "", password: o.password, encryptNames: true, job: Job())
                if case .passwordRequired? = error({ _ = try engine.list(e, password: nil, job: Job()) }) { check(true, "names stay hidden after add") } else { check(false, "names stay hidden after add") }
            }
            let l = try engine.list(e, password: o.password, job: Job())
            check(l.items.filter { !$0.isFolder && ($0.size ?? 0) > 0 && $0.path.hasSuffix("txt") }.allSatisfy { $0.isEncrypted }, "\(f) all encrypted")
        }

        // a downloaded archive
        let mark = Array("0083;00000000;Safari;".utf8)
        setxattr(arc.path, "com.apple.quarantine", mark, mark.count, 0, 0)
        let q = try engine.extract(arc, paths: ["src/top.txt"], to: out("q"), password: nil, job: Job()).urls[0]
        check(getxattr(q.path, "com.apple.quarantine", nil, 0, 0, 0) > 0, "quarantine is kept")

        // hostile name must not touch files outside of the staging folder
        let victim = root.appendingPathComponent("victim.txt")
        try Data("mine".utf8).write(to: victim)
        _ = error { _ = try engine.extract(arc, paths: ["../../victim.txt"], to: out("evil"), password: nil, job: Job()) }
        check(fm.fileExists(atPath: victim.path), "'..' is refused")

        try Data("not an archive".utf8).write(to: root.appendingPathComponent("bad.7z"))
        if case .failed(let m)? = error({ _ = try engine.list(root.appendingPathComponent("bad.7z"), password: nil, job: Job()) }) { check(true, "bad archive: " + m) } else { check(false, "bad archive") }

        let big = root.appendingPathComponent("big.bin")
        var data = Data(count: 30_000_000)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        try data.write(to: big)
        var o = CreateOptions(); o.volumeSizeMB = 10
        var seen: [Int] = []
        let job = Job(); job.onProgress = { seen.append($0) }
        let split = root.appendingPathComponent("split.7z")
        try engine.create(split, from: [big], options: o, job: job)
        check(fm.fileExists(atPath: split.path + ".001") && fm.fileExists(atPath: split.path + ".003"), "volumes")
        check(!seen.isEmpty && seen == seen.sorted(), "progress \(seen.prefix(6))…")
        check(error { try engine.test(URL(fileURLWithPath: split.path + ".001"), password: nil, job: Job()) } == nil, "test volumes")
        let cancel = Job()
        cancel.onProgress = { _ in cancel.cancel() }
        let c = root.appendingPathComponent("cancel.7z")
        if case .cancelled? = error({ try engine.create(c, from: [big], options: CreateOptions(), job: cancel) }) { check(true, "cancel") } else { check(false, "cancel") }
        check(!fm.fileExists(atPath: c.path) && !hidden(root), "cancel leaves nothing")

        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
