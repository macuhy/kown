import SwiftUI

/// 输入栏的 Persona 选择入口(chip / 菜单)。
/// 未选时是普通圆形图标按钮;选中后变成「图标 + 名称」高亮 chip(对齐技能 / GitHub chip 风格)。
/// 选择按会话记忆(写 `Conversation.personaID`),与技能绑定互不影响。
/// 支持一键置顶到侧栏、渲染 `{{变量}}` 小程序填空表单、以及脱敏 `.kownbot` JSON 包导入/导出。
struct PersonaPickerControl: View {
    @Bindable var viewModel: AppViewModel
    /// 与 InputBarView 的工具按钮同尺寸(macOS 30 / iOS 34)。
    var buttonSize: CGFloat = 30

    @State private var formLaunchTarget: Persona? = nil
    @State private var showImportSheet = false
    @State private var importJSONText = ""
    @State private var importError: String? = nil

    private static let tint = PersonaSettingsView.tint

    var body: some View {
        let active = viewModel.currentPersona
        Menu {
            menuContent(active: active)
        } label: {
            chipLabel(active: active)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        #if os(macOS)
        .menuStyle(.borderlessButton)
        .help(active == nil
              ? "Persona:选一个 Agent 档案或小程序助手(支持表单填空与侧栏置顶)"
              : "本会话 Persona:\(active!.name)(再点可切换、填表单或置顶)")
        #endif
        .accessibilityLabel(active == nil ? "选择 Persona" : "当前 Persona:\(active!.name)")
        .sheet(item: $formLaunchTarget) { bot in
            MiniAppFormLauncherView(
                persona: bot,
                onLaunchPrompt: { assembled in
                    applyPersonaSelection(bot)
                    viewModel.prompt = assembled
                },
                onSendDirectly: { assembled in
                    applyPersonaSelection(bot)
                    viewModel.prompt = assembled
                    viewModel.send()
                }
            )
        }
        .sheet(isPresented: $showImportSheet) {
            importKownBotSheet
        }
    }

    @ViewBuilder
    private func menuContent(active: Persona?) -> some View {
        if let active {
            if active.hasMiniAppForm {
                Button {
                    formLaunchTarget = active
                } label: {
                    Label("填写「\(active.name)」小程序表单…", systemImage: "list.bullet.rectangle.portrait")
                }
            }
            Button {
                var updated = active
                updated.pinnedToSidebar.toggle()
                viewModel.personaStore.update(updated)
            } label: {
                Label(active.pinnedToSidebar ? "取消侧栏置顶" : "置顶到侧栏助手区",
                      systemImage: active.pinnedToSidebar ? "pin.slash" : "pin.fill")
            }
            Button {
                if let data = try? active.exportKownBotJSON(),
                   let json = String(data: data, encoding: .utf8) {
                    Platform.copyText(json)
                }
            } label: {
                Label("复制脱敏 .kownbot 分享包", systemImage: "square.and.arrow.up")
            }
            Divider()
        }

        Button {
            viewModel.setSelectedPersona(nil)
        } label: {
            if active == nil { Label("无 Persona", systemImage: "checkmark") }
            else { Text("无 Persona") }
        }
        if viewModel.personaStore.personas.isEmpty {
            Text("还没有 Persona,到 设置 ▸ Persona 创建")
        } else {
            Divider()
            ForEach(viewModel.personaStore.personas) { persona in
                Button {
                    applyPersonaSelection(persona)
                } label: {
                    if active?.id == persona.id {
                        Label(personaMenuTitle(persona), systemImage: "checkmark")
                    } else {
                        Text(personaMenuTitle(persona))
                    }
                }
            }
        }

        Divider()
        Button {
            importJSONText = ""
            importError = nil
            showImportSheet = true
        } label: {
            Label("导入 .kownbot 助手包…", systemImage: "square.and.arrow.down")
        }
    }

    private func applyPersonaSelection(_ persona: Persona) {
        viewModel.setSelectedPersona(persona.id)
        if let preferredMode = persona.preferredMode,
           let convID = viewModel.selectedConversationID,
           let idx = viewModel.conversations.firstIndex(where: { $0.id == convID }),
           viewModel.conversations[idx].turns.isEmpty {
            viewModel.conversations[idx].mode = preferredMode
            viewModel.activeMode = preferredMode
            ConversationStore.save(viewModel.conversations[idx])
        }
    }

    private func personaMenuTitle(_ persona: Persona) -> String {
        let base = persona.iconIsSystemSymbol || persona.icon.isEmpty
            ? persona.name
            : "\(persona.icon) \(persona.name)"
        var badges: [String] = []
        if persona.pinnedToSidebar { badges.append("置顶") }
        if persona.hasMiniAppForm { badges.append("表单") }
        return badges.isEmpty ? base : "\(base) · \(badges.joined(separator: "/"))"
    }

    private var importKownBotSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("粘贴脱敏 .kownbot JSON 内容，一键导入为本地小程序助手：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $importJSONText)
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 110, maxHeight: 220)
                        .padding(8)
                        .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                        }
                    if let importError {
                        Label(importError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(16)
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationTitle("导入 .kownbot 助手包")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showImportSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") {
                        do {
                            let imported = try Persona.importKownBotJSON(Data(importJSONText.utf8))
                            viewModel.personaStore.add(imported)
                            applyPersonaSelection(imported)
                            showImportSheet = false
                        } catch {
                            importError = error.localizedDescription
                        }
                    }
                    .disabled(importJSONText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            #if os(macOS)
            .frame(minWidth: 460, minHeight: 340)
            #endif
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
    }

    @ViewBuilder
    private func chipLabel(active: Persona?) -> some View {
        if let persona = active {
            HStack(spacing: 5) {
                personaGlyph(persona)
                Text(persona.name)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 110)
            }
            .foregroundStyle(Self.tint)
            .padding(.horizontal, 9)
            .frame(height: buttonSize)
            .background(Self.tint.opacity(0.13), in: Capsule())
            .overlay(Capsule().strokeBorder(Self.tint.opacity(0.28), lineWidth: 1))
        } else {
            Image(systemName: "theatermasks")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: buttonSize, height: buttonSize)
                .background { Circle().fill(Color.primary.opacity(0.05)) }
                .overlay { Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1) }
        }
    }

    @ViewBuilder
    private func personaGlyph(_ persona: Persona) -> some View {
        if persona.icon.isEmpty || persona.iconIsSystemSymbol {
            Image(systemName: persona.icon.isEmpty ? "theatermasks" : persona.icon)
                .font(.system(size: 11, weight: .bold))
        } else {
            Text(persona.icon)
                .font(.system(size: 13))
        }
    }
}

#if os(iOS)
/// iOS「更多」菜单里的 Persona 选择分节(与技能绑定菜单同级)。
/// 由宿主（如 `InputBarView`）通过 `onLaunchForm` 承接小程序表单 Sheet，避免挂载在 `Menu` 节点上随菜单关闭丢失。
struct PersonaMenuSection: View {
    @Bindable var viewModel: AppViewModel
    var onLaunchForm: ((Persona) -> Void)? = nil
    @State private var fallbackFormLaunchTarget: Persona? = nil

    var body: some View {
        let active = viewModel.currentPersona
        Menu {
            if let active {
                if active.hasMiniAppForm {
                    Button {
                        if let onLaunchForm {
                            onLaunchForm(active)
                        } else {
                            fallbackFormLaunchTarget = active
                        }
                    } label: {
                        Label("填写「\(active.name)」小程序表单…", systemImage: "list.bullet.rectangle.portrait")
                    }
                }
                Button {
                    var updated = active
                    updated.pinnedToSidebar.toggle()
                    viewModel.personaStore.update(updated)
                } label: {
                    Label(active.pinnedToSidebar ? "取消侧栏置顶" : "置顶到侧栏",
                          systemImage: active.pinnedToSidebar ? "pin.slash" : "pin.fill")
                }
                Divider()
            }
            Button {
                viewModel.setSelectedPersona(nil)
            } label: {
                if active == nil { Label("无 Persona", systemImage: "checkmark") }
                else { Text("无 Persona") }
            }
            if viewModel.personaStore.personas.isEmpty {
                Text("还没有 Persona")
            } else {
                Divider()
                ForEach(viewModel.personaStore.personas) { persona in
                    Button {
                        viewModel.setSelectedPersona(persona.id)
                    } label: {
                        if active?.id == persona.id {
                            Label(persona.name, systemImage: "checkmark")
                        } else {
                            Text(persona.name)
                        }
                    }
                }
            }
        } label: {
            Label(active == nil ? "Persona：未启用" : "Persona：\(active?.name ?? "")",
                  systemImage: "theatermasks")
        }
        .sheet(item: $fallbackFormLaunchTarget) { bot in
            MiniAppFormLauncherView(
                persona: bot,
                onLaunchPrompt: { assembled in
                    viewModel.setSelectedPersona(bot.id)
                    viewModel.prompt = assembled
                },
                onSendDirectly: { assembled in
                    viewModel.setSelectedPersona(bot.id)
                    viewModel.prompt = assembled
                    viewModel.send()
                }
            )
        }
    }
}
#endif
