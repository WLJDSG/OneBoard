import XCTest

final class AttachmentTests: RemoteUITestCase {
    private enum PickerError: Error { case missing(String) }

    @MainActor
    private func attachmentTap(_ element: XCUIElement, _ action: String) throws {
        guard element.appears(within: 12), element.isEnabled else {
            evidence("Attachment-missing-" + action)
            throw PickerError.missing(action)
        }
        element.tap()
    }

    @MainActor
    private func chooseAttachment(_ action: String) throws {
        try attachmentTap(app.buttons["添加附件"], "menu")
        try attachmentTap(app.buttons[action], action)
    }

    @MainActor
    private func stageDocument() throws {
        try chooseAttachment("测试文稿")
        let file = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "OneBoardFixture.txt"))
        XCTAssertTrue(file.firstMatch.appears(within: 8))
        XCTAssertTrue(app.buttons["移除附件"].exists)
    }

    @MainActor
    private func stagePhoto() throws {
        // The dedicated, signed-out simulator is seeded with the PNG before launch.
        // Only enter the system picker after verifying the fixture-only menu.
        #if targetEnvironment(simulator)
        try chooseAttachment("选择照片")
        let item = app.images.matching(identifier: "PXGGridLayout-Info").firstMatch
        try attachmentTap(item, "photo")
        #else
        try chooseAttachment("测试图片")
        #endif
        guard app.buttons["移除附件"].appears(within: 12) else {
            evidence("Attachment-photo-import")
            throw PickerError.missing("staged photo")
        }
        XCTAssertFalse(app.staticTexts["无法读取照片，请检查文件大小或重新选择"].exists)
    }

    @MainActor
    private func sendAttachment(expect result: String) throws {
        try attachmentTap(app.buttons["发送"], "send")
        let progress = app.staticTexts.matching(
            NSPredicate(format: "label IN %@", ["等待对方确认接收", "正在发送文件"])
        ).firstMatch
        // The peer deliberately holds the offer. Check the intermediate state so
        // a previous transfer's identical success label cannot satisfy this one.
        XCTAssertTrue(progress.appears(within: 4))
        XCTAssertTrue(app.buttons["移除附件"].disappears(within: 4))
        XCTAssertTrue(app.staticTexts[result].appears(within: 20))
        XCTAssertFalse(app.buttons["发送"].exists)
        XCTAssertTrue(app.buttons["添加附件"].isEnabled)
    }

    @MainActor
    func testAttachmentSelectionRejectionAndRetry() throws {
        try connectWithControl()
        try attachmentTap(app.buttons["暂存"], "files")
        XCTAssertTrue(app.staticTexts["发送到 Mac"].appears(within: 8))

        #if targetEnvironment(simulator)
        try chooseAttachment("选择文件")
        let cancel = app.buttons.matching(
            NSPredicate(format: "label IN %@", ["取消", "Cancel", "关闭", "Close"])
        ).firstMatch
        try attachmentTap(cancel, "cancel-file-picker")
        XCTAssertTrue(app.buttons["添加附件"].appears(within: 8))
        XCTAssertFalse(app.buttons["发送"].exists)
        XCTAssertFalse(app.staticTexts["文件不可用，请重新选择"].exists)

        #endif
        try stageDocument()
        try attachmentTap(app.buttons["移除附件"], "remove")
        XCTAssertTrue(app.buttons["发送"].disappears(within: 5))
        try stagePhoto()
        try sendAttachment(expect: "对方已取消传输")
        evidence("Attachment-declined")

        try stageDocument()
        try sendAttachment(expect: "对方已保存文件")
        evidence("Attachment-document-received")
        try stagePhoto()
        try sendAttachment(expect: "对方已保存文件")
        evidence("Attachment-photo-received")
    }
}
