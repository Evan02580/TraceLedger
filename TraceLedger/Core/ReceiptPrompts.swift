import Foundation

enum ReceiptPromptSource: String, CaseIterable, Sendable {
    case image, text

    var title: String { self == .image ? "图片记账" : "文字记账" }

    var defaultPrompt: String {
        switch self {
        case .image:
            """
            从付款截图识别出的文字中提取第一笔成功的消费。
            优先使用交易或支付时间，其次用下单时间、创建时间。忽略状态栏时钟和预计送达时间。缺年份时补最近的合理年份。
            金额依次取实付、支付、订单、商品金额。扣除已退金额，不重复扣优惠，忽略余额。
            优先保留具体商户或服务名称，网购优先商品名称。学校光盘行动归入餐饮。
            外卖订单取「商品费用」下的店名，没有实付金额时取合计。分店名被截断时只保留完整品牌名，忽略配送服务和粉丝群。
            """
        case .text:
            """
            从日常描述或粘贴的账单文字中提取第一笔已发生的消费。
            保留具体的商户、商品或消费用途，去掉口语化的修饰。根据实际用途选择类别。
            取实际支出，忽略余额和原价。结合当前时间理解“昨天”“中午”等说法，没写时间时用当前时间。
            """
        }
    }
}

struct ReceiptPrompts: Equatable, Sendable {
    private static let key = "receiptPrompts"
    private var changes: [String: String] = [:]

    init(preferences: UserDefaults? = nil) {
        guard let saved = preferences?.dictionary(forKey: Self.key) else { return }
        for source in ReceiptPromptSource.allCases {
            if let value = saved[source.rawValue] as? String, !value.trimmed.isEmpty {
                self[source] = value
            }
        }
    }

    subscript(source: ReceiptPromptSource) -> String {
        get { changes[source.rawValue] ?? source.defaultPrompt }
        set { changes[source.rawValue] = newValue == source.defaultPrompt ? nil : newValue }
    }

    var emptySource: ReceiptPromptSource? {
        ReceiptPromptSource.allCases.first { self[$0].trimmed.isEmpty }
    }

    func store(in preferences: UserDefaults?) {
        guard emptySource == nil else { return }
        // Store overrides only, so restored prompts keep following changes to the defaults.
        if changes.isEmpty {
            preferences?.removeObject(forKey: Self.key)
        } else {
            preferences?.set(changes, forKey: Self.key)
        }
    }
}
