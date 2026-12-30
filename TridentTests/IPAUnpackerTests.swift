import Foundation
import Testing
@testable import Trident

/// Unpacks into `box/out`; `box` stands for the rest of the disk and must stay as it is.
struct IPAUnpackerTests {
    let box: URL
    let out: URL

    init() throws {
        box = try makeTestFolder("IPAUnpackerTests")
        out = box.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }

    @discardableResult
    func unpack(_ data: Data, limits: IPAUnpacker.Limits = .init()) throws -> URL {
        let ipa = try FakeIPA.write(data, to: box.appendingPathComponent("test.ipa"))
        return try IPAUnpacker.unpack(ipa, into: out, limits: limits)
    }
    @discardableResult
    func unpack(_ entries: [ZipBuilder.Entry], limits: IPAUnpacker.Limits = .init()) throws -> URL {
        try unpack(ZipBuilder.zip(entries), limits: limits)
    }

    /// What is next to the output folder: only the .ipa itself, whatever a hostile file tried.
    func expectNothingOutside(_ comment: Comment? = nil) throws {
        #expect(try FileManager.default.contentsOfDirectory(atPath: box.path).sorted() == ["out", "test.ipa"], comment)
    }

    // MARK: A good file

    /// The signature must be as valid as before, for the two tools that make most .ipa files.
    @Test(arguments: ["ditto", "zip"])
    func aSignedAppStaysSignedWithItsModesLinksAndDates(tool: String) async throws {
        func run(_ path: String, _ arguments: [String]) async throws -> String {
            let result = try await ProcessRunner.run(executable: URL(fileURLWithPath: path), arguments: arguments)
            #expect(result.succeeded, "\(path): \(result.output)")
            return result.output
        }
        let fm = FileManager.default
        let source = box.appendingPathComponent("source"), app = source.appendingPathComponent("Payload/Lumen.app")
        try fm.createDirectory(at: app.appendingPathComponent("Assets/多語"), withIntermediateDirectories: true)
        try FakeIPA.plist().write(to: app.appendingPathComponent("Info.plist"))
        try fm.copyItem(atPath: "/usr/bin/true", toPath: app.appendingPathComponent("Lumen").path)
        try Data("profile".utf8).write(to: app.appendingPathComponent("embedded.mobileprovision"))
        try Data(repeating: 7, count: 3_000_000).write(to: app.appendingPathComponent("Assets/big.bin"))
        try Data("你好".utf8).write(to: app.appendingPathComponent("Assets/多語/問候.txt"))
        try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: app.appendingPathComponent("Assets/big.bin").path)
        try fm.createSymbolicLink(atPath: app.appendingPathComponent("Assets/current").path, withDestinationPath: "多語")
        _ = try await run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        // ditto stores this as a file "._Info.plist", which must not end up in the app.
        _ = try await run("/usr/bin/xattr", ["-w", "com.example.note", "hello", app.appendingPathComponent("Info.plist").path])
        let resources = app.appendingPathComponent("_CodeSignature/CodeResources")
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_750_000_001)], ofItemAtPath: resources.path)

        let ipa = box.appendingPathComponent("test.ipa")
        if tool == "ditto" {
            _ = try await run("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.deletingLastPathComponent().path, ipa.path])
        } else {
            _ = try await run("/bin/sh", ["-c", "cd \"$1\" && /usr/bin/zip -qry \"$2\" Payload", "sh", source.path, ipa.path])
        }
        let unpacked = try IPAUnpacker.unpack(ipa, into: out)

        _ = try await run("/usr/bin/codesign", ["--verify", "--strict", "--deep", app.path])
        _ = try await run("/usr/bin/codesign", ["--verify", "--strict", "--deep", unpacked.path])
        func hash(_ url: URL) async throws -> String? {
            try await run("/usr/bin/codesign", ["-dvvv", url.path]).split(separator: "\n").first { $0.hasPrefix("CDHash=") }.map(String.init)
        }
        let before = try await hash(app), after = try await hash(unpacked)
        #expect(before != nil && before == after)

        func listing(_ url: URL) throws -> [String] {
            try fm.subpathsOfDirectory(atPath: url.path).sorted().map { path in
                let full = url.appendingPathComponent(path).path
                let a = try fm.attributesOfItem(atPath: full)
                let isLink = a[.type] as? FileAttributeType == .typeSymbolicLink
                let mode = isLink ? "" : String((a[.posixPermissions] as! NSNumber).intValue, radix: 8)
                return "\(path) \(mode) \(isLink ? try fm.destinationOfSymbolicLink(atPath: full) : "")"
            }
        }
        #expect(try listing(app) == listing(unpacked))
        #expect(fm.contentsEqual(atPath: app.appendingPathComponent("Assets/big.bin").path, andPath: unpacked.appendingPathComponent("Assets/big.bin").path))
        // The build's date is this file's: it must not become the time of unpacking.
        #expect(AppBundleInfo.buildDate(of: unpacked) == Date(timeIntervalSince1970: 1_750_000_001))
    }

    @Test func onlyTheAppIsWrittenAndCompressedFilesAreRead() throws {
        let text = Data(String(repeating: "Lumen ", count: 200_000).utf8)
        let app = try unpack(FakeIPA.app() + [.init(name: "Payload/Lumen.app/long.txt", data: text, compress: true),
                                              .file("Symbols/A.symbols"), .file("SwiftSupport/iphoneos/lib.dylib"), .file("__MACOSX/Payload/._Lumen.app"),
                                              .file("Payload/._Lumen.app"), .file("Payload/.DS_Store")])
        #expect(app.path == out.path + "/Payload/Lumen.app")
        #expect(try Data(contentsOf: app.appendingPathComponent("long.txt")) == text)
        #expect(try FileManager.default.subpathsOfDirectory(atPath: out.path).allSatisfy { $0 == "Payload" || $0.hasPrefix("Payload/Lumen.app") })
        #expect(try AppBundleInfo.read(appURL: app).versionText == "4.2.0 (318)")
    }

    @Test func setUserIDIsRemovedAndDatesInTheFutureAreNotKept() throws {
        var entries = FakeIPA.app()
        entries.append(.file("Payload/Lumen.app/tool", mode: 0o104755))
        for i in entries.indices { entries[i].modified = Date().addingTimeInterval(86_400) }
        let app = try unpack(entries)
        var info = stat()
        #expect(lstat(app.appendingPathComponent("tool").path, &info) == 0 && info.st_mode & 0o7777 == 0o755)
        // Else the build would count as "still being written" for a day.
        #expect(try #require(AppBundleInfo.buildDate(of: app)) <= Date())
    }

    /// Only what ditto adds is left out, not every file with such a name.
    @Test func filesThatOnlyLookLikeAppleDoublesAreKept() throws {
        let double = Data([0x00, 0x05, 0x16, 0x07, 0, 2])
        let app = try unpack(FakeIPA.app() + [.init(name: "Payload/Lumen.app/._Info.plist", data: double), .file("Payload/Lumen.app/._Lumen", "text"),
                                              .init(name: "Payload/Lumen.app/._alone", data: double)])
        // FileManager's listings leave out such names, so ask for each one.
        let names = ["._Info.plist", "._Lumen", "._alone"].filter { access(app.appendingPathComponent($0).path, F_OK) == 0 }
        #expect(names == ["._Lumen", "._alone"])
    }

    // MARK: Leaving the folder

    @Test(arguments: ["../evil", "Payload/../../evil", "/private/tmp/trident-evil", "Payload/Lumen.app/../../../evil",
                      "Payload//Lumen.app/evil", "Payload/./evil", "Payload/Lumen.app/..", "Payload/Lumen.app/a\0b", "..", "/", ""])
    func aPathOutsideTheFolderIsRefused(path: String) throws {
        #expect(throws: IPAError.unsafePath(path)) { try unpack(FakeIPA.app() + [.file(path)]) }
        try expectNothingOutside()
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).isEmpty)   // refused before writing
        #expect(!FileManager.default.fileExists(atPath: "/private/tmp/trident-evil"))
    }

    /// A combining character next to a "/" makes one `Character` of both, and a check of characters
    /// then misses the separator the system sees.
    @Test(arguments: ["Payload/Lumen.app/../\u{301}evil", "Payload/Lumen.app/a\u{600}/../evil", "../\u{301}evil",
                      "Payload/Lumen.app/a\u{600}/../\u{301}evil", "Payload\u{600}/../Payload/Lumen.app/evil",
                      "Payload/\u{301}Lumen.app/evil", "Payload/Lumen.app/a/\u{301}evil"])
    func aSeparatorHiddenByACombiningCharacterIsRefused(path: String) throws {
        #expect(throws: IPAError.unsafePath(path)) { try unpack(FakeIPA.app() + [.file(path)]) }
        try expectNothingOutside()
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).isEmpty)   // refused before writing
    }

    /// Used to end the program: one call per folder. Runs with a large stack, so that without the
    /// check this fails instead of stopping all tests.
    @Test func aPathOfThousandsOfFoldersIsRefused() async throws {
        let path = "Payload/Lumen.app/" + String(repeating: "a/", count: 5_000) + "x"
        let ipa = try FakeIPA.write(FakeIPA.app() + [.file(path)], to: box.appendingPathComponent("test.ipa"))
        let error: Error? = await withCheckedContinuation { continuation in
            let thread = Thread { [out] in
                do { _ = try IPAUnpacker.unpack(ipa, into: out); continuation.resume(returning: nil) } catch { continuation.resume(returning: error) }
            }
            thread.stackSize = 512 << 20
            thread.start()
        }
        #expect(error as? IPAError == .unsafePath(path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).isEmpty)
    }

    @Test(arguments: ["/private/tmp", "../../..", "../../../test.ipa", "a/../../../..", "missing", "self", ""])
    func aLinkThatEndsOutsideTheAppIsRefused(target: String) throws {
        #expect(throws: IPAError.unsafeLink("Payload/Lumen.app/self")) {
            try unpack(FakeIPA.app() + [.link("Payload/Lumen.app/self", to: target)])
        }
        try expectNothingOutside()
    }

    /// Each link looks fine alone by its text; followed one after the other they leave the app.
    @Test func linksThatLeaveOnlyTogetherAreRefused() throws {
        #expect(throws: IPAError.unsafeLink("Payload/Lumen.app/x/second")) {
            try unpack(FakeIPA.app() + [.folder("Payload/Lumen.app/x"), .folder("Payload/Lumen.app/x/y"),
                                        .link("Payload/Lumen.app/x/y/first", to: "../.."),
                                        .link("Payload/Lumen.app/x/second", to: "y/first/..")])
        }
    }

    @Test(arguments: ["Payload/Lumen.app/door/evil", "Payload/Lumen.app/DOOR/deep/evil"], [true, false])
    func aFileIsNeverWrittenThroughALink(path: String, linkFirst: Bool) throws {
        let link = ZipBuilder.Entry.link("Payload/Lumen.app/door", to: box.path), file = ZipBuilder.Entry.file(path)
        #expect(throws: IPAError.unsafeLink(path)) { try unpack(FakeIPA.app() + (linkFirst ? [link, file] : [file, link])) }
        try expectNothingOutside()
    }

    /// The app folder itself as a link to a real app elsewhere.
    @Test func anAppThatIsALinkIsRefused() throws {
        #expect(throws: IPAError.unsafeLink("Payload/Lumen.app")) { try unpack([.link("Payload/Lumen.app", to: "/Applications")]) }
        #expect(throws: IPAError.notAnIOSApp) { try unpack([.file("Payload/Lumen.app")]) }
    }

    @Test func aLinkInPlaceOfPayloadIsNotUsed() throws {
        let app = try unpack([.link("Payload", to: box.path)] + FakeIPA.app().dropFirst())
        #expect(app.path.hasPrefix(out.path + "/Payload/"))
        try expectNothingOutside()
    }

    @Test func devicesAndTwoEntriesWithOneNameAreRefused() throws {
        #expect(throws: IPAError.unsupported) { try unpack(FakeIPA.app() + [.file("Payload/Lumen.app/pipe", mode: 0o010644)]) }
        #expect(throws: IPAError.damaged) { try unpack(FakeIPA.app() + [.file("Payload/Lumen.app/info.PLIST")]) }
    }

    // MARK: Size

    @Test func anUnpackedSizeFarTooLargeIsRefusedBeforeWriting() throws {
        var bomb = ZipBuilder.Entry.file("Payload/Lumen.app/bomb")
        bomb.declaredSize = 0xFFFF_FFF0
        var second = bomb
        second.name += "2"
        #expect(throws: IPAError.tooLarge) { try unpack(FakeIPA.app() + [bomb, second]) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).isEmpty)
    }

    @Test func aHighCompressionRatioIsRefused() throws {
        let zeros = ZipBuilder.Entry(name: "Payload/Lumen.app/zeros", data: Data(count: 4 << 20), compress: true)
        var limits = IPAUnpacker.Limits()
        limits.ratioFloor = 1 << 20
        #expect(throws: IPAError.tooLarge) { try unpack(FakeIPA.app() + [zeros], limits: limits) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).isEmpty)
        try unpack(FakeIPA.app() + [zeros])     // small enough not to matter
    }

    /// The header says 10 bytes, the data gives 4 MB: stopped at the first piece too many.
    @Test func aSizeThatLiesIsStoppedWhileUnpacking() throws {
        var liar = ZipBuilder.Entry(name: "Payload/Lumen.app/liar", data: Data(count: 4 << 20), compress: true)
        liar.declaredSize = 10
        #expect(throws: IPAError.damaged) { try unpack(FakeIPA.app() + [liar]) }
        let size = try FileManager.default.attributesOfItem(atPath: out.path + "/Payload/Lumen.app/liar")[.size] as? Int
        #expect(size == 0)
    }

    /// Many entries that share the same data: each one counts.
    @Test func overlappingEntriesCountEachTime() throws {
        var entries = FakeIPA.app()
        let first = entries.count
        for i in 0..<50 {
            entries.append(.init(name: "Payload/Lumen.app/copy", data: Data(count: 1 << 20), compress: true, sameDataAs: i == 0 ? nil : first))
            entries[first + i].name += "\(i)"
        }
        var limits = IPAUnpacker.Limits()
        limits.totalSize = 40 << 20
        #expect(throws: IPAError.tooLarge) { try unpack(entries, limits: limits) }
    }

    @Test func tooManyEntriesAreRefused() throws {
        var limits = IPAUnpacker.Limits()
        limits.entries = 5
        #expect(throws: IPAError.tooLarge) { try unpack(FakeIPA.app(), limits: limits) }
    }

    /// Folders the zip does not list are made too, so they count.
    @Test func foldersThatAreNotListedCount() throws {
        let deep = (0..<4).map { ZipBuilder.Entry.file("Payload/Lumen.app/\($0)/" + String(repeating: "a/", count: 30) + "x") }
        var limits = IPAUnpacker.Limits()
        limits.entries = 100
        #expect(throws: IPAError.tooLarge) { try unpack(FakeIPA.app() + deep, limits: limits) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path).isEmpty)
        // Listed folders do not count twice.
        limits.entries = FakeIPA.app().count
        try unpack(FakeIPA.app(), limits: limits)
    }

    /// Both are read whole; the real ones are far smaller than the limit of 4 MB.
    @Test(arguments: ["Info.plist", "embedded.mobileprovision"])
    func aHugeInfoPlistOrProfileIsRefused(name: String) throws {
        var entries = FakeIPA.app()
        let i = try #require(entries.firstIndex { $0.name.hasSuffix("/" + name) })
        entries[i].data += Data(repeating: 0x20, count: 4 << 20)
        entries[i].compress = true
        #expect(throws: IPAError.tooLarge) { try unpack(entries) }
    }

    /// The size of a link says nothing about the file it leads to.
    @Test func aProfileThatIsALinkIsRefused() throws {
        let entries = FakeIPA.app(profile: false) + [.file("Payload/Lumen.app/real"), .link("Payload/Lumen.app/embedded.mobileprovision", to: "real")]
        #expect(throws: IPAError.unsupported) { try unpack(entries) }
    }

    /// Opening a named pipe waits for a writer. Without `O_NONBLOCK` this fails after 5 seconds
    /// and then lets the open call end.
    @Test func aNamedPipeIsRefusedAtOnce() async throws {
        let pipe = box.appendingPathComponent("test.ipa")
        #expect(mkfifo(pipe.path, 0o600) == 0)
        let done = DispatchSemaphore(value: 0)
        let result = Task.detached { [out] in
            defer { done.signal() }
            return Result { try IPAUnpacker.unpack(pipe, into: out) }
        }
        let inTime = await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: done.wait(timeout: .now() + 5) == .success) }
        }
        #expect(inTime)
        if !inTime { close(open(pipe.path, O_RDWR | O_NONBLOCK)) }
        let outcome = await result.value
        #expect(throws: IPAError.unreadable) { try outcome.get() }
    }

    // MARK: Damaged files

    @Test func aCutOffOrForeignFileIsDamaged() throws {
        let good = ZipBuilder.zip(FakeIPA.app())
        for length in [0, 10, 100, good.count / 2, good.count - 23, good.count - 1] {
            #expect(throws: IPAError.damaged, "\(length) bytes") { try unpack(Data(good.prefix(length))) }
        }
        #expect(throws: IPAError.damaged) { try unpack(Data(repeating: 0x50, count: 5_000)) }
    }

    @Test func aWrongChecksumIsDamaged() throws {
        var bad = ZipBuilder.Entry.file("Payload/Lumen.app/a")
        bad.crc = 1
        #expect(throws: IPAError.damaged) { try unpack(FakeIPA.app() + [bad]) }
    }

    /// The name is stored twice; a check of one and a write to the other would be fooled.
    @Test func twoDifferentNamesForOneEntryAreRefused() throws {
        var bad = ZipBuilder.Entry.file("Payload/Lumen.app/a")
        bad.localName = "Payload/../../../../b"
        #expect(throws: IPAError.damaged) { try unpack(FakeIPA.app() + [bad]) }
        try expectNothingOutside()
    }

    @Test func passwordsAndUnknownMethodsAreNamed() throws {
        var locked = ZipBuilder.Entry.file("Payload/Lumen.app/a"), odd = locked
        locked.flags = 1
        odd.method = 99
        #expect(throws: IPAError.encrypted) { try unpack(FakeIPA.app() + [locked]) }
        #expect(throws: IPAError.unsupported) { try unpack(FakeIPA.app() + [odd]) }
    }

    /// Random damage: an error or a good app, never a crash or a file elsewhere.
    @Test func randomDamageNeverLeavesTheFolder() throws {
        let good = ZipBuilder.zip(FakeIPA.app() + [.init(name: "Payload/Lumen.app/t", data: Data(String(repeating: "ab", count: 500).utf8), compress: true),
                                                   .link("Payload/Lumen.app/l", to: "t")])
        var random = SystemRandomNumberGenerator()
        for round in 0..<400 {
            var bytes = good
            for _ in 0..<Int.random(in: 1...4, using: &random) { bytes[Int.random(in: 0..<bytes.count, using: &random)] = .random(in: 0...255, using: &random) }
            let target = out.appendingPathComponent("\(round)")
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            let ipa = try FakeIPA.write(bytes, to: box.appendingPathComponent("test.ipa"))
            do { _ = try IPAUnpacker.unpack(ipa, into: target) } catch { #expect(error is IPAError, "\(error)") }
        }
        try expectNothingOutside()
    }

    // MARK: What is inside

    @Test func exactlyOneAppIsNeeded() throws {
        #expect(throws: IPAError.noApp) { try unpack([.folder("Payload"), .file("Payload/readme.txt")]) }
        #expect(throws: IPAError.noApp) { try unpack([.file("Lumen.app/Info.plist")]) }
        #expect(throws: IPAError.noApp) { try unpack([ZipBuilder.Entry]()) }
        #expect(throws: IPAError.severalApps(2)) { try unpack(FakeIPA.app() + FakeIPA.app(id: "com.example.quill", name: "Quill").dropFirst()) }
    }

    @Test func otherKindsOfAppsAreRefused() throws {
        #expect(throws: IPAError.notAnIOSApp) { try unpack([.init(name: "Payload/Mac.app/Contents/Info.plist", data: FakeIPA.plist())]) }
        try reset()
        #expect(throws: IPAError.notAnIOSApp) { try unpack(FakeIPA.app(platform: "appletvos")) }
        try reset()
        #expect(throws: IPAError.notAnIOSApp) { try unpack(FakeIPA.app().filter { $0.name != "Payload/Lumen.app/Lumen" }) }
        try reset()
        #expect(throws: IPAError.notSigned) { try unpack(FakeIPA.app(signed: false)) }
        try reset()
        #expect(throws: IPAError.noProfile) { try unpack(FakeIPA.app(profile: false)) }
    }

    /// A simulator app is a program that runs on this Mac, so it is not taken from a file that may
    /// come from anywhere. One that does not say what it is for could be one.
    @Test func onlyAppsForDevicesAreTaken() throws {
        #expect(throws: IPAError.simulatorApp) { try unpack(FakeIPA.app(platform: "iphonesimulator", profile: false)) }
        try reset()
        #expect(throws: IPAError.notAnIOSApp) { try unpack(FakeIPA.app(platform: nil)) }
    }

    @Test func aBundleIDThatIsNotOneIsRefused() throws {
        #expect(throws: IPAError.badBundleID("--json-output=/tmp/x")) { try unpack(FakeIPA.app(id: "--json-output=/tmp/x")) }
    }

    /// The reason shows the path from the file, not what the path makes of the text around it.
    @Test func aRefusedPathIsShownCleanedAndShort() {
        let path = "Payload/Lu\u{202E}m\nen.app/../../evil"
        #expect(IPAError.unsafePath(path).message == IPAError.unsafePath("Payload/Lumen.app/../../evil").message)
        #expect(IPAError.unsafeLink(path).message == IPAError.unsafeLink("Payload/Lumen.app/../../evil").message)
        #expect(IPAError.unsafePath("e" + String(repeating: "\u{301}", count: 60_000)).message.unicodeScalars.count < 300)
        #expect(IPAError.unsafePath(String(repeating: "a", count: 70) + "/end").message.contains("(…" + String(repeating: "a", count: 56) + "/end)"))
    }

    /// Some tools list no folders. The app must not look as if it were still being written.
    @Test func anAppWithoutFolderEntriesIsReadyAtOnce() throws {
        let ipa = try FakeIPA.write(FakeIPA.app().filter { !$0.name.hasSuffix("/") }, to: box.appendingPathComponent("test.ipa"))
        let app = try IPAUnpacker.unpack(ipa, into: out, now: Date().addingTimeInterval(-BuildScanner.settleTime))
        #expect(RetryRules.read(appURL: app) != .unreadable)
    }

    private func reset() throws {
        try FileManager.default.removeItem(at: out)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }

    @Test func cancellingStopsIt() async throws {
        let ipa = try FakeIPA.write(FakeIPA.app(), to: box.appendingPathComponent("test.ipa"))
        let task = Task.detached { [out] in
            while !Task.isCancelled { await Task.yield() }
            return try IPAUnpacker.unpack(ipa, into: out)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    /// Cancel also counts while the paths are being checked, before anything is written.
    @Test func cancellingStopsTheChecks() async throws {
        let ipa = try FakeIPA.write(FakeIPA.app() + [.file("../evil")], to: box.appendingPathComponent("test.ipa"))
        let task = Task.detached { [out] in
            while !Task.isCancelled { await Task.yield() }
            return try IPAUnpacker.unpack(ipa, into: out)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
