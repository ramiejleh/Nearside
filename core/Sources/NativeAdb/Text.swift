import Foundation

// Swift compares text by whole characters: "'" followed by a combining accent is another character
// than "'", so searching for "'" misses it, and a file can have such a name. Where a single byte
// decides something (quoting, the parts of a path), these look at bytes.

public extension String {
    /// In single quotes for a shell.
    var shellQuoted: String { "'" + replacingByte(UInt8(ascii: "'"), with: "'\\''") + "'" }

    /// The names between its slashes, empty ones too.
    var pathParts: [String] { utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) } }

    private func replacingByte(_ byte: UInt8, with other: String) -> String {
        String(decoding: utf8.flatMap { $0 == byte ? Array(other.utf8) : [$0] }, as: UTF8.self)
    }
}
