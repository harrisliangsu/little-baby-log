import Foundation
import Testing
@testable import BabyLogKit

struct ChatMessageContextTests {
    @Test func onlyVisiblePreviousProviderTurnsAppearInOutboundPreview() {
        var thread = AIChatThread(babyID: UUID())
        let question = AIChatMessage(text: "谢谢，云朵的呢？", delivery: .draft)
        thread.messages = [
            AIChatMessage(text: "昨天吃了多少？", delivery: .sent, isLocalOnly: true),
            AIChatMessage(role: .assistant, text: "PRIVATE_LOCAL_VALUE", delivery: .sent, isLocalOnly: true),
            AIChatMessage(text: "Previous question for 云朵", delivery: .sent),
            AIChatMessage(role: .assistant, text: "Previous reply", delivery: .sent),
            AIChatMessage(text: "FAILED_PRIVATE", delivery: .failed),
            question,
            AIChatMessage(text: "LATER_PRIVATE", delivery: .sent),
        ]
        let preview = ChatMessageContext.preview(thread: thread, message: question, anchor: .now,
                                                 babyName: "云朵", otherNames: ["青苗"], provider: .deepseek)
        #expect(preview.userText.contains("Previous question for Current"))
        #expect(preview.userText.contains("Previous reply"))
        #expect(preview.removedBabyNames)
        #expect(!preview.userText.contains("云朵"))
        #expect(!preview.userText.contains("PRIVATE"))
    }

    @Test func genericCrossBabyReferencesAndNegationDoNotAuthorizeWrites() {
        #expect(ChatMessageContext.referencesOtherChildren("把两个宝宝的数据一起查"))
        #expect(ChatMessageContext.referencesOtherChildren("check the other baby"))
        #expect(!ChatMessageContext.referencesOtherChildren("今天喂奶几次"))
        #expect(!ChatMessageContext.hasWriteIntent("不用记录这次喝水"))
        #expect(ChatMessageContext.hasWriteIntent("帮我补记昨晚的睡眠"))
    }
}
