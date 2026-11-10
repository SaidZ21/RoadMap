import Foundation
import Compression

/// Минимальный читатель ZIP (stored + deflate) для распаковки EPUB без сторонних библиотек.
/// ZIP64 и шифрование не поддерживаются — такие файлы отклоняются с понятной ошибкой.
struct ZipArchive {
    struct Entry {
        let path: String
        let method: Int
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
        let isEncrypted: Bool
        var isDirectory: Bool { path.hasSuffix("/") }
    }

    enum ZipError: LocalizedError {
        case notZip, corrupted, unsupported(String)
        var errorDescription: String? {
            switch self {
            case .notZip: "Файл не является ZIP-архивом."
            case .corrupted: "Архив повреждён."
            case .unsupported(let what): "Архив не поддерживается: \(what)."
            }
        }
    }

    private let data: Data
    let entries: [Entry]

    init(url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        self.data = data
        let count = data.count
        guard count >= 22 else { throw ZipError.notZip }

        // Запись End of Central Directory ищется с конца файла.
        var eocd = -1
        var i = count - 22
        let lowest = max(0, count - 22 - 65_535)
        while i >= lowest {
            if data[i] == 0x50, data[i + 1] == 0x4b, data[i + 2] == 0x05, data[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.notZip }

        let total = Self.u16(data, eocd + 10)
        let dirSize = Self.u32(data, eocd + 12)
        let dirOffset = Self.u32(data, eocd + 16)
        if total == 0xFFFF || dirOffset == 0xFFFF_FFFF { throw ZipError.unsupported("ZIP64") }
        guard dirOffset + dirSize <= count else { throw ZipError.corrupted }

        var list: [Entry] = []
        list.reserveCapacity(total)
        var p = dirOffset
        for _ in 0..<total {
            guard p + 46 <= count, Self.u32(data, p) == 0x0201_4b50 else { throw ZipError.corrupted }
            let flags = Self.u16(data, p + 8)
            let method = Self.u16(data, p + 10)
            let csize = Self.u32(data, p + 20)
            let usize = Self.u32(data, p + 24)
            let nameLen = Self.u16(data, p + 28)
            let extraLen = Self.u16(data, p + 30)
            let commentLen = Self.u16(data, p + 32)
            let offset = Self.u32(data, p + 42)
            guard p + 46 + nameLen <= count else { throw ZipError.corrupted }
            let nameData = data.subdata(in: (p + 46)..<(p + 46 + nameLen))
            let name = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1) ?? ""
            if csize == 0xFFFF_FFFF || usize == 0xFFFF_FFFF || offset == 0xFFFF_FFFF { throw ZipError.unsupported("ZIP64") }
            list.append(Entry(path: name, method: method, compressedSize: csize, uncompressedSize: usize,
                              localHeaderOffset: offset, isEncrypted: flags & 1 == 1))
            p += 46 + nameLen + extraLen + commentLen
        }
        entries = list
    }

    func entry(named path: String) -> Entry? { entries.first { $0.path == path } }

    func extract(_ entry: Entry) throws -> Data {
        if entry.isEncrypted { throw ZipError.unsupported("шифрование") }
        let h = entry.localHeaderOffset
        guard h + 30 <= data.count, Self.u32(data, h) == 0x0403_4b50 else { throw ZipError.corrupted }
        let start = h + 30 + Self.u16(data, h + 26) + Self.u16(data, h + 28)
        let end = start + entry.compressedSize
        guard start <= end, end <= data.count else { throw ZipError.corrupted }
        let payload = data.subdata(in: start..<end)

        switch entry.method {
        case 0:
            return payload
        case 8:
            let size = entry.uncompressedSize
            if size == 0 { return Data() }
            guard size < 1_000_000_000 else { throw ZipError.unsupported("слишком большой файл") }
            var output = Data(count: size)
            let written = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
                payload.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                    guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
                          let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(d, size, s, payload.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard written == size else { throw ZipError.corrupted }
            return output
        default:
            throw ZipError.unsupported("метод сжатия \(entry.method)")
        }
    }

    /// Распаковывает весь архив в папку. Пути с выходом за пределы папки отбрасываются.
    func extractAll(to directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        for entry in entries where !entry.isDirectory {
            guard let safe = Self.safePath(entry.path) else { continue }
            let target = directory.appendingPathComponent(safe)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try extract(entry).write(to: target, options: .atomic)
        }
    }

    static func safePath(_ path: String) -> String? {
        let parts = path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map(String.init)
        guard !parts.isEmpty, !parts.contains(".."), !path.hasPrefix("/") else { return nil }
        return parts.filter { $0 != "." }.joined(separator: "/")
    }

    private static func u16(_ d: Data, _ o: Int) -> Int {
        Int(d[o]) | Int(d[o + 1]) << 8
    }
    private static func u32(_ d: Data, _ o: Int) -> Int {
        Int(d[o]) | Int(d[o + 1]) << 8 | Int(d[o + 2]) << 16 | Int(d[o + 3]) << 24
    }
}
