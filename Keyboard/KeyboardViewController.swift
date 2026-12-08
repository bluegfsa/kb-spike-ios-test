import UIKit

/// 键盘扩展入口：只绑 `KeyboardModeling`（B1 用 `MockKeyboardModel`），不碰引擎/词库细节。
/// 交互按实现级接口 v0.2 §6 + 按键行为规格（#11~#15）执行；引擎接上后换成真实 `KeyboardModel`，本文件零改动。
final class KeyboardViewController: UIInputViewController {
    private let keyboardView = KeyboardView()
    private let statusBanner = UILabel()
    private var model: KeyboardModeling = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return KeyboardModel(sharedDir: base.appendingPathComponent("rime/shared"), userDir: base.appendingPathComponent("rime/user"))
    }()
    private var heightConstraint: NSLayoutConstraint?
    /// 中文拼音当前是否正以 marked/composing 文本显示在输入框内（清空时需 unmark）。
    private var markedActive = false
    /// #8（微信输入法同款）：键盘顶部比原生多垫高一段，用我们自己的半透明底把那截白圆角盖住。
    private let kbTopCover: CGFloat = 0 // 顶部上探归零：改由前端 44pt 顶栏(候选+两圆钮)在键盘视图内覆盖白圆角，总高≈300
#if DEBUG
    private let memHUD = UILabel()
    private var memTimer: Timer?
    private var hudOn = false
#endif
    private var returnKeyTimer: Timer?
    /// 键盘内用户可见文案本地化：单语包按 Info.plist ForceLanguage 强制（zh 包中文 / en 包英文），
    /// 未设置时回退系统语言（只有中文系统用中文）。仅用于键盘扩展内提示文案。
    private func loc(_ zh: String, _ en: String) -> String {
        if let forced = Bundle.main.object(forInfoDictionaryKey: "ForceLanguage") as? String, !forced.isEmpty {
            return forced.lowercased().hasPrefix("en") ? en : zh
        }
        return (Locale.preferredLanguages.first ?? "en").lowercased().hasPrefix("zh") ? zh : en
    }
    override func viewDidLoad() {
        super.viewDidLoad()        // #8（微信输入法同款）：自己做「半透明底」不依赖采壁纸（UI v0.8：浅 #F2F3F5 / 深 #1C1C1E，alpha 0.88）；
        // 键盘/候选栏透明露出底色，配合键盘顶部上探 kbTopCover 盖住系统那条白圆角。
        // #8（微信同款）：不铺不透明色、不自绘模糊——背景全透明，让 iOS 系统键盘自带的原生毛玻璃背板透出。
        view.backgroundColor = .clear
        view.isOpaque = false
        keyboardView.backgroundColor = .clear
        _ = KeyFeedback.shared // 键盘加载时预初始化音频（播放器预加载），避免首次按键时才创建导致卡顿
        setupKeyboardView()
        setupStatusBanner()
#if DEBUG
        setupMemHUD()
        // 双指轻点键盘：开/关内存读数叠加（仅 debug，正式包不留入口，见 #1）
        let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(toggleMemHUD))
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.cancelsTouchesInView = false
        twoFingerTap.delegate = self
        view.addGestureRecognizer(twoFingerTap)
#endif
        model.onChange = { [weak self] in self?.render() }
        render()
    }

    /// #2/#3：高度按内容＋底部安全区自适应（不写死 291），露白/挡输入框问题由此解决。
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        syncReturnKeyTitle()
        let intrinsic = keyboardView.intrinsicKeyboardHeight(bottomInset: view.safeAreaInsets.bottom)
        // #8：内容高度 + 顶部上探 kbTopCover（多出来这段用半透明底盖住系统白圆角）；上限防自反馈撑高。
        let target = min(intrinsic + kbTopCover, intrinsic + 120)
        if let constraint = heightConstraint, abs(constraint.constant - target) > 0.5 {
            constraint.constant = target
            view.layoutIfNeeded()
        }
    }

    // MARK: - 视图装配
    private func setupKeyboardView() {
        keyboardView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(keyboardView)
        NSLayoutConstraint.activate([
            keyboardView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keyboardView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keyboardView.topAnchor.constraint(equalTo: view.topAnchor, constant: kbTopCover),
            keyboardView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let height = view.heightAnchor.constraint(equalToConstant: 252)
        height.priority = UILayoutPriority(999)
        height.isActive = true
        heightConstraint = height

        keyboardView.onKeyText = { [weak self] text in self?.handleKeyText(text) }
        keyboardView.onBackspace = { [weak self] in self?.handleBackspace() }
        keyboardView.onSpace = { [weak self] in self?.handleSpace() }
        keyboardView.onReturn = { [weak self] in self?.handleReturn() }
        keyboardView.onToggleMode = { [weak self] in
            guard let self else { return }
            self.model.toggleMode()
            self.keyboardView.showLetters() // #13：任意态切中英后回字母键盘
            self.render()                   // 同步再渲染，label/候选立刻翻转
        }
        keyboardView.onTogglePunctuation = { [weak self] in
            guard let self else { return }
            self.model.togglePunctuation()
            self.render()
        }
        keyboardView.onCandidate = { [weak self] index in self?.handleCandidate(index) }
    }

    /// needInit/error 时的静态提示条（不申请完全访问 → 不做扩展内跳转，只提示手动开宿主）。
    private func setupStatusBanner() {
        statusBanner.font = .systemFont(ofSize: 13)
        statusBanner.textColor = .label
        statusBanner.backgroundColor = .secondarySystemBackground
        statusBanner.textAlignment = .center
        statusBanner.numberOfLines = 2
        statusBanner.isHidden = true
        statusBanner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusBanner)
        NSLayoutConstraint.activate([
            statusBanner.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusBanner.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            statusBanner.topAnchor.constraint(equalTo: view.topAnchor),
            statusBanner.heightAnchor.constraint(equalToConstant: 40),
        ])
        view.bringSubviewToFront(statusBanner)
    }

#if DEBUG
    // MARK: - 内存读数叠加（调试，仅真机验收用）
    private func setupMemHUD() {
        memHUD.font = .monospacedSystemFont(ofSize: 11, weight: .bold)
        memHUD.textColor = .white
        memHUD.backgroundColor = UIColor.systemRed.withAlphaComponent(0.85)
        memHUD.textAlignment = .center
        memHUD.layer.cornerRadius = 4
        memHUD.clipsToBounds = true
        memHUD.numberOfLines = 1
        memHUD.isHidden = true
        memHUD.translatesAutoresizingMaskIntoConstraints = false
        memHUD.text = ""
        view.addSubview(memHUD)
        NSLayoutConstraint.activate([
            memHUD.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            memHUD.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            memHUD.heightAnchor.constraint(equalToConstant: 18),
            memHUD.widthAnchor.constraint(greaterThanOrEqualToConstant: 150),
        ])
        view.bringSubviewToFront(memHUD)
    }

    @objc private func toggleMemHUD() {
        hudOn.toggle()
        memHUD.isHidden = !hudOn
        if hudOn {
            updateMemHUD()
            memTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.updateMemHUD()
            }
        } else {
            memTimer?.invalidate()
            memTimer = nil
        }
    }

    private func updateMemHUD() {
        let cur = DebugFootprint.sample()
        memHUD.text = String(format: "内存 %.1fMB / 峰值 %.1fMB", cur, DebugFootprint.peakMB)
        view.bringSubviewToFront(memHUD)
    }
#endif

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncReturnKeyTitle()
        // 键盘每次出现都重置引擎 composition，避免上一次未提交拼音残留成候选（如 tazai 显示上次输入）
        if let m = model as? KeyboardModel { m.resetSession() }
        // S2-02：同一 App 内切换输入框不会触发 viewWillAppear，用轻量轮询同步回车键面。
        returnKeyTimer?.invalidate()
        returnKeyTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.syncReturnKeyTitle()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        returnKeyTimer?.invalidate()
        returnKeyTimer = nil
    }

    private func syncReturnKeyTitle() {
        keyboardView.setReturnKeyTitle(currentReturnKeyTitle())
    }

    /// 读宿主 App 期望的回车键类型，映射键面文字；动作统一为换行符（规格 §D/§G2）。
    private func currentReturnKeyTitle() -> String {
        let zh = model.mode == .zh2en
        switch textDocumentProxy.returnKeyType {
        case .send?: return zh ? "发送" : "send"
        case .search?: return zh ? "搜索" : "search"
        case .go?: return zh ? "前往" : "go"
        case .done?: return zh ? "完成" : "done"
        case .next?: return zh ? "下一项" : "next"
        case .continue?: return zh ? "继续" : "continue"
        default: return zh ? "换行" : "return"
        }
    }

    // MARK: - 渲染（model.onChange 主线程回调后执行）
    private func render() {
        keyboardView.setReturnKeyTitle(currentReturnKeyTitle())
        let isChinese = model.mode == .zh2en
        var candidates = model.candidates
        var translations = model.candidateTranslations
        // 英文态：候选栏显示「英文词（大，同汉字字号）＋ 中文翻译（小字在旁）」；仅当正在打词时显示（#6）
        if !isChinese, !model.buffer.isEmpty {
            candidates = [model.buffer]
            translations = [model.primaryTranslation]
        }
        // BUG-7 兜底：中文态 buffer 已空则强制清候选，杜绝残留（与 model.backspace 双保险）
        if isChinese && model.buffer.isEmpty {
            candidates = []; translations = []
        }
        // 中文态：拼音显示到输入框（composing/marked text），候选栏只显示汉字；buffer 空或切走时清 composing。
        // 只回填「纯拼音(ASCII)」部分——防止预编辑串里混入已转汉字导致输入框出现重复字。
        let composing = model.buffer.filter { $0.unicodeScalars.allSatisfy { $0.isASCII && $0.value >= 0x20 } }
        if isChinese && !composing.isEmpty {
            let ns = composing as NSString
            textDocumentProxy.setMarkedText(composing, selectedRange: NSRange(location: ns.length, length: 0))
            markedActive = true
        } else if markedActive {
            textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
            markedActive = false
        }
        keyboardView.update(
            candidates: candidates,
            translations: translations,
            buffer: model.buffer,
            isChinese: isChinese,
            punctuationFullWidth: model.punctuationFullWidth,
            selectable: isChinese // 英文态译文占位不可点（S3-02）
        )
        switch model.status {
        case .ready:
            statusBanner.isHidden = true
        case .needInit:
            statusBanner.text = loc("正在准备词库，请稍候…", "Preparing dictionary…")
            statusBanner.isHidden = false
        case .error(let message):
            statusBanner.text = loc("词典未就绪：\(message)", "Dictionary not ready: \(message)")
            statusBanner.isHidden = false
        }
    }

    // MARK: - 交互
    private func handleKeyText(_ text: String) {
        guard text.count == 1, let character = text.first else {
            textDocumentProxy.insertText(text)
            return
        }
        if character.isLetter && character.isASCII {
            model.input(letter: character)
            // 中文态：字母进拼音 buffer（不直接上屏，候选栏显示）；英文态：直入文档。
            if model.mode == .en2zh {
                textDocumentProxy.insertText(String(character))
            }
        } else {
            // 数字/符号：直接上屏；中文态若还有未提交的拼音，先把拼音提交再插符号（S2-01，避免候选残留）。
            if model.mode == .zh2en && !model.buffer.isEmpty {
                commitTyped(model.space())
            }
            textDocumentProxy.insertText(text)
            markedActive = false
        }
    }

    private func handleBackspace() {
        if model.mode == .zh2en && !model.buffer.isEmpty {
            model.backspace() // 只删拼音串，未落文档
        } else {
            textDocumentProxy.deleteBackward() // 先删真实文本
            model.backspace()                  // 再同步 buffer/候选
        }
    }

    private func handleSpace() {
        let text = model.space()
        commitTyped(text.isEmpty ? " " : text) // S2-03：中文态空拼音按空格不再被吞
    }

    private func handleReturn() {
        commitTyped(model.newline()) // #15：只换行（第三方键盘无法程序化发送）
    }

    private func handleCandidate(_ index: Int) {
        // BUG-1 兜底：selectCandidate 内部已 clearComposition，返回 nil 时用缓存候选文本上屏不残留
        let fallback = (index >= 0 && index < model.candidates.count) ? model.candidates[index] : nil
        let committed = model.selectCandidate(index) ?? fallback
        commitTyped(committed ?? "")
    }

    /// 提交一段已确认文本：若当前有 composing(marked) 文本，先清掉再插入，避免“我我xiang”式重复。
    private func commitTyped(_ text: String) {
        if markedActive {
            textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
            markedActive = false
        }
        if !text.isEmpty { textDocumentProxy.insertText(text) }
    }

    deinit {
#if DEBUG
        memTimer?.invalidate()
#endif
        returnKeyTimer?.invalidate()
    }
}

extension KeyboardViewController: UIGestureRecognizerDelegate {
    /// 允许双指轻点与其他手势并存（不打断单指打字）。
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
    }
}

// MARK: - 系统按键音：启用官方输入点击音（UIDevice.playInputClick 才能发声；与 iOS 自带键音一致）
extension KeyboardViewController: UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}
