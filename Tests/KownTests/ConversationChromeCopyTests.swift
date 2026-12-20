import XCTest
@testable import Kown

/// 对话页中文标题、用户称呼和 24 小时时间。
final class ConversationChromeCopyTests: XCTestCase {
    /// 轮次卡片标题跟模式栏用同一套中文名。
    func testTurnCardTitlesAreChinese() {
        XCTAssertEqual(ConversationChromeCopy.userLabel, "你")
        XCTAssertEqual(ConversationChromeCopy.liveBadge, "生成中")
        XCTAssertEqual(ConversationMode.council.turnCardTitle, "议会")
        XCTAssertEqual(ConversationMode.direct.turnCardTitle, "直接")
        XCTAssertEqual(ConversationMode.compare.turnCardTitle, "对比")
        XCTAssertEqual(ConversationMode.debate.turnCardTitle, "辩论")
        XCTAssertEqual(ConversationMode.structured.turnCardTitle, "结构化")
        XCTAssertEqual(ConversationMode.tournament.turnCardTitle, "擂台")
        XCTAssertEqual(ConversationMode.translate.turnCardTitle, "翻译")
    }

    /// 气泡时间固定 24 小时，晚上 11 点显示 23:59，不出现 PM。
    func testMessageTimeUsesTwentyFourHourClock() {
        let zone = TimeZone(secondsFromGMT: 0)!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 23, minute: 59))!
        let text = ConversationChromeCopy.messageTime(date, timeZone: zone)
        XCTAssertEqual(text, "23:59")
        XCTAssertFalse(text.contains("PM"))
        XCTAssertFalse(text.contains("AM"))
    }

    /// 会话列表：今天只显示时间，同年显示中文月日，跨年带上年份。
    func testSidebarDateUsesChineseMonthAndDay() {
        let zone = TimeZone(secondsFromGMT: 0)!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 8, minute: 0))!
        let today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 0, minute: 1))!
        let earlierThisYear = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 8, minute: 2))!
        let lastYear = calendar.date(from: DateComponents(year: 2025, month: 12, day: 19, hour: 8, minute: 2))!

        XCTAssertEqual(
            ConversationChromeCopy.sidebarDate(today, now: now, calendar: calendar, timeZone: zone),
            "00:01"
        )
        XCTAssertEqual(
            ConversationChromeCopy.sidebarDate(earlierThisYear, now: now, calendar: calendar, timeZone: zone),
            "12月19日 08:02"
        )
        XCTAssertEqual(
            ConversationChromeCopy.sidebarDate(lastYear, now: now, calendar: calendar, timeZone: zone),
            "2025年12月19日"
        )
        XCTAssertEqual(
            ConversationChromeCopy.exportDate(earlierThisYear, timeZone: zone),
            "2026年12月19日"
        )
    }

    /// 窄列回答卡也显示操作短标题，保存不再只剩一个图标。
    func testAnswerFooterShowsTitlesOnCompactColumn() {
        XCTAssertTrue(AnswerActionChrome.showsTitles(compactColumn: true)) // pragma: allowlist secret
        XCTAssertTrue(AnswerActionChrome.showsTitles(compactColumn: false)) // pragma: allowlist secret
    }

    /// 主席、裁判、总结和主持的卡片前缀改成中文。
    func testChairRolePrefixesAreChinese() {
        XCTAssertEqual(ChairSummaryCard.Role.chair.prefix, "主席")
        XCTAssertEqual(ChairSummaryCard.Role.judge.prefix, "裁判")
        XCTAssertEqual(ChairSummaryCard.Role.summary.prefix, "总结")
        XCTAssertEqual(ChairSummaryCard.Role.moderator.prefix, "主持")
    }
}
