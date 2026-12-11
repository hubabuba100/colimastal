import Foundation

enum TarCodecError: LocalizedError, Sendable {
    case invalidArchive
    case noRegularFileFound
    case fileNameTooLong(String)

    var errorDescription: String? {
        switch self {
        case .invalidArchive:
            return "Invalid or corrupted tar archive."
        case .noRegularFileFound:
            return "No regular file was found in the archive."
        case .fileNameTooLong(let name):
            return "File name '\(name)' exceeds the 100-byte tar header limit."
        }
    }
}

struct TarFileEntry: Sendable, Equatable {
    let name: String
    let data: Data
    let mode: Int
    let uid: Int
    let gid: Int
    let mtime: Int
}

/// Minimal POSIX `ustar` tar reader/writer for Docker Engine `/containers/{id}/archive` payloads.
enum TarCodec {
    private static let blockSize = 512

    /// Extracts the first regular file from a tar archive, skipping any PAX (`x`/`g`) metadata headers.
    static func extractSingleFile(from tarData: Data) throws -> TarFileEntry {
        var offset = 0
        let total = tarData.count

        while offset + blockSize <= total {
            let header = tarData[offset..<(offset + blockSize)]
            if header.allSatisfy({ $0 == 0 }) {
                break
            }

            let typeByte = header[header.startIndex + 156]
            let typeChar = Character(UnicodeScalar(typeByte))
            let size = parseOctal(header, range: 124..<136)
            let paddedSize = ((size + blockSize - 1) / blockSize) * blockSize
            let payloadStart = offset + blockSize
            let payloadEnd = payloadStart + size

            guard payloadEnd <= total else {
                throw TarCodecError.invalidArchive
            }

            // Skip PAX extended headers ('x', 'g') or GNU longname ('L')
            if typeChar == "x" || typeChar == "g" || typeChar == "L" || typeChar == "K" {
                offset = payloadStart + paddedSize
                continue
            }

            if typeChar == "0" || typeByte == 0 {
                let name = parseString(header, range: 0..<100)
                let mode = parseOctal(header, range: 100..<108)
                let uid = parseOctal(header, range: 108..<116)
                let gid = parseOctal(header, range: 116..<124)
                let mtime = parseOctal(header, range: 136..<148)
                let payload = tarData.subdata(in: payloadStart..<payloadEnd)
                return TarFileEntry(
                    name: name,
                    data: payload,
                    mode: mode == 0 ? 0o644 : mode,
                    uid: uid,
                    gid: gid,
                    mtime: mtime
                )
            }

            offset = payloadStart + paddedSize
        }

        throw TarCodecError.noRegularFileFound
    }

    /// Creates a POSIX `ustar` tar archive containing a single regular file.
    static func archiveSingleFile(
        name: String,
        data: Data,
        mode: Int = 0o644,
        uid: Int = 0,
        gid: Int = 0,
        mtime: Int = Int(Date().timeIntervalSince1970)
    ) throws -> Data {
        let nameBytes = Array(name.utf8)
        guard nameBytes.count <= 100 else {
            throw TarCodecError.fileNameTooLong(name)
        }

        var header = Data(count: blockSize)

        // 0..<100: name
        header.replaceSubrange(0..<nameBytes.count, with: nameBytes)

        // 100..<108: mode
        writeOctal(mode & 0o7777, width: 7, into: &header, offset: 100)
        // 108..<116: uid
        writeOctal(uid, width: 7, into: &header, offset: 108)
        // 116..<124: gid
        writeOctal(gid, width: 7, into: &header, offset: 116)
        // 124..<136: size
        writeOctal(data.count, width: 11, into: &header, offset: 124)
        // 136..<148: mtime
        writeOctal(mtime, width: 11, into: &header, offset: 136)

        // 148..<156: chksum placeholder (8 spaces)
        for i in 148..<156 {
            header[i] = 0x20
        }

        // 156: typeflag '0'
        header[156] = UInt8(ascii: "0")

        // 257..<263: magic "ustar\0"
        let magic = Array("ustar\0".utf8)
        header.replaceSubrange(257..<(257 + magic.count), with: magic)

        // 263..<265: version "00"
        header[263] = UInt8(ascii: "0")
        header[264] = UInt8(ascii: "0")

        // Compute unsigned byte checksum
        let checksum = header.reduce(0) { $0 + Int($1) }
        let chkStr = String(format: "%06o\0 ", checksum)
        let chkBytes = Array(chkStr.utf8)
        header.replaceSubrange(148..<(148 + chkBytes.count), with: chkBytes)

        var archive = Data()
        archive.append(header)
        archive.append(data)

        let remainder = data.count % blockSize
        if remainder != 0 {
            archive.append(Data(count: blockSize - remainder))
        }

        // Two 512-byte zero blocks to mark end of archive
        archive.append(Data(count: blockSize * 2))
        return archive
    }

    private static func parseString(_ data: Data, range: Range<Int>) -> String {
        let slice = data[(data.startIndex + range.lowerBound)..<(data.startIndex + range.upperBound)]
        let bytes = slice.prefix(while: { $0 != 0 })
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func parseOctal(_ data: Data, range: Range<Int>) -> Int {
        let str = parseString(data, range: range).trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
        return Int(str, radix: 8) ?? 0
    }

    private static func writeOctal(_ value: Int, width: Int, into header: inout Data, offset: Int) {
        let octal = String(value, radix: 8)
        let padded = String(repeating: "0", count: max(0, width - octal.count)) + octal
        let bytes = Array(padded.suffix(width).utf8)
        header.replaceSubrange(offset..<(offset + bytes.count), with: bytes)
        header[offset + width] = 0
    }
}
