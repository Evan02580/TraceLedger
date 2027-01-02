import Foundation
import ImageIO
import Security
import Vision

enum Secret: String {
    case deepSeek, amap

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Bundle.main.bundleIdentifier ?? "app.traceledger.ios",
            kSecAttrAccount as String: rawValue,
        ]
    }

    func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var ref: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &ref) == errSecSuccess,
            let data = ref as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func replace(with input: String) throws {
        let key = input.trimmed
        if key.isEmpty {
            let result = SecItemDelete(query as CFDictionary)
            guard result == errSecSuccess || result == errSecItemNotFound else { throw LedgerError.storage }
            return
        }
        let attr =
            [
                kSecValueData as String: Data(key.utf8),
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ] as [String: Any]
        let result = SecItemUpdate(query as CFDictionary, attr as CFDictionary)
        if result == errSecItemNotFound {
            guard SecItemAdd(query.merging(attr) { $1 } as CFDictionary, nil) == errSecSuccess else {
                throw LedgerError.storage
            }
        } else if result != errSecSuccess {
            throw LedgerError.storage
        }
    }
}

enum TextReader {
    static func recognize(image data: Data) async throws -> String {
        try Task.checkCancellation()
        guard data.count < 36_000_000,
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 3600,
                ] as CFDictionary)
        else { throw LedgerError.unrecognized }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        request.customWords = [
            "实付金额", "商户名称", "光盘行动", "账单详情", "支付时间", "交易时间", "商品费用", "下单时间", "合计",
            "群收款", "已支付", "微信红包", "转账成功",
        ]
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        try Task.checkCancellation()
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let text = lines.joined(separator: "\n").trimmed
        guard !text.isEmpty else { throw LedgerError.unrecognized }
        return text
    }
}

private final class ServiceDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Neither the bill text nor the location query should be forwarded to another URL.
        completionHandler(nil)
    }
}

struct ServiceClient {
    static let live: ServiceClient = {
        let ephemeral = URLSessionConfiguration.ephemeral
        ephemeral.urlCache = nil
        ephemeral.httpCookieStorage = nil
        return ServiceClient(
            session: URLSession(configuration: ephemeral, delegate: ServiceDelegate(), delegateQueue: nil))
    }()
    let session: URLSession

    static func recognitionBody(
        _ text: String, source: ReceiptPromptSource, prompts: ReceiptPrompts, now: Date
    ) throws -> Data {
        let body: [String: Any] = [
            "model": "deepseek-flash", "temperature": 0, "max_tokens": 220,
            "thinking": ["type": "disabled"], "stream": false,
            "messages": [
                ["role": "system", "content": Receipt.prompt(now: now, source: source, prompts: prompts)],
                ["role": "user", "content": String(Receipt.normalizeOCR(text).prefix(5000))],
            ],
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }

    func recognize(
        _ input: String, key: String?, source: ReceiptPromptSource = .image, prompts: ReceiptPrompts = .init(),
        now: Date = .now, timeout: TimeInterval = 25
    ) async throws -> Recognition {
        let text = String(input.trimmed.prefix(5000))
        guard !text.isEmpty else { throw LedgerError.unrecognized }
        guard !Receipt.isShortcutLibrary(text) else { throw LedgerError.shortcutScreen }
        var fallback = Receipt.local(text, now: now, source: source)
        guard !fallback.skipModel, let key, !key.trimmed.isEmpty else { return fallback }
        do {
            var draft = try await modelDraft(
                text, key: key, source: source, prompts: prompts, now: now, timeout: timeout)
            fallback.reconcileOrderMerchant(in: &draft)
            if !fallback.draft.refund.isEmpty
                && (draft.cents == fallback.draft.cents || draft.cents == Money.cents(fallback.draft.amount))
            {
                draft.amount = fallback.draft.amount
                draft.refund = fallback.draft.refund
            }
            return Recognition(draft: draft, usedModel: true)
        } catch {
            try Task.checkCancellation()
            if fallback.transfer != nil {
                // A model declining the transaction is different from an unavailable service.
                if case LedgerError.unrecognized = error {
                    fallback.message = "未能确认是本人支出，请核对交易状态。"
                    fallback.skipModel = true
                    return fallback
                }
                if fallback.draft.valid { return fallback }
            }
            let reason: String
            if case LedgerError.model(let detail) = error {
                reason = detail
            } else if case LedgerError.unrecognized = error {
                reason = "模型没有返回有效账单。"
            } else {
                reason = "模型暂时不可用。"
            }
            fallback.message = reason + "已改用本机识别，请核对后保存。"
            return fallback
        }
    }

    private func modelDraft(
        _ text: String, key: String, source: ReceiptPromptSource, prompts: ReceiptPrompts, now: Date,
        timeout: TimeInterval
    ) async throws -> Draft {
        var request = URLRequest(url: URL(string: "https://api.deepseek.com/chat/completions")!)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try Self.recognitionBody(text, source: source, prompts: prompts, now: now)
        struct Envelope: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { var content: String }
                var message: Message
            }
            var choices: [Choice]
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LedgerError.network }
        switch http.statusCode {
        case 200...299: break
        case 401, 403: throw LedgerError.model("DeepSeek 密钥无效，请检查后重试。")
        case 402: throw LedgerError.model("DeepSeek 额度不足。")
        case 429: throw LedgerError.model("DeepSeek 请求过于频繁。")
        default: throw LedgerError.network
        }
        let content = try JSONDecoder().decode(Envelope.self, from: data).choices.first?.message.content ?? ""
        try Task.checkCancellation()
        return try Receipt.modelLine(content, now: now, input: text, source: source)
    }

    // A successful local fallback cannot verify the key. Use only synthetic data and the default prompt.
    func test(_ service: Secret, key input: String) async throws {
        let key = input.trimmed
        guard !key.isEmpty, !key.contains(where: \.isWhitespace) else {
            throw LedgerError.model("请输入完整密钥，不能含有空格。")
        }
        do {
            switch service {
            case .deepSeek:
                let draft = try await modelDraft(
                    "午餐花了 12 元", key: key, source: .text, prompts: .init(), now: .now, timeout: 15)
                guard draft.cents == 1200 else { throw LedgerError.unrecognized }
            case .amap:
                let query = NearbyQuery(
                    center: Point(lng: 116.397428, lat: 39.90923), keyword: nil, radius: 200, limit: 1)
                let result = try await lookup(query, key: key)
                guard result.status == "1", result.pois != nil else {
                    throw LedgerError.model("高德地点查询失败，请检查 Web 服务权限及配额。")
                }
            }
        } catch LedgerError.unrecognized {
            throw LedgerError.model("DeepSeek 未能正确识别测试金额，请重试。")
        } catch is DecodingError {
            throw LedgerError.model("服务返回了无效数据，请稍后重试。")
        } catch let error as URLError where error.code == .timedOut {
            throw LedgerError.model("服务请求超时，请稍后重试。")
        } catch let error as LedgerError {
            throw error
        } catch {
            // URL errors may include the map key in the query string.
            try Task.checkCancellation()
            throw LedgerError.network
        }
    }

    func lookup(_ query: NearbyQuery, key: String) async throws -> MapResponse {
        let request = URLRequest(
            url: try query.url(key: key), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 7)
        func fetch() async throws -> MapResponse {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw LedgerError.network }
            return try JSONDecoder().decode(MapResponse.self, from: data)
        }
        var decoded = try await fetch()
        // Sequential POI searches can hit the account's per-second limit.
        // Retry only that request, within the shortcut's existing time budget.
        if decoded.status != "1", decoded.infocode == "10021" {
            try await Task.sleep(for: .seconds(1))
            decoded = try await fetch()
        }
        if decoded.status != "1" {
            if decoded.infocode == "10021" { throw LedgerError.model("高德请求频繁，请稍后再试。") }
            if ["10001", "10003", "10009", "10012"].contains(decoded.infocode ?? "") {
                throw LedgerError.model("请检查高德 Web 服务密钥或配额。")
            }
        }
        return decoded
    }
}
