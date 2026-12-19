import Foundation
import Testing
@testable import FocusEcho

private let mac = CaptureScreen(id: 7, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), builtIn: true)
private let left = CaptureScreen(id: 8, frame: CGRect(x: -1600, y: -300, width: 1600, height: 1050), builtIn: false)
private let editor = WindowLayer(id: 10, pid: 400, frame: mac.frame)
private let browser = WindowLayer(id: 11, pid: 500, frame: left.frame)

@Test func bothDisplaysFollowFocusAndDisappearOnUnplug() {
    let stack = [browser, editor]
    func select(_ screens: [CaptureScreen], _ pid: Int32, _ multi: Bool) -> [CaptureTarget] {
        CaptureTarget.select(screens: screens, stack: stack, front: pid, multi: multi)
    }
    #expect(select([mac,left], 400, false).map(\.id) == [10])
    let both = select([mac,left], 400, true)
    #expect(both.map(\.id) == [10,11])
    #expect(both.map(\.display) == ["内建屏", "外接屏 1"])
    #expect(both.map(\.ambient) == [false,true])
    #expect(select([mac,left], 500, true).map(\.id) == [11,10])
    #expect(select([mac], 400, true).map(\.id) == [10])
    #expect(select([mac,left], 600, true).isEmpty)
}

@Test func privateOrSpanningWindowCannotExposeTheWindowBehindIt() {
    let hidden = WindowLayer(id: 9, pid: 500, frame: left.frame)
    // Unavailable IDs are filtered only after picking the topmost layer.
    let targets = CaptureTarget.select(screens: [mac,left], stack: [editor,hidden,browser], front: 400, multi: true)
    #expect(targets.map(\.id) == [10,9])
    let spanning = WindowLayer(id: 8, pid: 400, frame: CGRect(x: -500, y: 0, width: 1800, height: 900))
    #expect(CaptureTarget.select(screens: [left,mac], stack: [spanning,browser], front: 400, multi: true).map(\.id) == [8])
    let mirror = CaptureScreen(id: 21, frame: mac.frame, builtIn: false)
    #expect(CaptureTarget.select(screens: [mac,mirror], stack: [editor], front: 400, multi: true).count == 1)
}

@Test func secondaryEvidenceDoesNotCountAsAppSwitchOrRuleProof() throws {
    var s = Session(goals: ["导出"], minutes: 30, rules: ["先测试"])
    let active = Moment(second: 1, app: "Editor", window: "demo", excerpt: "edit", source: "OCR", display: "内建屏")
    s.timeline.append(active)
    for i in 1...125 {
        s.timeline.append(Moment(second: i, app: "Safari", window: "test", excerpt: "pass \(i)",
                                 source: "OCR", display: "外接屏 1", ambient: true))
    }
    var events = s.timeline.entries
    s.timeline.flush { _,_ in }
    s.timeline.append(active)
    #expect(s.timeline.switches == 0)
    s.timeline.append(Moment(second: 126, app: "Safari", window: "test", excerpt: "pass 125", source: "OCR", display: "外接屏 1"))
    #expect(s.timeline.switches == 1)
    let r = Reflection(review: "复盘", memory: "", checks: [.init(rule: 1, result: .kept, evidence: 2, reason: "看到通过")],
                       suggestion: "建议", obstacle: 2)
    r.apply(to: &s, moments: events)
    #expect(s.judgments.first?.effective == .unknown)
    #expect(s.review == "复盘")
    events = try JSONDecoder().decode([Moment].self, from: JSONEncoder().encode(events))
    let material = try Coach.material(s, history: [], chat: false, moments: events)
    #expect(material.text.contains("外接屏 1") && material.text.contains("旁屏"))
}

@Test func preferenceStaysOffForExistingProfiles() throws {
    let raw = try JSONEncoder().encode(Settings())
    var prefs = try JSONDecoder().decode(Settings.self, from: raw)
    #expect(prefs.multiDisplay != true)
    prefs.multiDisplay = true
    let encoded = try JSONEncoder().encode(prefs)
    #expect(try JSONDecoder().decode(Settings.self, from: encoded).multiDisplay == true)
}
