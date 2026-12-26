import Foundation

/// 本地活目录(含 Obsidian Vault)增量同步器与文件系统监听器。
///
/// 核心能力:
/// 1. 绑定本地文件夹 / Obsidian Vault,递归枚举支持的文档(PDF/Office/EPUB/Markdown/纯文本);
/// 2. 按文件 `mtime` + 稳定内容哈希(`FNV-1a`)做增量同步:未变更文件零重解析,变更文件保留原 doc.id 就地更新,已删文件自动清理;
/// 3. 解析 Obsidian `[[双链]]` 与 YAML frontmatter `tags`,持久化到 `KnowledgeDoc` 并融入知识图谱实体枢纽;
/// 4. 通过 `DispatchSourceFileSystemObject` + 防抖监听活目录变更,实现保存即增量同步。
@MainActor
final class KnowledgeFolderWatcher {
    static let shared = KnowledgeFolderWatcher()

    struct SyncReport: Sendable, Equatable {
        let added: Int
        let updated: Int
        let removed: Int
        let unchanged: Int
        let failures: [Failure]
        let isObsidianVault: Bool

        struct Failure: Sendable, Equatable {
            let name: String
            let reason: String
        }

        var hasChanges: Bool { added > 0 || updated > 0 || removed > 0 }

        var summaryText: String {
            var parts: [String] = []
            if added > 0 { parts.append("新增 \(added)") }
            if updated > 0 { parts.append("更新 \(updated)") }
            if removed > 0 { parts.append("移除 \(removed)") }
            if parts.isEmpty {
                parts.append("无变更(\(unchanged) 份已是最新)")
            } else if unchanged > 0 {
                parts.append("跳过未变 \(unchanged)")
            }
            if !failures.isEmpty {
                parts.append("失败 \(failures.count)")
            }
            return parts.joined(separator: " · ")
        }
    }

    private struct WatchHandle {
        let source: DispatchSourceFileSystemObject
        let fd: Int32
        var debounceTask: Task<Void, Never>?
    }

    private var handles: [UUID: WatchHandle] = [:]

    private init() {}

    // MARK: - 实时监听管理

    func isWatching(folderID: UUID) -> Bool {
        handles[folderID] != nil
    }

    /// 开始监听已绑定活目录的文件系统事件(写/删/重命名),带 600ms 防抖后自动触发增量同步。
    func startWatching(
        folder: KnowledgeFolder,
        folderProvider: @escaping @MainActor () -> KnowledgeFolder?,
        onSync: @escaping @MainActor (KnowledgeFolder, SyncReport) -> Void
    ) {
        stopWatching(folderID: folder.id)
        guard folder.autoWatchEnabled, let resolvedURL = Self.resolveURL(for: folder) else { return }

        let fd = open(resolvedURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .extend, .attrib],
            queue: DispatchQueue.global(qos: .utility)
        )
        let folderID = folder.id
        source.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.handles[folderID]?.debounceTask?.cancel()
                self.handles[folderID]?.debounceTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(600))
                    guard !Task.isCancelled,
                          let self,
                          let current = folderProvider(),
                          current.autoWatchEnabled else { return }
                    if let (updated, report) = await self.syncNow(folder: current),
                       report.hasChanges {
                        onSync(updated, report)
                    }
                }
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        handles[folderID] = WatchHandle(source: source, fd: fd, debounceTask: nil)
        source.resume()
    }

    func stopWatching(folderID: UUID) {
        guard let handle = handles.removeValue(forKey: folderID) else { return }
        handle.debounceTask?.cancel()
        handle.source.cancel()
    }

    func stopAll() {
        let ids = Array(handles.keys)
        for id in ids { stopWatching(folderID: id) }
    }

    /// 立即在后台对绑定的活目录执行一次增量同步。
    func syncNow(folder: KnowledgeFolder) async -> (KnowledgeFolder, SyncReport)? {
        guard let url = Self.resolveURL(for: folder) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return Self.syncFolder(folder, at: url)
        }.value
    }

    // MARK: - 书签解析

    /// 从文件夹创建跨重启书签数据(macOS 支持安全作用域书签;iOS 支持通用书签)。
    nonisolated static func makeBookmark(for url: URL) -> Data? {
        #if os(macOS)
        return try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        #else
        return try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        #endif
    }

    nonisolated static func resolveURL(for folder: KnowledgeFolder) -> URL? {
        if let bookmark = folder.boundFolderBookmark {
            var stale = false
            #if os(macOS)
            if let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) {
                return url
            }
            #else
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
                return url
            }
            #endif
        }
        if let path = folder.boundFolderPath, !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return nil
    }

    // MARK: - 纯函数增量同步核心(后台线程 & 单测直接调用)

    /// 按文件 `mtime` 与内容哈希对活目录做增量同步:
    /// - mtime 相同 → 直接跳过(`unchanged`);
    /// - mtime 变动但内容哈希相同 → 仅刷新 `sourceModifiedAt`(`unchanged`,不重切块);
    /// - 新增或内容变化 → 调用 `DocumentIngestor.ingestFile` 并提取 `[[双链]]` + YAML frontmatter 标签;
    /// - 磁盘已删除的同步文档 → 自动移除(`removed`),手动添加的文档(`relativePath == nil`)不受影响。
    nonisolated static func syncFolder(
        _ folder: KnowledgeFolder,
        at folderURL: URL
    ) -> (folder: KnowledgeFolder, report: SyncReport) {
        let fm = FileManager.default
        let standardizedRoot = folderURL.standardizedFileURL.path
        let obsidianDir = folderURL.appendingPathComponent(".obsidian", isDirectory: true)
        var isDir: ObjCBool = false
        var detectedObsidian = fm.fileExists(atPath: obsidianDir.path, isDirectory: &isDir) && isDir.boolValue

        // 1) 递归收集支持的文件
        var discovered: [(url: URL, relPath: String, mtime: Date)] = []
        if let en = fm.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) {
            for case let u as URL in en {
                if Task.isCancelled { break }
                let vals = try? u.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey])
                if vals?.isDirectory == true {
                    if WorkspaceManager.excludedDirNames.contains(u.lastPathComponent) {
                        en.skipDescendants()
                    }
                    continue
                }
                guard vals?.isRegularFile == true else { continue }
                let ext = u.pathExtension.lowercased()
                guard DocumentIngestor.isSupportedExtension(ext) else { continue }

                var rel = u.standardizedFileURL.path
                if rel.hasPrefix(standardizedRoot) {
                    rel = String(rel.dropFirst(standardizedRoot.count))
                    if rel.hasPrefix("/") { rel.removeFirst() }
                }
                let relPath = rel.isEmpty ? u.lastPathComponent : rel
                let mtime = vals?.contentModificationDate ?? .distantPast
                discovered.append((u, relPath, mtime))
                if discovered.count >= DocumentIngestor.maxFilesPerFolder { break }
            }
        }

        // 2) 建立现有同步文档索引(按 relativePath)
        var existingByRelPath: [String: KnowledgeDoc] = [:]
        var manualDocs: [KnowledgeDoc] = []
        for doc in folder.docs {
            if let rel = doc.relativePath, !rel.isEmpty {
                existingByRelPath[rel] = doc
            } else {
                manualDocs.append(doc)
            }
        }

        var syncedDocs: [KnowledgeDoc] = []
        var seenRelPaths = Set<String>()
        var added = 0
        var updated = 0
        var unchanged = 0
        var failures: [SyncReport.Failure] = []

        for item in discovered {
            if Task.isCancelled { break }
            seenRelPaths.insert(item.relPath)

            if var existing = existingByRelPath[item.relPath] {
                // mtime 完全一致(误差 < 1ms) → 跳过磁盘内容读取与解析
                if let oldMtime = existing.sourceModifiedAt,
                   abs(oldMtime.timeIntervalSince1970 - item.mtime.timeIntervalSince1970) < 0.001 {
                    if existing.wikiLinks?.isEmpty == false { detectedObsidian = true }
                    syncedDocs.append(existing)
                    unchanged += 1
                    continue
                }
                // mtime 变了 → 计算内容哈希复核
                if let rawData = try? Data(contentsOf: item.url) {
                    let hash = stableContentHash(rawData)
                    if let oldHash = existing.contentHash, oldHash == hash {
                        existing.sourceModifiedAt = item.mtime
                        if existing.wikiLinks?.isEmpty == false { detectedObsidian = true }
                        syncedDocs.append(existing)
                        unchanged += 1
                        continue
                    }
                    // 内容确实变更 → 重新摄取并保留原 doc.id(维持引用/图谱稳定)
                    do {
                        var doc = try DocumentIngestor.ingestFile(at: item.url, displayName: item.relPath)
                        doc = KnowledgeDoc(
                            id: existing.id,
                            name: doc.name,
                            text: doc.text,
                            addedAt: existing.addedAt,
                            chunks: doc.chunks,
                            sourceFile: doc.sourceFile,
                            pageCount: doc.pageCount,
                            relativePath: item.relPath,
                            sourceModifiedAt: item.mtime,
                            contentHash: hash,
                            wikiLinks: doc.wikiLinks,
                            frontmatterTags: doc.frontmatterTags
                        )
                        if doc.wikiLinks?.isEmpty == false { detectedObsidian = true }
                        syncedDocs.append(doc)
                        updated += 1
                    } catch {
                        let reason = (error as? DocumentIngestor.IngestError)?.message ?? error.localizedDescription
                        failures.append(SyncReport.Failure(name: item.relPath, reason: reason))
                        // 失败时保留旧版本避免丢失数据
                        syncedDocs.append(existing)
                    }
                } else {
                    failures.append(SyncReport.Failure(name: item.relPath, reason: "无法读取文件"))
                    syncedDocs.append(existing)
                }
            } else {
                // 全新文件
                do {
                    let hash = (try? Data(contentsOf: item.url)).map(stableContentHash)
                    var doc = try DocumentIngestor.ingestFile(at: item.url, displayName: item.relPath)
                    doc.relativePath = item.relPath
                    doc.sourceModifiedAt = item.mtime
                    doc.contentHash = hash
                    if doc.wikiLinks?.isEmpty == false { detectedObsidian = true }
                    syncedDocs.append(doc)
                    added += 1
                } catch {
                    let reason = (error as? DocumentIngestor.IngestError)?.message ?? error.localizedDescription
                    failures.append(SyncReport.Failure(name: item.relPath, reason: reason))
                }
            }
        }

        let removed = existingByRelPath.keys.filter { !seenRelPaths.contains($0) }.count

        var nextFolder = folder
        nextFolder.docs = manualDocs + syncedDocs.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        nextFolder.boundFolderPath = folderURL.path
        nextFolder.isObsidianVault = detectedObsidian
        nextFolder.lastSyncedAt = Date()
        if added > 0 || updated > 0 || removed > 0 {
            nextFolder.updatedAt = Date()
        }

        let report = SyncReport(
            added: added,
            updated: updated,
            removed: removed,
            unchanged: unchanged,
            failures: failures,
            isObsidianVault: detectedObsidian
        )
        return (nextFolder, report)
    }

    // MARK: - Obsidian `[[双链]]` & YAML Frontmatter 标签解析(纯函数)

    /// 提取 Markdown 顶部 YAML frontmatter 中的 `tags` 字段:
    /// 支持 `tags: [a, b]`、`tags: a, b` 以及多行 `- tag` 列表形式,自动去重保序。
    nonisolated static func extractFrontmatterTags(from markdown: String) -> [String] {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return [] }

        var closingIndex: Int?
        for i in 1..<min(lines.count, 120) {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                closingIndex = i
                break
            }
        }
        guard let end = closingIndex, end > 1 else { return [] }

        var rawTags: [String] = []
        var collectingTagList = false

        for i in 1..<end {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            let lower = trimmed.lowercased()
            if lower.hasPrefix("tags:") || lower.hasPrefix("tag:") {
                let afterColon = trimmed.split(separator: ":", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
                let rest = afterColon.trimmingCharacters(in: .whitespaces)
                if rest.isEmpty {
                    collectingTagList = true
                } else {
                    collectingTagList = false
                    let unwrapped = rest
                        .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                    for piece in unwrapped.split(separator: ",") {
                        rawTags.append(String(piece))
                    }
                }
            } else if collectingTagList {
                if trimmed.hasPrefix("- ") || trimmed.hasPrefix("-\t") {
                    rawTags.append(String(trimmed.dropFirst(1)))
                } else if line.first?.isWhitespace == true && trimmed.hasPrefix("-") {
                    rawTags.append(String(trimmed.dropFirst(1)))
                } else {
                    collectingTagList = false
                }
            }
        }

        var out: [String] = []
        var seen = Set<String>()
        for raw in rawTags {
            var tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            tag = tag.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if tag.hasPrefix("#") { tag.removeFirst() }
            tag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty else { continue }
            if seen.insert(tag.lowercased()).inserted {
                out.append(tag)
            }
        }
        return out
    }

    /// 提取 Markdown / Obsidian 中的 `[[双链]]`(兼容 `[[Target|别名]]`、`[[Target#标题]]`、`![[嵌入]]`,
    /// 自动跳过围栏代码块),返回去重保序的目标笔记名列表。
    nonisolated static func extractWikiLinks(from markdown: String) -> [String] {
        // 先剔除围栏代码块(```...```)避免代码里的二维数组下标误识别
        var body = markdown
        if let fenceRegex = try? NSRegularExpression(pattern: "```[\\s\\S]*?```", options: []) {
            body = fenceRegex.stringByReplacingMatches(
                in: body, range: NSRange(body.startIndex..., in: body), withTemplate: " "
            )
        }
        guard let regex = try? NSRegularExpression(pattern: "\\[\\[([^\\[\\]\\n]+)\\]\\]", options: []) else {
            return []
        }
        let matches = regex.matches(in: body, range: NSRange(body.startIndex..., in: body))
        var out: [String] = []
        var seen = Set<String>()
        for m in matches {
            guard let r = Range(m.range(at: 1), in: body) else { continue }
            var target = String(body[r])
            // 去掉 |Alias 与 #Heading
            if let pipe = target.firstIndex(of: "|") {
                target = String(target[..<pipe])
            }
            if let hash = target.firstIndex(of: "#") {
                target = String(target[..<hash])
            }
            target = target.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !target.isEmpty else { continue }
            if seen.insert(target.lowercased()).inserted {
                out.append(target)
            }
        }
        return out
    }

    /// 64-bit FNV-1a 内容哈希(稳定、快速、跨平台)。
    nonisolated static func stableContentHash(_ data: Data) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in data {
            h = (h ^ UInt64(b)) &* 0x100000001b3
        }
        return String(format: "%016llx", h)
    }
}
