// SPDX-License-Identifier: GPL-2.0-or-later
import Compression
import CryptoKit
import Foundation

/// The Android system the Kernarium runtime boots, as upstream publishes it: which one, where it is kept, and how the
/// four files the runtime reads come out of its archive.
///
/// It is the release made for the runtime in Frameworks/Kernarium (scripts/fetch_kernarium_frameworks.sh), so the two
/// change together.
enum KernariumRelease {
    static let name = "lineage24-mainline6.18-4k-20261201-los24-r33"
    static let archive = URL(string: "https://github.com/imxieyi/Kernarium/releases/download/andarium-1.2/\(name).tar.gz")!
    static let archiveSHA256 = "16213c57d17ddaeb0831e20f444428ea8ccb7e48ed7957f21c9b4057bdccc237"
    static let archiveBytes: Int64 = 1_095_840_504

    /// The archive and the unpacked system side by side, and room for Android's own first writes.
    static let bytesNeeded: Int64 = 4_000_000_000

    private static let manifest = "release-manifest.json"
    private static let files: Set<String> = [
        manifest, "boot/kernel-command-line.txt", "guest/system.img", "guest/partition-layout.json",
    ]

    static var root: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Kernarium", isDirectory: true)
    }
    static var directory: URL { root.appendingPathComponent(name, isDirectory: true) }
    /// Android's own storage. The runtime creates it at the first boot.
    static var dataDisk: URL { root.appendingPathComponent("guest-data.img") }

    static var installed: Bool {
        files.allSatisfy { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
    }

    /// Unpacks `source` into `destination`, which appears only once the whole archive has been read and is the one expected.
    static func unpack(_ source: URL, to destination: URL, sha256 expected: String = archiveSHA256) throws {
        let manager = FileManager.default
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".unpacking", isDirectory: true)
        try? manager.removeItem(at: staging)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }

        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let size = try input.seekToEnd()
        try input.seek(toOffset: 0)
        var hash = SHA256()
        let tar = TarReader(into: staging, wanted: files)
        let inflate = try OutputFilter(.decompress, using: .zlib) { data in
            if let data { try tar.read(data) }
        }
        // A gzip file is a header, one deflate stream and eight bytes of checksum; the filter takes the stream alone.
        var left = Int64(size) - 8
        var first = true
        while var chunk = try autoreleasepool(invoking: { try input.read(upToCount: 1 << 20) }), !chunk.isEmpty {
            hash.update(data: chunk)
            let count = Int64(chunk.count)
            if left < count { chunk = chunk.prefix(Int(max(left, 0))) }
            left -= count
            if first {
                chunk = chunk.dropFirst(try gzipHeaderLength(chunk))
                first = false
            }
            if !chunk.isEmpty { try autoreleasepool { try inflate.write(chunk) } }
        }
        try inflate.finalize()
        try tar.finish()

        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == expected else { throw problem("The download is not the release Husk expects. Try again.") }
        guard tar.written == files else { throw problem("The release is missing files Android needs.") }
        try? manager.removeItem(at: destination)
        try manager.moveItem(at: staging, to: destination)
    }

    private static func gzipHeaderLength(_ data: Data) throws -> Int {
        let bytes = [UInt8](data.prefix(4096))
        guard bytes.count > 18, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else { throw problem("The download is not an archive.") }
        let flags = bytes[3]
        var at = 10
        if flags & 0x04 != 0 { at += 2 + Int(bytes[10]) + Int(bytes[11]) << 8 }
        for flag in [UInt8(0x08), 0x10] where flags & flag != 0 {
            while at < bytes.count, bytes[at] != 0 { at += 1 }
            at += 1
        }
        if flags & 0x02 != 0 { at += 2 }
        guard at < bytes.count else { throw problem("The download is not an archive.") }
        return at
    }

    static func problem(_ text: String) -> NSError {
        NSError(domain: "husk.kernarium", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
    }
}

/// Reads a tar as it streams past and writes only the files asked for, by their path under the archive's one top directory.
private final class TarReader {
    private let destination: URL
    private let wanted: Set<String>
    private(set) var written: Set<String> = []

    private var header = Data()
    private var file: FileHandle?
    private var remaining: Int64 = 0
    private var padding: Int64 = 0

    init(into destination: URL, wanted: Set<String>) {
        self.destination = destination
        self.wanted = wanted
    }

    func read(_ data: Data) throws {
        var data = data[...]
        while !data.isEmpty {
            if remaining > 0 {
                let part = data.prefix(Int(min(remaining, Int64(data.count))))
                try file?.write(contentsOf: part)
                remaining -= Int64(part.count)
                data = data.dropFirst(part.count)
                if remaining == 0 { try closeFile() }
            } else if padding > 0 {
                let count = Int(min(padding, Int64(data.count)))
                padding -= Int64(count)
                data = data.dropFirst(count)
            } else {
                let part = data.prefix(512 - header.count)
                header.append(contentsOf: part)
                data = data.dropFirst(part.count)
                if header.count == 512 {
                    try open([UInt8](header))
                    header.removeAll(keepingCapacity: true)
                }
            }
        }
    }

    func finish() throws {
        guard remaining == 0, header.isEmpty else { throw KernariumRelease.problem("The download ended early. Try again.") }
    }

    private func open(_ block: [UInt8]) throws {
        guard block.contains(where: { $0 != 0 }) else { return }
        guard let size = Int64(text(block[124..<136]).trimmingCharacters(in: .whitespaces), radix: 8) else {
            throw KernariumRelease.problem("The archive could not be read.")
        }
        remaining = size
        padding = (512 - size % 512) % 512
        let prefix = text(block[345..<500])
        let path = (prefix.isEmpty ? "" : prefix + "/") + text(block[0..<100])
        let inside = path.split(separator: "/").drop { $0 == "." }.dropFirst().joined(separator: "/")
        guard block[156] == 0 || block[156] == UInt8(ascii: "0"), wanted.contains(inside) else { return }
        let url = destination.appendingPathComponent(inside)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url)
        file = try FileHandle(forWritingTo: url)
        written.insert(inside)
        if size == 0 { try closeFile() }
    }

    private func closeFile() throws {
        try file?.close()
        file = nil
    }

    private func text(_ bytes: ArraySlice<UInt8>) -> String {
        String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}
