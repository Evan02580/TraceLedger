import Foundation

/// DeepSeek sees the full page. Only the payer's section can corroborate its proposed amount.
struct ReceiptTransfer {
    let text: String
    let product: String
    let amount: Int?
    let outgoing: Bool

    init?(_ input: String, typed: Bool) {
        let compact = input.filter { !$0.isWhitespace }
        let group = compact.contains("群收款")
        // An order can list a 红包 as a discount alongside its actual payment.
        let packet =
            compact.contains("红包")
            && !compact.contains(#/红包抵扣|红包优惠|优惠红包|使用红包|红包立减|红包减免|商品费用|商户名称|商家名称|订单金额/#)
        guard group || packet || compact.contains("转账") else { return nil }
        product = group ? "群收款" : packet ? "红包" : "转账"

        // Vision may put names, statuses and amounts on separate lines. A progress counter
        // starts the list of other people, even on a page where the payer hasn't paid yet.
        var section = input
        if group, let progress = input.firstMatch(of: #/\d+\s*人\s*(?:未|待|已)\s*(?:支\s*付|付款)/#) {
            section = String(input[..<progress.range.lowerBound])
        } else if packet, let progress = input.firstMatch(of: #/已领取\s*\d+\s*\/\s*\d+\s*个/#) {
            section = String(input[..<progress.range.lowerBound])
        }
        // Only a recipient-specific status changes meaning. 本人已收款 remains an income signal.
        let recipient = #/对方\s*已\s*收[款钱到]/#
        text = section.replacing(recipient, with: "对方已领取")
        let details = text.filter { !$0.isWhitespace }
        let description = typed && !input.contains("\n")
        outgoing =
            section.contains(recipient) || text.contains(#/(?m)^\s*[-−]\s*¥?\s*\d/#)
            || details.contains(#/已支付|已付款|实付|支付成功|付款成功|转账成功|已转账|已转出|已扣款|转账支出|红包支出/#)
            || details.contains(#/红包已发[出送]|红包发[送放]成功|发出(?:了|的)?(?:微信)?红包|发给.+的红包/#)
            || (description && details.contains(#/^(?:我)?(?:转账(?:给.+)?|给.+转账|发红包|红包)了?¥?\d/#))
        amount = Self.payment(in: text, group: group, typed: description)
    }

    private static func payment(in text: String, group: Bool, typed: Bool) -> Int? {
        let paid = text.matches(
            of:
                #/(已\s*支\s*付|已付款|实付|实际支付|支付成功|付款成功|转账成功|红包已发出|已转账|已转出|已扣款|支付金额|付款金额|扣款金额|交易金额|转账金额|红包金额|红包总额|支出)(?:金额)?\s*:?\s*[-−]?\s*¥?\s*(\d[\d,]*(?:\.\d{1,2})?)(?![\d.,:\/-])/#
        )
        // Ignore bare integers (battery level, head count, packet count).
        var standalone = text.matches(
            of: #/(?m)^[ \t]*(?:人民币)?[ \t]*([-−]?)[ \t]*(¥?)[ \t]*(\d[\d,]*(?:\.\d{1,2})?)[ \t]*(元?)[ \t]*$/#
        ).filter { !$0.1.isEmpty || !$0.2.isEmpty || $0.3.contains(".") || !$0.4.isEmpty }
        if group {
            // A total or share can occupy a separate line above the personal payment.
            // Keep signed debits and check that the paid label doesn't follow a member name.
            if let first = paid.first {
                let prefix = text[..<first.range.lowerBound]
                guard prefix.contains(#/(?:^|\n|群收款)\s*(?:本人|我|你|您)?\s*$/#) else { return nil }
                standalone.removeAll { $0.1.isEmpty && $0.range.upperBound <= first.range.lowerBound }
            } else if !standalone.contains(where: { !$0.1.isEmpty }) {
                // Other phrasing needs an explicit first-person line and a model decision.
                let personal = text.split(separator: "\n").filter { $0.contains(#/^(?:本人|我|你|您)/#) }
                guard personal.count == 1, let row = personal.first else { return nil }
                return currencyAmount(in: String(row))
            }
        }
        let labels = paid.map { $0.1.filter { !$0.isWhitespace } }
        guard Set(labels).count == labels.count, standalone.count <= 1 else { return nil }
        let prices = paid.map { String($0.2) } + standalone.map { String($0.3) }
        if let first = prices.first {
            guard let cents = Money.cents(first), prices.allSatisfy({ Money.cents($0) == cents }) else {
                return nil
            }
            return cents
        }

        // An unfamiliar layout can still supply a single amount for the model to interpret.
        if typed, let simple = text.wholeMatch(of: #/[^\d:]+?(\d+(?:\.\d{1,2})?)/#) {
            return Money.cents(String(simple.1))
        }
        return currencyAmount(in: text)
    }

    private static func currencyAmount(in text: String) -> Int? {
        let amounts = text.matches(of: #/(¥?)\s*(\d[\d,]*(?:\.\d{1,2})?)(?![\d.,:\/-])\s*(元?)/#)
            .filter { !$0.1.isEmpty || !$0.3.isEmpty }
        guard amounts.count == 1, let amount = amounts.first else { return nil }
        return Money.cents(String(amount.2))
    }

    var unsafe: Bool {
        let compact = text.filter { !$0.isWhitespace }
        return compact.contains(#/收入|收到|已收款|已收钱|收款成功|转入|向你转账|转账给我|已领取红包|领取了红包|抢到|\+¥?\d/#)
            || compact.contains(#/已退回|已退还|退回成功|退款|已撤销|已取消|失败|待付款|待支付|未付款|未支付|等待付款|支付中|转账中/#)
            || compact.contains(#/待确认收款|确认转账|塞钱进红包|账户余额|可用余额|剩余余额|原价/#)
    }
}
