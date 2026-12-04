import CryptoKit
import Foundation

/// Stable identity for a local document or a directory of board files.
enum DocumentFingerprint {
    static func compute(of url: URL) throws -> String {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        var hasher = SHA256()
        func addFile(_ file: URL) throws {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            let size = try handle.seekToEnd()
            try handle.seek(toOffset: 0)
            hasher.update(data: Data(String(size).utf8) + Data([0]))
            var read: UInt64 = 0
            while let data = try handle.read(upToCount: 256 * 1024), !data.isEmpty {
                read += UInt64(data.count)
                hasher.update(data: data)
            }
            guard read == size else { throw CocoaError(.fileReadCorruptFile) }
        }

        if try url.resourceValues(forKeys: keys).isDirectory == true {
            hasher.update(data: Data("folder\0".utf8))
            var enumerationError: Error?
            let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys),
                                                           options: [.skipsHiddenFiles]) { _, error in
                enumerationError = error
                return false
            }
            guard let enumerator else { throw CocoaError(.fileReadUnknown) }
            let files = try enumerator.compactMap { entry -> URL? in
                guard let file = entry as? URL else { return nil }
                let metadata = try file.resourceValues(forKeys: keys)
                return metadata.isRegularFile == true && metadata.isSymbolicLink != true ? file : nil
            }.sorted { $0.path < $1.path }
            if let enumerationError { throw enumerationError }
            for file in files {
                let relative = file.pathComponents.dropFirst(url.pathComponents.count).joined(separator: "/")
                hasher.update(data: Data(relative.utf8) + Data([0]))
                try addFile(file)
            }
        } else {
            hasher.update(data: Data("file\0".utf8))
            try addFile(url)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
