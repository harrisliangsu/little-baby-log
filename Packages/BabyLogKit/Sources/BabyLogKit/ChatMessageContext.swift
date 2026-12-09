import Foundation

/// Only visible, sent, nonlocal turns may become context, and only inside the exact
/// outbound preview selected and approved by the person. Local tool results never leave.
public enum ChatMessageContext {
    public static func preview(thread: AIChatThread, message: AIChatMessage, anchor: Date,
                               babyName: String, otherNames: [String], provider: AIProviderID) -> AISendPreview {
        var removed = false
        func visible(_ message: AIChatMessage, limit: Int) -> String {
            let plain = message.role == .assistant ? ChatSurface.present(message.text).text : message.text
            let redacted = VoiceDrafts.redact(transcript: plain, currentBaby: babyName, otherBabies: otherNames)
            removed = removed || redacted.replaced
            return String(redacted.text.prefix(limit))
        }

        let history = thread.messages.prefix(while: { $0.id != message.id })
            .filter { !$0.isLocalOnly && $0.delivery == .sent }
            .suffix(8)
            .map { ["role": $0.role.rawValue, "text": visible($0, limit: 800)] }
        let payload: [String: Any] = ["previous": history, "current": visible(message, limit: 6_000)]
        let encoded = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        let time = VoiceAnchor(startedAt: anchor, timeZone: .current)
        let body = """
        你是宝宝小记的助手。按当前消息的语言回复。锚点：\(time.iso8601) \(time.timeZone.identifier)。
        只针对当前宝宝。只返回一个 JSON 对象。一般回答用 {"text":"…"}；不要编造护理记录或提供诊断。
        previous 是已结束对话，只能作上下文，不能再次执行。只处理 current。没有明确写入意图时不要生成写入动作；不确定的值留空。
        \(ChatReadPlan.modelInstructions)
        \(ChatWritePlanner.modelInstructions)
        \(encoded)
        """
        return AISendPreview(provider: provider, task: .recordDraft, userText: body, removedBabyNames: removed)
    }

    public static func hasWriteIntent(_ input: String) -> Bool {
        let text = input.lowercased()
        // A model can only propose a review; direct writes also require the separate strict local rule.
        let negations = ["不要", "不用", "先别", "别记", "别删", "不记录", "不新增", "不保存", "不写入", "不导入",
                         "don’t", "don't", "do not", "without logging", "never log"]
        guard !negations.contains(where: text.contains) else { return false }
        let modifiers = ["记下", "记一", "记个", "帮我记", "补记", "新增", "添加", "增加", "写入", "保存",
                         "修改", "改成", "更正", "删除", "清空", "导入", "导出", "停掉", "关闭提醒",
                         "log ", "record ", "add ", "edit ", "change ", "delete ", "clear ", "import ", "export "]
        let query = ["几次", "几条", "多少", "什么时候", "查一下", "查询", "查看", "搜索", "汇总", "趋势", "how many", "how much", "when ", "show ", "query ", "search "]
        let explicit = modifiers.contains(where: text.contains) || text.hasPrefix("记录") || text.hasPrefix("直接记录")
        if query.contains(where: text.contains) { return false }
        if explicit { return true }
        if text.contains("?") || text.contains("？") { return false }
        let observedCare = ["喝了", "吃了", "拉了", "尿了", "睡了", "测了", "打了疫苗", "换了", "挤了",
                            "drank ", "ate ", "slept ", "pumped ", "changed a diaper"]
        return observedCare.contains(where: text.contains)
    }

    public static func referencesOtherChildren(_ input: String) -> Bool {
        let other = ["所有宝宝", "两个宝宝", "两个孩子", "另一个宝宝", "另一位宝宝", "其他宝宝", "别的宝宝",
                     "all babies", "both babies", "other baby", "another baby", "all children"]
        let text = input.lowercased()
        return other.contains(where: text.contains)
    }

    public static func expectsStoredFacts(_ input: String) -> Bool {
        let text = input.lowercased()
        let infantData = ["记录", "奶", "尿", "便", "睡", "辅食", "体温", "体重", "身高", "用药", "水", "疫苗", "提醒",
                          "record", "milk", "bottle", "diaper", "sleep", "temperature", "weight", "height", "vaccine", "reminder", "formula", "water"]
        guard infantData.contains(where: text.contains) else { return false }

        let strictQuery = [
            "查", "多少", "几次", "几条", "几点", "多久", "什么时候", "最近", "上次", "汇总", "趋势", "明细", "列出", "统计",
            "list", "recent", "last", "when ", "when?", "how many", "how much", "total", "trend", "summary", "count",
        ]
        if strictQuery.contains(where: text.contains) {
            return true
        }

        let periodWords = ["昨天", "今天", "这周", "本周", "上周", "today", "yesterday", "this week", "last week"]
        guard periodWords.contains(where: text.contains) else { return false }

        let advicePhrases = [
            "怎么办", "怎么", "为什么", "为啥", "正常吗", "可以吗", "可以", "能不能", "能否", "能喝", "能吃",
            "要不要", "好不好", "行不行", "合适吗", "安全吗", "需要", "应该",
            "适合", "推荐", "建议", "不想", "不爱", "拒绝", "吐奶", "哭闹", "发烧", "拉肚子",
            "why ", "how to", "how do", "should ", "can i", "can baby", "is it normal", "what should",
            "won't", "wont", "refus", "advice", "recommend",
        ]
        return !advicePhrases.contains(where: text.contains)
    }
}
