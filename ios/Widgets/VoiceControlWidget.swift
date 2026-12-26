import AppIntents
import SwiftUI
import WidgetKit

/// 控制中心与锁屏底部按钮控件（iOS 18+）：一键直达 Kown 语音速问 ——「随身 AI 对讲机」。
/// 用户在控制中心「添加控件」里搜 Kown 即可加入，也可设到锁屏底部按钮。
@available(iOS 18.0, *)
struct VoiceControlWidget: ControlWidget {
    static let kind = "com.xiaobo.kown.widgets.voicecontrol"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenVoiceChatControlIntent()) {
                Label("Kown 语音速问", systemImage: "waveform.circle.fill")
            }
        }
        .displayName("Kown 语音速问")
        .description("一键打开 Kown 并进入实时语音对话。")
    }
}

/// 控制中心 / 锁屏按钮控件（iOS 18+）：一键「新建议会对比」（`kown://new?mode=council`）。
@available(iOS 18.0, *)
struct CouncilControlWidget: ControlWidget {
    static let kind = "com.xiaobo.kown.widgets.councilcontrol"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenCouncilCompareControlIntent()) {
                Label("新建议会对比", systemImage: "person.3.fill")
            }
        }
        .displayName("新建议会对比")
        .description("一键打开 Kown 并新建多模型议会对比会话。")
    }
}

/// 控制中心 / 锁屏按钮控件（iOS 18+）：一键「打开工作台」（`kown://workspace`）。
@available(iOS 18.0, *)
struct WorkspaceControlWidget: ControlWidget {
    static let kind = "com.xiaobo.kown.widgets.workspacecontrol"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenWorkspaceHubControlIntent()) {
                Label("打开 Kown 工作台", systemImage: "square.grid.2x2.fill")
            }
        }
        .displayName("打开工作台")
        .description("一键打开 Kown 工作台，查看晨报、任务与快捷工具。")
    }
}

/// 控件点按动作：经深链 `kown://voice` 打开主 app 并直达语音对话界面。
/// 控件的 intent 在扩展进程里跑，拿不到主 app 状态 → 用 OpenURLIntent 把路由交给主 app 的深链处理。
@available(iOS 18.0, *)
struct OpenVoiceChatControlIntent: AppIntent {
    static var title: LocalizedStringResource { "打开 Kown 语音速问" }
    static var description: IntentDescription {
        IntentDescription("打开 Kown 并直接进入语音对话界面。")
    }
    /// 点按控件即把主 app 带到前台。
    static var openAppWhenRun: Bool { true }

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "kown://voice")!))
    }
}

/// 控件点按动作：经深链 `kown://new?mode=council` 打开主 app 并新建议会对比会话。
@available(iOS 18.0, *)
struct OpenCouncilCompareControlIntent: AppIntent {
    static var title: LocalizedStringResource { "新建议会对比" }
    static var description: IntentDescription {
        IntentDescription("打开 Kown 并新建一场多模型议会对比。")
    }
    static var openAppWhenRun: Bool { true }

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "kown://new?mode=council")!))
    }
}

/// 控件点按动作：经深链 `kown://workspace` 打开主 app 工作台中心。
@available(iOS 18.0, *)
struct OpenWorkspaceHubControlIntent: AppIntent {
    static var title: LocalizedStringResource { "打开 Kown 工作台" }
    static var description: IntentDescription {
        IntentDescription("打开 Kown 并进入工作台中心。")
    }
    static var openAppWhenRun: Bool { true }

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "kown://workspace")!))
    }
}
