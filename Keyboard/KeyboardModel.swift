import Foundation

/// 输入方向：`zh2en` = 打拼音出中文、旁显英文；`en2zh` = 打英文、旁显中文。
enum Direction: String, Codable { case zh2en, en2zh }

/// 键盘状态。命名为 KBStatus 避免与系统 Status 撞名。
enum KBStatus: Equatable { case ready, needInit, error(String) }

/// UI 绑定的唯一接口（前端只依赖它，不碰引擎/词库）。
protocol KeyboardModeling: AnyObject {
    var mode: Direction { get }
    var buffer: String { get }
    var candidates: [String] { get }
    var candidateTranslations: [String?] { get }
    var primaryTranslation: String? { get }
    var punctuationFullWidth: Bool { get }
    var status: KBStatus { get }
    var onChange: (() -> Void)? { get set }

    func input(letter: Character)
    func backspace()
    func space() -> String
    func newline() -> String
    func toggleMode()
    func togglePunctuation()
    func selectCandidate(_ index: Int) -> String?
}

// MARK: - Mock（前端联调先用，无引擎）
final class MockKeyboardModel: KeyboardModeling {
    private(set) var mode: Direction = .zh2en
    private(set) var buffer = ""
    private(set) var candidates: [String] = []
    private(set) var candidateTranslations: [String?] = []
    private(set) var primaryTranslation: String?
    private(set) var punctuationFullWidth: Bool = true
    private(set) var status: KBStatus = .ready
    var onChange: (() -> Void)?

    private let pinyin: [String: [String]] = [
        "ni": ["你", "尼", "泥"], "nihao": ["你好", "你"], "wo": ["我"], "women": ["我们"],
        "zhongguo": ["中国"], "xiexie": ["谢谢"], "shijie": ["世界"], "dianhua": ["电话"],
        "qi": ["七", "起", "气", "期"], "hao": ["好"], "shu": ["书"], "chi": ["吃"],
        "zaijian": ["再见"], "duibuqi": ["对不起"], "meiguanxi": ["没关系"]
    ]
    private let zh2en: [String: String] = [
        "你": "you", "你好": "hello", "我": "I", "我们": "we", "中国": "China",
        "谢谢": "thanks", "世界": "world", "电话": "phone", "七": "seven", "起": "rise",
        "气": "air", "期": "period", "好": "good", "书": "book", "吃": "eat",
        "再见": "goodbye", "对不起": "sorry", "没关系": "never mind"
    ]
    private let en2zh: [String: String] = [
        "hello": "你好", "you": "你", "china": "中国", "thanks": "谢谢", "i": "我",
        "we": "我们", "world": "世界", "phone": "电话", "seven": "七", "good": "好"
    ]

    func input(letter: Character) {
        buffer.append(mode == .zh2en ? Character(letter.lowercased()) : letter)
        recompute(); notifyChange()
    }
    func backspace() { if !buffer.isEmpty { buffer.removeLast() }; recompute(); notifyChange() }
    private func recompute() {
        if mode == .zh2en {
            candidates = pinyin[buffer] ?? []
            candidateTranslations = candidates.map { zh2en[$0] }
            primaryTranslation = candidateTranslations.first ?? nil
        } else {
            candidates = []; candidateTranslations = []
            primaryTranslation = en2zh[buffer.lowercased()]
        }
    }
    func space() -> String { let t = (mode == .zh2en) ? (candidates.first ?? buffer) : " "; clearComposition(); notifyChange(); return t }
    func newline() -> String { clearComposition(); notifyChange(); return "\n" }
    func toggleMode() { mode = (mode == .zh2en) ? .en2zh : .zh2en; punctuationFullWidth = (mode == .zh2en); clearComposition(); notifyChange() }
    func togglePunctuation() { punctuationFullWidth.toggle(); notifyChange() }
    func selectCandidate(_ index: Int) -> String? {
        guard index >= 0 && index < candidates.count else { return nil }
        let t = candidates[index]; clearComposition(); notifyChange(); return t
    }
    private func clearComposition() { buffer = ""; candidates = []; candidateTranslations = []; primaryTranslation = nil }
    private func notifyChange() { DispatchQueue.main.async { [weak self] in self?.onChange?() } }
}

// MARK: - 真模型（librime 引擎 + CC-CEDICT 译词）
final class KeyboardModel: KeyboardModeling {
    private(set) var mode: Direction = .zh2en
    private(set) var buffer = ""
    private(set) var candidates: [String] = []
    private(set) var candidateTranslations: [String?] = []
    private(set) var primaryTranslation: String?
    private(set) var punctuationFullWidth: Bool = true
    private(set) var status: KBStatus = .needInit
    var onChange: (() -> Void)?

    private let cedict: Cedict?
    private var engineReady = false
    /// ⑤ 输入记忆：完整拼音串 → 用户上次选定词（UserDefaults 持久化）。
    private var inputMemory: [String: String] = [:]
    /// 显示序 → rime 原始候选序 的映射（记忆把词提前后，选字仍按 rime 正确索引）。
    private var rimeOrder: [Int] = []

    /// 译词表从 bundle 直接 mmap（zh2en.txt / en2zh.txt 随包资源）。
    init(sharedDir: URL, userDir: URL) {
        let zh = Bundle.main.url(forResource: "zh2en", withExtension: "txt")
        let en = Bundle.main.url(forResource: "en2zh", withExtension: "txt")
        if let zh, let en { cedict = Cedict(zh2enURL: zh, en2zhURL: en) } else { cedict = nil }
        // ③ 语种记忆：恢复上次中/英输入态（收起再打开沿用），默认中文。
        if let raw = UserDefaults.standard.string(forKey: "kb.keyboard.lastInputMode"), let d = Direction(rawValue: raw) {
            mode = d
            punctuationFullWidth = (d == .zh2en)
        }
        // ⑤ 载入输入记忆
        if let mem = UserDefaults.standard.dictionary(forKey: "kb.keyboard.inputMemory") as? [String: String] {
            inputMemory = mem
        }
        // 后台线程初始化（不阻塞键盘 UI）；首次会做一次性部署，之后只加载。
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ok = RimeKbInit(sharedDir.path, userDir.path)
            DispatchQueue.main.async {
                self?.engineReady = ok
                self?.status = ok ? .ready : .error("引擎初始化失败")
                self?.notifyChange()
            }
        }
        // 超时兜底：12s 仍未就绪则提示（不打断后台部署，仅提示用户稍候/重开）。
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self else { return }
            if !self.engineReady, case .needInit = self.status {
                self.status = .error("初始化较慢，请稍候或重新打开键盘")
                self.notifyChange()
            }
        }
    }

    /// 译一个词/短语。
    /// zh2en：先短语表，再整词精确查，最后贪心最长匹配分词兜底（多字词组也能出译文）。
    /// en2zh：整词精确查（#2：打字过程不做前缀兜底——前缀会取字典首条长释义，导致不同输入命中同一条、译文“卡死”；空格成词时同样走精确查）。
    private func translate(_ term: String, zh2en: Bool) -> String? {
        guard let cd = cedict, !term.isEmpty else { return nil }
        if zh2en {
            if let p = PhraseGlossary.en(term) { return p }
            if let poss = ZhEnPolicy.possessiveWord(term) { return poss }
            if let t = templateZh(term) { return t }
            if let q = templateZhQuestion(term) { return q }
            if let e = cd.exact(term, zh2en: true) { return e }
            return segmentZh(term, cd)
        } else {
            // en2zh：高频功能词/be 动词给干净中文（词典里 are/is 是语法描述，直接展示不友好、且易被清洗误杀）
            if let o = Self.enFunctionGloss[term.lowercased()] { return o }
            // 清洗 ECDICT 长释义（去掉词性/时态变形/多义堆叠，取首条干净中文义）
            return Self.cleanEnGloss(cd.exact(term.lowercased(), zh2en: false))
        }
    }

    /// 清洗英文→中文释义：跳过时态/变形注记行、去词性前缀、取首个分句，仅保留含汉字的干净义项。
    /// 英→中：高频功能词 / be 动词的干净中文覆盖（词典原文是「be的现在时复数…」这类语法描述，展示不友好）。
    private static let enFunctionGloss: [String: String] = [
        "am": "是", "is": "是", "are": "是", "was": "是", "were": "是",
        "be": "是", "been": "是", "being": "是"
    ]
    private static func cleanEnGloss(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let bad = ["过去式", "过去分词", "复数", "现在分词", "第三人称单数", "比较级", "最高级"]
        for lineSub in raw.split(whereSeparator: { $0 == "\n" || $0 == ";" }) {
            var t = String(lineSub).trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("[") { continue }
            // 仅当整段就是「变形标注」(如 "过去式"/"过去式: went"/"复数") 才跳过；像 "be的现在时复数或第二人称单数" 是正常释义，不能因含"复数"就丢（BUG: are/is/was 不出释义）
            if bad.contains(where: { t == $0 || t.hasPrefix($0 + ":") || t.hasPrefix($0 + "：") || t.hasPrefix($0 + " ") }) { continue }
            if let r = t.range(of: "^[A-Za-z]+\\.\\s*", options: .regularExpression) { t.removeSubrange(r) }
            if let cut = t.firstIndex(where: { "，,；;。.…".contains($0) }) { t = String(t[..<cut]) }
            t = t.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty, t.range(of: "\\p{Han}", options: .regularExpression) != nil { return t }
        }
        return nil
    }

    // 所有格模板已抽到 ZhEnPolicy.possessiveWord（Keyboard/TranslationLogic.swift），此处不再保留。

    /// 问句/进行体/过去式模板：
    ///  - 代词+在+动词(宾语) → "{Pe} {be} {v-ing} {obj}"（他在吃葡萄→he is eating grapes；我在看电视→I am watching TV，be 随人称变位）
    ///  - 代词+动词(宾语)+吗/呢 → "Did {Pe} {verb}?"（你吃饭了吗→Did you eat?）
    ///  - 代词+动词(宾语)+了（陈述）→ "{Pe} {past}"（我吃饭了→I ate，他去了→he went）
    /// 仅「吗/呢」结尾才走疑问；「了」结尾按陈述过去式，不套疑问。
    private func templateZhQuestion(_ term: String) -> String? {
        let prons = ["我们", "你们", "他们", "她们", "我", "你", "您", "他", "她", "它"]
        let pronMap: [String: String] = ["我们": "we", "你们": "you", "他们": "they", "她们": "they",
                                          "我": "I", "你": "you", "您": "you", "他": "he", "她": "she", "它": "it"]
        // be 动词随人称变位（BUG-17：此前写死 is，导致 我→I is）：我 am / 你·你们·您·我们·他们·她们 are / 他她它 is
        let beMap: [String: String] = ["我": "am", "你": "are", "您": "are", "他": "is", "她": "is", "它": "is",
                                        "我们": "are", "你们": "are", "他们": "are", "她们": "are"]
        var core = term
        var isQuestion = false
        for s in ["吗", "呢"] where core.hasSuffix(s) { core = String(core.dropLast(s.count)); isQuestion = true; break }
        var hadLe = false
        if core.hasSuffix("了") { core = String(core.dropLast(1)); hadLe = true }
        let progressive: [String: String] = ["吃葡萄": "eating grapes", "吃水果": "eating fruit", "吃饭": "eating",
                                              "喝水": "drinking water", "看书": "reading a book", "看电视": "watching TV",
                                              "做作业": "doing homework", "做饭": "cooking", "写作业": "doing homework", "玩手机": "playing on the phone"]
        let yesno: [String: String] = ["吃饭": "eat", "吃": "eat", "喝水": "drink", "喝": "drink", "去": "go",
                                        "看": "look", "做": "do", "买": "buy", "睡": "sleep", "走": "walk", "来": "come"]
        let past: [String: String] = ["吃饭": "ate", "吃": "ate", "喝水": "drank", "喝": "drank", "去": "went",
                                       "看": "looked", "做": "did", "买": "bought", "睡": "slept", "走": "walked", "来": "came"]
        for p in prons where core.hasPrefix(p) {
            let pe = pronMap[p] ?? "it"
            let rest = String(core.dropFirst(p.count))
            if rest.hasPrefix("在") {
                let vp = String(rest.dropFirst())
                if let v = progressive[vp] { return "\(pe) \(beMap[p] ?? "is") \(v)" }
            }
            if isQuestion, let v = yesno[rest] { return "Did \(pe) \(v)?" }
            if !isQuestion, hadLe, let v = past[rest] { return "\(pe) \(v)" }
        }
        return nil
    }

    /// 高频「代词+在+动作」疑问模板：如 我在干什么→What am I doing，避免被硬拼成 I am what are you doing。
    private func templateZh(_ term: String) -> String? {
        let pronMap: [String: String] = ["我": "I", "你": "you", "您": "you", "他": "he", "她": "she", "它": "it",
                                          "我们": "we", "你们": "you", "他们": "they", "她们": "they"]
        let beMap: [String: String] = ["我": "am", "你": "are", "您": "are", "他": "is", "她": "is", "它": "is",
                                        "我们": "are", "你们": "are", "他们": "are", "她们": "are"]
        let actions = ["干什么", "做什么", "干嘛呢", "干嘛", "干啥", "做啥"]
        for (p, pe) in pronMap {
            for a in actions where term == p + "在" + a {
                return "What \(beMap[p] ?? "is") \(pe) doing"
            }
        }
        return nil
    }

    // 单字虚词集合已抽到 ZhEnPolicy.functionWords（Keyboard/TranslationLogic.swift）。

    /// 贪心最长匹配分词：把 term 从左往右切成若干已知词，各自取英译并用空格拼接。
    /// 拼接受限（宁缺毋滥）：段数 >2、任一段为单字虚词、或有字无译 → 返回 nil，
    /// 杜绝「we of」「you of」这类硬拼错译（BUG：我们的→we of）。
    private func segmentZh(_ term: String, _ cd: Cedict) -> String? {
        let chars = Array(term)
        var i = 0
        var parts: [String] = []
        var segs: [String] = []
        var skipped = false
        while i < chars.count {
            var j = chars.count
            var matched = false
            while j > i {
                let sub = String(chars[i..<j])
                if let g = cd.exact(sub, zh2en: true), !g.isEmpty {
                    parts.append(g); segs.append(sub); i = j; matched = true; break
                }
                j -= 1
            }
            if !matched { skipped = true; i += 1 } // 该字无译，跳过继续
        }
        // 护栏（BUG-8a，已收窄）：仅当多段里出现「疑问残片」(what/where/who/why/how/when/which)
        // 或原句含疑问标记（什么/哪/谁/为什么/怎么/多少/吗/呢）时判为硬拼错义 → 返回 nil；
        // 代词/系词（i/you/am/is/are）是合法成分，绝不因它们返回 nil（否则正常句被误杀）。
        if parts.count > 1 {
            var toks = Set<String>()
            for p in parts {
                for w in p.lowercased().split(whereSeparator: { !$0.isLetter }) { toks.insert(String(w)) }
            }
            let qfrag: Set<String> = ["what", "where", "who", "why", "how", "when", "which"]
            let qmarks = ["吗", "呢"]
            if !toks.isDisjoint(with: qfrag) { return nil }
            // 表外疑问句（含 吗/呢 且没被模板/短语命中）→ 宁返回 nil，不硬拼出错义
            if qmarks.contains(where: { term.contains($0) }) { return nil }
        }
        // 硬拼栏杆交给 ZhEnPolicy：有字无译 / 段数>2 / 任一段为单字虚词 → 禁止拼接，返回 nil（宁可暂无译词）。
        guard ZhEnPolicy.allowsSegmentation(segments: segs, allTranslated: !skipped) else { return nil }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    // ② 英文整句翻译已删除：原 enTranslation / enSentence 逐词拼接逻辑移除（不再生成整句中文译文）。

    func input(letter: Character) {
        if mode == .zh2en {
            buffer.append(Character(letter.lowercased()))
            if engineReady {
                let code = Int32(letter.lowercased().unicodeScalars.first?.value ?? 0)
                candidates = RimeKbInput(code)
                rimeOrder = Array(candidates.indices)
                applyInputMemory()
                recomputeTranslations()
            }
        } else {
            // 英文态：只实时显示「当前这个词」的中文（①不累加、删即清；整句连续翻译已删）
            buffer.append(letter)
            candidates = []; candidateTranslations = []
            primaryTranslation = translate(buffer, zh2en: false)
        }
        notifyChange()
    }

    func backspace() {
        let hadComposition = !buffer.isEmpty   // 有拼音 composition 才需通知 rime 退格
        if hadComposition { buffer.removeLast() }
        if mode == .zh2en {
            // S3-03：composition 已空时不再向 rime 发退格，避免多删/误触
            if engineReady && hadComposition { candidates = RimeKbInput(0xFF08) }
            if buffer.isEmpty {
                // BUG-7：删到空 → 重置引擎 composition 并清空候选，杜绝"候选删不干净/卡住"
                if engineReady { RimeKbReset() }
                candidates = []; candidateTranslations = []; primaryTranslation = nil
            } else {
                recomputeTranslations()
            }
        } else {
            candidates = []; candidateTranslations = []
            primaryTranslation = translate(buffer, zh2en: false)   // 只显当前词、不累加
        }
        notifyChange()
    }

    private func recomputeTranslations() {
        candidateTranslations = candidates.map { translate($0, zh2en: true) }
        primaryTranslation = candidateTranslations.first ?? nil
    }

    func space() -> String {
        if mode == .en2zh {
            // 英文态空格＝普通空格（②：已删除整句中文译文，不再逐词累积）
            buffer = ""; candidates = []; candidateTranslations = []; primaryTranslation = nil
            notifyChange(); return " "
        }
        // 中文态空格：提交整串首选（连续选字下可能需多次 select 直到 composition 清空，带上限防死循环）。
        let typed = buffer
        var text = ""
        var loops = 0
        var nextIdx = rimeOrder.first ?? 0
        while loops < 8 {
            guard let sel = RimeKbSelect(Int32(nextIdx)) else { break }
            text += sel
            nextIdx = 0
            if RimeKbPreedit().isEmpty { break }
            loops += 1
        }
        if text.isEmpty { text = buffer }
        remember(typed, text)                // ⑤ 记忆整串首选
        commitAndClear(); return text
    }

    func newline() -> String { commitAndClear(); return "\n" }

    func toggleMode() {
        mode = (mode == .zh2en) ? .en2zh : .zh2en
        punctuationFullWidth = (mode == .zh2en)
        UserDefaults.standard.set(mode.rawValue, forKey: "kb.keyboard.lastInputMode") // ③ 记住语种
        RimeKbReset()
        clearComposition(); notifyChange()
    }

    func togglePunctuation() { punctuationFullWidth.toggle(); notifyChange() }

    func selectCandidate(_ index: Int) -> String? {
        guard mode == .zh2en else { return nil }
        let typed = buffer
        let picked = (index >= 0 && index < candidates.count) ? candidates[index] : nil
        let rimeIdx = index < rimeOrder.count ? rimeOrder[index] : index
        // 关键修复：部分选字时 RimeKbSelect 往往不返回 commit 文本(nil)，不能因此提前 return —— 否则候选栏不刷新。
        _ = RimeKbSelect(Int32(rimeIdx))
        let remain = RimeKbPreedit()
        if remain.isEmpty {
            remember(typed, picked ?? "")          // ⑤ 整串提交才记忆，避免半选污染
            commitAndClear()
            return picked
        }
        // ② 连续选字：还剩拼音（如 woxiang 选「我」后剩 xiang）→ 接着出剩余候选，不重置整个会话。
        buffer = remain
        candidates = RimeKbCandidates()
        rimeOrder = Array(candidates.indices)
        applyInputMemory()
        recomputeTranslations()
        notifyChange()
        return picked
    }

    /// 提交后统一收口：先 RimeKbReset 清引擎内部 composition，再清 Swift 侧缓存，再通知刷新；避免旧串残留叠加。
    private func commitAndClear() { RimeKbReset(); clearComposition(); notifyChange() }
    /// 键盘重新出现时调用：重置引擎 composition 并清缓存，杜绝跨会话候选残留（BUG：tazai 显示上次输入）。
    func resetSession() { RimeKbReset(); clearComposition(); notifyChange() }
    private func clearComposition() { buffer = ""; candidates = []; candidateTranslations = []; primaryTranslation = nil; rimeOrder = [] }
    private func notifyChange() { DispatchQueue.main.async { [weak self] in self?.onChange?() } }
}
extension KeyboardModel {
    /// 把记忆首选词提到候选首位（同步调整 rimeOrder，保证选字索引仍指向正确的 rime 候选）。
    private func applyInputMemory() {
        guard candidates.count > 1, let pref = inputMemory[buffer],
              let idx = candidates.firstIndex(of: pref), idx != 0 else { return }
        let mapped = rimeOrder
        candidates.remove(at: idx); candidates.insert(pref, at: 0)
        if idx < mapped.count {
            var m = mapped; m.insert(m.remove(at: idx), at: 0); rimeOrder = m
        }
    }
    /// ⑤ 记忆一次选择：同拼音串下次首选。
    private func remember(_ typed: String, _ chosen: String) {
        guard !typed.isEmpty, !chosen.isEmpty else { return }
        inputMemory[typed] = chosen
        UserDefaults.standard.set(inputMemory, forKey: "kb.keyboard.inputMemory")
    }
}
