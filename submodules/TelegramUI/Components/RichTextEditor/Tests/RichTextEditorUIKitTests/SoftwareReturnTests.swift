#if canImport(UIKit)
import UIKit
import XCTest
@testable import RichTextEditorUIKit
import RichTextEditorCore

@available(iOS 13.0, *)
@MainActor
final class SoftwareReturnTests: XCTestCase {
    private func canvas() -> DocumentCanvasView {
        let canvas = DocumentCanvasView()
        canvas.setBlocks([.paragraph(ParagraphBlock(id: BlockID("p"), style: .body, runs: [TextRun(text: "hi")]))], width: 320)
        canvas.setCaret(global: 2)
        return canvas
    }

    func testInputDecSoftwareSendDoesNotInsertANewline() throws {
        guard #available(iOS 17.0, *), IDTextEditorBackend.isSupported() else {
            throw XCTSkip("InputDec unavailable on this runtime")
        }
        let canvas = RichTextInputCanvasFactory.make(.inputDecRequired)
        canvas.setBlocks([.paragraph(ParagraphBlock(id: BlockID("p"), style: .body, runs: [TextRun(text: "hi")]))], width: 320)
        canvas.setCaret(global: 2)
        canvas.returnKeyType = .send
        var sends = 0
        canvas.onSoftwareReturn = { sends += 1; return false }
        canvas.insertText("\n")
        XCTAssertEqual(sends, 1)
        XCTAssertEqual(canvas.boxes.count, 1)
    }

    func testSoftwareSendDoesNotInsertANewline() {
        let canvas = self.canvas()
        canvas.returnKeyType = .send
        var sends = 0
        canvas.onSoftwareReturn = { sends += 1; return false }
        canvas.insertText("\n")
        XCTAssertEqual(sends, 1)
        XCTAssertEqual(canvas.boxes.count, 1)
    }

    func testDefaultReturnAndPastedMultilineTextDoNotSend() {
        let canvas = self.canvas()
        var sends = 0
        canvas.onSoftwareReturn = { sends += 1; return false }
        canvas.insertText("\n")
        XCTAssertEqual(sends, 0)
        XCTAssertEqual(canvas.boxes.count, 2)
        canvas.returnKeyType = .send
        canvas.insertText("first\nsecond")
        XCTAssertEqual(sends, 0)
    }

    func testHardwareNewlineDoesNotInvokeSoftwareSend() {
        let canvas = self.canvas()
        canvas.returnKeyType = .send
        var sends = 0
        canvas.onSoftwareReturn = { sends += 1; return false }
        canvas.onHardwareReturn = { _ in true }
        canvas.performHardwareReturn(.shift)
        XCTAssertEqual(sends, 0)
        XCTAssertEqual(canvas.boxes.count, 2)
    }

    func testMarkedTextCommitDoesNotSend() {
        let canvas = self.canvas()
        canvas.returnKeyType = .send
        var sends = 0
        canvas.onSoftwareReturn = { sends += 1; return false }
        canvas.setMarkedText("候", selectedRange: NSRange(location: 1, length: 0))
        canvas.insertText("\n")
        XCTAssertEqual(sends, 0)
    }
}
#endif
