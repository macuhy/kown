import UIKit
import SwiftUI

/// Kown AI 键盘:不是打字键盘,是对正在输入文字的「AI 操作面板」。
/// 独立编译,不依赖主 app 模块;模型配置由主 app 经 App Group UserDefaults 共享。
final class KeyboardViewController: UIInputViewController {
    private let model = KeyboardModel()
    private var heightConstraint: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()

        model.insertText = { [weak self] text in
            self?.textDocumentProxy.insertText(text)
        }
        // 取材:拼出光标附近段落(before + selected + after);拿不到时模型层退回剪贴板。
        model.fetchContext = { [weak self] in
            guard let proxy = self?.textDocumentProxy else { return "" }
            let before = proxy.documentContextBeforeInput ?? ""
            let selected = proxy.selectedText ?? ""
            let after = proxy.documentContextAfterInput ?? ""
            return before + selected + after
        }
        model.sendAction = { [weak self] in
            self?.textDocumentProxy.insertText("\n")
        }
        model.deleteBackward = { [weak self] in
            self?.textDocumentProxy.deleteBackward()
        }
        model.requestRefreshState = { [weak self] in
            self?.refreshState()
        }

        let host = UIHostingController(rootView: KeyboardRootView(model: model, controller: self))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        host.didMove(toParent: self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshState()
        // 全自动:键盘一出现就尝试读最近截图 → OCR → 生成回复。
        // 真正是否跑由模型层守卫(已授权 + 截图够新 + 没处理过)决定,没命中就静默。
        model.autoReplyFromLatestScreenshot()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 切走自定义键盘(地球键 / 收起 / 换宿主 App)时立刻停掉流式请求与在途 OCR:
        // 释放 SSE 连接和位图缓冲,键盘扩展只有约 48MB 内存额度,后台继续跑容易被系统直接杀掉。
        model.cancel()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        model.handleMemoryWarning()
    }

    override func updateViewConstraints() {
        super.updateViewConstraints()
        // 挂到 window 后再建高度约束,优先级 999 避免和系统约束打架;并按内外屏/横竖屏动态更新高度。
        if heightConstraint == nil, view.window != nil {
            let initialHeight = preferredKeyboardHeight(for: view.bounds.size)
            let c = view.heightAnchor.constraint(equalToConstant: initialHeight)
            c.priority = UILayoutPriority(999)
            c.isActive = true
            heightConstraint = c
        } else {
            updatePreferredHeightIfNeeded(for: view.bounds.size)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updatePreferredHeightIfNeeded(for: view.bounds.size)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] _ in
            self?.updatePreferredHeightIfNeeded(for: size)
        }, completion: { [weak self] _ in
            guard let self else { return }
            self.updatePreferredHeightIfNeeded(for: self.view.bounds.size)
        })
    }

    /// iPhone Duo 多形态动态键盘高度策略：
    /// - 外屏竖屏 (`w < 500`): `252pt`
    /// - 外屏横屏矮窗 (`500 <= w < 760` 且宿主屏高 `< 520`): `184pt`（≤39.5% 屏高）
    /// - 内屏竖屏 (`600 <= w < 760` 且宿主屏高 `>= 800`): `256pt`
    /// - 内屏横屏 (`w >= 760`): `216pt`（≤32.3% 屏高，释放 ~44pt 给宿主对话）
    static func preferredKeyboardHeight(viewWidth: CGFloat, hostScreenHeight: CGFloat) -> CGFloat {
        if viewWidth >= 760 {
            return 216
        }
        if viewWidth >= 500 && hostScreenHeight > 0 && hostScreenHeight < 520 {
            return 184
        }
        if viewWidth >= 600 && hostScreenHeight >= 800 {
            return 256
        }
        if viewWidth > 0 && viewWidth < 500 {
            return 252
        }
        return 220
    }

    private func preferredKeyboardHeight(for containerSize: CGSize) -> CGFloat {
        let screenHeight = view.window?.windowScene?.screen.bounds.height
            ?? view.window?.bounds.height
            ?? containerSize.height
        let width = containerSize.width > 0
            ? containerSize.width
            : (view.window?.bounds.width ?? 0)
        return Self.preferredKeyboardHeight(viewWidth: width, hostScreenHeight: screenHeight)
    }

    private func updatePreferredHeightIfNeeded(for containerSize: CGSize) {
        guard let constraint = heightConstraint else { return }
        let target = preferredKeyboardHeight(for: containerSize)
        if abs(constraint.constant - target) >= 0.5 {
            constraint.constant = target
            view.setNeedsLayout()
        }
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        // 切换宿主输入框后,needsInputModeSwitchKey / 完全访问状态可能变化。
        refreshState()
    }

    private func refreshState() {
        model.returnKeyLabel = returnKeyLabel(for: textDocumentProxy.returnKeyType ?? .default)
        model.reload(hasFullAccess: hasFullAccess, needsGlobe: needsInputModeSwitchKey)
    }

    private func returnKeyLabel(for type: UIReturnKeyType) -> String {
        switch type {
        case .send:          return "发送"
        case .done:          return "完成"
        case .go:            return "前往"
        case .search:        return "搜索"
        case .join:          return "加入"
        case .next:          return "下一个"
        case .route:         return "路线"
        case .google:        return "Google"
        case .yahoo:         return "Yahoo"
        case .continue:      return "继续"
        default:             return "换行"
        }
    }
}
