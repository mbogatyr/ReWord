import Testing
import AppKit
@testable import ReWordKit

@Test @MainActor func pasteboardSnapshotRestoresAllItemsAndTypes() {
    let pb = NSPasteboard(name: .init("reword-test-\(UUID())"))
    defer { pb.releaseGlobally() }
    let png = Data([0x89, 0x50, 0x4E, 0x47])
    let i1 = NSPasteboardItem(); i1.setString("один", forType: .string); i1.setData(png, forType: .png)
    let i2 = NSPasteboardItem(); i2.setString("два", forType: .string)
    pb.clearContents(); pb.writeObjects([i1, i2])
    let snap = PasteboardSnapshot.take(from: pb)
    pb.clearContents(); pb.setString("чужое", forType: .string)
    snap.restore(to: pb)
    #expect(pb.pasteboardItems?.count == 2)
    #expect(pb.pasteboardItems?[0].string(forType: .string) == "один")
    #expect(pb.pasteboardItems?[0].data(forType: .png) == png)
    #expect(pb.pasteboardItems?[1].string(forType: .string) == "два")
}

@Test @MainActor func pasteboardSnapshotOfEmptyClearsForeignContent() {
    let pb = NSPasteboard(name: .init("reword-test-\(UUID())"))
    defer { pb.releaseGlobally() }
    pb.clearContents()
    let snap = PasteboardSnapshot.take(from: pb)
    pb.setString("чужое", forType: .string)
    snap.restore(to: pb)
    #expect((pb.pasteboardItems ?? []).isEmpty)
}
