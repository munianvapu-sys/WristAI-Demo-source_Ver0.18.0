import Foundation

@main
enum ModelChecks {
    static func main() throws {
        var first = Conversation()
        var second = Conversation(provider: .doubao)
        first.sendDemoMessage("  第一题  ")
        first.sendDemoMessage("继续追问")
        second.sendDemoMessage("另一个话题")
        precondition(first.id != second.id, "Conversation IDs must be distinct")
        precondition(first.title == "第一题", "Trim input before storing")
        precondition(first.messages.count == 4 && second.messages.count == 2)
        precondition(first.messages.last!.text.contains("第 2 个问题"))
        precondition(second.messages.last!.text.contains("第 1 个问题"), "Turns must be isolated")
        first.customTitle = "数学复习"
        precondition(first.title == "数学复习", "Custom titles should override the automatic title")
        let snapshot = first
        first.sendDemoMessage(" \n ")
        precondition(first == snapshot, "Whitespace must not create a turn")

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("WristAI-ModelChecks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let repository = ChatRepository(fileURL: folder.appendingPathComponent("nested/chats.json"))
        let empty = try repository.load()
        precondition(empty.isEmpty)
        try repository.save([first, second])
        let restored = try repository.load()
        precondition(restored == [first, second], "Messages and identities must survive a restart")
        precondition(restored.map(\.provider) == [.deepseek, .doubao], "Each group survives a restart")
        let encoded = try JSONEncoder().encode(first)
        var legacyJSON = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        legacyJSON.removeValue(forKey: "providerID")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyJSON)
        let legacyChat = try JSONDecoder().decode(Conversation.self, from: legacyData)
        precondition(legacyChat.provider == .deepseek && legacyChat.messages == first.messages)
        precondition(legacyChat.id == first.id && legacyChat.customTitle == first.customTitle &&
                     legacyChat.updatedAt == first.updatedAt, "Legacy titles, IDs and timestamps survive decoding")
        var third = Conversation(provider: .chatgpt)
        third.customTitle = "保留的 ChatGPT 对话"
        third.sendDemoMessage("\\(E = mc^2\\)")
        let upgradeSnapshot = [legacyChat, second, third]
        try repository.save(upgradeSnapshot)
        let afterUpgrade = try repository.load()
        precondition(afterUpgrade == upgradeSnapshot, "An update preserves all groups and complete message identities")
        precondition(!legacyChat.isPinned, "Histories without pin metadata start unpinned")
        var pinnedChat = legacyChat
        let beforePin = pinnedChat
        pinnedChat.isPinned = true
        try repository.save([pinnedChat, second, third])
        let reloadedPins = try repository.load()
        precondition(reloadedPins[0].isPinned && reloadedPins[0].messages == beforePin.messages &&
                     reloadedPins[0].updatedAt == beforePin.updatedAt && reloadedPins[0].id == beforePin.id,
                     "Pinning survives reload and preserves message identities and timestamps")
        precondition(pinnedChat.matches("数学 继续") && pinnedChat.matches("  ") &&
                     !pinnedChat.matches("不存在的内容"), "Search includes titles and complete message bodies")
        precondition(third.matches("chatgpt mc"), "Search is case insensitive")
        var savedSettings = ModelProvider.doubao.defaults
        savedSettings.baseURL = "https://example.test/custom/v1"
        savedSettings.model = "ep-existing-model"
        savedSettings.demoMode = false
        let restoredSettings = try JSONDecoder().decode(APISettings.self, from: JSONEncoder().encode(savedSettings))
        precondition(restoredSettings.baseURL == savedSettings.baseURL &&
                     restoredSettings.model == savedSettings.model && !restoredSettings.demoMode,
                     "Existing custom connection settings survive decoding")
        try repository.save(restored.filter { $0.id != first.id })
        let afterDelete = try repository.load()
        precondition(afterDelete == [second], "Deleting one conversation must preserve the other")
        try Data("broken archive".utf8).write(to: repository.fileURL)
        do {
            _ = try repository.load()
            preconditionFailure("Corrupt archives must report an error")
        } catch is DecodingError {
            // Expected: the caller can protect the original file.
        }
        let original = try String(contentsOf: repository.fileURL, encoding: .utf8)
        precondition(original == "broken archive", "Loading must not overwrite corrupt data")

        let settings = APISettings()
        let defaultEndpoint = try settings.endpoint()
        precondition(defaultEndpoint.absoluteString == "https://api.deepseek.com/chat/completions")
        var prefixed = settings
        prefixed.baseURL = "https://example.test/v1/"
        let prefixedEndpoint = try prefixed.endpoint()
        precondition(prefixedEndpoint.absoluteString == "https://example.test/v1/chat/completions")
        precondition(!settings.sharesOrigin(with: prefixed))
        precondition(ModelProvider.doubao.defaults.model.isEmpty)
        let openAIEndpoint = try ModelProvider.chatgpt.defaults.endpoint()
        precondition(openAIEndpoint.host == "api.openai.com")
        var insecure = settings
        insecure.baseURL = "http://example.test"
        do {
            _ = try insecure.endpoint()
            preconditionFailure("Insecure API URLs must be rejected")
        } catch ChatError.invalidURL { }
        var credentialURL = settings
        credentialURL.baseURL = "https://user:secret@example.test"
        do {
            _ = try credentialURL.endpoint()
            preconditionFailure("URLs containing credentials must be rejected")
        } catch ChatError.invalidURL { }
        let request = try APIClient().request(
            settings: settings,
            key: "test-secret-never-log-this",
            messages: [ChatMessage(role: .user, text: "hello")]
        )
        precondition(request.httpMethod == "POST")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-secret-never-log-this")
        let payload = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        precondition(payload["model"] as? String == "deepseek-flash")
        precondition(payload["stream"] as? Bool == false)
        let requestMessages = payload["messages"] as! [[String: String]]
        precondition(requestMessages.count == 1 && requestMessages[0]["content"] == "hello")

        let oldSettingsData = Data(#"{"baseURL":"https://custom.example/v1","model":"deepseek-reasoner","demoMode":false}"#.utf8)
        let oldSettings = try JSONDecoder().decode(APISettings.self, from: oldSettingsData)
        precondition(oldSettings.model == "deepseek-reasoner" && oldSettings.deepSeek == nil &&
                     oldSettings.deepSeekOptions.thinking && !oldSettings.deepSeekOptions.webSearch,
                     "Old settings retain custom models, addresses and the legacy thinking mode")
        let legacyRequest = try APIClient().request(settings: oldSettings, key: "fixture-key", messages: [], provider: .deepseek)
        let legacyPayload = try JSONSerialization.jsonObject(with: legacyRequest.httpBody!) as! [String: Any]
        precondition(legacyPayload["model"] as? String == "deepseek-reasoner" &&
                     legacyPayload["thinking"] == nil && legacyPayload["tools"] == nil,
                     "Legacy endpoints keep their request format until the user saves DeepSeek options")
        var enhanced = settings
        enhanced.deepSeek = DeepSeekSettings(thinking: true, webSearch: true, effort: .max)
        let enhancedData = try JSONEncoder().encode(enhanced)
        let restoredEnhanced = try JSONDecoder().decode(APISettings.self, from: enhancedData)
        precondition(restoredEnhanced == enhanced, "DeepSeek options survive a settings reload")
        let enhancedRequest = try APIClient().request(settings: enhanced, key: "fixture-key", messages: [], provider: .deepseek)
        let enhancedPayload = try JSONSerialization.jsonObject(with: enhancedRequest.httpBody!) as! [String: Any]
        precondition((enhancedPayload["thinking"] as? [String: String])?["type"] == "enabled")
        precondition(enhancedPayload["reasoning_effort"] as? String == "max")
        precondition((enhancedPayload["tools"] as? [[String: String]])?.map { $0["type"]! } ==
                     ["deepseek_web_search", "deepseek_read_url"])
        precondition(enhancedPayload["web_search_options"] == nil && enhancedRequest.timeoutInterval == 300,
                     "Use official server tools and allow extra time for thinking and search")
        let legacyFollowup = try APIClient().request(settings: enhanced, key: "fixture-key",
            messages: legacyChat.messages, provider: .deepseek)
        let legacyFollowupJSON = try JSONSerialization.jsonObject(with: legacyFollowup.httpBody!) as! [String: Any]
        let legacyFollowupMessages = legacyFollowupJSON["messages"] as! [[String: Any]]
        precondition(legacyFollowupMessages[1]["reasoning_content"] as? String == "" &&
                     legacyFollowupMessages[0]["reasoning_content"] == nil,
                     "Older replies can join a thinking-and-search conversation without reasoning metadata")
        let otherRequest = try APIClient().request(settings: enhanced, key: "fixture-key", messages: [], provider: .chatgpt)
        let otherPayload = try JSONSerialization.jsonObject(with: otherRequest.httpBody!) as! [String: Any]
        precondition(otherPayload["thinking"] == nil && otherPayload["reasoning_effort"] == nil && otherPayload["tools"] == nil,
                     "DeepSeek options apply only to the DeepSeek group")
        var basic = enhanced
        basic.deepSeek = DeepSeekSettings()
        let basicRequest = try APIClient().request(settings: basic, key: "fixture-key", messages: [], provider: .deepseek)
        let basicPayload = try JSONSerialization.jsonObject(with: basicRequest.httpBody!) as! [String: Any]
        precondition((basicPayload["thinking"] as? [String: String])?["type"] == "disabled" &&
                     basicPayload["reasoning_effort"] == nil && basicPayload["tools"] == nil)
        var proSearch = enhanced
        proSearch.model = "deepseek-v4-pro"
        do {
            _ = try APIClient().request(settings: proSearch, key: "fixture-key", messages: [], provider: .deepseek)
            preconditionFailure("Search requires the Flash model")
        } catch ChatError.searchModel { }
        let responseFixture = Data(#"""
        {"choices":[{"message":{
          "content":"这是检索后的答案。", "reasoning_content":"fixture reasoning",
          "annotations":[{"type":"url_citation","url_citation":{"url":"https://example.com/source","title":"来源","start_index":0,"end_index":9}}],
          "server_tool_calls":[{"index":0,"reasoning_content":"", "calls":[{
            "type":"deepseek_read_url","kind":"read_link","status":"completed","signature":"opaque-fixture-signature",
            "page":{"url":"https://example.com/source","title":"来源","published_at":null}
          }]}]
        }}]}
        """#.utf8)
        let searchedReply = try APIClient().decodeReply(responseFixture)
        precondition(searchedReply.text == "这是检索后的答案。" && searchedReply.reasoningContent == "fixture reasoning")
        precondition(searchedReply.annotations?.first?.urlCitation?.url == "https://example.com/source")
        var searchedChat = Conversation()
        searchedChat.messages = [ChatMessage(role: .user, text: "检索资料"), searchedReply]
        try repository.save([searchedChat])
        let reloadedSearch = try repository.load()
        precondition(reloadedSearch == [searchedChat], "Search metadata and sources survive a restart")
        let followup = try APIClient().request(settings: enhanced, key: "fixture-key", messages: reloadedSearch[0].messages, provider: .deepseek)
        let followupJSON = try JSONSerialization.jsonObject(with: followup.httpBody!) as! [String: Any]
        let followupMessages = followupJSON["messages"] as! [[String: Any]]
        let storedCalls = try JSONDecoder().decode([JSONValue].self, from:
            JSONSerialization.data(withJSONObject: followupMessages[1]["server_tool_calls"]!))
        precondition(storedCalls == searchedReply.serverToolCalls &&
                     followupMessages[1]["reasoning_content"] as? String == "fixture reasoning",
                     "Follow-up requests retain server-tool signatures and reasoning context")
        do {
            _ = try APIClient().decodeReply(Data(#"{"error":{"message":"generation failed"},"usage":{}}"#.utf8))
            preconditionFailure("HTTP-200 generation failures must offer retry")
        } catch ChatError.generationFailed { }

        try checkBookmarks(in: folder)
        try checkPromptLibrary(in: folder)
        try checkReviewSession(in: folder)
        try checkHistorySearchAndBranch(in: folder)
        try checkPendingQuestionAndOutline(in: folder)
        try checkArchivedConversations(in: folder)
        checkConversationWork()
        try checkDraftWithdrawal(in: folder)
        try checkDocuments(in: folder)
        try checkProblemSearch()
        try checkReplyPreferences(in: folder)

        let markdown = [
            "## 科学速览",
            "| 物理量 | 值 |",
            "| --- | --- |",
            "| 光速 | 3×10⁸ m/s |",
            #"\["#,
            #"\frac{1}{\sqrt{2}}"#,
            #"\]"#,
            "- [x] 检查单位"
        ].joined(separator: "\n")
        let blocks = ReplyFormatting.blocks(markdown)
        precondition(blocks == [
            .heading(2, "科学速览"),
            .table(headers: ["物理量", "值"], rows: [["光速", "3×10⁸ m/s"]]),
            .equation(#"\frac{1}{\sqrt{2}}"#),
            .item(marker: "☑", text: "检查单位")
        ])
        let spans = ReplyFormatting.inlineMathRanges(#"价格 $5 和 $10。代码：`$x$`，公式 \(x^2 + \alpha\)。"#)
        precondition(spans.map { $0.formula } == [#"x^2 + \alpha"#])
        precondition(Formula.parse(spans[0].formula)?.inlineText == "x² + α")
        precondition(Formula.parse(#"\ce{2H2 + O2 -> 2H2O}"#)?.inlineText == "2H₂ + O₂ → 2H₂O")
        precondition(Formula.parse(#"\ce{SO4^{2-}}"#)?.inlineText == "SO₄²⁻")
        precondition(Formula.parse(#"\text{集合 \{a\}}"#)?.inlineText == "集合 {a}")
        precondition(Formula.parse(#"\mathrm{m\,s^{-2}}"#)?.inlineText == "m s⁻²")
        precondition(Formula.parse(#"\begin{pmatrix}1&2\\3&4\end{pmatrix}"#)?.inlineText == "(1, 2; 3, 4)")
        precondition(Formula.parse(#"\binom{n}{k}"#)?.inlineText == "(n; k)")
        precondition(Formula.parse(#"\begin{cases}x^2 & x\ge 0\\-x & x<0\end{cases}"#) != nil)
        precondition(Formula.parse(#"\begin{aligned}a&=b+c\\d&=\frac{1}{2}\end{aligned}"#) != nil)
        precondition(Formula.parse(#"\begin{bmatrix}\begin{pmatrix}a&b\end{pmatrix}&\sqrt{2}\end{bmatrix}"#) != nil)
        precondition(Formula.parse(#"\vec{v}+\hat{x}+\overline{AB}+\boxed{\mathbb{R}}"#) != nil)
        precondition(Formula.parse(#"\sum\limits_{i=1}^{n} i^2"#) != nil)
        precondition(Formula.parse(#"\begin{pmatrix}1&2\end{bmatrix}"#) == nil)
        precondition(Formula.parse(#"\begin{tikzpicture}x\end{tikzpicture}"#) == nil)
        precondition(Formula.parse(String(repeating: #"\sqrt{"#, count: 20) + "x" + String(repeating: "}", count: 20)) == nil)
        let manyRows = #"\begin{matrix}"# + Array(repeating: "x", count: 13).joined(separator: #"\\"#) + #"\end{matrix}"#
        precondition(Formula.parse(manyRows) == nil, "Limit matrix size on the watch")
        let bareEnvironment = #"\begin{aligned}a&=b\\c&=d\end{aligned}"#
        precondition(ReplyFormatting.blocks(bareEnvironment) == [.equation(bareEnvironment)])
        precondition(ReplyFormatting.blocks(#"\begin{equation}E=mc^2\end{equation}"#) == [.equation("E=mc^2")])
        let nestedBlockLines = [#"\begin{matrix}"#, #"\begin{matrix}1&2\end{matrix}"#, #"\end{matrix}"#]
        precondition(ReplyFormatting.blocks(nestedBlockLines.joined(separator: "\n")) ==
                     [.equation(nestedBlockLines.joined())],
                     "An inner environment must not end the surrounding display equation")
        let determinant = #"\begin{vmatrix}a&b\\c&d\end{vmatrix}"#
        precondition(ReplyFormatting.blocks(determinant) == [.equation(determinant)])
        let unmatchedBlock = #"\begin{matrix}x"# + "\n\n## 保留后续标题"
        precondition(ReplyFormatting.blocks(unmatchedBlock) == [.paragraph(#"\begin{matrix}x"#), .heading(2, "保留后续标题")])
        let mathJaxSpans = ReplyFormatting.inlineMathRanges(#"$x$，\(y\)，$$z$$，\[w\]，`$code$`"#)
        precondition(mathJaxSpans.map(\.formula) == ["x", "y", "z", "w"])
        let mathFence = "```math\n" + #"\frac{1}{2}"# + "\n```"
        precondition(ReplyFormatting.blocks(mathFence) == [.equation(#"\frac{1}{2}"#)])
        let latexFence = "```LaTeX\n" + #"\sqrt{2}"# + "\n```"
        precondition(ReplyFormatting.blocks(latexFence) == [.equation(#"\sqrt{2}"#)])
        precondition(ReplyFormatting.blocks("```swift\nlet x = 1\n```") == [.code(language: "swift", text: "let x = 1")])
        precondition(Formula.parse(#"$$\frac{1}{2}$$"#)?.inlineText == "1⁄2")
        precondition(Formula.parse(#"\left(\frac{a}{b}\right)"#)?.inlineText == "(a⁄b)")
        precondition(Formula.parse(#"\left. x^2\right|_0^1"#)?.inlineText == "x²|₀¹")
        precondition(Formula.parse(#"\left\langle\left[x\right]\right\rangle"#)?.inlineText == "⟨[x]⟩")
        precondition(Formula.parse(#"\left( x"#) == nil && Formula.parse(#"\right)"#) == nil)
        precondition(Formula.parse(#"\left\lVert v\right\rVert"#) != nil)
        precondition(Formula.parse(#"\overset{!}{=}\underset{x\to0}{\lim}"#) != nil)
        precondition(Formula.parse(#"\sum_{\substack{i=1\\i\ne j}}^n i"#) != nil)
        precondition(Formula.parse(#"\begin{array}{cc}a&b\\c&d\end{array}"#)?.inlineText == "a, b; c, d")
        precondition(Formula.parse(#"\begin{array}{bad}x\end{array}"#) == nil)
        precondition(Formula.parse(#"\begin{equation}E=mc^2\end{equation}"#) != nil)
        precondition(Formula.parse(#"\sum\limits"#) != nil && Formula.parse(#"\sum\limitsa"#) == nil)
        precondition(Formula.parse(#"x % comment"# + "\n" + #"+ y"#)?.inlineText == "x + y")
        precondition(Formula.parse(#"50\%"#)?.inlineText == "50%")
        let commentedBlock = [#"\["#, "% formula comment", #"x % ignored \]"#, "+y", #"\]"#].joined(separator: "\n")
        let uncommented = ReplyFormatting.blocks(commentedBlock)
        precondition(uncommented == [.equation("x\n+y")], "Comments cannot close a display equation or consume later rows")
        precondition(Formula.parse(String(repeating: "x", count: 4_001)) == nil)
        precondition(Formula.parse("$ $") == nil && Formula.parse("% comment") == nil)
        precondition(Formula.parse(#"\newcommand{\foo}{x}\foo"#) == nil, "Unsupported macros preserve the source")
        let collectedMath = ReplyFormatting.mathSources(in: [
            .paragraph(#"行内 $x$ 和 `\(ignore\)`"#), .equation("y"),
            .heading(2, #"重复 $x$"#), .table(headers: ["量", "值"], rows: [["例", #"\(z\)"#]]),
            .code(language: "tex", text: "ignore")
        ])
        precondition(collectedMath == ["x", "y", "z"], "Formula lists preserve order, deduplicate and skip code")
        try checkMedia(in: folder)
        print("PASS: legacy data, chat archive, draft withdrawal, history search, branches, question editing, offline review, API and formatting checks")
    }

    private static func checkReplyPreferences(in folder: URL) throws {
        var chat = Conversation(provider: .chatgpt)
        chat.messages = [ChatMessage(role: .user, text: "讲解牛顿第二定律"),
                         ChatMessage(role: .assistant, text: #"加速度满足 \(a = \frac{F}{m}\)。"#)]
        chat.messages[1].bookmarkedAt = Date(timeIntervalSince1970: 500)
        let original = chat
        precondition(chat.replyPreferences.isDefault && chat.replyPreferences.systemInstruction == nil)
        let legacyData = try JSONEncoder().encode(chat)
        let legacyJSON = try JSONSerialization.jsonObject(with: legacyData) as! [String: Any]
        precondition(legacyJSON["preferences"] == nil)
        let legacy = try JSONDecoder().decode(Conversation.self, from: legacyData)
        precondition(legacy == original && legacy.replyPreferences.isDefault,
                     "0.9 conversations decode without reply preferences")
        let preferences = ReplyPreferences(style: .concise, instruction: "  默认使用中文，公式注明单位。\n")
        chat.replyPreferences = preferences
        precondition(chat.replyPreferences == preferences.normalized)
        precondition(chat.id == original.id && chat.messages == original.messages &&
                     chat.updatedAt == original.updatedAt, "Preferences preserve message data, bookmarks and dates")
        let repository = ChatRepository(fileURL: folder.appendingPathComponent("preferences/chats.json"))
        try repository.save([chat, Conversation(provider: .doubao)])
        let restored = try repository.load()
        precondition(restored[0] == chat && restored[1].replyPreferences.isDefault,
                     "Reply preferences persist independently for each conversation")
        precondition(preferences.systemInstruction ==
                     ReplyStyle.concise.instruction! + "\n\n" + preferences.normalized.instruction)

        for provider in ModelProvider.allCases {
            var settings = provider.defaults
            if settings.model.isEmpty { settings.model = "fixture-model" }
            let request = try APIClient().request(settings: settings, key: "fixture-key", messages: chat.messages,
                                                 provider: provider, instruction: preferences.systemInstruction)
            let payload = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            let messages = payload["messages"] as! [[String: Any]]
            precondition(messages.count == chat.messages.count + 1 &&
                         messages[0]["role"] as? String == "system" &&
                         messages[0]["content"] as? String == preferences.systemInstruction,
                         "All provider groups receive preferences as a system message")
            precondition(messages[1]["content"] as? String == chat.messages[0].text &&
                         messages[2]["content"] as? String == chat.messages[1].text)
            precondition(messages.allSatisfy { $0["bookmarkedAt"] == nil })
            let emptyInstructions: [String?] = [nil, "", " \n "]
            for instruction in emptyInstructions {
                let plain = try APIClient().request(settings: settings, key: "fixture-key", messages: chat.messages,
                                                   provider: provider, instruction: instruction)
                let plainJSON = try JSONSerialization.jsonObject(with: plain.httpBody!) as! [String: Any]
                let plainMessages = plainJSON["messages"] as! [[String: Any]]
                precondition(plainMessages.count == chat.messages.count &&
                             plainMessages[0]["role"] as? String == "user",
                             "Default and blank preferences preserve the existing message sequence")
            }
        }
        var searchedReply = ChatMessage(role: .assistant, text: "检索结果")
        searchedReply.reasoningContent = "stored reasoning"
        searchedReply.serverToolCalls = [.object(["signature": .string("fixture-signature")])]
        var searchSettings = ModelProvider.deepseek.defaults
        searchSettings.deepSeek = DeepSeekSettings(thinking: true, webSearch: true, effort: .max)
        let searchRequest = try APIClient().request(settings: searchSettings, key: "fixture-key",
            messages: [chat.messages[0], searchedReply], provider: .deepseek,
            instruction: preferences.systemInstruction)
        let searchJSON = try JSONSerialization.jsonObject(with: searchRequest.httpBody!) as! [String: Any]
        let searchMessages = searchJSON["messages"] as! [[String: Any]]
        precondition(searchMessages[0]["reasoning_content"] == nil && searchMessages[0]["server_tool_calls"] == nil)
        precondition(searchMessages[2]["reasoning_content"] as? String == "stored reasoning" &&
                     searchMessages[2]["server_tool_calls"] != nil &&
                     searchJSON["reasoning_effort"] as? String == "max",
                     "System instructions preserve DeepSeek reasoning and continuation metadata")
        chat.replyPreferences = ReplyPreferences(instruction: " \n ")
        precondition(chat.replyPreferences.isDefault && chat.replyPreferences.systemInstruction == nil)
        let resetJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(chat)) as! [String: Any]
        precondition(resetJSON["preferences"] == nil, "Resetting preferences restores legacy-compatible storage")
        for style in ReplyStyle.allCases {
            precondition(!style.title.isEmpty && !style.summary.isEmpty)
            precondition((style.instruction == nil) == (style == .automatic))
        }

        let fence = "\u{0060}\u{0060}\u{0060}"
        let source = ["# 概览", "", "正文", "", "## 步骤", "", fence + "swift",
                      "# 代码中的伪标题", fence, "", "### 公式", "", "$$x^2$$", "", "## 步骤"].joined(separator: "\n")
        let blocks = ReplyFormatting.blocks(source)
        let sections = ReplyFormatting.sections(in: blocks)
        precondition(sections == [
            ReplySection(id: 0, level: 1, title: "概览"),
            ReplySection(id: 2, level: 2, title: "步骤"),
            ReplySection(id: 4, level: 3, title: "公式"),
            ReplySection(id: 6, level: 2, title: "步骤")
        ], "Outline anchors use actual block indices and ignore fenced code headings")
        precondition(Set(sections.map(\.id)).count == sections.count,
                     "Duplicate heading titles retain distinct jump targets")
        precondition(ReplyFormatting.sections(in: [.paragraph("正文"), .code(language: "", text: "# 标题")]).isEmpty)
    }

    private static func checkBookmarks(in folder: URL) throws {
        var chat = Conversation(provider: .chatgpt)
        chat.customTitle = "科学复习"
        chat.messages = [
            ChatMessage(role: .user, text: "解释能量守恒"),
            ChatMessage(role: .assistant, text: "总能量保持不变。"),
            ChatMessage(role: .user, text: "举一个例子"),
            ChatMessage(role: .assistant, text: #"忽略摩擦时 \(mgh = \frac{1}{2}mv^2\)。"#)
        ]
        let original = chat
        let legacyData = try JSONEncoder().encode(chat)
        let legacyJSON = try JSONSerialization.jsonObject(with: legacyData) as! [String: Any]
        let legacyMessages = legacyJSON["messages"] as! [[String: Any]]
        precondition(legacyMessages.allSatisfy { $0["bookmarkedAt"] == nil })
        let legacy = try JSONDecoder().decode(Conversation.self, from: legacyData)
        precondition(legacy == original && legacy.bookmarkedReplies.isEmpty,
                     "Existing messages decode without local bookmark metadata")

        chat.messages[1].bookmarkedAt = Date(timeIntervalSince1970: 100)
        chat.messages[3].bookmarkedAt = Date(timeIntervalSince1970: 200)
        let repository = ChatRepository(fileURL: folder.appendingPathComponent("bookmarks/chats.json"))
        try repository.save([chat])
        let restored = try repository.load()
        precondition(restored == [chat] && restored[0].updatedAt == original.updatedAt)
        precondition(restored[0].messages.map(\.id) == original.messages.map(\.id),
                     "Bookmarking preserves message IDs and conversation dates")
        let replies = restored[0].bookmarkedReplies
        precondition(replies.count == 2 && replies[0].question == "解释能量守恒" &&
                     replies[1].question == "举一个例子", "Each saved answer retains its own preceding question")
        precondition(replies[0].conversationID == chat.id && replies[0].provider == .chatgpt)
        precondition(replies[0].matches("CHATGPT 科学 守恒") && replies[1].matches("例子 mgh"))
        precondition(replies[1].matches(" \n ") && !replies[1].matches("不存在的关键词"))
        let request = try APIClient().request(settings: ModelProvider.chatgpt.defaults, key: "fixture-key",
                                             messages: chat.messages, provider: .chatgpt)
        let requestJSON = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        let payloadMessages = requestJSON["messages"] as! [[String: Any]]
        precondition(payloadMessages.allSatisfy { $0["bookmarkedAt"] == nil },
                     "Bookmark metadata stays in local storage")
        chat.messages[1].bookmarkedAt = nil
        precondition(chat.bookmarkedReplies.map(\.id) == [chat.messages[3].id])
        chat.messages[0].bookmarkedAt = Date()
        precondition(chat.bookmarkedReplies.count == 1, "Only assistant replies appear in the library")
        try repository.save([])
        let afterDelete = try repository.load()
        precondition(afterDelete.flatMap(\.bookmarkedReplies).isEmpty,
                     "Deleting a conversation removes its bookmark references")

        let starting = ChatPrompt.available(hasReply: false)
        let followups = ChatPrompt.available(hasReply: true)
        precondition(starting.count == 4 && starting.allSatisfy { !$0.isFollowUp })
        precondition(followups.count == 8 && followups.first?.isFollowUp == true)
        precondition(Set(followups.map(\.id)).count == followups.count)
        precondition(ChatPrompt.problem.appending(to: "原来的草稿") ==
                     "原来的草稿\n\n" + ChatPrompt.problem.prompt,
                     "Choosing a template appends to the existing draft")
        precondition(ChatPrompt.concept.appending(to: " \n ") == ChatPrompt.concept.prompt)
        precondition(ChatPrompt.allCases.allSatisfy { !$0.title.isEmpty && !$0.prompt.isEmpty })
    }

    private static func checkPromptLibrary(in folder: URL) throws {
        let repository = PromptRepository(fileURL: folder.appendingPathComponent("library/prompts.json"))
        let empty = try repository.load()
        precondition(empty.isEmpty)
        let created = Date(timeIntervalSince1970: 100)
        let modified = Date(timeIntervalSince1970: 200)
        let phrase = try SavedPrompt(title: " 英语复习 ", text: "\n Explain this passage.\n标注生词。  ", at: created)
        precondition(phrase.title == "英语复习" && phrase.text == "Explain this passage.\n标注生词。")
        precondition(phrase.matches("英语 EXPLAIN") && !phrase.matches("英语 数学"))
        precondition(ChatPrompt.translation.matches("英语 词汇"))
        let draft = " 原来的问题\n"
        precondition(ChatPrompt.appending(phrase.text, to: draft) == draft + "\n\n" + phrase.text)
        precondition(ChatPrompt.appending(phrase.text, to: " \n ") == phrase.text)
        precondition(ChatPrompt.appending(" \n ", to: draft) == draft)
        do {
            _ = try phrase.edited(title: "英语复习", text: "\n ")
            preconditionFailure("Reject an empty edit before saving")
        } catch LibraryError.emptyPrompt { }

        let edited = try phrase.edited(title: "课文精读", text: "逐句解释", at: modified)
        let other = try SavedPrompt(title: "公式梳理", text: "列出公式和条件。")
        precondition(edited.id == phrase.id && edited.createdAt == created && edited.updatedAt == modified)
        try repository.save([other, edited])
        let restored = try repository.load()
        precondition(restored == [other, edited])
        try repository.save(restored.filter { $0.id != edited.id })
        let afterDelete = try repository.load()
        precondition(afterDelete == [other])
        let invalidArchive = try JSONEncoder().encode([edited, edited])
        try invalidArchive.write(to: repository.fileURL)
        do {
            _ = try repository.load()
            preconditionFailure("Duplicate prompt IDs must report an invalid archive")
        } catch LibraryError.invalidArchive { }
        let original = try Data(contentsOf: repository.fileURL)
        precondition(original == invalidArchive)
    }

    private static func checkReviewSession(in folder: URL) throws {
        let first = UUID(), second = UUID(), third = UUID(), newlyBookmarked = UUID()
        let repository = ReviewRepository(fileURL: folder.appendingPathComponent("library/review.json"))
        let empty = try repository.load()
        precondition(empty == nil)
        var session = ReviewSession(messageIDs: [first, first, second, third])
        precondition(session.pending == [first, second, third] && session.total == 3)
        precondition(session.grade(first, remembered: false))
        precondition(session.pending == [second, third, first] && session.completed.isEmpty)
        precondition(!session.grade(first, remembered: true), "A stale tap must not grade another card")
        precondition(session.grade(second, remembered: true))
        try repository.save(session)
        guard var restored = try repository.load() else { preconditionFailure("Review progress must persist") }
        precondition(restored == session && restored.completed == [second] && restored.currentMessageID == third)
        restored.reconcile(with: [first, newlyBookmarked])
        precondition(restored.pending == [first] && restored.completed.isEmpty && restored.total == 1,
                     "Removed bookmarks are skipped and newly added bookmarks start with the next round")
        precondition(restored.grade(first, remembered: false) && restored.currentMessageID == first)
        precondition(restored.grade(first, remembered: true) && restored.isFinished)
        try repository.save(restored)
        let finished = try repository.load()
        precondition(finished == restored)

        let restarted = ReviewSession(messageIDs: [first, newlyBookmarked])
        precondition(restarted.id != session.id && restarted.completed.isEmpty && restarted.total == 2)
        try repository.save(restarted)
        let afterRestart = try repository.load()
        precondition(afterRestart == restarted)
        let invalid = Data(#"{"pending":[],"completed":[]}"#.utf8)
        try invalid.write(to: repository.fileURL)
        do {
            _ = try repository.load()
            preconditionFailure("A malformed review session must report a decoding error")
        } catch is DecodingError { }
        let original = try Data(contentsOf: repository.fileURL)
        precondition(original == invalid)
    }

    private static func checkHistorySearchAndBranch(in folder: URL) throws {
        var source = Conversation(provider: .deepseek)
        source.customTitle = "物理笔记"
        source.isPinned = true
        source.replyPreferences = ReplyPreferences(style: .detailed, instruction: "标明单位")
        source.messages = [
            ChatMessage(role: .user, text: "解释动能"),
            ChatMessage(role: .assistant, text: String(repeating: "🌕", count: 180) + "\n动能等于 ½mv²。\n请检查单位。"),
            ChatMessage(role: .user, text: "接着解释势能"),
            ChatMessage(role: .assistant, text: "势能随位置变化。")
        ]
        source.messages[1].bookmarkedAt = Date(timeIntervalSince1970: 100)
        source.messages[1].reasoningContent = "fixture reasoning"
        source.messages[1].serverToolCalls = [.object(["signature": .string("fixture")])]
        source.updatedAt = Date(timeIntervalSince1970: 150)
        var other = Conversation(provider: .chatgpt)
        other.customTitle = "动能复习"
        other.messages = [
            ChatMessage(role: .user, text: "动能的定义"),
            ChatMessage(role: .assistant, text: "动能取决于物体的质量和速度。")
        ]
        other.updatedAt = Date(timeIntervalSince1970: 200)

        let chats = [source, other]
        let keyword = HistorySearchResult.find(in: chats, query: "DEEPSEEK ½mv²", bookmarksOnly: false, limit: 10)
        precondition(keyword.count == 1 && keyword[0].provider == .deepseek)
        precondition(keyword[0].id.messageID == source.messages[1].id && keyword[0].role == .assistant)
        precondition(keyword[0].snippet.hasPrefix("…") && keyword[0].snippet.contains("½mv²"),
                     "Show the matching passage when the term appears late in a message")
        let titleAndMessage = HistorySearchResult.find(in: chats, query: "动能", bookmarksOnly: false, limit: 2)
        precondition(titleAndMessage.map(\.id.conversationID) == [other.id, other.id] &&
                     titleAndMessage[0].id.messageID == nil && titleAndMessage[1].id.messageID == other.messages[1].id)
        let saved = HistorySearchResult.find(in: chats, query: "解释 ½mv²", bookmarksOnly: true, limit: 10)
        precondition(saved.count == 1 && saved[0].id == keyword[0].id && saved[0].isBookmarked)
        precondition(HistorySearchResult.find(in: chats, query: "势能", bookmarksOnly: true, limit: 10).isEmpty)
        precondition(HistorySearchResult.find(in: chats, query: " \n ", bookmarksOnly: false, limit: 10).isEmpty)

        precondition(source.branch(through: source.messages[0].id) == nil && source.branch(through: UUID()) == nil)
        guard var branch = source.branch(through: source.messages[1].id) else {
            preconditionFailure("A completed reply must create a branch")
        }
        precondition(branch.id != source.id && branch.provider == source.provider && !branch.isPinned)
        precondition(branch.replyPreferences == source.replyPreferences)
        precondition(branch.messages.map(\.text) == source.messages.prefix(2).map(\.text))
        precondition(Set(branch.messages.map(\.id)).isDisjoint(with: source.messages.map(\.id)))
        precondition(branch.bookmarkedReplies.isEmpty && source.bookmarkedReplies.count == 1)
        precondition(branch.messages[1].serverToolCalls == source.messages[1].serverToolCalls &&
                     branch.messages[1].reasoningContent == source.messages[1].reasoningContent)
        branch.sendDemoMessage("另一种推导")
        precondition(branch.messages.map(\.text) != source.messages.map(\.text))
        let repo = ChatRepository(fileURL: folder.appendingPathComponent("branch/conversations.json"))
        try repo.save([source, branch])
        let reloaded = try repo.load()
        precondition(reloaded == [source, branch], "Source and branch persist as independent conversations")
    }

    private static func checkPendingQuestionAndOutline(in folder: URL) throws {
        var conversation = Conversation(provider: .chatgpt)
        conversation.sendDemoMessage("解释折射")
        conversation.messages[1].text = "光速因介质而变。"
        conversation.messages[1].bookmarkedAt = Date(timeIntervalSince1970: 100)
        conversation.messages.append(ChatMessage(role: .assistant, text: "补充：比较两侧介质的折射率。"))
        conversation.messages.append(ChatMessage(role: .user, text: "推到公式"))
        let original = conversation
        guard let pending = original.pendingQuestion else {
            preconditionFailure("The last unanswered question must be editable")
        }
        precondition(!conversation.editPendingQuestion(" \n ", expectedID: pending.id))
        precondition(!conversation.editPendingQuestion("别的问题", expectedID: original.messages[0].id))
        precondition(conversation == original, "Blank or stale edits must preserve history")

        let editTime = original.updatedAt.addingTimeInterval(60)
        let updated = conversation.editPendingQuestion(" 推导公式\n ", expectedID: pending.id, at: editTime)
        precondition(updated && conversation.pendingQuestion?.text == "推导公式")
        precondition(conversation.pendingQuestion?.id == pending.id && conversation.updatedAt == editTime)
        precondition(conversation.messages.dropLast().elementsEqual(original.messages.dropLast()))
        let saved = conversation
        let unchanged = conversation.editPendingQuestion("推导公式", expectedID: pending.id)
        precondition(unchanged && conversation == saved, "An unchanged save keeps the timestamp")

        let repo = ChatRepository(fileURL: folder.appendingPathComponent("edited/conversations.json"))
        try repo.save([conversation])
        guard var restored = try repo.load().first else { preconditionFailure("Edited question must persist") }
        precondition(restored == saved)
        let request = try APIClient().request(settings: restored.provider.defaults, key: "fixture-key",
                                             messages: restored.messages, provider: restored.provider)
        let payload = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        let messages = payload["messages"] as! [[String: Any]]
        precondition(messages.count == original.messages.count && messages.last?["content"] as? String == "推导公式",
                     "Retry context has the revised question exactly once")
        let turns = ConversationTurn.outline(for: restored.messages)
        precondition(turns.map(\.number) == [1, 2] && turns.map(\.id) == [original.messages[0].id, pending.id])
        precondition(turns[0].replies.count == 2 && turns[0].isBookmarked && turns[1].replies.isEmpty)
        precondition(turns[0].matches(["解释", "折射率"]) && !turns[1].matches(["折射率"]))
        precondition(turns[1].matches(["推导"]) && ConversationTurn.outline(for: []).isEmpty)
        restored.messages.append(ChatMessage(role: .assistant, text: "公式推导"))
        let completed = restored
        precondition(!restored.editPendingQuestion("替换已回答的问题", expectedID: pending.id))
        precondition(restored == completed, "A completed turn cannot be edited as pending")
    }

    private static func checkArchivedConversations(in folder: URL) throws {
        var conversation = Conversation(provider: .deepseek)
        conversation.customTitle = "物理课"
        conversation.sendDemoMessage("动能如何计算")
        conversation.messages[1].bookmarkedAt = Date(timeIntervalSince1970: 100)
        conversation.isPinned = true
        conversation.replyPreferences = ReplyPreferences(style: .detailed, instruction: "保留单位")

        let data = try JSONEncoder().encode(conversation)
        let legacyFields = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition(legacyFields["archivedAt"] == nil)
        let legacy = try JSONDecoder().decode(Conversation.self, from: data)
        precondition(!legacy.isArchived && legacy == conversation, "Old chats default to the main list")

        conversation.archivedAt = Date(timeIntervalSince1970: 200)
        let repository = ChatRepository(fileURL: folder.appendingPathComponent("archived/chats.json"))
        try repository.save([conversation])
        guard var restored = try repository.load().first else { preconditionFailure("Archived history must persist") }
        precondition(restored == conversation && restored.isArchived && restored.updatedAt == legacy.updatedAt)
        precondition(restored.bookmarkedReplies.map(\.id) == legacy.bookmarkedReplies.map(\.id))
        let found = HistorySearchResult.find(in: [restored], query: "动能", bookmarksOnly: true, limit: 10)
        precondition(found.count == 1 && found[0].isArchived && found[0].id.conversationID == legacy.id)
        let branch = restored.branch(through: restored.messages[1].id)
        precondition(branch?.isArchived == false, "A branch starts in the main list")
        restored.archivedAt = nil
        try repository.save([restored])
        let unarchived = try repository.load()
        precondition(unarchived == [legacy], "Restoring a chat recovers its original title, position and identity")
    }

    private static func checkConversationWork() {
        var generating = Conversation(provider: .deepseek)
        var pending = Conversation(provider: .doubao)
        generating.messages = [ChatMessage(role: .user, text: "解释折射")]
        pending.messages = [ChatMessage(role: .user, text: "解释光速")]
        let draftOnly = Conversation(provider: .chatgpt)
        let blank = Conversation()
        var archived = Conversation()
        archived.archivedAt = Date()
        archived.messages = [ChatMessage(role: .user, text: "旧问题")]

        let chats = [draftOnly, pending, archived, generating, blank]
        let drafts = [draftOnly.id: " \n推导公式 ", pending.id: "后续问题", archived.id: "旧草稿", blank.id: " \n ",
                      UUID(): "已删除对话的草稿"]
        let items = ConversationWorkItem.collect(from: chats, drafts: drafts, generatingIDs: [generating.id])
        precondition(items.map(\.id) == [generating.id, pending.id, draftOnly.id])
        precondition(items.map(\.status) == [.generating, .pendingReply, .draft])
        precondition(items.map(\.preview) == ["解释折射", "解释光速", "推导公式"])
        precondition(items[1].draft == "后续问题", "A pending reply and draft share one entry")

        generating.messages.append(ChatMessage(role: .assistant, text: "回复已完成"))
        pending.messages.append(ChatMessage(role: .assistant, text: "回复已完成"))
        let finished = ConversationWorkItem.collect(from: [pending, generating], drafts: drafts, generatingIDs: [])
        precondition(finished.count == 1 && finished[0].id == pending.id && finished[0].status == .draft)
        precondition(ConversationWorkItem.collect(from: [draftOnly], drafts: [:], generatingIDs: []).isEmpty)
    }

    private static func checkDraftWithdrawal(in folder: URL) throws {
        var conversation = Conversation(provider: .doubao)
        conversation.sendDemoMessage("解释日食")
        conversation.messages[1].bookmarkedAt = Date(timeIntervalSince1970: 100)
        let completed = conversation.messages
        let pending = ChatMessage(role: .user, text: "再解释月食")
        conversation.messages.append(pending)
        precondition(conversation.restoredDraft(from: "后续问题") == "后续问题")
        precondition(!conversation.withdrawPendingQuestion(expectedID: completed[0].id, existingDraft: "后续问题"))
        precondition(conversation.pendingQuestion == pending)
        var duplicate = conversation
        precondition(duplicate.withdrawPendingQuestion(expectedID: pending.id, existingDraft: pending.text))
        precondition(duplicate.restoredDraft(from: nil) == pending.text)

        precondition(conversation.withdrawPendingQuestion(expectedID: pending.id, existingDraft: "后续问题"))
        precondition(conversation.pendingQuestion == nil && conversation.messages == completed)
        let repo = ChatRepository(fileURL: folder.appendingPathComponent("withdrawal/chats.json"))
        try repo.save([conversation])
        guard var restored = try repo.load().first else { preconditionFailure("Withdrawn draft must persist") }
        let combined = "再解释月食\n\n后续问题"
        precondition(restored.restoredDraft(from: nil) == combined)
        precondition(restored.restoredDraft(from: "后续问题") == combined,
                     "A pre-withdrawal draft still in defaults cannot replace the committed recovery")
        let edits = ["id": pending.id.uuidString, "text": "月食的形成条件"]
        let cleared = ["id": pending.id.uuidString, "text": ""]
        precondition(restored.restoredDraft(from: edits) == "月食的形成条件")
        precondition(restored.restoredDraft(from: cleared).isEmpty, "Clearing a recovered draft survives reopening")
        var demo = restored
        demo.appendQuestion("看看排版", consumingDraft: false)
        precondition(demo.restoredDraft(from: edits) == "月食的形成条件")
        restored.appendQuestion(restored.restoredDraft(from: edits), consumingDraft: true)
        try repo.save([restored])
        guard let sent = try repo.load().first else { preconditionFailure("Resubmitted question must persist") }
        precondition(sent.pendingQuestion?.text == "月食的形成条件")
        precondition(sent.restoredDraft(from: edits).isEmpty && sent.restoredDraft(from: "后续问题").isEmpty,
                     "Once sent, a recovered draft must stay cleared even if cleanup was interrupted")
        precondition(Array(sent.messages.dropLast()) == completed && sent.id == conversation.id)
    }

    private static func checkProblemSearch() throws {
        let client = ProblemSearchClient()
        var settings = ModelProvider.deepseek.defaults
        precondition(!ProblemSearchClient.isConfigured(settings, hasKey: true))
        settings.demoMode = false
        precondition(ProblemSearchClient.isConfigured(settings, hasKey: true))
        precondition(!ProblemSearchClient.isConfigured(settings, hasKey: false))
        settings.baseURL = "https://gateway.example/v1"
        precondition(!ProblemSearchClient.isConfigured(settings, hasKey: true))
        settings.baseURL = "https://api.deepseek.com:8443"
        precondition(!ProblemSearchClient.isConfigured(settings, hasKey: true))

        let long = String(repeating: "求方程的解🙂", count: 40)
        let request = try client.request(question: long, key: " fixture-key ")
        precondition(request.url?.absoluteString == "https://api.deepseek.com/v1/tools/search")
        precondition(request.httpMethod == "POST")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-key")
        let payload = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        let query = payload["query"] as! String
        let siteFilter = "site:zybang.com OR site:zuoyebang.com"
        precondition(query.hasSuffix(siteFilter) && query.unicodeScalars.count == 128)
        precondition((payload["ori_question"] as? String)?.unicodeScalars.count == 128)
        precondition(payload["need_content"] as? Bool == false && payload["count"] as? Int == 12)
        precondition(ProblemSearchClient.shortensQuery(long))

        let expression = "x+2=5 & x>0"
        guard let browserURL = ProblemSearchClient.browserURL(for: expression),
              let components = URLComponents(url: browserURL, resolvingAgainstBaseURL: false) else {
            preconditionFailure("An entered question must produce a browser search URL")
        }
        precondition(components.host == "www.bing.com")
        precondition(components.queryItems?.first?.value == "\(expression) \(siteFilter)")
        precondition(browserURL.absoluteString.contains("%2B") && !browserURL.absoluteString.contains("fixture-key"))
        precondition(ProblemSearchClient.browserURL(for: " \n ") == nil)

        let raw = Data(#"""
        {"results":[
          {"url":"http://www.zybang.com/question/one.html#answer","title":"  一元一次方程  ","snippet":"移项可得 x = 3。"},
          {"url":"https://www.zybang.com/question/one.html","title":"Duplicate"},
          {"url":"https://www.zuoyebang.com/question/two.html","title":null,"snippet":null},
          {"url":"https://zybang.com.evil.example/fake","title":"Invalid"},
          {"url":"https://notzybang.com/fake","title":"Invalid"},
          {"url":"https://www.zybang.com@other.example/fake","title":"Invalid"},
          {"url":"https://other.example@www.zybang.com/fake","title":"Invalid"},
          {"url":"https://www.zybang.com:8443/fake","title":"Invalid"},
          {"url":"javascript:alert(1)","title":"Invalid"}
        ]}
        """#.utf8)
        let results = try client.decode(raw)
        precondition(results.map { $0.url.absoluteString } == [
            "https://www.zybang.com/question/one.html", "https://www.zuoyebang.com/question/two.html"
        ])
        precondition(results[0].title == "一元一次方程" && results[0].snippet == "移项可得 x = 3。")
        let empty = try client.decode(Data(#"{"results":[]}"#.utf8))
        precondition(empty.isEmpty)
        do {
            _ = try client.decode(Data("invalid response".utf8))
            preconditionFailure("Malformed search response must report an error")
        } catch ProblemSearchError.responseFormat { }
    }

    private static func checkDocuments(in folder: URL) throws {
        let wordText = String(repeating: "月球与地球 ", count: 40)
        let word = try makeOfficeFixture(in: folder, format: .docx, entries: [
            "word/document.xml": """
            <w:document xmlns:w="urn:word"><w:body><w:p><w:r><w:t>\(wordText)</w:t></w:r><w:br/><w:r><w:t>月食 &amp; 日食</w:t></w:r></w:p></w:body></w:document>
            """
        ])
        let imported = try DocumentImporter.prepare(word)
        precondition(imported.sections.count == 1 && imported.sections[0].text.contains("月食 & 日食"))
        precondition(!imported.truncated && imported.sections[0].text.contains(wordText))
        let data = try imported.checkedData()
        let library = ReadingDocumentRepository(directory: folder.appendingPathComponent("watch-documents"))
        do {
            try library.save(data, expectedID: UUID())
            preconditionFailure("The file and transfer metadata must agree")
        } catch DocumentReadError.invalid { }
        try library.save(data, expectedID: imported.id)
        try library.save(data, expectedID: imported.id)
        let entries = try library.list()
        precondition(entries.map(\.id) == [imported.id])
        let restored = try library.load(imported.id)
        precondition(restored.sections == imported.sections)
        try library.delete(imported.id)
        let remaining = try library.list()
        precondition(remaining.isEmpty)

        let rels = "urn:test/relationships"
        let excel = try makeOfficeFixture(in: folder, format: .xlsx, entries: [
            "xl/workbook.xml": """
            <workbook xmlns:r="urn:r"><sheets><sheet name="物理" sheetId="1" r:id="rId7"/></sheets></workbook>
            """,
            "xl/_rels/workbook.xml.rels": """
            <Relationships>
            <Relationship Id="rId7" Target="worksheets/sheet3.xml" Type="\(rels)/worksheet"/>
            <Relationship Id="rId4" Target="/xl/sharedStrings.xml" Type="\(rels)/sharedStrings"/>
            </Relationships>
            """,
            "xl/sharedStrings.xml": "<sst><si><r><t>速度</t></r><r><t>单位</t></r></si></sst>",
            "xl/worksheets/sheet3.xml": """
            <worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1"><f>10+2</f><v>12</v></c>
            <c r="C1" t="inlineStr"><is><t>m/s</t></is></c></row></sheetData></worksheet>
            """
        ])
        let table = try DocumentImporter.prepare(excel)
        precondition(table.sections.first?.title == "物理")
        precondition(table.sections.first?.text == "A1  速度单位\n\nB1  12\n\nC1  m/s")

        let slides = try makeOfficeFixture(in: folder, format: .pptx, entries: [
            "ppt/presentation.xml": """
            <p:presentation xmlns:p="urn:p" xmlns:r="urn:r"><p:sldIdLst><p:sldId id="256" r:id="r2"/><p:sldId id="257" r:id="r1"/></p:sldIdLst></p:presentation>
            """,
            "ppt/_rels/presentation.xml.rels": """
            <Relationships><Relationship Id="r1" Target="slides/slide1.xml" Type="\(rels)/slide"/>
            <Relationship Id="r2" Target="slides/slide2.xml" Type="\(rels)/slide"/></Relationships>
            """,
            "ppt/slides/slide1.xml": "<slide xmlns:a=\"urn:a\"><a:p><a:r><a:t>第二页</a:t></a:r></a:p></slide>",
            "ppt/slides/slide2.xml": "<slide xmlns:a=\"urn:a\"><a:p><a:r><a:t>第一页</a:t></a:r></a:p></slide>"
        ])
        let deck = try DocumentImporter.prepare(slides)
        precondition(deck.sections.map(\.text) == ["第一页", "第二页"], "Follow the presentation relationship order")
        let invalid = Data("not a ZIP archive".utf8)
        do {
            _ = try OfficePackage(data: invalid)
            preconditionFailure("Invalid Office document must be rejected")
        } catch DocumentReadError.invalid { }
        precondition(DocumentFormat.pdf.supportsWatch && !DocumentFormat.ppt.supportsWatch)
    }

    private static func makeOfficeFixture(in folder: URL, format: DocumentFormat,
                                          entries: [String: String]) throws -> LocalDocument {
        let parts = folder.appendingPathComponent(format.rawValue, isDirectory: true)
        let file = folder.appendingPathComponent("fixture.\(format.rawValue)")
        for (path, text) in entries {
            let url = parts.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        let process = Process()
        process.currentDirectoryURL = parts
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = ["-q", "-r", file.path, "."]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw DocumentReadError.invalid }
        return LocalDocument(url: file, format: format, title: "文档夹具")
    }

    private static func checkMedia(in folder: URL) throws {
        let service = APISettings(baseURL: "https://example.com/proxy/v1/chat/completions/", model: "unused")
        let base = try service.resourceEndpoint()
        precondition(base.absoluteString == "https://example.com/proxy/v1/")
        let imagesURL = try service.resourceEndpoint(["images", "generations"])
        precondition(imagesURL.absoluteString == "https://example.com/proxy/v1/images/generations")
        let official = try MediaConnection(settings: ModelProvider.chatgpt.defaults, key: "fixture-key")
        precondition(official.usesOfficialService)
        let connection = try MediaConnection(settings: service, key: " fixture-key ")
        let client = MediaClient(connection: connection)
        var options = MediaOptions()
        options.videoModel = "fixture-video-model"
        let image = MediaRecord(kind: .image, prompt: "  月亮上的花园  ", options: options, source: connection.source)
        let request = try client.imageRequest(image)
        precondition(request.url == imagesURL && request.httpMethod == "POST")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-key")
        let payload = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        precondition(payload["prompt"] as? String == "月亮上的花园")
        precondition(payload["model"] as? String == "chatgpt-image-latest")
        precondition(payload["n"] as? Int == 1 && payload["output_format"] as? String == "jpeg")
        precondition(payload["response_format"] == nil && payload["stream"] == nil,
                     "GPT Image returns base64 without legacy response_format")
        let video = MediaRecord(kind: .video, prompt: "镜头缓缓掠过森林\n晨雾散开", options: options, source: connection.source)
        let videoRequest = try client.videoRequest(video)
        precondition(videoRequest.url?.absoluteString == "https://example.com/proxy/v1/videos")
        let contentType = videoRequest.value(forHTTPHeaderField: "Content-Type")!
        let boundary = contentType.components(separatedBy: "boundary=").last!
        let body = String(data: videoRequest.httpBody!, encoding: .utf8)!
        precondition(body.hasSuffix("--\(boundary)--\r\n"))
        precondition(body.contains("name=\"seconds\"\r\n\r\n4\r\n") && body.contains(video.prompt))
        let officialVideo = MediaRecord(kind: .video, prompt: "云海", options: options, source: official.source)
        do {
            _ = try MediaClient(connection: official).videoRequest(officialVideo)
            preconditionFailure("Official retired video service must surface availability")
        } catch MediaError.officialVideoUnavailable { }
        for id in ["../secret", "..", "a/b", "a?x=1", "%2F", ""] {
            do {
                _ = try client.statusRequest(id)
                preconditionFailure("Only single safe job path components are accepted")
            } catch MediaError.invalidJob { }
        }
        let status = try client.statusRequest("video_fixture-123")
        precondition(status.httpMethod == "GET" && status.httpBody == nil)
        precondition(status.url?.absoluteString == "https://example.com/proxy/v1/videos/video_fixture-123")
        let empty = MediaRecord(kind: .image, prompt: " \n ", options: options, source: connection.source)
        do {
            _ = try client.imageRequest(empty)
            preconditionFailure("Empty prompts must fail before submission")
        } catch MediaError.emptyPrompt { }
        do {
            _ = try MediaClient(connection: official).imageRequest(image)
            preconditionFailure("Recovery requires the saved service address")
        } catch MediaError.differentSource { }
        let fixture = Data(#"{"id":"video_fixture-123","status":"completed","progress":100,"error":null}"#.utf8)
        let job = try JSONDecoder().decode(VideoJob.self, from: fixture)
        try job.validate()
        precondition(job.id == "video_fixture-123" && job.progress == 100)
        let invalid = try JSONDecoder().decode(VideoJob.self, from:
            Data(#"{"id":"video_fixture-123","status":"unsupported","progress":null}"#.utf8))
        do { try invalid.validate(); preconditionFailure("Unknown states require an explicit error") }
        catch MediaError.invalidJob { }

        let media = MediaRepository(directory: folder.appendingPathComponent("media"))
        let emptyHistory = try media.load()
        precondition(emptyHistory.isEmpty)
        var pending = video
        pending.jobID = "video_fixture-123"
        pending.phase = .downloading
        try media.save([image, pending])
        let restored = try media.load()
        precondition(restored == [image, pending], "Prompt, task ID and remote completion survive relaunch")
        let encoded = try JSONEncoder().encode(restored)
        precondition(!String(data: encoded, encoding: .utf8)!.contains("fixture-key"), "Never archive credentials")
        try Data("fixture".utf8).write(to: media.assetURL(image))
        try Data("fixture".utf8).write(to: media.responseURL(image.id))
        try media.removeFiles(image)
        precondition(!FileManager.default.fileExists(atPath: media.assetURL(image).path))
        precondition(!FileManager.default.fileExists(atPath: media.responseURL(image.id).path))
        let afterCleanup = try media.load()
        precondition(afterCleanup == restored, "Asset cleanup must not rewrite task history")

        let legacyMedia = try JSONEncoder().encode([image, pending])
        let legacyJSON = try JSONSerialization.jsonObject(with: legacyMedia) as! [[String: Any]]
        precondition(legacyJSON.allSatisfy { $0["favorite"] == nil })
        let legacyRestored = try JSONDecoder().decode([MediaRecord].self, from: legacyMedia)
        precondition(legacyRestored.allSatisfy { !$0.isFavorite }, "0.7 media archives default to unstarred")
        var favorite = image
        favorite.isFavorite = true
        try media.save([favorite, pending])
        let favoritesRestored = try media.load()
        precondition(favoritesRestored[0].isFavorite && favoritesRestored[0].id == image.id)
        precondition(favoritesRestored[0].createdAt == image.createdAt && favoritesRestored[1] == pending,
                     "Favorites preserve creation dates, video IDs and job state")
        precondition(MediaFilter.all.includes(pending) && MediaFilter.images.includes(image))
        precondition(!MediaFilter.images.includes(pending) && MediaFilter.videos.includes(pending))
        precondition(MediaFilter.favorites.includes(favorite) && !MediaFilter.favorites.includes(pending))
        precondition(favorite.matches("月亮 GPT-IMAGE") && !favorite.matches("月亮 ocean"))
        precondition(favorite.matches(" \n ") && pending.matches("森林 fixture-video"))

        let imageDraft = MediaDraft(prompt: "尚未提交的草稿", options: options)
        let restoredDraft = try JSONDecoder().decode(MediaDraft.self, from: JSONEncoder().encode(imageDraft))
        precondition(restoredDraft == imageDraft, "Draft prompts and generation options survive persistence")
        var mergedOptions = options
        var newImageOptions = MediaOptions()
        newImageOptions.imageModel = "fixture-image-model"
        newImageOptions.imageSize = "1536x1024"
        mergedOptions.update(newImageOptions, for: .image)
        precondition(mergedOptions.videoModel == options.videoModel,
                     "Saving an older image draft must preserve the current video configuration")
        var newVideoOptions = MediaOptions()
        newVideoOptions.videoModel = "fixture-video-v2"
        newVideoOptions.videoSeconds = "8"
        mergedOptions.update(newVideoOptions, for: .video)
        precondition(mergedOptions.imageModel == "fixture-image-model" && mergedOptions.imageSize == "1536x1024")
        precondition(mergedOptions.videoModel == "fixture-video-v2" && mergedOptions.videoSeconds == "8")
        for kind in MediaKind.allCases {
            let templates = MediaPromptTemplate.templates(for: kind)
            precondition(Set(templates.map(\.id)).count == templates.count)
            precondition(templates.allSatisfy { !$0.prompt.isEmpty && $0.prompt.count <= 32_000 })
        }
    }
}
