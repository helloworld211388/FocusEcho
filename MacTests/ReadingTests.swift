import Foundation
import Testing
@testable import FocusEcho

@Test func contextOverflowIsDistinctFromQuotaAndInvalidOutput() throws {
    let service = AIService()
    for (status, reason) in [(400,"context_length_exceeded"), (413,""), (422,"maximum context length")] {
        let reply = CoachReply(json: ["error":["message":reason]], status: status,
                               sessionID: nil, service: service, kind: .review)
        #expect(throws: CoachError.context) { try reply.text() }
    }
    let limited = CoachReply(json: ["error":["code":"insufficient_quota"]], status: 429,
                             sessionID: nil, service: service, kind: .chat)
    #expect(throws: CoachError.api(429, "insufficient_quota")) { try limited.text() }
}

@Test func allChunksVisitedAndCitationsScopedEvenAfterOverflow() async throws {
    let material = ReadingMaterial(header: "任务", rows: (1...200).map {
        ReadingLine("原始记录 #\($0) " + String(repeating: "中", count: 55), evidence: [$0])
    })
    var seen: [Int] = [], rejected = 0, merges = 0
    let result = try await ReaderLoop.run(material, kind: .review) { kind, text, _ in
        if text.utf8.count > 4000 { rejected += 1; throw CoachError.context }
        if kind == .review { return "完成" }
        let ids = text.split(separator: "\n").compactMap { line in
            line.hasPrefix("原始记录") ? Int(line.split(separator: " ")[1].dropFirst()) : nil
        }
        seen += ids
        if ids.isEmpty { merges += 1 }
        return "#\(ids.first ?? 1) #999 " + String(repeating: "摘要", count: 50)
    }
    #expect(result.answer == "完成" && rejected > 0 && merges > 0)
    #expect(seen == Array(1...200))
    #expect(result.evidence == [1])
}

@Test func smallRequestsStaySingleAndErrorsDoNotLoop() async throws {
    let material = ReadingMaterial(header: "你好", rows: [ReadingLine("片段")])
    var calls = 0
    let answer = try await ReaderLoop.run(material, kind: .chat) { kind, _, _ in
        calls += 1
        #expect(kind == .chat)
        return "好"
    }
    #expect(answer.answer == "好" && calls == 1)
    await #expect(throws: CoachError.api(401, "")) {
        try await ReaderLoop.run(material, kind: .chat) { _, _, _ in
            calls += 1
            throw CoachError.api(401, "")
        }
    }
    #expect(calls == 2)
    await #expect(throws: CoachError.context) {
        try await ReaderLoop.run(material, kind: .chat) { _, _, _ in
            calls += 1
            throw CoachError.context
        }
    }
    #expect(calls < 12)
}

@Test func followUpCanReopenSelectedOriginalPagesWithoutSendingAllOfThem() async throws {
    let rows = (1...100).map { ReadingLine("#\($0) 数据\($0) " + String(repeating: "文", count: 300), evidence: [$0]) }
    let work = ReadingMaterial(header: "复盘", rows: [ReadingLine("以往的项目")] + rows)
    let review = try await ReaderLoop.run(work, kind: .review, maxBytes: 48_000) { _, _, _ in "阶段结论" }
    #expect(review.notes.count == 2)
    #expect(review.notes.first?.from == 1 && review.notes.last?.through == 100)
    let question = ReadingMaterial(header: "最后一条有什么变化", rows: rows + [ReadingLine("本人更正")])
    var asked = false
    let reply = try await ReaderLoop.followUp(question, notes: review.notes) { kind, text, _ in
        #expect(text.contains("最后一条有什么变化"))
        #expect(!text.contains("数据1 "))
        if kind == .lookup {
            #expect(text.contains("阶段结论") && !text.contains("数据100 "))
            asked = true
            return "[2,2,999,-1]"
        }
        #expect(text.contains("本人更正") && text.contains("数据100 "))
        return "回答"
    }
    #expect(asked && reply.answer == "回答")
}

@Test func imagesAreDroppedOnlyOnActualOverflow() async throws {
    let photo = VisualHint(second: 2, jpeg: Data([1,2,3]))
    var calls: [Charge.Kind] = []
    let result = try await ReaderLoop.run(ReadingMaterial(header: "任务", rows: []), kind: .visual, images: [photo]) { kind, _, photos in
        calls.append(kind)
        if !photos.isEmpty { throw CoachError.context }
        return "没有图片"
    }
    #expect(calls == [.visual, .review] && result.skippedImages)
}

@Test func veryLongGoalAndOldChatRemainBoundedAndPrivate() async throws {
    var session = Session(goals: ["检查", String(repeating: "开始前拟定计划", count: 6000) + "计划末尾"],
                          minutes: 60, rules: ["提交前检查"])
    session.chat = [Chat(user: false, text: "password: secretvalue"), Chat(user: true, text: "核对最新改动")]
    let input = try Coach.material(session, history: [], chat: true, moments: [])
    var end = false, question = false
    _ = try await ReaderLoop.run(input, kind: .chat) { _, text, _ in
        #expect(text.utf8.count <= ReaderLoop.initialBudget)
        #expect(!text.contains("secretvalue"))
        if text.contains("计划末尾") { end = true }
        if text.contains("核对最新改动") { question = true }
        return "记录已核对。"
    }
    #expect(end && question)
}

@Test func unreferencedEvidenceCannotChangeRulesOrGiveAdvice() {
    var session = Session(goals: ["核查"], minutes: 20, rules: ["先测试"])
    session.timeline.append(Moment(second: 2, app: "IDE", window: "测试", excerpt: "准备", source: "OCR"))
    session.timeline.append(Moment(second: 4, app: "IDE", window: "测试", excerpt: "通过", source: "OCR"))
    let decision = Reflection(review: "已检查。", memory: "", checks: [
        .init(rule: 1, result: .kept, evidence: 2, reason: "通过")
    ], suggestion: "没有依据的建议", obstacle: 2)
    decision.apply(to: &session, allowed: [1])
    #expect(session.review == "已检查。" && session.judgments[0].effective == .unknown)
}

@Test func recoveryReusesSuccessfulBatchesWhenLaterSliceFails() async throws {
    let rows = (1...300).map { ReadingLine("行\($0) " + String(repeating: "文", count: 110)) }
    var first = 0, attempts = 0, rejected = false
    _ = try await ReaderLoop.run(ReadingMaterial(header: "问题", rows: rows), kind: .growth, maxBytes: 48_000) { _, text, _ in
        attempts += 1
        if text.contains("行1 ") { first += 1 }
        if attempts == 2 { rejected = true; throw CoachError.context }
        return "一段摘要"
    }
    #expect(first == 1 && rejected && attempts > 3)
}

@Test func hourWithRepeatingUIUsesOneCompactRequestWithAllCitations() async throws {
    let s = Session(goals: ["验证导出"], minutes: 60, rules: [])
    let line = String(repeating: "固定的导航工具栏", count: 5)
    let moments = (1...520).map { i in
        Moment(second: i * 6, app: "IDE", window: "导出窗口标题", excerpt: "\(line) · 进度 \(i) · password: abcde", source: "OCR")
    }
    let material = try Coach.material(s, history: [], chat: false, moments: moments)
    var requests = [String]()
    let result = try await ReaderLoop.run(material, kind: .review) { _, text, _ in
        requests.append(text)
        return "已读 #1"
    }
    #expect(requests.count == 1)
    #expect(result.evidence.count == 520)
    let text = requests.joined()
    #expect(text.utf8.count < 48_000)
    #expect(!text.contains("abcde"))
    #expect(text.contains("进度 520") && text.contains("进度 217"))
    #expect(text.components(separatedBy: "导出窗口标题").count == 2)
}

@Test func longSessionCarriesHistoryOnlyIntoFinalReview() async throws {
    let rows = [ReadingLine("以往专注 以前的记忆")] + (1...600).map { i in
        ReadingLine("#\(i) " + String(repeating: "证", count: 155), evidence: [i])
    }
    var passes = 0, leaks = 0, sawHistory = false
    let result = try await ReaderLoop.run(ReadingMaterial(header: "目标", rows: rows), kind: .review) { kind, text, _ in
        if kind == .reading {
            passes += 1
            if text.contains("以前的记忆") { leaks += 1 }
            return "进展 #1"
        }
        sawHistory = text.contains("以前的记忆")
        return "完成"
    }
    #expect(sawHistory && leaks == 0)
    #expect(passes <= 3 && result.notes.count == passes)
    #expect(result.notes.first?.from == 1 && result.notes.last?.through == 600)
}

@Test func repeatedScreenMetadataIsDefinedInEveryAcceptedSliceAfterFallback() async throws {
    let session = Session(goals: ["复查"], minutes: 30, rules: [])
    let common = "通用的检查步骤以及执行方式"
    let moments = (1...420).map { i in
        Moment(second: i, app: "浏览器", window: "复查窗口", excerpt: "\(common) · 单独改动\(i)", source: "OCR")
    }
    let material = try Coach.material(session, history: [], chat: false, moments: moments)
    var seen: [Int] = []
    var accepted = 0
    _ = try await ReaderLoop.run(material, kind: .review) { step, text, _ in
        if text.utf8.count > 4600 { throw CoachError.context }
        if step == .reading {
            accepted += 1
            #expect(text.contains(common) && text.contains("复查窗口"))
            seen += text.split(separator: "\n").compactMap { line in
                line.hasPrefix("#") ? Int(line.dropFirst().prefix(while: \.isNumber)) : nil
            }
        }
        return "完成"
    }
    #expect(accepted > 1 && seen == Array(1...420))
}

@Test func longContextPricingCapsTheInitialMaterial() {
    let service = AIService(longContext: LongContext(threshold: 64_000, rates: Rates(input: 12, output: 30)))
    #expect(ReaderLoop.budget(for: service) < 64_000)
    #expect(ReaderLoop.budget(for: AIService()) > 100_000)
}

@Test func shortAnswerFromNotesDoesNotPayForASecondPass() async throws {
    let mat = ReadingMaterial(header: "用户当前问题", rows: [ReadingLine("原文", evidence: [1])])
    var calls = 0
    let result = try await ReaderLoop.followUp(mat, notes: [ReadingNote(from: 1, through: 1, text: "完成校验")]) { _, _, _ in
        calls += 1
        return #"{"answer":"完成校验。"}"#
    }
    #expect(calls == 1 && result.answer == "完成校验。")
}

@Test func focusedEvidenceLookupIsLocalAndBounded() async throws {
    let rows = (1...400).map { ReadingLine("片段\($0)。", evidence: [$0]) }
    let mat = ReadingMaterial(header: "核对报错", rows: rows)
    let notes = [ReadingNote(from: 1, through: 400, text: "报错 #201")]
    var requests: [String] = []
    _ = try await ReaderLoop.followUp(mat, notes: notes) { kind, text, _ in
        if kind == .lookup { return #"{"evidence":[201,201,0,-1,9223372036854775807]}"# }
        requests.append(text)
        return "核对过了"
    }
    #expect(requests.count == 1)
    let excerpt = requests.joined()
    #expect(excerpt.contains("片段201。") && excerpt.contains("片段200。") && excerpt.contains("片段202。"))
    #expect(!excerpt.contains("片段15。") && !excerpt.contains("片段400。"))
}

@Test func largeDirectReviewCanAnswerFromItsLocalIndexWithoutReplayingOCR() async throws {
    var session = Session(goals: ["查验"], minutes: 60, rules: [])
    session.review = "核对完成"
    session.chat = [Chat(user: true, text: "上次结论是什么")]
    let events = (1...620).map { i in
        Moment(second: i, app: "IDE", window: "调试", excerpt: "不同文字\(i)" + String(repeating: "示", count: 43), source: "OCR")
    }
    let mat = try Coach.material(session, history: [], chat: true, moments: events)
    let notes = ReaderLoop.localIndex(mat)
    #expect(notes.first?.from == 1 && notes.last?.through == 620)
    var requests: [String] = []
    _ = try await ReaderLoop.followUp(mat, notes: notes) { _, text, _ in
        requests.append(text)
        return #"{"answer":"核对完成。"}"#
    }
    #expect(requests.count == 1)
    #expect(requests.first?.contains("核对完成") == true && requests.first?.contains("不同文字") == false)
    #expect(ReaderLoop.localIndex(ReadingMaterial(header: "短", rows: Array(mat.rows.prefix(8)))).isEmpty)
}
