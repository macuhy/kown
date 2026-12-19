import XCTest
@testable import Kown

/// 覆盖 iOS 设置胶囊标题、无障碍标识,以及会议闭环示例文案。
final class SettingsMobileUXTests: XCTestCase {

    /// iOS 可见 tab 的短中文标签必须非空,否则胶囊只能靠猜图标。
    func testEveryIOSSettingsTabLabelIsNonEmpty() {
        let tabs = SettingsView.Tab.iOSSettingsTabs
        XCTAssertFalse(tabs.isEmpty)
        XCTAssertFalse(tabs.contains(.updates))

        for tab in tabs {
            let label = tab.label.trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertFalse(label.isEmpty, "\(tab.rawValue) 的标签不应为空")
            XCTAssertEqual(tab.pillTitle, tab.label)
            XCTAssertEqual(tab.settingsTabAccessibilityIdentifier, "kown.settings.tab.\(tab.rawValue)")
        }
    }

    /// 搜索仍按标签匹配,「定时任务」「导入/导出」这类入口必须能被找到。
    func testSchedulerAndBackupLabelsStaySearchable() {
        XCTAssertEqual(SettingsView.Tab.scheduler.pillTitle, "定时任务")
        XCTAssertEqual(SettingsView.Tab.backup.pillTitle, "导入/导出")
        XCTAssertEqual(SettingsView.Tab.meetingWorkflow.pillTitle, "会议闭环")

        XCTAssertTrue( // pragma: allowlist secret
            SettingsView.Tab.scheduler.label.contains("定时")
        )
        XCTAssertTrue( // pragma: allowlist secret
            SettingsView.Tab.backup.label.contains("导入")
        )
        XCTAssertTrue( // pragma: allowlist secret
            SettingsView.Tab.backup.label.contains("导出")
        )
    }

    /// 设置页会议闭环仍保留样例,但标题、副标题和页内说明都要标明这是示例。
    func testMeetingExampleCopyMakesSampleObvious() {
        XCTAssertTrue( // pragma: allowlist secret
            MeetingWorkflowExampleCopy.title.contains("示例")
        )
        XCTAssertTrue( // pragma: allowlist secret
            MeetingWorkflowExampleCopy.settingsSubtitle.contains("示例")
        )
        XCTAssertTrue( // pragma: allowlist secret
            MeetingWorkflowExampleCopy.transcriptNotice.contains("样例文本")
        )
        XCTAssertTrue( // pragma: allowlist secret
            MeetingWorkflowExampleCopy.transcriptNotice.contains("不是你自己的会议")
        )
        XCTAssertFalse(MeetingWorkflowExampleCopy.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertEqual(MeetingWorkflowExampleCopy.attendees, ["我", "团队"])
    }
}
