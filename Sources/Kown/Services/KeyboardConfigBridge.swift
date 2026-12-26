import Foundation

/// 写给 AI 键盘扩展的精简自定义技能快照（跨平台定义，便于 macOS 单测覆盖序列化）。
/// 字段必须与 `ios/Keyboard/KeyboardModel.swift` 中的 `KeyboardSkillItem` 保持一致。
struct KeyboardSkillSnapshot: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var summary: String
    var instructions: String
    var icon: String
}

/// 技能快照裁剪与 App Group UserDefaults 编解码器（纯逻辑，跨平台可单测）。
enum KeyboardSkillBridgeCodec {
    static let skillsKey = "kown.keyboard.skills.v1"
    static let maxSkillCount = 12
    static let maxSummaryChars = 120
    static let maxInstructionsChars = 1_200

    /// 从主 App 技能列表提取「已启用且用户自定义」的精简快照。
    static func makeSnapshots(
        from skills: [Skill],
        maxCount: Int = maxSkillCount
    ) -> [KeyboardSkillSnapshot] {
        var out: [KeyboardSkillSnapshot] = []
        out.reserveCapacity(min(skills.count, maxCount))

        for skill in skills where skill.enabled && !skill.isPreset {
            let name = skill.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let instructions = skill.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !instructions.isEmpty else { continue }

            let summary = String(
                skill.summary
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .prefix(maxSummaryChars)
            )
            let compactInstructions = String(instructions.prefix(maxInstructionsChars))
            out.append(KeyboardSkillSnapshot(
                id: skill.id,
                name: String(name.prefix(24)),
                summary: summary,
                instructions: compactInstructions,
                icon: inferredIcon(for: skill)
            ))
            if out.count >= maxCount { break }
        }
        return out
    }

    static func encode(_ snapshots: [KeyboardSkillSnapshot]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(snapshots)
    }

    static func decode(_ data: Data) throws -> [KeyboardSkillSnapshot] {
        try JSONDecoder().decode([KeyboardSkillSnapshot].self, from: data)
    }

    /// 将筛选后的自定义技能快照写入指定的 `UserDefaults`（App Group 容器或测试套件），返回写入条数。
    @discardableResult
    static func sync(_ skills: [Skill], to userDefaults: UserDefaults?) -> Int {
        let snapshots = makeSnapshots(from: skills)
        guard let userDefaults else { return snapshots.count }
        if snapshots.isEmpty {
            userDefaults.removeObject(forKey: skillsKey)
            return 0
        }
        if let data = try? encode(snapshots) {
            userDefaults.set(data, forKey: skillsKey)
        }
        return snapshots.count
    }

    static func load(from userDefaults: UserDefaults?) -> [KeyboardSkillSnapshot] {
        guard let data = userDefaults?.data(forKey: skillsKey),
              let decoded = try? decode(data) else {
            return []
        }
        return decoded
    }

    private static func inferredIcon(for skill: Skill) -> String {
        let haystack = (skill.name + " " + skill.summary + " " + skill.keywords.joined(separator: " ")).lowercased()
        if haystack.contains("翻译") || haystack.contains("translate") || haystack.contains("英译") || haystack.contains("中译") {
            return "globe"
        }
        if haystack.contains("代码") || haystack.contains("code") || haystack.contains("sql") || haystack.contains("json") {
            return "chevron.left.forwardslash.chevron.right"
        }
        if haystack.contains("邮件") || haystack.contains("mail") || haystack.contains("周报") || haystack.contains("汇报") {
            return "envelope"
        }
        if haystack.contains("总结") || haystack.contains("摘要") || haystack.contains("提炼") {
            return "text.alignleft"
        }
        if haystack.contains("润色") || haystack.contains("改写") || haystack.contains("文案") {
            return "wand.and.stars"
        }
        return "sparkles"
    }
}

#if os(iOS)
import SwiftUI
import UIKit
import Photos

/// 主 app → 键盘扩展(KownKeyboard)的配置桥。
///
/// 键盘扩展是独立进程,拿不到主 app 的本地 secret store / UserDefaults,
/// 只能经 App Group 共享容器传递。工程没配 Keychain access group,也未把
/// Security backend 当作共享通道启用,所以用 **App Group UserDefaults** 存,
/// 设置页明确告知「key 会存放在 App 共享容器供键盘扩展使用」。
///
/// 开关关闭时立刻清除共享配置;provider 变更时由 AppViewModel.saveProviders 保持最新。
/// `SkillsStore` 保存时也会自动调用 `syncSkills(_:)` 同步用户启用的自定义技能快照。
@MainActor
enum KeyboardConfigBridge {
    static let appGroupID = "group.com.xiaobo.kown"
    static let enabledKey = "kown.keyboard.bridge.enabled.v1"
    static let configKey  = "kown.keyboard.provider.v1"
    static let skillsKey  = KeyboardSkillBridgeCodec.skillsKey

    /// 写给键盘扩展的精简配置 —— 字段必须与 ios/Keyboard/KeyboardModel.swift
    /// 里的 `KeyboardProviderConfig` 保持一致(JSON 编码)。
    struct Payload: Codable {
        var name: String
        /// ProviderKind.rawValue:"openAICompatible" / "anthropic"
        var kind: String
        var baseURL: String
        var apiKey: String
        var model: String
    }

    private static var defaults: UserDefaults? { UserDefaults(suiteName: appGroupID) }

    /// 用户在设置页的「AI 键盘」开关(默认关)。
    static var isEnabled: Bool {
        get { defaults?.bool(forKey: enabledKey) ?? false }
        set { defaults?.set(newValue, forKey: enabledKey) }
    }

    /// 写入指定 provider 的连接信息。provider 为 nil / 类型不支持 / 没 key 时清空。
    /// 返回是否成功写入(给设置页反馈用)。
    @discardableResult
    static func sync(provider: ProviderConfig?) -> Bool {
        guard isEnabled,
              let p = provider,
              p.kind == .openAICompatible || p.kind == .anthropic,
              let key = try? KeychainStore.load(id: p.id), !key.isEmpty,
              let data = try? JSONEncoder().encode(Payload(name: p.displayName,
                                                           kind: p.kind.rawValue,
                                                           baseURL: p.baseURL,
                                                           apiKey: key,
                                                           model: p.model))
        else {
            clear()
            return false
        }
        defaults?.set(data, forKey: configKey)
        return true
    }

    /// 将主 App 启用的自定义技能快照同步到 App Group，供 AI 键盘扩展动态展示。
    @discardableResult
    static func syncSkills(_ skills: [Skill]) -> Int {
        KeyboardSkillBridgeCodec.sync(skills, to: defaults)
    }

    static func clear() {
        defaults?.removeObject(forKey: configKey)
    }
}

/// 设置页「AI 键盘」卡片 —— SettingsView 里只挂一行,改动集中在本文件。
/// `onToggle` 由外部(AppViewModel)执行写入/清除,返回是否成功写入配置。
struct KeyboardBridgeSettingsCard: View {
    let onToggle: (Bool) -> Bool

    @State private var enabled = KeyboardConfigBridge.isEnabled
    @State private var synced = false
    @State private var photoStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("AI 键盘", systemImage: "keyboard.badge.ellipsis")
                .font(.headline)
            Text("在任何 app 里切到 Kown 键盘,对正在输入的文字一键润色、翻译、生成回复，并自动同步你在技能库里启用的自定义技能。需先到 系统设置 → 通用 → 键盘 添加「Kown」并允许「完全访问」(联网必需)。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("共享模型配置给键盘", isOn: $enabled)
                .font(.subheadline)
                .onChange(of: enabled) { _, on in
                    synced = onToggle(on)
                }
            if enabled {
                Text(synced
                     ? "已把当前模型的地址、名称和 API Key 写入 App 共享容器,供键盘扩展使用;关闭开关即清除。在「Provider 配置」里点进某个模型可勾「设为键盘模型」指定用哪个。"
                     : "暂无可共享的模型:需要一个已启用、填好 API Key 的 OpenAI 兼容或 Anthropic 模型。")
                    .font(.caption2)
                    .foregroundStyle(synced ? Color.secondary : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)

                Divider().padding(.vertical, 2)

                // 截图回复:键盘打开自动读最近一张截图 → OCR → 生成回复。
                // 这里先取得完整照片权限,避免用户第一次进键盘时才被系统弹窗打断。
                Text("截图回复:开启后,键盘打开会自动识别你最近一张截图里的对话,直接生成回复。需要完整照片权限,「部分照片」无法自动读取未来的新截图。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                photoAccessControl
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onAppear {
            enabled = KeyboardConfigBridge.isEnabled
            if enabled { synced = onToggle(true) }   // 进页面时顺手刷新一次共享配置
            photoStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        }
    }

    /// 相册授权:未决 → 请求按钮;完整授权 → 绿勾;部分授权/被拒 → 引导去系统设置。
    @ViewBuilder
    private var photoAccessControl: some View {
        switch photoStatus {
        case .authorized:
            Label("已允许完整照片权限", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(.green)
        case .limited:
            HStack(spacing: 8) {
                Label("当前是部分照片权限,截图回复不可用", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                Spacer(minLength: 4)
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Link("改为完整访问", destination: url)
                        .font(.caption.weight(.semibold))
                }
            }
        case .denied, .restricted:
            HStack(spacing: 8) {
                Label("相册权限被关闭", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                Spacer(minLength: 4)
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Link("去系统设置", destination: url)
                        .font(.caption.weight(.semibold))
                }
            }
        default:   // .notDetermined
            Button {
                // @Sendable:View 上下文的裸闭包会继承 MainActor 隔离,PhotoKit 在后台队列回调时会执行器断言崩溃。
                PHPhotoLibrary.requestAuthorization(for: .readWrite) { @Sendable status in
                    Task { @MainActor in photoStatus = status }
                }
            } label: {
                Label("允许完整照片权限(生成回复用)", systemImage: "photo.on.rectangle.angled")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}
#endif
