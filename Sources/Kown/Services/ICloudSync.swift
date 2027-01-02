import Foundation
import Observation

extension Notification.Name {
    /// `NSMetadataQuery` 监听到云端 `.kown` 会话或配置发生增量变更后广播（已防抖）。
    /// `userInfo["summary"]` 携带 `ICloudChangeSummary`。
    static let kownICloudDidDetectRemoteChanges = Notification.Name("kown.iCloud.didDetectRemoteChanges")
}

/// 一次 iCloud 云端增量变更的结构化摘要，用于上层按需增量刷新会话或配置。
struct ICloudChangeSummary: Sendable, Equatable {
    let changedConversationIDs: [UUID]
    let configChanged: Bool
    let knowledgeChanged: Bool
    let memoriesChanged: Bool
    let pendingDownloadCount: Int
    let detectedAt: Date

    var hasAnyChange: Bool {
        !changedConversationIDs.isEmpty || configChanged || knowledgeChanged || memoriesChanged || pendingDownloadCount > 0
    }

    /// 纯函数:把一组 `.kown` 内部路径分类为具体的会话/配置变更集合（过滤敏感文件如 `apikeys.json`）。
    nonisolated static func classify(
        paths: [String],
        pendingDownloadCount: Int = 0,
        detectedAt: Date = Date()
    ) -> ICloudChangeSummary {
        var convIDs: [UUID] = []
        var seenConv = Set<UUID>()
        var configChanged = false
        var knowledgeChanged = false
        var memoriesChanged = false

        for rawPath in paths {
            let normalized = rawPath.replacingOccurrences(of: "\\", with: "/")
            guard let markerRange = normalized.range(of: "/.kown/") else { continue }
            let relative = String(normalized[markerRange.upperBound...])
            guard !relative.isEmpty else { continue }

            let filename = (relative as NSString).lastPathComponent
            if ICloudSync.sensitiveFilenamesExcludedFromCloudCopy.contains(filename) {
                continue
            }

            if relative.hasPrefix("conversations/") && filename.hasSuffix(".json") {
                let stem = String(filename.dropLast(".json".count))
                // 兼容冲突副本名如 "<uuid> 2.json"，提取前段 UUID
                let candidate = stem.split(separator: " ").first.map(String.init) ?? stem
                if let uuid = UUID(uuidString: candidate), seenConv.insert(uuid).inserted {
                    convIDs.append(uuid)
                }
            } else if relative == "config.json" || relative == "web_search.json" || relative == "tts.json" || relative == "folders.json" {
                configChanged = true
            } else if relative.hasPrefix("knowledge/") {
                knowledgeChanged = true
            } else if relative == "memories.json" {
                memoriesChanged = true
            }
        }

        return ICloudChangeSummary(
            changedConversationIDs: convIDs,
            configChanged: configChanged,
            knowledgeChanged: knowledgeChanged,
            memoriesChanged: memoriesChanged,
            pendingDownloadCount: pendingDownloadCount,
            detectedAt: detectedAt
        )
    }
}

/// iCloud Drive 同步管理器。
///
/// 方案:把会话 / Provider 配置 / Web Search 配置 这三类 JSON 文件,从本地
/// `~/.kown` / `<Documents>/.kown` 切换到 iCloud Ubiquity Container 的 Documents
/// 子目录里。系统自动跨设备同步,Foundation 处理后台上传 / 拉取 / 冲突。
///
/// API Key 通过 `KeychainStore` secret-store facade 管理;当前默认 JSON 后端
/// (`apikeys.json`) 不参与同步,继续留在本地敏感目录。
///
/// 容器可用性 + 用户偏好共同决定 `activeDataDirectory`;Store 们只问这一个 URL。
@Observable
@MainActor
final class ICloudSync {
    static let shared = ICloudSync()

    /// 容器 identifier — 必须与 entitlements 里的 `com.apple.developer.icloud-container-identifiers`
    /// 第一项一致。Apple Developer 开 Container 时需要用同一个 ID。
    nonisolated static let containerIdentifier = "iCloud.com.xiaobo.kown"

    nonisolated private static let prefKey = "kown.iCloudSync.enabled.v1"
    /// Default JSON secret-store file is local-sensitive data; never copy it during
    /// iCloud migration, mirror, or conflict reconciliation.
    nonisolated static let sensitiveFilenamesExcludedFromCloudCopy: Set<String> = ["apikeys.json"]

    /// 用户的开关偏好(持久化到 UserDefaults)。
    /// 即使容器临时不可用(账号登出),偏好本身不丢 — 重新登录后自动恢复同步。
    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.prefKey)
            if isEnabled {
                startMetadataObserver()
            } else {
                stopMetadataObserver()
            }
        }
    }

    /// 容器 Documents 子目录的本地缓存路径(系统会在后台与云端同步)。
    /// nil = entitlement 没配 / 用户没登录 iCloud / 容器不可达。
    private(set) var containerDocumentsURL: URL?

    /// `NSMetadataQuery` 实时云端变更监听是否处于运行中。
    private(set) var isObservingMetadata: Bool = false

    /// 最近一次收到云端增量变更的时间（防抖落定后更新）。
    private(set) var lastRemoteChangeAt: Date?

    /// 最近一次云端增量变更摘要。
    private(set) var lastChangeSummary: ICloudChangeSummary?

    /// 可选回调：上层（如主界面）可注册接收防抖后的增量变更通知。
    var onRemoteChangesDetected: (@MainActor (ICloudChangeSummary) -> Void)?

    private var metadataQuery: NSMetadataQuery?
    private var metadataObservers: [NSObjectProtocol] = []
    private var metadataDebounceTask: Task<Void, Never>?
    private var pendingChangedPaths: [String] = []
    private var pendingDownloadTotal: Int = 0
    private var metadataGatherCompleted: Bool = false

    /// 是否允许往 iCloud `.kown` 写入。
    ///
    /// **关键不变式 — 不要随意改这个 gate 的语义**:
    /// 即使 `containerDocumentsURL` 已经拿到(几十 ms),也**不能**立刻往
    /// `.kown` 写,因为 iCloud 可能还在后台把现有 `.kown` 拉成 placeholder。
    /// 这时本地 `.kown` 不存在;只要任何 `createDirectory(...intermediates:true)`
    /// 触发本地 `.kown` 凭空生成 → 跟云上的旧 `.kown` 撞车 → macOS 把云上的
    /// 重命名成 `.kown 2/3/4...`,用户会话"突然消失"。
    ///
    /// 这个 gate 在 init / refresh 时:等本地 `.kown` 出现(iCloud 同步好了)
    /// 或 10s timeout 后才置 true。这之前 `activeDataDirectory` 强制走本地。
    private(set) var readyForCloudWrite: Bool = false

    /// 容器是否可达(UI 显示用,不代表能安全写)。
    var isAvailable: Bool { containerDocumentsURL != nil }

    /// 当前实际的同步状态(用于 UI 展示)。
    var status: Status {
        if isEnabled {
            return isAvailable ? .syncing : .signedOutOrUnavailable
        } else {
            return isAvailable ? .available : .unavailable
        }
    }

    enum Status {
        /// 容器可用但用户关着同步。
        case available
        /// 容器可用 + 同步打开。
        case syncing
        /// 用户没登录 iCloud,或容器还没 provision。
        case unavailable
        /// 同步打开但容器不可用 — UI 需要警示。
        case signedOutOrUnavailable

        var displayText: String {
            switch self {
            case .available:              return "iCloud 可用 · 同步未开启"
            case .syncing:                return "iCloud 同步已开启"
            case .unavailable:            return "iCloud 不可用 · 请检查账号"
            case .signedOutOrUnavailable: return "iCloud 已登出或暂时不可达"
            }
        }

        var isHealthy: Bool {
            self == .available || self == .syncing
        }
    }

    private init() {
        self.isEnabled = UserDefaults.standard.bool(forKey: Self.prefKey)
        Task(priority: .utility) { @MainActor [weak self] in
            await self?.bootstrapICloud()
        }
        // 监听 iCloud 账号切换 — 用户登出/切换 Apple ID 时容器 token 变化,需要重探测。
        NotificationCenter.default.addObserver(
            forName: .NSUbiquityIdentityDidChange,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task(priority: .utility) { @MainActor [weak self] in
                await self?.bootstrapICloud()
            }
        }
    }

    /// 重新探测 iCloud 容器(账号切换 / 启动后手动刷新调用)。
    func refreshContainerURL() {
        Task(priority: .utility) { @MainActor [weak self] in
            await self?.bootstrapICloud()
        }
    }

    /// 完整的 iCloud 启动流程（全部磁盘探测/冲突合并在无 `self` 捕获的 `Task.detached` 内执行，严格满足 Swift 6 并发安全）:
    /// 1. 拿 container Documents URL
    /// 2. 立刻 expose 给 main thread(UI 拿到正确 status)
    /// 3. **等本地 `.kown` 出现**(iCloud 把 placeholder 同步下来)再开闸允许写
    ///    最多等 10s;超时就认定云上没有 `.kown`(全新账号),开闸允许首次创建
    /// 4. 跑 reconcile(merge `.kown N` 兄弟回 `.kown`) 与损坏会话 JSON 隔离
    private func bootstrapICloud() async {
        let containerID = Self.containerIdentifier
        let documents: URL? = await Task.detached(priority: .utility) {
            let url = FileManager.default.url(forUbiquityContainerIdentifier: containerID)
            let docs = url?.appendingPathComponent("Documents", isDirectory: true)
            if let docs {
                try? FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
            }
            return docs
        }.value

        // 立刻 expose URL,UI 状态先到位(reconcile / 闸门关着也能正确显)
        self.containerDocumentsURL = documents
        self.readyForCloudWrite = false   // 重置闸门
        self.metadataGatherCompleted = false
        let shouldObserve: Bool
        if documents != nil && self.isEnabled {
            self.startMetadataObserver()
            shouldObserve = true
        } else {
            self.stopMetadataObserver()
            shouldObserve = false
        }

        guard let documents else { return }

        // 关键:等 iCloud 把 `.kown` 同步到本地(哪怕只是 placeholder 都算)，
        // 或等待 NSMetadataQuery 完成首轮云端索引收集（可提前确认云端是否已有 `.kown`，
        // 消除切前台 10s 盲等以及抢先建空 `.kown` 触发 `.kown 2` 冲突的隐患）。
        let cloudKown = documents.appendingPathComponent(".kown", isDirectory: true)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            let exists = await Task.detached(priority: .utility) {
                FileManager.default.fileExists(atPath: cloudKown.path)
            }.value
            if exists { break }
            if shouldObserve && self.metadataGatherCompleted { break }
            try? await Task.sleep(nanoseconds: 250_000_000)  // 250ms 轮一次
        }

        self.readyForCloudWrite = true

        // 闸门已开后再 reconcile;此时 `.kown` 已就位,merge 安全
        await Task.detached(priority: .utility) {
            Self.reconcileConflictSiblings(in: documents)
            let convDir = cloudKown.appendingPathComponent("conversations", isDirectory: true)
            _ = Self.quarantineCorruptedConversationFiles(in: convDir)
        }.value
    }

    // MARK: - NSMetadataQuery 实时增量监听

    /// 启动 `NSMetadataQuery` 实时监听 iCloud Ubiquity Documents 中的 `.kown` JSON 变更。
    /// 重复调用幂等；测试环境下自动跳过以免拉起系统守护查询。
    func startMetadataObserver() {
        guard !isRunningUnderXCTest else { return }
        guard isEnabled, containerDocumentsURL != nil else { return }
        guard metadataQuery == nil else { return }

        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K LIKE '*.json'", NSMetadataItemFSNameKey)
        query.notificationBatchingInterval = 0.5

        let center = NotificationCenter.default
        let gatherObserver = center.addObserver(
            forName: .NSMetadataQueryDidFinishGathering,
            object: query,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleMetadataGatherFinished()
            }
        }

        let updateObserver = center.addObserver(
            forName: .NSMetadataQueryDidUpdate,
            object: query,
            queue: .main
        ) { [weak self] notification in
            let extracted = Self.extractMetadataChanges(from: notification.userInfo)
            Task { @MainActor [weak self] in
                self?.handleMetadataDidUpdate(paths: extracted.paths, placeholderURLs: extracted.placeholderURLs)
            }
        }

        metadataObservers = [gatherObserver, updateObserver]
        metadataQuery = query
        isObservingMetadata = query.start()
    }

    /// 停止 `NSMetadataQuery` 实时监听并清理观察者与防抖任务。
    func stopMetadataObserver() {
        metadataDebounceTask?.cancel()
        metadataDebounceTask = nil
        pendingChangedPaths.removeAll()
        pendingDownloadTotal = 0

        if let query = metadataQuery {
            query.disableUpdates()
            query.stop()
            metadataQuery = nil
        }
        let center = NotificationCenter.default
        for token in metadataObservers {
            center.removeObserver(token)
        }
        metadataObservers.removeAll()
        isObservingMetadata = false
    }

    private func handleMetadataGatherFinished() {
        guard let query = metadataQuery else { return }
        query.disableUpdates()
        defer { query.enableUpdates() }

        var kownPaths: [String] = []
        var placeholders: [URL] = []

        for idx in 0..<query.resultCount {
            guard let item = query.result(at: idx) as? NSMetadataItem else { continue }
            guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else { continue }
            let path = url.path
            guard path.contains("/.kown/") else { continue }
            guard !Self.sensitiveFilenamesExcludedFromCloudCopy.contains(url.lastPathComponent) else { continue }
            kownPaths.append(path)
            let status = item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String
            if status != NSMetadataUbiquitousItemDownloadingStatusCurrent {
                placeholders.append(url)
            }
        }

        metadataGatherCompleted = true
        if !placeholders.isEmpty {
            Self.startDownloading(urls: placeholders)
        }
        // 首轮扫描发现了云端变更或占位文件，走统一防抖通知上层按需增量刷新。
        if !kownPaths.isEmpty {
            scheduleDebouncedChangeNotification(paths: kownPaths, pendingDownloads: placeholders.count)
        }
    }

    private func handleMetadataDidUpdate(paths: [String], placeholderURLs: [URL]) {
        guard let query = metadataQuery else { return }
        query.disableUpdates()
        defer { query.enableUpdates() }

        if !placeholderURLs.isEmpty {
            Self.startDownloading(urls: placeholderURLs)
        }
        guard !paths.isEmpty || !placeholderURLs.isEmpty else { return }
        scheduleDebouncedChangeNotification(paths: paths, pendingDownloads: placeholderURLs.count)
    }

    private func scheduleDebouncedChangeNotification(paths: [String], pendingDownloads: Int) {
        pendingChangedPaths.append(contentsOf: paths)
        pendingDownloadTotal += pendingDownloads

        metadataDebounceTask?.cancel()
        metadataDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, !Task.isCancelled else { return }
            let collectedPaths = self.pendingChangedPaths
            let downloadCount = self.pendingDownloadTotal
            self.pendingChangedPaths.removeAll()
            self.pendingDownloadTotal = 0

            let summary = ICloudChangeSummary.classify(
                paths: collectedPaths,
                pendingDownloadCount: downloadCount
            )
            guard summary.hasAnyChange else { return }
            self.lastRemoteChangeAt = summary.detectedAt
            self.lastChangeSummary = summary
            self.onRemoteChangesDetected?(summary)
            NotificationCenter.default.post(
                name: .kownICloudDidDetectRemoteChanges,
                object: self,
                userInfo: ["summary": summary]
            )
        }
    }

    /// 同步从 `NSMetadataQueryDidUpdate` 的 `userInfo` 提取 Sendable 路径与未下载占位 URL。
    private nonisolated static func extractMetadataChanges(
        from userInfo: [AnyHashable: Any]?
    ) -> (paths: [String], placeholderURLs: [URL]) {
        guard let userInfo else { return ([], []) }
        let keys = [
            NSMetadataQueryUpdateAddedItemsKey,
            NSMetadataQueryUpdateChangedItemsKey,
            NSMetadataQueryUpdateRemovedItemsKey
        ]
        var paths: [String] = []
        var placeholders: [URL] = []

        for key in keys {
            guard let items = userInfo[key] as? [NSMetadataItem] else { continue }
            for item in items {
                guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else { continue }
                let path = url.path
                guard path.contains("/.kown/") else { continue }
                guard !sensitiveFilenamesExcludedFromCloudCopy.contains(url.lastPathComponent) else { continue }
                paths.append(path)

                if key != NSMetadataQueryUpdateRemovedItemsKey {
                    let status = item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String
                    if status != NSMetadataUbiquitousItemDownloadingStatusCurrent {
                        placeholders.append(url)
                    }
                }
            }
        }
        return (paths, placeholders)
    }

    private nonisolated static func startDownloading(urls: [URL]) {
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            for url in urls {
                try? fm.startDownloadingUbiquitousItem(at: url)
            }
        }
    }

    /// 找 iCloud Documents 里所有 ".kown 2" / ".kown 3" 之类的冲突备份目录(已被 reconcile 过的)
    /// — 用户在 Settings 里看到统计、可手动删除以释放 iCloud 配额。
    @MainActor
    func conflictBackupDirectories() -> [URL] {
        guard let cloud = containerDocumentsURL else { return [] }
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: cloud,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ) else { return [] }
        return entries.filter { url in
            let name = url.lastPathComponent
            guard name.hasPrefix(".kown ") else { return false }
            let suffix = name.dropFirst(".kown ".count)
            return !suffix.isEmpty && suffix.allSatisfy { $0.isNumber }
        }
    }

    /// 统计冲突备份的文件总数(给 UI 显示用)
    @MainActor
    func conflictBackupFileCount() -> Int {
        let fm = FileManager.default
        var total = 0
        for dir in conflictBackupDirectories() {
            if let en = fm.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: []) {
                for case let url as URL in en {
                    let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
                    if isFile { total += 1 }
                }
            }
        }
        return total
    }

    /// 用户确认后调用 — 真正删除所有 `.kown N` 备份目录。
    /// 因为 `.kown` 已经通过 reconcile 拿到了所有数据,这些备份是冗余的。
    @discardableResult
    @MainActor
    func deleteConflictBackups() -> Int {
        let dirs = conflictBackupDirectories()
        var removed = 0
        for dir in dirs {
            if (try? FileManager.default.removeItem(at: dir)) != nil {
                removed += 1
            }
        }
        return removed
    }

    /// 自愈:扫 iCloud Documents 里所有 ".kown 2" / ".kown 3" 类的冲突重命名目录,
    /// 把里面的文件递归 merge 回 ".kown"(skip 已存在的,不覆盖)。
    ///
    /// 冲突产生原因:新设备启动时本地还没 download 已有的 `.kown`,
    /// `activeDataDirectory` getter 又 eager 建了空 `.kown`,跟云上有数据的 `.kown` 撞车 →
    /// macOS 把旧的重命名成 `.kown 2`,新空的"赢"。
    /// 修这个根因比较复杂(要 NSMetadataQuery 探测云上状态再决定建不建),
    /// 但**自动 reconcile 是 100% 安全的兜底**:不管以前怎么坏过,启动一次就把数据救回来。
    ///
    /// 处理后**不**删除 `.kown N`,留作用户人工核对的备份。下个版本可加 UI 提示用户清理。
    private nonisolated static func reconcileConflictSiblings(in documentsURL: URL) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: documentsURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ) else { return }

        let mainKown = documentsURL.appendingPathComponent(".kown", isDirectory: true)
        // 匹配 ".kown 2" / ".kown 3" / ".kown 10" 这种(macOS 冲突重命名格式)
        let siblings = entries.filter { url in
            let name = url.lastPathComponent
            guard name.hasPrefix(".kown ") else { return false }
            let suffix = name.dropFirst(".kown ".count)
            return !suffix.isEmpty && suffix.allSatisfy { $0.isNumber }
        }
        guard !siblings.isEmpty else { return }

        // 确保 .kown 存在(可能这是首次启动,还没建)
        try? fm.createDirectory(at: mainKown, withIntermediateDirectories: true)

        for sibling in siblings {
            let merged = copyTree(
                from: sibling,
                to: mainKown,
                overwrite: false,
                excluding: sensitiveFilenamesExcludedFromCloudCopy
            )
            // 对两边都存在的同 ID 会话 JSON 执行轮次级无损合并，避免 `.kown 2` 中的新轮次被跳过丢失。
            let siblingConvsDir = sibling.appendingPathComponent("conversations", isDirectory: true)
            let mainConvsDir = mainKown.appendingPathComponent("conversations", isDirectory: true)
            let turnMerged = reconcileConversationFiles(from: siblingConvsDir, into: mainConvsDir)
            NSLog("Kown: iCloud reconcile — merged %d files (%d turn-level) from \(sibling.lastPathComponent) into .kown", merged, turnMerged)
        }
    }

    // MARK: - 跨设备轮次级无损合并与损坏 JSON 隔离

    /// 跨设备会话轮次级无损合并结果。
    struct ConversationMergeResult: Sendable {
        let conversation: Conversation
        /// 相对 `local` 是否发生了真实变更（用于决定是否刷新内存状态）。
        let changedLocal: Bool
        /// 是否需要把合并后的完整会话回写磁盘（例如本地与远端各有独立新增轮次，需同步回云端）。
        let shouldWriteBack: Bool
        /// 从 `remote` 吸收的新增轮次数。
        let addedRemoteTurns: Int
    }

    /// 损坏会话 JSON 巡检与隔离结果。
    struct CorruptedFileQuarantineResult: Equatable, Sendable {
        let scannedCount: Int
        let validCount: Int
        let quarantinedFileNames: [String]
    }

    /// 跨设备并发修改同一会话时的轮次级（turn-level）无损合并：
    /// - 以 `turn.id` 求并集，绝不因为另一台设备晚到的旧快照覆盖本地新轮次，也不因本地 `updatedAt` 更新而丢弃远端新追加的轮次；
    /// - 若双方包含完全相同的轮次集合且远端更旧（无更丰富回复字段），则拒绝陈旧快照返回 `changedLocal = false`；
    /// - 若同一 `turn.id` 在两端都有内容（例如双端分别重试了不同模型或补全了主席综合），按字段合并保留非空且更完整的版本；
    /// - 会话级元数据（标题、模式、置顶、删除态等）取 `updatedAt` 更新的一侧，标签取保序并集。
    nonisolated static func mergeConversation(
        local: Conversation,
        remote: Conversation
    ) -> ConversationMergeResult {
        guard local.id == remote.id else {
            return ConversationMergeResult(conversation: local, changedLocal: false, shouldWriteBack: false, addedRemoteTurns: 0)
        }

        let localByID = Dictionary(uniqueKeysWithValues: local.turns.map { ($0.id, $0) })
        let remoteByID = Dictionary(uniqueKeysWithValues: remote.turns.map { ($0.id, $0) })
        let localIDs = Set(localByID.keys)
        let remoteIDs = Set(remoteByID.keys)

        let remoteOnlyIDs = remoteIDs.subtracting(localIDs)
        let localOnlyIDs = localIDs.subtracting(remoteIDs)
        let remoteIsNewer = remote.updatedAt > local.updatedAt
        let sameTimestamp = remote.updatedAt == local.updatedAt

        // 合并相同 turn.id 的轮次字段（保留双方已成功生成的模型回复、主席总结与辩论轮次）
        var mergedTurns: [Turn] = []
        var turnContentChangedFromLocal = false
        var turnContentRicherThanRemote = false

        let allTurnIDs = localIDs.union(remoteIDs)
        mergedTurns.reserveCapacity(allTurnIDs.count)

        for turnID in allTurnIDs {
            switch (localByID[turnID], remoteByID[turnID]) {
            case (let l?, let r?):
                let mergedTurn = mergeTurn(local: l, remote: r, preferRemoteOnConflict: remoteIsNewer)
                if mergedTurn != l { turnContentChangedFromLocal = true }
                if mergedTurn != r { turnContentRicherThanRemote = true }
                mergedTurns.append(mergedTurn)
            case (let l?, nil):
                mergedTurns.append(l)
                turnContentRicherThanRemote = true
            case (nil, let r?):
                mergedTurns.append(r)
                turnContentChangedFromLocal = true
            case (nil, nil):
                break
            }
        }

        // 稳定排序：优先保持原有时间线顺序，相同时间戳用 UUID 字符串兜底确保双端一致。
        mergedTurns.sort { lhs, rhs in
            if lhs.timestamp != rhs.timestamp {
                return lhs.timestamp < rhs.timestamp
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        let hasTurnLevelAdditions = !remoteOnlyIDs.isEmpty || turnContentChangedFromLocal
        let hasMetadataDiffAtSameTime = sameTimestamp && (
            remote.title != local.title
            || remote.deletedAt != local.deletedAt
            || remote.mode != local.mode
            || remote.pinned != local.pinned
            || remote.folderID != local.folderID
            || remote.tags != local.tags
        )

        // 若远端更旧且没有任何新轮次/更丰富的轮次字段，直接拒绝陈旧快照（防止旧设备覆盖新标题或删除态）。
        if !remoteIsNewer && !hasTurnLevelAdditions && !hasMetadataDiffAtSameTime {
            return ConversationMergeResult(conversation: local, changedLocal: false, shouldWriteBack: false, addedRemoteTurns: 0)
        }

        // 以更新侧为基础元数据，再合入并集轮次与标签。
        var merged = (remoteIsNewer || hasMetadataDiffAtSameTime) ? remote : local
        let other = (remoteIsNewer || hasMetadataDiffAtSameTime) ? local : remote
        merged.turns = mergedTurns
        merged.createdAt = min(local.createdAt, remote.createdAt)
        merged.updatedAt = max(local.updatedAt, remote.updatedAt)

        // 仅当发生双端轮次并集时合并标签，避免主动删标签在单侧更新时被回滚。
        if !remoteOnlyIDs.isEmpty && !localOnlyIDs.isEmpty {
            var seenTags = Set<String>()
            var combinedTags: [String] = []
            for tag in merged.tags + other.tags {
                if seenTags.insert(tag).inserted {
                    combinedTags.append(tag)
                }
            }
            merged.tags = combinedTags
        }

        // 若双端都有独立轮次，摘要水位不能超过合并后轮次总数，且回退到两侧最小值确保摘要涵盖全部新增轮次。
        if !remoteOnlyIDs.isEmpty && !localOnlyIDs.isEmpty {
            merged.summarizedThroughTurnCount = min(
                merged.turns.count,
                min(local.summarizedThroughTurnCount, remote.summarizedThroughTurnCount)
            )
            merged.memoryExtractedThroughTurnCount = min(
                merged.turns.count,
                min(local.memoryExtractedThroughTurnCount, remote.memoryExtractedThroughTurnCount)
            )
        } else {
            merged.summarizedThroughTurnCount = min(merged.turns.count, merged.summarizedThroughTurnCount)
            merged.memoryExtractedThroughTurnCount = min(merged.turns.count, merged.memoryExtractedThroughTurnCount)
        }

        let changedLocal = merged != local
        let shouldWriteBack = (!localOnlyIDs.isEmpty || turnContentRicherThanRemote) && merged != remote
        return ConversationMergeResult(
            conversation: merged,
            changedLocal: changedLocal,
            shouldWriteBack: shouldWriteBack,
            addedRemoteTurns: remoteOnlyIDs.count
        )
    }

    /// 合并同一 `Turn`（同 `turn.id`）在双端的差异字段：补齐缺失模型答复、保留更长辩论/擂台轮次及非空主席总结。
    private nonisolated static func mergeTurn(
        local: Turn,
        remote: Turn,
        preferRemoteOnConflict: Bool
    ) -> Turn {
        var base = preferRemoteOnConflict ? remote : local
        let secondary = preferRemoteOnConflict ? local : remote

        // 1) 合并 responses / errors：优先保留非空回复；若某侧成功而另一侧报错，保留成功侧。
        var mergedResponses = base.responses
        var mergedErrors = base.errors
        for (key, secText) in secondary.responses {
            let baseText = (mergedResponses[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let secTrimmed = secText.trimmingCharacters(in: .whitespacesAndNewlines)
            let baseHasError = !(mergedErrors[key]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let secHasError = !(secondary.errors[key]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            if (baseText.isEmpty && !secTrimmed.isEmpty) || (baseHasError && !secHasError && !secTrimmed.isEmpty) {
                mergedResponses[key] = secText
                if !secHasError {
                    mergedErrors.removeValue(forKey: key)
                }
            }
        }
        for (key, secErr) in secondary.errors where mergedErrors[key] == nil {
            let hasAnswer = !(mergedResponses[key]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            if !hasAnswer {
                mergedErrors[key] = secErr
            }
        }
        base.responses = mergedResponses
        base.errors = mergedErrors

        // 2) providerSnapshot & panelOrder 补齐
        for (k, v) in secondary.providerSnapshot where base.providerSnapshot[k] == nil {
            base.providerSnapshot[k] = v
        }
        for key in secondary.panelOrder where !base.panelOrder.contains(key) {
            base.panelOrder.append(key)
        }

        // 3) 主席综合 / 总结员 / 共识分析 / 辩论轮次 / 擂台轮次：优先保留非空或轮次更完整版本
        if (base.chairSummary ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let secChair = secondary.chairSummary,
           !secChair.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            base.chairSummary = secChair
            base.chairError = secondary.chairError
            base.chairProviderID = base.chairProviderID ?? secondary.chairProviderID
        }
        if (base.summaryText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let secSum = secondary.summaryText,
           !secSum.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            base.summaryText = secSum
            base.summaryError = secondary.summaryError
            base.summaryProviderID = base.summaryProviderID ?? secondary.summaryProviderID
        }
        if base.consensusAnalysis == nil, let secConsensus = secondary.consensusAnalysis {
            base.consensusAnalysis = secConsensus
        }
        if (secondary.debateRounds?.count ?? 0) > (base.debateRounds?.count ?? 0) {
            base.debateRounds = secondary.debateRounds
        }
        if (secondary.tournamentRounds?.count ?? 0) > (base.tournamentRounds?.count ?? 0) {
            base.tournamentRounds = secondary.tournamentRounds
        }
        return base
    }

    /// 扫描冲突目录与主目录的同 ID 会话文件，对已存在文件执行轮次级无损合并并原子回写。
    private nonisolated static func reconcileConversationFiles(from siblingDir: URL, into mainDir: URL) -> Int {
        let fm = FileManager.default
        guard let siblingFiles = try? fm.contentsOfDirectory(at: siblingDir, includingPropertiesForKeys: nil) else {
            return 0
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        var mergedFiles = 0
        for siblingURL in siblingFiles where siblingURL.pathExtension == "json" {
            let mainURL = mainDir.appendingPathComponent(siblingURL.lastPathComponent)
            guard fm.fileExists(atPath: mainURL.path) else { continue }
            guard let mainData = try? Data(contentsOf: mainURL),
                  let mainConv = try? decoder.decode(Conversation.self, from: mainData),
                  let siblingData = try? Data(contentsOf: siblingURL),
                  let siblingConv = try? decoder.decode(Conversation.self, from: siblingData),
                  mainConv.id == siblingConv.id else { continue }

            let result = mergeConversation(local: mainConv, remote: siblingConv)
            if result.changedLocal, let encoded = try? encoder.encode(result.conversation) {
                if (try? encoded.write(to: mainURL, options: .atomic)) != nil {
                    mergedFiles += 1
                }
            }
        }
        return mergedFiles
    }

    /// 扫描会话目录并隔离无法解码的损坏 JSON（0 字节截断 / 语法破损 / 严重结构损坏）到同级 `.corrupted-quarantine/`：
    /// - 严格跳过尚未下载到本地的 iCloud 占位文件，绝不误伤云端正常数据；
    /// - 隔离采用移动保留原始字节，用户事后仍可人工核查，同时彻底阻止坏文件反复阻塞加载与 FTS5 同步。
    @discardableResult
    nonisolated static func quarantineCorruptedConversationFiles(
        in conversationsDir: URL,
        quarantineDirName: String = ".corrupted-quarantine"
    ) -> CorruptedFileQuarantineResult {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: conversationsDir,
            includingPropertiesForKeys: [.isRegularFileKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey],
            options: [.skipsHiddenFiles]
        ) else {
            return CorruptedFileQuarantineResult(scannedCount: 0, validCount: 0, quarantinedFileNames: [])
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let quarantineDir = conversationsDir.appendingPathComponent(quarantineDirName, isDirectory: true)

        var scanned = 0
        var valid = 0
        var quarantined: [String] = []

        for url in urls where url.pathExtension == "json" {
            let name = url.lastPathComponent
            if sensitiveFilenamesExcludedFromCloudCopy.contains(name) { continue }
            let values = try? url.resourceValues(forKeys: [
                .isRegularFileKey,
                .isUbiquitousItemKey,
                .ubiquitousItemDownloadingStatusKey
            ])
            if values?.isRegularFile == false { continue }
            // 尚未下载到本地的 iCloud 占位文件绝不隔离。
            if values?.isUbiquitousItem == true,
               values?.ubiquitousItemDownloadingStatus != .current {
                continue
            }

            scanned += 1
            if let data = try? Data(contentsOf: url),
               !data.isEmpty,
               (try? decoder.decode(Conversation.self, from: data)) != nil {
                valid += 1
                continue
            }

            try? fm.createDirectory(at: quarantineDir, withIntermediateDirectories: true)
            let destName = "\(url.deletingPathExtension().lastPathComponent)-\(Int(Date().timeIntervalSince1970)).corrupt.json"
            let destURL = quarantineDir.appendingPathComponent(destName)
            if (try? fm.moveItem(at: url, to: destURL)) != nil {
                quarantined.append(name)
            }
        }

        return CorruptedFileQuarantineResult(
            scannedCount: scanned,
            validCount: valid,
            quarantinedFileNames: quarantined
        )
    }

    /// Store 们从这里取根目录:同步开启 + 容器可用 + **闸门已开** → iCloud;否则 → 本地。
    ///
    /// **闸门(readyForCloudWrite)的存在**:即使 iCloud 容器拿到了,本地 `.kown` 可能
    /// 还在被 iCloud 后台同步成 placeholder 的过程中。任何 `createDirectory(...intermediates:true)`
    /// 触发本地凭空生成 `.kown` 都会跟云上的真 `.kown` 撞车,macOS 把云上的重命名成
    /// `.kown 2/3/4...`,用户看到"会话突然没了"。所以闸门必须等到本地 `.kown` 出现(<10s)
    /// 或 timeout 才开。期间所有写入落到 `~/.kown` 本地,等下次启动 iCloud 同步好了再合上去。
    var activeDataDirectory: URL {
        if isEnabled, readyForCloudWrite, let cloud = containerDocumentsURL {
            return cloud.appendingPathComponent(".kown", isDirectory: true)
        }
        return Platform.localDataDir
    }

    // MARK: - 迁移

    /// 一次性把本地数据(会话 + provider + web search 等非敏感 JSON)复制到 iCloud 容器。
    /// 默认 JSON secret-store 文件不复制,继续留在本地敏感目录。
    /// 不删除本地副本 — 关闭同步时仍能 fallback 回来。
    /// 已存在的 iCloud 文件不覆盖,以"远端为准"(用户在另一设备上的最新版本)。
    /// 返回拷贝的文件数。
    @discardableResult
    func migrateLocalToCloud() async -> Int {
        guard let cloud = containerDocumentsURL else { return 0 }
        let local = Platform.localDataDir
        let cloudKown = cloud.appendingPathComponent(".kown", isDirectory: true)
        try? FileManager.default.createDirectory(at: cloudKown, withIntermediateDirectories: true)
        // 关键:把文件拷贝派到 detached 后台 task,不阻 main thread
        // (会话多时 copyTree 同步遍历 + 复制可能耗时,占 main 会让 UI 看起来卡死)
        return await Task.detached(priority: .utility) {
            Self.copyTree(
                from: local,
                to: cloudKown,
                overwrite: false,
                excluding: Self.sensitiveFilenamesExcludedFromCloudCopy
            )
        }.value
    }

    /// 把 iCloud 上的内容拉回本地(用户关闭同步时)。
    /// 远端为准:本地老文件直接覆盖,避免下次开启时反向覆盖云端。
    /// 已有旧版本同步到云端的默认 JSON secret-store 文件会被跳过,避免覆盖本机密钥。
    @discardableResult
    func mirrorCloudToLocal() async -> Int {
        guard let cloud = containerDocumentsURL else { return 0 }
        let cloudKown = cloud.appendingPathComponent(".kown", isDirectory: true)
        let local = Platform.localDataDir
        return await Task.detached(priority: .utility) {
            Self.copyTree(
                from: cloudKown,
                to: local,
                overwrite: true,
                excluding: Self.sensitiveFilenamesExcludedFromCloudCopy
            )
        }.value
    }

    /// 遍历 iCloud 容器内的目录,把还是"占位"状态(NSURLUbiquitousItemDownloadingStatusKey != .current)
    /// 的文件触发下载。这是 iCloud Documents API 的"按需下载"模型 — 不调这个,iPhone 端
    /// 即便文件元数据已经同步过来,实际字节还在云上,`Data(contentsOf:)` 会读到空 / 报错。
    /// 调用后立即返回(下载是异步的),需要 UI 给一点等待时间再 reload。
    /// 返回触发下载的文件数。
    /// `nonisolated` + `Sendable` — 文件枚举可能慢,不能阻 main thread。
    @discardableResult
    nonisolated static func triggerDownloads(in directory: URL) -> Int {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.ubiquitousItemDownloadingStatusKey, .isUbiquitousItemKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var triggered = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [
                .ubiquitousItemDownloadingStatusKey,
                .isUbiquitousItemKey
            ])
            guard values?.isUbiquitousItem == true else { continue }
            if values?.ubiquitousItemDownloadingStatus != .current {
                try? fm.startDownloadingUbiquitousItem(at: url)
                triggered += 1
            }
        }
        return triggered
    }

    /// 检查指定目录内是否存在尚未下载到本地的 iCloud 占位文件（不阻塞主线程，供后台/轻量检查用）。
    nonisolated static func pendingDownloadCount(in directory: URL) -> Int {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.ubiquitousItemDownloadingStatusKey, .isUbiquitousItemKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var pending = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [
                .ubiquitousItemDownloadingStatusKey,
                .isUbiquitousItemKey
            ])
            guard values?.isUbiquitousItem == true else { continue }
            if values?.ubiquitousItemDownloadingStatus != .current {
                pending += 1
            }
        }
        return pending
    }

    /// 触发下载 + 等待(给 iCloud 一点时间真把字节拉到本地)。
    /// 默认最多等 5 秒,超时后剩余文件等下次 reload 时再补。
    /// 关键:文件枚举在 detached task 里跑,不阻塞 main thread。
    @discardableResult
    func triggerDownloadsAndWait(in directory: URL, timeoutSeconds: Double = 5.0) async -> Int {
        let triggered = await Task.detached(priority: .utility) {
            Self.triggerDownloads(in: directory)
        }.value
        guard triggered > 0 else { return 0 }
        try? await Task.sleep(for: .seconds(timeoutSeconds))
        return triggered
    }

    /// 递归拷贝目录树。`overwrite=false` 时已存在的目标文件跳过。
    /// `excluding` 指定不参与拷贝的文件名(API Key 走单独路径)。
    nonisolated static func copyTree(
        from source: URL,
        to dest: URL,
        overwrite: Bool,
        excluding: Set<String>
    ) -> Int {
        let fm = FileManager.default
        try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
        let sourceRootPath = source.resolvingSymlinksInPath().path
        guard let enumerator = fm.enumerator(
            at: source,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var count = 0
        for case let url as URL in enumerator {
            if excluding.contains(url.lastPathComponent) { continue }
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let path = url.resolvingSymlinksInPath().path
            let rel: String
            if path == sourceRootPath {
                rel = ""
            } else if path.hasPrefix(sourceRootPath + "/") {
                rel = String(path.dropFirst(sourceRootPath.count + 1))
            } else {
                rel = url.lastPathComponent
            }
            guard !rel.isEmpty else { continue }
            let target = dest.appendingPathComponent(rel)
            if isDir {
                try? fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            // 不覆盖模式:目标已存在直接跳过(coordinatedCopy 内部也会按需删旧)
            if !overwrite, fm.fileExists(atPath: target.path) { continue }
            // 走 NSFileCoordinator 协调拷贝 —— 单个失败静默跳过,不阻塞整体迁移
            if coordinatedCopy(from: url, to: target) {
                count += 1
            }
        }
        return count
    }

    /// 用 `NSFileCoordinator` 协调地把单个文件从 `src` 拷到 `dst`。
    ///
    /// **为什么不能用裸 `FileManager.copyItem`**:`src`/`dst` 落在 iCloud ubiquity
    /// 容器里时,容器由 FileProvider(`bird`/`fileproviderd`)托管。裸 copy:
    /// 1. 读云端 placeholder 会**同步阻塞**等系统 materialize,FileProvider 忙时可能卡死
    ///    (主迁移就是卡在某个 `copyItem` 上 100% 不动);
    /// 2. 未协调的写入会让 iCloud 把同名文件 fork 成 `.kown 2/3/...` 冲突副本。
    /// 协调访问:读端会先把云文件拉下来再给我们,写端拿到独占 slot 再落盘,
    /// 既不会无限卡,也不会产生冲突副本。
    private nonisolated static func coordinatedCopy(from src: URL, to dst: URL) -> Bool {
        let fm = FileManager.default
        let coordinator = NSFileCoordinator()
        var coordError: NSError?
        var copied = false
        coordinator.coordinate(
            readingItemAt: src, options: [],
            writingItemAt: dst, options: .forReplacing,
            error: &coordError
        ) { readURL, writeURL in
            do {
                try fm.createDirectory(
                    at: writeURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                if fm.fileExists(atPath: writeURL.path) {
                    try fm.removeItem(at: writeURL)
                }
                try fm.copyItem(at: readURL, to: writeURL)
                copied = true
            } catch {
                copied = false
            }
        }
        return copied && coordError == nil
    }
}
