import Foundation
import Testing
@testable import Trident

/// An .ipa through AppState: from the file to the page, and the life of the unpacked copy.
/// A throwaway store, made-up apps; nothing is installed.
@MainActor @Suite(.serialized)
struct AppStateIPATests {
    let store = SettingsStore.temporary()
    let state: AppState
    let folder: URL
    let fm = FileManager.default

    init() throws {
        state = AppState(settings: store, loadSettings: false)
        folder = try makeTestFolder("AppStateIPATests")
    }

    func ipa(_ name: String = "Lumen", id: String = "com.example.lumen", build: String = "318", age: TimeInterval = 60,
             extra: [ZipBuilder.Entry] = []) throws -> URL {
        try FakeIPA.write(FakeIPA.app(id: id, name: name, build: build) + extra, to: folder.appendingPathComponent("\(name).ipa"), age: age)
    }

    func wait(_ comment: Comment? = nil, until condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(condition(), comment)
    }
    func open(_ url: URL) async throws {
        state.selectApp(url, source: "test")
        try await wait("unpacked") { !state.isUnpacking }
    }
    var failure: String? { if case .failed(_, let message) = state.ipaStatus { return message }; return nil }

    @Test func theListRemembersTheIPAAndNeverTheUnpackedCopy() async throws {
        let url = try ipa()
        try await open(url)
        let app = try #require(state.appURL)
        #expect(state.appInfo?.versionText == "4.2.0 (318)" && state.currentBundleID == "com.example.lumen")
        #expect(UnpackStore.isUnpacked(appURL: app) && app.path.hasPrefix(state.unpackStore.root.path))
        #expect(state.sourceURL == url && state.ipaStatus == nil)
        #expect(LastSeenBuild.configuration(of: app) == ".ipa")
        #expect(state.roster.entry("com.example.lumen")?.preferredPath == url.path)
        #expect(store.defaults.string(forKey: AppState.lastAppPathKey) == url.path)
        let saved = store.defaults.dictionaryRepresentation().values.compactMap { $0 as? Data }.map { String(decoding: $0, as: UTF8.self) }
        #expect(!saved.contains { $0.contains("session-") })
        state.endUnpacking()
        #expect(!fm.fileExists(atPath: app.path))
    }

    @Test func leavingTheAppDeletesTheCopyAndComingBackGivesTheSameBuild() async throws {
        try await open(try ipa())
        let first = try #require(state.appURL), build = state.currentBuild
        state.roster.add(bundleID: "tidepool", displayName: "Tidepool", path: nil, now: Date())
        state.switchApp(to: "tidepool")
        #expect(!fm.fileExists(atPath: first.path) && state.appURL == nil && !state.isUnpacking)
        // The list still knows the version of the .ipa.
        #expect(state.newestBuild(of: try #require(state.roster.entry("com.example.lumen")))?.info.versionText == "4.2.0 (318)")
        state.switchApp(to: "com.example.lumen")
        #expect(state.isUnpacking)
        try await wait { !state.isUnpacking }
        #expect(state.currentBuild == build && fm.fileExists(atPath: first.path))    // Retry is not "a new build"
        state.endUnpacking()
    }

    @Test func theLastChoiceWinsOverAnUnpackingThatIsStillRunning() async throws {
        let big = [ZipBuilder.Entry(name: "Payload/Lumen.app/big", data: Data(repeating: 3, count: 40 << 20))]
        let slow = try ipa(extra: big), quick = try ipa("Quill", id: "com.example.quill")
        // Another .ipa.
        state.selectApp(slow, source: "test")
        try await open(quick)
        #expect(state.currentBundleID == "com.example.quill")
        // Another app of the list.
        state.roster.add(bundleID: "tidepool", displayName: "Tidepool", path: nil, now: Date())
        state.selectApp(slow, source: "test")
        state.switchApp(to: "tidepool")
        // Cancel.
        #expect(!state.isUnpacking)
        state.selectApp(slow, source: "test")
        state.cancelUnpackingByUser()
        try await Task.sleep(for: .seconds(1))
        #expect(state.currentBundleID == "tidepool" && state.roster.entry("com.example.lumen") == nil && state.ipaStatus == nil)
        // Nothing of the stopped ones stays behind.
        let sessions = BuildScanner.children(of: state.unpackStore.root)
        #expect(sessions.count == 1)
        try await wait("staging deleted") { BuildScanner.children(of: sessions[0]).map(\.lastPathComponent) == ["lock"] }
        state.endUnpacking()
    }

    @Test func installWaitsWhileANewFileIsUnpacked() async throws {
        try await open(try ipa())
        state.devices = [Device(id: "B", name: "Test B", osVersion: "26")]
        state.toggleChecked("B")
        #expect(state.installBlockedReason == nil)
        state.selectApp(try ipa("Quill", id: "com.example.quill"), source: "test")
        #expect(state.installBlockedReason == "Unpacking Quill.ipa: wait, or Cancel")
        state.installBatch()
        #expect(state.batch == nil)                 // never the old build in the meantime
        try await wait { !state.isUnpacking }
        state.endUnpacking()
    }

    /// fastlane writes the next build over the same .ipa.
    @Test func aNewExportIsUnpackedInsteadOfInstallingTheOldOne() async throws {
        try await open(try ipa(build: "318"))
        let old = try #require(state.appURL)
        state.devices = [Device(id: "B", name: "Test B", osVersion: "26")]
        state.toggleChecked("B")
        _ = try ipa(build: "319", age: 30)
        state.installBatch()
        #expect(state.batch == nil && state.isUnpacking)
        try await wait { !state.isUnpacking }
        #expect(state.appInfo?.build == "319" && state.checkedDeviceIDs == ["B"])
        #expect(!fm.fileExists(atPath: old.path))
        state.endUnpacking()
    }

    @Test func aRescanPicksUpANewExportAndLeavesABadOneAlone() async throws {
        try await open(try ipa(build: "318"))
        state.buildsChanged()
        #expect(!state.isUnpacking)                 // nothing changed
        let url = try FakeIPA.write(Data("broken".utf8), to: folder.appendingPathComponent("Lumen.ipa"), age: 30)
        state.buildsChanged()
        try await wait { !state.isUnpacking }
        #expect(failure == "The file is damaged or incomplete. Export it again.")
        state.buildsChanged()
        #expect(!state.isUnpacking)                 // not again and again
        #expect(state.appInfo?.build == "318")
        // The copy on the page is not what the file holds: ⌘R looks again and does not install it.
        state.devices = [Device(id: "B", name: "Test B", osVersion: "26")]
        state.toggleChecked("B")
        state.installBatch()
        #expect(state.batch == nil)
        try await wait { !state.isUnpacking }
        // The list never points to another app by itself.
        try FakeIPA.write(FakeIPA.app(id: "com.example.quill", name: "Quill"), to: url, age: 20)
        state.buildsChanged()
        try await wait { !state.isUnpacking }
        #expect(failure == "It now holds another app (Quill). Drop it on the window to use it.")
        #expect(state.roster.entry("com.example.quill") == nil && state.currentBundleID == "com.example.lumen")
        state.endUnpacking()
    }

    /// A cancelled or refused .ipa must not be replaced by some older build found on disk.
    @Test func aRefusedIPAIsNotReplacedByAnotherBuild() async throws {
        let url = try ipa()
        state.roster.add(bundleID: "com.example.lumen", displayName: "Lumen", path: url.path, now: Date())
        state.recentBuilds = [BuildCandidate(appURL: URL(fileURLWithPath: "/dd/Lumen.app"),
                                             info: AppBundleInfo(bundleIdentifier: "com.example.lumen", displayName: "Lumen"),
                                             buildDate: .distantPast, configuration: "Debug", projectName: "L")]
        state.switchApp(to: "com.example.lumen")
        state.cancelUnpackingByUser()
        state.buildsChanged()
        #expect(state.appURL == nil && !state.isUnpacking)
        state.endUnpacking()
    }

    @Test func filesOfARunningInstallStayUntilItEnds() async throws {
        try await open(try ipa())
        let app = try #require(state.appURL)
        let device = Device(id: "B", name: "Test B", osVersion: "26")
        var batch = BatchRun(appURL: app, app: state.appInfo, startedAt: Date(), jobs: [
            DeviceJob(device: device, state: .active(.installing(device: "Test B", startedAt: Date())))])
        state.batchBundleID = "com.example.lumen"
        state.batch = batch
        state.unpackStore.setInstalling(true)
        state.roster.add(bundleID: "tidepool", displayName: "Tidepool", path: nil, now: Date())
        state.switchApp(to: "tidepool")
        #expect(fm.fileExists(atPath: app.path))
        state.endUnpacking()                        // quitting now
        #expect(fm.fileExists(atPath: app.path))
        batch["B"]?.state = .active(.succeeded(device: "Test B", at: Date(), launch: .notRequested))
        state.batch = batch
        state.batchFinished(batch)
        #expect(!fm.fileExists(atPath: app.path))
        state.endUnpacking()
    }

    @Test func aFileThatCannotBeOpenedSaysWhyAndChangesNothing() async throws {
        try await open(try ipa())
        try await open(try FakeIPA.write([.file("Payload/readme.txt")], to: folder.appendingPathComponent("Empty.ipa")))
        #expect(failure == "There is no app in it (nothing ending in .app in its Payload folder).")
        #expect(state.currentBundleID == "com.example.lumen" && state.appInfo?.build == "318" && state.installBlockedReason != nil)
        state.cancelUnpacking()
        #expect(state.ipaStatus == nil)
        state.endUnpacking()
    }

    /// The export writes into the same file while the old version is being read.
    @Test func aFileOverwrittenWhileReadingIsNotCalledDamagedAndIsTriedAgain() async throws {
        let big = [ZipBuilder.Entry(name: "Payload/Lumen.app/big", data: Data(repeating: 3, count: 60 << 20))]
        let url = try ipa(build: "318", extra: big)
        state.roster.add(bundleID: "com.example.lumen", displayName: "Lumen", path: url.path, now: Date())
        state.switchApp(to: "com.example.lumen")
        try await waitForStaging()
        _ = try ipa(build: "319", age: 30)
        try await wait { !state.isUnpacking }
        #expect(failure == IPAError.changedWhileReading.message)
        state.buildsChanged()                       // coming back to Trident
        try await wait { !state.isUnpacking }
        #expect(state.appInfo?.build == "319" && state.ipaStatus == nil)
        // Cancel stays a cancel, also when the file changes.
        state.selectApp(try ipa("Quill", id: "com.example.quill", extra: big.map { var e = $0; e.name = "Payload/Quill.app/big"; return e }), source: "test")
        try await waitForStaging()
        _ = try ipa("Quill", id: "com.example.quill", age: 30)
        state.cancelUnpackingByUser()
        try await Task.sleep(for: .seconds(1))
        #expect(state.ipaStatus == nil && state.currentBundleID == "com.example.lumen")
        state.endUnpacking()
    }

    /// Stopping the task can come too late, when the result is already on its way. Then only the
    /// number of the request is left, so here the task is not stopped at all.
    @Test(arguments: [true, false])
    func aResultThatArrivesAfterCancelOrAnotherChoiceIsThrownAway(cancel: Bool) async throws {
        let slow = try ipa(extra: [ZipBuilder.Entry(name: "Payload/Lumen.app/big", data: Data(repeating: 3, count: 30 << 20))])
        let quick = try ipa("Quill", id: "com.example.quill")
        state.selectApp(slow, source: "test")
        let staging = try await waitForStaging(), task = try #require(state.unpackTask)
        state.unpackTask = nil
        if cancel { state.cancelUnpackingByUser() } else { state.selectApp(quick, source: "test") }
        await task.value
        try await wait { !state.isUnpacking }
        #expect(!task.isCancelled && state.roster.entry("com.example.lumen") == nil)
        #expect(state.currentBundleID == (cancel ? nil : "com.example.quill") && state.ipaStatus == nil)
        #expect(!fm.fileExists(atPath: staging.path))
        state.endUnpacking()
    }

    /// The first staging folder of the running request.
    @discardableResult
    func waitForStaging() async throws -> URL {
        for _ in 0..<100_000 {
            if let session = BuildScanner.children(of: state.unpackStore.root).first,
               let staging = BuildScanner.children(of: session).first(where: { $0.lastPathComponent.hasPrefix("staging-") }) { return staging }
            try await Task.sleep(for: .milliseconds(1))
        }
        throw CocoaError(.fileNoSuchFile)
    }

    @Test func anIPAWithoutFolderEntriesCanBeInstalledAtOnce() async throws {
        try await open(try FakeIPA.write(FakeIPA.app().filter { !$0.name.hasSuffix("/") }, to: folder.appendingPathComponent("Lumen.ipa")))
        #expect(state.rereadBuild() == .ready(try #require(state.currentBuild)))
        state.endUnpacking()
    }

    /// While the .ipa was gone, another build took its place on the page.
    @Test func anIPAThatComesBackIsUsedAgain() async throws {
        let url = try ipa(build: "318")
        try await open(url)
        let debug = URL(fileURLWithPath: "/dd/Lumen.app")
        state.recentBuilds = [BuildCandidate(appURL: debug, info: AppBundleInfo(bundleIdentifier: "com.example.lumen", displayName: "Lumen"),
                                             buildDate: .distantPast, configuration: "Debug", projectName: "L")]
        state.roster.add(bundleID: "tidepool", displayName: "Tidepool", path: nil, now: Date())
        try fm.removeItem(at: url)
        state.switchApp(to: "tidepool")
        state.switchApp(to: "com.example.lumen")
        #expect(state.appURL == debug)
        // Back, but broken: says so once, and the other build stays usable.
        try FakeIPA.write(Data("broken".utf8), to: url, age: 40)
        state.buildsChanged()
        try await wait { !state.isUnpacking }
        #expect(failure == IPAError.damaged.message && state.appURL == debug && !state.reopenIPAIfNeeded(force: true))
        _ = try ipa(build: "319", age: 30)
        state.buildsChanged()
        try await wait { !state.isUnpacking }
        #expect(state.appInfo?.build == "319" && state.sourceURL == url)
        // The user's own choice of another build counts more than the .ipa.
        state.roster.add(bundleID: "com.example.lumen", displayName: "Lumen", path: debug.path, now: Date())
        state.appURL = debug
        state.buildsChanged()
        #expect(!state.isUnpacking && state.appURL == debug)
        state.endUnpacking()
    }

    /// An archive for the App Store can't be installed, so it is never suggested or used by itself.
    @Test func anArchiveForTheAppStoreIsOnlyUsedWhenThereIsNothingElse() {
        func build(_ path: String, age: TimeInterval, platform: BuildPlatform = .device, store: Bool = false) -> BuildCandidate {
            BuildCandidate(appURL: URL(fileURLWithPath: path), info: AppBundleInfo(bundleIdentifier: "com.example.lumen", displayName: "Lumen", platform: platform),
                           buildDate: Date().addingTimeInterval(-age), configuration: "X", projectName: "L", isForStore: store)
        }
        let store = build("/a/Store.app", age: -10, store: true), debug = build("/dd/Debug.app", age: -5), simulator = build("/dd/Sim.app", age: 50, platform: .simulator)
        // New since launch and not in the list yet.
        state.recentBuilds = [store, debug, simulator]
        state.addNewlyBuiltApps()
        #expect(state.roster.entry("com.example.lumen")?.preferredPath == debug.appURL.path)
        // The chosen build is gone.
        let entry = state.roster.add(bundleID: "com.example.lumen", displayName: "Lumen", path: "/gone/Lumen.app", now: Date())
        #expect(state.bestURL(for: entry) == debug.appURL && state.newestBuild(of: entry)?.url == debug.appURL)
        // Offered as "newer" or with "Use Device Build".
        state.currentBundleID = entry.id
        state.appURL = simulator.appURL
        state.appInfo = simulator.info
        #expect(state.switchBuild(for: Device(id: "A", name: "Test A", osVersion: "26")) == debug)
        state.appURL = debug.appURL
        state.appInfo = debug.info
        #expect(state.newerBuildElsewhere == nil)
        #expect(state.builds(of: entry.id).contains(store))        // still in the menu
        // Nothing else is left.
        state.recentBuilds = [store]
        #expect(state.bestURL(for: entry) == store.appURL)
    }

    @Test func anAppWithABadBundleIDSaysSo() throws {
        let app = folder.appendingPathComponent("Lumen.app")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        try FakeIPA.plist(id: "-lumen").write(to: app.appendingPathComponent("Info.plist"))
        state.selectApp(app, source: "test")
        #expect(failure == IPAError.badBundleID("-lumen").message && state.roster.entries.isEmpty)
    }

    /// A signed .app on disk, finished a minute ago.
    @discardableResult
    func app(id: String, build: String = "318") throws -> URL {
        let app = folder.appendingPathComponent("Lumen.app"), resources = app.appendingPathComponent("_CodeSignature/CodeResources")
        try fm.createDirectory(at: resources.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FakeIPA.plist(id: id, build: build).write(to: app.appendingPathComponent("Info.plist"))
        try Data().write(to: resources)
        for url in [resources, app] { try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-60)], ofItemAtPath: url.path) }
        return app
    }
    var log: String { state.logStore.lines.map(\.text).joined(separator: "\n") }

    /// Up to 1.4.1 any identifier was taken, so the list can hold these apps.
    @Test func anAppOfTheListWithAnUnderscoreCanStillBeInstalled() throws {
        let id = "com.example.my_app"
        state.roster.add(bundleID: id, displayName: "Lumen", path: try app(id: id).path, now: Date())
        state.devices = [Device(id: "B", name: "Test B", osVersion: "26")]
        state.switchApp(to: id)
        state.toggleChecked("B")
        #expect(state.installBlockedReason == nil && state.plan.queuedCount == 1)
        #expect(state.rereadBuild() == .ready(try #require(state.currentBuild)))
    }

    @Test func aRefusedIdentifierIsExplainedOnThePageAndWhenInstalling() async throws {
        let id = "com.example.my app", reason = IPAError.badBundleID(id).message
        state.roster.add(bundleID: id, displayName: "Lumen", path: try app(id: id).path, now: Date())
        state.devices = [Device(id: "B", name: "Test B", osVersion: "26")]
        state.switchApp(to: id)
        state.toggleChecked("B")
        #expect(state.installBlockedReason == reason)
        state.buildsChanged()
        #expect(state.installBlockedReason == reason)
        state.installBatch()
        try await wait("logged") { log.contains(reason) }
        #expect(state.batch == nil && !log.contains("still being written"))
    }

    /// The build on the page was fine; the next one has an identifier that is refused.
    @Test(arguments: ["install", "retry", "rescan"])
    func aBuildThatGetsARefusedIdentifierIsExplained(action: String) async throws {
        let id = "com.example.lumen", bad = "com.example.lumen/x", reason = IPAError.badBundleID(bad).message
        state.selectApp(try app(id: id), source: "test")
        let device = Device(id: "B", name: "Test B", osVersion: "26")
        state.devices = [device]
        state.toggleChecked("B")
        let failed = BatchRun(appURL: try #require(state.appURL), app: state.appInfo, startedAt: Date(), jobs: [
            DeviceJob(device: device, state: .active(.failed(ErrorTranslator.make(.deviceLocked, device: device, raw: ""), at: Date())))])
        state.batchBundleID = id
        state.batch = failed
        #expect(state.installBlockedReason == nil && state.retryPlan == .sameBuild)
        try app(id: bad, build: "319")
        switch action {
        case "install": state.installBatch()
        case "retry": state.retry(["B"])
        default: state.buildsChanged()
        }
        #expect(state.installBlockedReason == reason && state.batch == failed)
        if action != "rescan" {
            try await wait("logged") { log.contains(reason) }
            #expect(!log.contains("still being written"))
        }
        // Fixed: usable again by itself.
        try app(id: id, build: "320")
        state.buildsChanged()
        #expect(state.installBlockedReason == nil && state.appInfo?.build == "320")
    }

    // MARK: The copy can't be written

    /// `staging`: no folder to unpack into. Otherwise the unpacked copy can't be moved to its place.
    private func blockStore(staging: Bool, for ipa: URL) throws -> URL {
        let blocker: URL
        if staging {
            blocker = state.unpackStore.root
        } else {
            _ = try state.unpackStore.makeStaging()         // the session's folder is there now
            let session = try #require(BuildScanner.children(of: state.unpackStore.root).first)
            blocker = session.appendingPathComponent("ipa-\(try #require(IPAStamp(ipa)).key)")
        }
        try Data().write(to: blocker)                       // a file where the folder belongs
        return blocker
    }

    @Test(arguments: [true, false])
    func aCopyThatCannotBeWrittenIsReportedOnce(staging: Bool) async throws {
        let url = try ipa()
        let blocker = try blockStore(staging: staging, for: url)
        state.roster.add(bundleID: "com.example.lumen", displayName: "Lumen", path: url.path, now: Date())
        state.switchApp(to: "com.example.lumen")
        try await wait { !state.isUnpacking }
        #expect(failure != nil && state.appURL == nil)
        for _ in 0..<5 {
            state.buildsChanged()
            #expect(!state.isUnpacking)
            try await wait { !state.isUnpacking }
        }
        if !staging {                                       // the copy itself is not left behind
            let session = blocker.deletingLastPathComponent()
            try await wait("deleted") { BuildScanner.children(of: session).filter { $0.lastPathComponent.hasPrefix("staging-") }.count == 1 }
        }
        // ⌘R tries again, and so does choosing the file.
        #expect(state.isInstallAvailable)
        state.installBatch()
        #expect(state.isUnpacking && !state.isInstallAvailable)
        try await wait { !state.isUnpacking }
        #expect(failure != nil)
        try fm.removeItem(at: blocker)
        try await open(url)
        #expect(state.ipaStatus == nil && state.appInfo?.build == "318" && state.sourceURL == url)
        state.endUnpacking()
    }

    /// Another build took the .ipa's place: it can be installed although the .ipa can't be unpacked.
    @Test(arguments: [true, false])
    func anotherBuildStaysUsableWhenTheCopyCannotBeWritten(staging: Bool) async throws {
        let url = try ipa(), debug = try app(id: "com.example.lumen", build: "300")
        _ = try blockStore(staging: staging, for: url)
        state.roster.add(bundleID: "com.example.lumen", displayName: "Lumen", path: url.path, now: Date())
        state.currentBundleID = "com.example.lumen"
        state.appURL = debug
        state.buildsChanged()
        try await wait { !state.isUnpacking }
        #expect(failure != nil && state.appURL == debug)
        state.buildsChanged()
        #expect(!state.isUnpacking && !state.reopenIPAIfNeeded(force: true) && state.appURL == debug)
        // A new export is tried.
        _ = try ipa(build: "319", age: 30)
        state.buildsChanged()
        #expect(state.isUnpacking)
        state.endUnpacking()
    }

    // MARK: Names

    /// An app without a name in its Info.plist, in a folder with an odd name.
    @Test func aNameFromTheFolderIsCleanedInTheList() async throws {
        let odd = "Lu\u{202E}m\nen"
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.lumen", "CFBundleExecutable": "Lumen",
                                                                          "CFBundleVersion": "318", "DTPlatformName": "iphoneos"], format: .xml, options: 0)
        let entries = FakeIPA.app().map { entry in
            var entry = entry
            if entry.name.hasSuffix("/Info.plist") { entry.data = plist }
            entry.name = entry.name.replacingOccurrences(of: "Lumen.app", with: odd + ".app")
            return entry
        }
        let url = try FakeIPA.write(entries, to: folder.appendingPathComponent(odd + ".ipa"))
        try await open(url)
        #expect(state.roster.entries.map(\.displayName) == ["Lumen"] && state.sourceURL == url)
        // The same app as a folder.
        let app = folder.appendingPathComponent(odd + ".app")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        try plist.write(to: app.appendingPathComponent("Info.plist"))
        state.removeApp("com.example.lumen")
        state.selectApp(app, source: "test")
        #expect(state.roster.entries.map(\.displayName) == ["Lumen"] && state.appURL?.path == app.path)
        // Before it is in the list.
        state.currentBundleID = nil
        #expect(state.currentAppName == "Lumen")
        // The strip names the file.
        try await open(try FakeIPA.write(Data("broken".utf8), to: url))
        guard case .failed(let name, _) = state.ipaStatus else { Issue.record("expected a failure"); return }
        #expect(name == "Lumen.ipa")
        state.endUnpacking()
    }

    @Test func droppedFilesAndTheChooserTakeBothKinds() {
        let urls = ["/a/notes.txt", "/a/Lumen.IPA", "/a/Lumen.app"].map { URL(fileURLWithPath: $0) }
        #expect(AppState.openable(in: urls)?.lastPathComponent == "Lumen.IPA")
        #expect(AppState.openable(in: [urls[0]]) == nil)
        #expect(AppState.openableTypes.count == 2)
    }
}

struct ProfileReaderTests {
    /// Signs a profile like a real one, with a throwaway key.
    func app(profile plist: Data) async throws -> URL {
        let app = try makeTestFolder("ProfileReaderTests").appendingPathComponent("Lumen.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try plist.write(to: app.appendingPathComponent("p.plist"))
        let script = """
            cd "$1" && /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=Test -keyout k -out c -days 2 2>/dev/null &&
            /usr/bin/openssl smime -sign -nodetach -binary -outform DER -signer c -inkey k -in p.plist -out embedded.mobileprovision
            """
        let result = try await ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script, "sh", app.path])
        #expect(result.succeeded, "\(result.output)")
        return app
    }

    @Test func onlyAFileOfAReasonableSizeIsRead() async throws {
        let fm = FileManager.default
        let small = try PropertyListSerialization.data(fromPropertyList: ["Name": "Test"], format: .xml, options: 0)
        let good = try await app(profile: small)
        #expect(await ProfileReader.read(appURL: good)?.name == "Test")
        let huge = try await app(profile: small + Data(repeating: 0x20, count: 4 << 20))
        #expect(await ProfileReader.read(appURL: huge) == nil)
        let profile = good.appendingPathComponent("embedded.mobileprovision")
        try fm.moveItem(at: profile, to: good.appendingPathComponent("real"))
        try fm.createSymbolicLink(atPath: profile.path, withDestinationPath: "real")
        #expect(await ProfileReader.read(appURL: good) == nil)
    }
}

struct StoreProfileTests {
    let app = AppBundleInfo(bundleIdentifier: "com.example.lumen", displayName: "Lumen")

    @Test func anAppStoreBuildSaysSoOnPhonesOnly() {
        let phone = Device(id: "A", name: "Test A", osVersion: "26")
        let store = ProvisioningProfile(provisionedDevices: nil)
        #expect(Preflight.problem(device: phone, app: app, profile: store)?.hasPrefix("This build is signed for the App Store or TestFlight") == true)
        #expect(Preflight.problem(device: phone, app: app, profile: ProvisioningProfile(provisionsAllDevices: true)) == nil)
        #expect(Preflight.problem(device: phone, app: app, profile: ProvisioningProfile(provisionedDevices: ["A"])) == nil)
        #expect(Preflight.problem(device: phone, app: app, profile: nil) == nil)
        let simulator = Device(id: "S", name: "iPhone 17", osVersion: "26", connection: .simulator, backend: .simctl)
        #expect(Preflight.problem(device: simulator, app: app, profile: store) == nil)
    }
}
