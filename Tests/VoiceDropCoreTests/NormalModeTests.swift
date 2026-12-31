import Foundation
import Testing
@testable import VoiceDropCore

@Suite struct MessageBodyTests {
    @Test func textOnly() {
        #expect(MessageBody.compose(text: "  Bitte prüfen.\n", attachmentPaths: []) == "Bitte prüfen.")
    }

    @Test func nothingToSend() {
        #expect(MessageBody.compose(text: " \n ", attachmentPaths: []) == nil)
    }

    @Test func textThenBlankLineThenAttachmentBlock() {
        let body = MessageBody.compose(
            text: "Screenshot vom Fehler",
            attachmentPaths: ["/Users/test/.fde-workspace/attachments/20261231-101500-1.png",
                              "/Users/test/.fde-workspace/attachments/20261231-101500-2.pdf"])
        #expect(body == """
            Screenshot vom Fehler

            Anhänge:
            /Users/test/.fde-workspace/attachments/20261231-101500-1.png
            /Users/test/.fde-workspace/attachments/20261231-101500-2.pdf
            """)
    }

    @Test func attachmentsWithoutText() {
        #expect(MessageBody.compose(text: "", attachmentPaths: ["/a.png"]) == "Anhänge:\n/a.png")
    }

    @Test func discardConfirmOnlyAbove200Characters() {
        #expect(!MessageBody.needsDiscardConfirm(String(repeating: "x", count: 200)))
        #expect(MessageBody.needsDiscardConfirm(String(repeating: "x", count: 201)))
        #expect(!MessageBody.needsDiscardConfirm("  kurz  "))
    }
}

@Suite struct AttachmentTests {
    let utc = TimeZone(identifier: "UTC")!
    let date = Date(timeIntervalSince1970: 1_798_712_100)  // 2026-12-31 10:15:00 UTC

    @Test func fileNameFormat() {
        #expect(Attachments.fileName(date: date, index: 1, ext: "png", timeZone: utc) == "20261231-101500-1.png")
        #expect(Attachments.fileName(date: date, index: 12, ext: "pdf", timeZone: utc) == "20261231-101500-12.pdf")
    }

    @Test(arguments: [("PNG", "png"), ("jpeg", "jpg"), ("JPG", "jpg"), ("heic", "heic"), ("HEIF", "heic"),
                      ("gif", "gif"), ("pdf", "pdf")])
    func allowedExtensions(input: String, expected: String) {
        #expect(Attachments.normalizedExtension(input) == expected)
    }

    @Test(arguments: ["txt", "zip", "", "tiff", "mov"])
    func refusedExtensions(input: String) {
        #expect(Attachments.normalizedExtension(input) == nil)
    }

    @Test func directoryIsUnderFdeWorkspace() {
        #expect(Attachments.directory(home: "/Users/test") == "/Users/test/.fde-workspace/attachments")
    }

    @Test func storeWritesPrivateFilesInAPrivateFolder() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("vd-att-\(UUID().uuidString)")
        let dir = base.appendingPathComponent(".fde-workspace/attachments").path
        let paths = try AttachmentStore.write(
            [.init(data: Data([1, 2, 3]), ext: "png"), .init(data: Data([4]), ext: "pdf")],
            to: dir, date: date, timeZone: utc)
        #expect(paths == [dir + "/20261231-101500-1.png", dir + "/20261231-101500-2.pdf"])
        let fm = FileManager.default
        #expect(try fm.attributesOfItem(atPath: dir)[.posixPermissions] as? Int == 0o700)
        for path in paths {
            #expect(try fm.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
        }
        #expect(fm.contents(atPath: paths[0]) == Data([1, 2, 3]))
    }

    @Test func storeNeverOverwritesAndMovesTheNumberOn() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vd-att-\(UUID().uuidString)").path
        let first = try AttachmentStore.write([.init(data: Data([1]), ext: "png")], to: dir, date: date, timeZone: utc)
        let second = try AttachmentStore.write([.init(data: Data([2]), ext: "png")], to: dir, date: date, timeZone: utc)
        #expect(first == [dir + "/20261231-101500-1.png"])
        #expect(second == [dir + "/20261231-101500-2.png"])
        #expect(FileManager.default.contents(atPath: first[0]) == Data([1]))
    }

    @Test func storeTightensAnExistingFolder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vd-att-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        _ = try AttachmentStore.write([.init(data: Data([1]), ext: "gif")], to: dir, date: date, timeZone: utc)
        #expect(try FileManager.default.attributesOfItem(atPath: dir)[.posixPermissions] as? Int == 0o700)
    }

    @Test func nothingToWriteTouchesNothing() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vd-att-\(UUID().uuidString)").path
        #expect(try AttachmentStore.write([], to: dir, date: date) == [])
        #expect(!FileManager.default.fileExists(atPath: dir))
    }
}

@Suite struct PanelMicTests {
    @Test func pushToTalkWaitsForAHold() {
        var mic = PanelMic(locked: false)
        #expect(mic.onOpen() == nil)
        #expect(!mic.isRecording)
        #expect(mic.beginHold(.button) == .start)
        #expect(mic.isRecording)
        #expect(mic.endHold(.button) == .stop)
        #expect(!mic.isRecording)
    }

    @Test func hotkeyAndButtonHoldsOverlap() {
        var mic = PanelMic(locked: false)
        #expect(mic.beginHold(.hotkey) == .start)
        #expect(mic.beginHold(.button) == nil)
        #expect(mic.endHold(.hotkey) == nil)
        #expect(mic.endHold(.button) == .stop)
    }

    @Test func lockedStartsOnOpenAndRunsWithoutAHold() {
        var mic = PanelMic(locked: true)
        #expect(mic.onOpen() == .start)
        #expect(mic.beginHold(.hotkey) == nil)
        #expect(mic.endHold(.hotkey) == nil)
        #expect(mic.isRecording)
    }

    @Test func lockingAndUnlocking() {
        var mic = PanelMic(locked: false)
        #expect(mic.toggleLock() == .start)
        #expect(mic.locked)
        #expect(mic.toggleLock() == .stop)
        #expect(!mic.locked)
    }

    @Test func unlockingWhileHeldKeepsRecordingUntilRelease() {
        var mic = PanelMic(locked: true)
        _ = mic.onOpen()
        #expect(mic.beginHold(.button) == nil)
        #expect(mic.toggleLock() == nil)
        #expect(mic.endHold(.button) == .stop)
    }

    @Test func clickPausesAndResumesOnlyWhenLocked() {
        var locked = PanelMic(locked: true)
        #expect(locked.clickMic() == .stop)
        #expect(locked.paused)
        #expect(locked.clickMic() == .start)

        var ptt = PanelMic(locked: false)
        #expect(ptt.clickMic() == nil)
    }

    @Test func holdWhilePausedRecordsUntilRelease() {
        var mic = PanelMic(locked: true)
        _ = mic.clickMic()  // paused
        #expect(mic.beginHold(.hotkey) == .start)
        #expect(mic.endHold(.hotkey) == .stop)
    }

    @Test func lockingAgainClearsPause() {
        var mic = PanelMic(locked: true)
        _ = mic.clickMic()
        _ = mic.toggleLock()  // unlock
        #expect(mic.toggleLock() == .start)
        #expect(!mic.paused)
    }

    @Test func closeStopsForGood() {
        var mic = PanelMic(locked: true)
        _ = mic.onOpen()
        #expect(mic.close() == .stop)
        #expect(mic.beginHold(.button) == nil)
        #expect(!mic.isRecording)
    }
}

@Suite struct PanelPlacementTests {
    let screen = PanelPlacement.Rect(x: 0, y: 0, width: 1500, height: 900)

    @Test func defaultIsCentredInTheUpperThird() {
        let p = PanelPlacement.topLeft(saved: nil, width: 560, height: 100, visible: screen)
        #expect(p.x == 470)
        // Centre of the upper third is 900 - 150 = 750; the top sits half a panel above.
        #expect(p.y == 800)
    }

    @Test func savedSpotOnScreenIsUsed() {
        let saved = PanelPlacement.Point(x: 100, y: 500)
        #expect(PanelPlacement.topLeft(saved: saved, width: 560, height: 100, visible: screen) == saved)
    }

    @Test(arguments: [(-10.0, 500.0), (1000.0, 500.0), (100.0, 950.0), (100.0, 50.0)])
    func savedSpotOffScreenFallsBack(x: Double, y: Double) {
        let p = PanelPlacement.topLeft(saved: .init(x: x, y: y), width: 560, height: 100, visible: screen)
        #expect(p == PanelPlacement.Point(x: 470, y: 800))
    }

    @Test func secondScreenOffsets() {
        let right = PanelPlacement.Rect(x: 1500, y: -200, width: 1000, height: 600)
        let p = PanelPlacement.topLeft(saved: nil, width: 400, height: 80, visible: right)
        #expect(p == PanelPlacement.Point(x: 1800, y: 340))
    }

    @Test func encodeDecode() {
        #expect(PanelPlacement.encode(.init(x: 100.4, y: -20.6)) == "100,-21")
        #expect(PanelPlacement.decode("100,-21") == .init(x: 100, y: -21))
        #expect(PanelPlacement.decode("garbage") == nil)
        #expect(PanelPlacement.decode(nil) == nil)
    }
}
