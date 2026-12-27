import Foundation
import NativeAdb
import Testing
@testable import NearsideCore

@Suite struct PhoneFilesTests {
    @Test func onlyTheRootsAndBelow() {
        #expect(PhoneFiles.allowed("/sdcard/Download"))
        #expect(PhoneFiles.allowed("/sdcard/Documents/Receipts 2026"))
        #expect(!PhoneFiles.allowed("/sdcard"))
        #expect(!PhoneFiles.allowed("/sdcard/DownloadX"))
        #expect(!PhoneFiles.allowed("/sdcard/Download/../DCIM"))
        #expect(!PhoneFiles.allowed("/sdcard/Download/./a"))
        #expect(!PhoneFiles.allowed("/sdcard/Download//a"))
        #expect(!PhoneFiles.allowed("/data/local/tmp"))
    }

    /// An accent after a "'" makes it another character to Swift, not to a shell.
    @Test func quotingHoldsWhateverFollows() throws {
        for mark in ["", "\u{301}", "\u{200D}", "\u{FE0F}", "\u{20DD}", "\r\n"] {
            #expect(Array(Adb.shellQuote("a'\(mark)b").utf8) == Array("'a'\\''\(mark)b'".utf8))
            #if !os(Windows) // it has no sh to try it in
            let name = "a'\(mark);echo ran;'\(mark)$(echo ran)"
            let shell = Process(), out = Pipe()
            shell.executableURL = URL(fileURLWithPath: "/bin/sh")
            shell.arguments = ["-c", "printf %s \(Adb.shellQuote(name))"]
            shell.standardOutput = out
            try shell.run()
            let said = out.fileHandleForReading.readDataToEndOfFile()
            #expect(said == Data(name.utf8), "\(mark.unicodeScalars.map(\.value))")
            #endif
            #expect(!PhoneFiles.allowed("/sdcard/Download/../\(mark)x"))
            #expect(!PhoneFiles.allowed("/sdcard/Download/x/..\(mark == "" ? "" : "/")\(mark)"))
        }
    }

    @Test func foldersFirstThenNewestFiles() {
        let day: TimeInterval = 86_400
        let listed = [
            AdbConnection.Entry(name: "old.pdf", mode: 0o100644, size: 10, modified: Date(timeIntervalSince1970: day)),
            AdbConnection.Entry(name: "new.pdf", mode: 0o100644, size: 20, modified: Date(timeIntervalSince1970: 2 * day)),
            AdbConnection.Entry(name: "Zip", mode: 0o040755, size: 0, modified: Date()),
            AdbConnection.Entry(name: "art", mode: 0o040755, size: 0, modified: Date()),
            AdbConnection.Entry(name: ".hidden", mode: 0o100644, size: 1, modified: Date()),
            AdbConnection.Entry(name: "link", mode: 0o120777, size: 1, modified: Date()),
        ]
        let shown = PhoneFiles.entries(listed, in: "/sdcard/Download")
        #expect(shown.map(\.name) == ["art", "Zip", "new.pdf", "old.pdf"])
        #expect(shown[2].path == "/sdcard/Download/new.pdf" && shown[2].size == 20 && !shown[2].isFolder)
    }
}
