// ArchiveTree.swift - turns the flat list of archive items into folders.

import Foundation

struct ArchiveRow {
    var name: String
    var path: String
    var isFolder: Bool
    var size: UInt64
    var packedSize: UInt64?
    var modified: String
    var crc: String
    var method: String
    var isEncrypted: Bool
}

struct ArchiveTree {
    private(set) var folders: [String: [ArchiveRow]] = ["": []]
    private(set) var all: [ArchiveRow] = []
    private(set) var hasEncryptedItems = false

    init(_ items: [ArchiveItem]) {
        var positions: [String: (parent: String, index: Int)] = [:]
        var sizes: [String: UInt64] = [:]

        func parent(of path: String) -> String {
            guard let slash = path.lastIndex(of: "/") else { return "" }
            return String(path[..<slash])
        }
        func insert(_ row: ArchiveRow) {
            if row.isFolder, let p = positions[row.path] {
                folders[p.parent]![p.index] = row // real item replaces the folder made for its child
                return
            }
            let up = parent(of: row.path)
            if !up.isEmpty && positions[up] == nil {
                insert(ArchiveRow(name: ArchiveTree.name(of: up), path: up, isFolder: true, size: 0, packedSize: nil,
                                  modified: "", crc: "", method: "", isEncrypted: false))
            }
            folders[up, default: []].append(row)
            if row.isFolder {
                positions[row.path] = (up, folders[up]!.count - 1)
                if folders[row.path] == nil { folders[row.path] = [] }
            }
        }

        for item in items {
            var path = item.path
            while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
            if path.isEmpty || path == "/" || path == "." { continue }
            hasEncryptedItems = hasEncryptedItems || item.isEncrypted
            insert(ArchiveRow(name: ArchiveTree.name(of: path), path: path, isFolder: item.isFolder,
                              size: item.isFolder ? 0 : item.size ?? 0, packedSize: item.packedSize,
                              modified: item.modified, crc: item.crc, method: item.method,
                              isEncrypted: item.isEncrypted))
            if !item.isFolder, let size = item.size {
                var up = parent(of: path)
                while !up.isEmpty { sizes[up, default: 0] &+= size; up = parent(of: up) }
            }
        }
        for (path, position) in positions { folders[position.parent]![position.index].size = sizes[path] ?? 0 }
        all = folders.values.flatMap { $0 }
    }

    static func name(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        let name = path[path.index(after: slash)...]
        return name.isEmpty ? path : String(name)
    }
}
