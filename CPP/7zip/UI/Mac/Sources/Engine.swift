// Engine.swift - runs the bundled 7zz program and parses its output.

import Foundation

enum SevenZipError: LocalizedError {
    case passwordRequired
    case wrongPassword
    case cancelled
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .passwordRequired: return "This archive needs a password."
        case .wrongPassword: return "The password is not correct."
        case .cancelled: return "The operation was cancelled."
        case .failed(let message): return message
        }
    }
}

struct ArchiveItem {
    var path: String
    var isFolder = false
    var size: UInt64?
    var packedSize: UInt64?
    var modified = ""
    var crc = ""
    var method = ""
    var isEncrypted = false
}

struct ArchiveListing {
    var type = ""
    var properties: [(name: String, value: String)] = []
    var items: [ArchiveItem] = []
    var warning: String?
}

enum ArchiveFormat: Int, CaseIterable {
    case sevenZip, zip, tarGz, tarXz, tar

    var title: String {
        switch self {
        case .sevenZip: return "7z"
        case .zip: return "ZIP"
        case .tarGz: return "TAR.GZ"
        case .tarXz: return "TAR.XZ"
        case .tar: return "TAR (no compression)"
        }
    }
    var fileExtension: String {
        switch self {
        case .sevenZip: return "7z"
        case .zip: return "zip"
        case .tarGz: return "tar.gz"
        case .tarXz: return "tar.xz"
        case .tar: return "tar"
        }
    }
    var supportsPassword: Bool { self == .sevenZip || self == .zip }
    var supportsLevel: Bool { self != .tar }
}

struct CreateOptions {
    var format = ArchiveFormat.sevenZip
    var level = 5
    var password: String?
    var encryptNames = false
    var volumeSizeMB: Int?
    var skipDSStore = true
}

/// One running operation. `cancel` can be called from any thread.
final class Job {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false
    var onProgress: ((Int) -> Void)?

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        if let p = process, p.isRunning { p.interrupt() }
    }

    fileprivate func start(_ p: Process) throws {
        lock.lock(); defer { lock.unlock() }
        if cancelled { throw SevenZipError.cancelled }
        try p.run()
        process = p
    }
}

/// All methods block, so call them from a background queue.
final class Engine {
    let tool: URL
    private let fm = FileManager.default

    init(tool: URL) {
        self.tool = tool
        signal(SIGPIPE, SIG_IGN)
    }

    static let archiveExtensions: Set<String> = [
        "7z", "zip", "zipx", "rar", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "zst", "tzst",
        "lzma", "z", "lzh", "lha", "arj", "cab", "iso", "img", "dmg", "wim", "swm", "esd", "xar", "pkg",
        "cpio", "rpm", "deb", "jar", "war", "apk", "ipa", "chm", "msi", "vhd", "vhdx", "vmdk", "qcow2",
        "vdi", "squashfs", "001"
    ]

    static func looksLikeArchive(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            && !isDir.boolValue && archiveExtensions.contains(url.pathExtension.lowercased())
    }

    // MARK: Running 7zz

    private struct Output {
        var status: Int32
        var out: Data
        var err: String
    }

    private func run(_ arguments: [String], password: String?, currentDirectory: URL? = nil,
                     job: Job) throws -> Output {
        let p = Process()
        p.executableURL = tool
        // -scc / -scs: UTF-8 console and list files. -ssc: names are case-sensitive. -spd: no wildcards.
        p.arguments = [arguments[0], "-sccUTF-8", "-scsUTF-8", "-ssc", "-spd"] + arguments.dropFirst()
        p.environment = ["LC_ALL": "en_US.UTF-8", "PATH": "/usr/bin:/bin", "TMPDIR": NSTemporaryDirectory()]
        if let dir = currentDirectory { p.currentDirectoryURL = dir }
        let input = Pipe(), output = Pipe(), errors = Pipe()
        p.standardInput = input
        p.standardOutput = output
        p.standardError = errors
        try job.start(p)

        // The password goes through stdin: arguments are visible to other processes.
        if let password = password {
            // 7zz can ask again, when it opens the archive and then writes a new one
            let line = Data(String(repeating: password + "\n", count: 4).utf8)
            _ = line.withUnsafeBytes { write(input.fileHandleForWriting.fileDescriptor, $0.baseAddress, $0.count) }
        }
        try? input.fileHandleForWriting.close()

        var errData = Data()
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group) {
            errData = errors.fileHandleForReading.readDataToEndOfFile()
        }
        var outData = Data()
        let wantsProgress = arguments.contains("-bsp1")
        var last = -1
        while true {
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            if !wantsProgress {
                outData.append(chunk)
            } else if let percent = Engine.percent(in: String(decoding: chunk, as: UTF8.self)), percent != last {
                last = percent
                job.onProgress?(percent)
            }
        }
        group.wait()
        p.waitUntilExit()
        if job.isCancelled { throw SevenZipError.cancelled }
        return Output(status: p.terminationStatus, out: outData, err: String(decoding: errData, as: UTF8.self))
    }

    private static let percentRegex = try! NSRegularExpression(pattern: "(?:^|[\\r\\n\\x08])[ ]*(\\d{1,3})%")

    static func percent(in text: String) -> Int? {
        let ns = text as NSString
        guard let match = percentRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)).last,
              let value = Int(ns.substring(with: match.range(at: 1))), value <= 100 else { return nil }
        return value
    }

    /// Throws for password problems, and returns a message for other problems.
    private func problem(_ o: Output, password: String?) throws -> String? {
        if o.status == 0 { return nil }
        if password == nil && o.status == 255 { throw SevenZipError.passwordRequired }
        if o.err.range(of: "wrong password", options: .caseInsensitive) != nil {
            throw password == nil ? SevenZipError.passwordRequired : SevenZipError.wrongPassword
        }
        var lines: [String] = []
        for line in o.err.split(whereSeparator: \.isNewline) {
            let s = Engine.readable(String(line))
            if !s.isEmpty && !lines.contains(s) { lines.append(s) }
        }
        if lines.count > 12 { lines = Array(lines.prefix(12)) + ["…"] }
        return lines.isEmpty ? "7-Zip stopped with error code \(o.status)." : lines.joined(separator: "\n")
    }

    /// Removes the prefixes and folder names that 7zz prints for console users.
    private static func readable(_ line: String) -> String {
        var s = line.trimmingCharacters(in: .whitespaces)
        if ["ERROR:", "ERRORS:", "WARNING:", "WARNINGS:"].contains(s) { return "" }
        for prefix in ["ERROR: ", "Open ERROR: ", "WARNING: "] where s.hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count))
        }
        var parts: [String] = []
        for part in s.components(separatedBy: " : ") {
            let short = part.hasPrefix("/") ? (part as NSString).lastPathComponent : part
            if !parts.contains(short) { parts.append(short) }
        }
        if s.hasPrefix("/") && parts.count == 1 { return "" } // only the name of archive
        return parts.joined(separator: ": ")
    }

    private func requireSuccess(_ o: Output, password: String?) throws {
        if let message = try problem(o, password: password), o.status != 1 { throw SevenZipError.failed(message) }
    }

    // MARK: Listing

    func list(_ archive: URL, password: String?, job: Job) throws -> ArchiveListing {
        let o = try run(["l", "-slt", "--", archive.path], password: password, job: job)
        let message = try problem(o, password: password)
        var listing = Engine.parseListing(String(decoding: o.out, as: UTF8.self))
        if let message = message {
            if listing.type.isEmpty { throw SevenZipError.failed(message) }
            listing.warning = message
        }
        return listing
    }

    static func parseListing(_ text: String) -> ArchiveListing {
        var listing = ArchiveListing()
        var inHeader = false, inItems = false
        var item: ArchiveItem?
        var skip = false

        func flush() {
            if let i = item, !skip, !i.path.isEmpty { listing.items.append(i) }
            item = nil
            skip = false
        }

        for lineSub in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(lineSub)
            if !inItems {
                if line == "--" { inHeader = true; continue }
                if line == "----------" { inItems = true; continue }
                if inHeader, let r = line.range(of: " = ") {
                    let name = String(line[..<r.lowerBound]), value = String(line[r.upperBound...])
                    if name == "Type" { listing.type = value }
                    if !value.isEmpty { listing.properties.append((name, value)) }
                }
                continue
            }
            if line.isEmpty { flush(); continue }
            guard let r = line.range(of: " = ") else { continue }
            let name = line[..<r.lowerBound], value = String(line[r.upperBound...])
            if name == "Path" && item == nil { item = ArchiveItem(path: value); continue }
            switch name {
            case "Folder": if value == "+" { item?.isFolder = true }
            case "Attributes": if value.hasPrefix("D") { item?.isFolder = true }
            case "Size": item?.size = UInt64(value)
            case "Packed Size": item?.packedSize = UInt64(value)
            case "Modified": item?.modified = String(value.prefix(19))
            case "CRC": item?.crc = value
            case "Method": item?.method = value
            case "Encrypted": item?.isEncrypted = value == "+"
            case "Alternate Stream": if value == "+" { skip = true }
            default: break
            }
        }
        flush()
        return listing
    }

    // MARK: Extracting

    struct ExtractResult {
        var urls: [URL]
        var warning: String?
    }

    /// Extracts everything (`paths` is nil) or the given archive paths into `destination`.
    /// Existing files are never replaced: a number is added to the new name instead.
    func extract(_ archive: URL, paths: [String]?, to destination: URL, password: String?,
                 job: Job) throws -> ExtractResult {
        let staging = try makeStaging(in: destination)
        defer { remove(staging) }

        var arguments = ["x", "-y", "-bso0", "-bsp1", "-o" + staging.path]
        var listFile: URL?
        defer { if let f = listFile { try? fm.removeItem(at: f) } }
        if let paths = paths {
            let f = try writeListFile(paths)
            listFile = f
            arguments += ["-i@" + f.path]
        }
        let o = try run(arguments + ["--", archive.path], password: password, job: job)
        var warning = try problem(o, password: password)
        copyQuarantine(from: archive, to: staging)

        var results: [URL] = []
        if let paths = paths {
            var missing: [String] = []
            for path in paths {
                guard let source = safeLocation(of: path, in: staging) else { missing.append(path); continue }
                let target = uniqueURL(destination.appendingPathComponent(source.lastPathComponent))
                try fm.moveItem(at: source, to: target)
                results.append(target)
            }
            if !missing.isEmpty && warning == nil {
                warning = "These items could not be extracted by name. Try Extract All.\n"
                    + missing.prefix(10).joined(separator: "\n")
            }
        } else {
            let top = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
            if top.count == 1 {
                let target = uniqueURL(destination.appendingPathComponent(top[0].lastPathComponent))
                try fm.moveItem(at: top[0], to: target)
                results = [target]
            } else if top.count > 1 {
                let target = uniqueURL(destination.appendingPathComponent(Engine.baseName(of: archive)))
                try fm.moveItem(at: staging, to: target)
                results = [target]
            }
        }
        if results.isEmpty, let message = warning { throw SevenZipError.failed(message) }
        return ExtractResult(urls: results, warning: warning)
    }

    /// Finds an extracted item. An archive can contain ".." parts and symbolic links,
    /// so the result must be checked to be really inside of the staging folder.
    private func safeLocation(of path: String, in staging: URL) -> URL? {
        let parts = path.split(separator: "/").map(String.init)
        if parts.isEmpty || parts.contains("..") || parts.contains(".") { return nil }
        var url = staging
        for (n, part) in parts.enumerated() {
            url.appendPathComponent(part)
            guard let type = try? fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType else { return nil }
            if n + 1 < parts.count && type != .typeDirectory { return nil }
        }
        return url
    }

    func test(_ archive: URL, paths: [String]? = nil, password: String?, job: Job) throws {
        var arguments = ["t", "-bso0", "-bsp1"]
        var listFile: URL?
        defer { if let f = listFile { try? fm.removeItem(at: f) } }
        if let paths = paths {
            let f = try writeListFile(paths)
            listFile = f
            arguments += ["-i@" + f.path]
        }
        let o = try run(arguments + ["--", archive.path], password: password, job: job)
        if let message = try problem(o, password: password) { throw SevenZipError.failed(message) }
    }

    // MARK: Creating and changing

    /// Returns a warning, if some files could not be read.
    @discardableResult
    func create(_ destination: URL, from sources: [URL], options: CreateOptions, job: Job) throws -> String? {
        let folder = destination.deletingLastPathComponent()
        let staging = try makeStaging(in: folder)
        defer { remove(staging) }

        let password = options.format.supportsPassword ? options.password : nil
        var common = ["-bso0", "-bsp1", "-snl"]
        if options.skipDSStore { common.append("-xr!.DS_Store") }
        var packing = ["-mx=\(options.level)"]
        if let mb = options.volumeSizeMB { packing.append("-v\(mb)m") }
        let inputs = sources.map { $0.path }
        let output = staging.appendingPathComponent(destination.lastPathComponent)
        var warning: String?

        func pack(_ arguments: [String], password: String? = nil) throws {
            let o = try run(arguments, password: password, job: job)
            let message = try problem(o, password: password)
            // code 1 means that the archive is good, but some files were skipped
            if let message = message {
                if o.status != 1 { throw SevenZipError.failed(message) }
                warning = message
            }
        }

        switch options.format {
        case .sevenZip, .zip:
            var arguments = ["a", options.format == .zip ? "-tzip" : "-t7z"] + common + packing
            if password != nil {
                arguments.append("-p")
                if options.format == .zip { arguments.append("-mem=AES256") }
                else if options.encryptNames { arguments.append("-mhe=on") }
            }
            try pack(arguments + ["--", output.path] + inputs, password: password)
        case .tar:
            let volumes = options.volumeSizeMB.map { ["-v\($0)m"] } ?? []
            try pack(["a", "-ttar"] + common + volumes + ["--", output.path] + inputs)
        case .tarGz, .tarXz:
            var name = destination.lastPathComponent
            for suffix in [".gz", ".xz", ".tgz", ".txz"] where name.lowercased().hasSuffix(suffix) {
                name = String(name.dropLast(suffix.count))
                break
            }
            if !name.lowercased().hasSuffix(".tar") { name += ".tar" }
            let inner = staging.appendingPathComponent("tar", isDirectory: true)
            try fm.createDirectory(at: inner, withIntermediateDirectories: false)
            let tar = inner.appendingPathComponent(name)
            try pack(["a", "-ttar"] + common + ["--", tar.path] + inputs)
            let type = options.format == .tarGz ? "-tgzip" : "-txz"
            try pack(["a", type, "-bso0", "-bsp1"] + packing + ["--", output.path, tar.path])
            remove(inner)
        }

        let produced = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
        if options.volumeSizeMB == nil {
            // the save panel has already asked about replacing
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: output)
            } else {
                try fm.moveItem(at: output, to: destination)
            }
        } else {
            let targets = produced.map { folder.appendingPathComponent($0.lastPathComponent) }
            if let existing = targets.first(where: { fm.fileExists(atPath: $0.path) }) {
                throw SevenZipError.failed("“\(existing.lastPathComponent)” already exists. Choose another name.")
            }
            for (source, target) in zip(produced, targets) { try fm.moveItem(at: source, to: target) }
        }
        return warning
    }

    /// Adds files to `folder` ("" is the top level) of an existing archive.
    func add(_ sources: [URL], to archive: URL, folder: String, password: String?, encryptNames: Bool,
             job: Job) throws {
        var arguments = ["a", "-bso0", "-bsp1", "-snl", "-xr!.DS_Store"]
        if password != nil {
            arguments.append("-p")
            if encryptNames { arguments.append("-mhe=on") }
        }
        if folder.isEmpty {
            let o = try run(arguments + ["--", archive.path] + sources.map { $0.path }, password: password, job: job)
            return try requireSuccess(o, password: password)
        }
        // 7zz stores relative paths, so we make the same folders in temporary place
        if folder.split(separator: "/").contains("..") { throw SevenZipError.failed("Unsupported folder name.") }
        let staging = try makeStaging(in: fm.temporaryDirectory)
        defer { remove(staging) }
        // FileManager changes accented letters to decomposed form, and mkdir() keeps the name from archive
        var path = staging.path
        for part in folder.split(separator: "/") {
            path += "/" + part
            if mkdir(path, 0o755) != 0 { throw SevenZipError.failed(String(cString: strerror(errno))) }
        }
        let inner = URL(fileURLWithPath: path, isDirectory: true)
        for s in sources { try fm.copyItem(at: s, to: inner.appendingPathComponent(s.lastPathComponent)) }
        let list = try writeListFile(sources.map { folder + "/" + $0.lastPathComponent })
        defer { try? fm.removeItem(at: list) }
        let o = try run(arguments + ["-i@" + list.path, "--", archive.path], password: password,
                        currentDirectory: staging, job: job)
        try requireSuccess(o, password: password)
    }

    func delete(_ paths: [String], from archive: URL, password: String?, encryptNames: Bool, job: Job) throws {
        let list = try writeListFile(paths)
        defer { try? fm.removeItem(at: list) }
        var arguments = ["d", "-bso0", "-bsp1", "-i@" + list.path]
        if password != nil {
            arguments.append("-p")
            if encryptNames { arguments.append("-mhe=on") }
        }
        let o = try run(arguments + ["--", archive.path], password: password, job: job)
        try requireSuccess(o, password: password)
    }

    // MARK: Files

    private func makeStaging(in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(".7zip-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func remove(_ url: URL) {
        guard fm.fileExists(atPath: url.path) else { return }
        if (try? fm.removeItem(at: url)) != nil { return }
        // read-only folders from archive
        if let e = fm.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey]) {
            for case let u as URL in e
            where (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                chmod(u.path, 0o700)
            }
        }
        try? fm.removeItem(at: url)
    }

    private func writeListFile(_ paths: [String]) throws -> URL {
        let url = fm.temporaryDirectory.appendingPathComponent("7zip-list-" + UUID().uuidString + ".txt")
        // quotes keep leading and trailing spaces
        let text = paths.map { "\"" + $0 + "\"\n" }.joined()
        try Data(text.utf8).write(to: url, options: .withoutOverwriting)
        return url
    }

    /// Downloaded archives are marked by macOS. Extracted files must have the same mark for Gatekeeper.
    private func copyQuarantine(from archive: URL, to folder: URL) {
        let name = "com.apple.quarantine"
        var value = [UInt8](repeating: 0, count: 1024)
        let size = getxattr(archive.path, name, &value, value.count, 0, 0)
        guard size > 0, let e = fm.enumerator(at: folder, includingPropertiesForKeys: nil) else { return }
        for case let url as URL in e {
            let path = url.path
            if setxattr(path, name, value, size, 0, XATTR_NOFOLLOW) == 0 || errno != EACCES { continue }
            var st = stat()
            guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) != S_IFLNK else { continue }
            chmod(path, (st.st_mode & 0o7777) | S_IWUSR)
            setxattr(path, name, value, size, 0, XATTR_NOFOLLOW)
            chmod(path, st.st_mode & 0o7777)
        }
    }

    func uniqueURL(_ url: URL) -> URL {
        func exists(_ u: URL) -> Bool { (try? fm.attributesOfItem(atPath: u.path)) != nil }
        if !exists(url) { return url }
        let ext = url.pathExtension, base = url.deletingPathExtension().lastPathComponent
        var n = 2
        while true {
            let name = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            let candidate = url.deletingLastPathComponent().appendingPathComponent(name)
            if !exists(candidate) { return candidate }
            n += 1
        }
    }

    static func baseName(of archive: URL) -> String {
        var url = archive.deletingPathExtension()
        if ["tar", "7z", "zip"].contains(url.pathExtension.lowercased()) { url = url.deletingPathExtension() }
        return url.lastPathComponent
    }
}
