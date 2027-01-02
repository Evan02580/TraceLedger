import Foundation

/// Only automatically save a single expense whose essential fields can be checked against the input.
/// Duplicate detection is a separate database check performed immediately before saving.
enum AutomaticReview {
    static let distantTime = "交易时间与当前相差 3 天或以上，请核对。"

    struct Review {
        let reason: String
        var allowOvernight = false
    }

    static func reason(for result: Recognition, text: String, now: Date = .now) -> String? {
        review(for: result, text: text, now: now)?.reason
    }

    static func review(for result: Recognition, text: String, now: Date) -> Review? {
        if let issue = requiredReview(for: result, text: text, now: now) { return Review(reason: issue) }
        if abs(result.draft.time.timeIntervalSince(now)) >= 3 * 86400 {
            return Review(reason: distantTime, allowOvernight: true)
        }
        // A clearly labelled shop and a single verified total are sufficient even if the model is offline.
        if let message = result.message, !message.trimmed.isEmpty,
            result.order?.merchant == nil || result.order?.totals.count != 1
        {
            return Review(reason: message, allowOvernight: true)
        }
        return nil
    }

    private static func requiredReview(for result: Recognition, text: String, now: Date) -> String? {
        let draft = result.draft
        if result.skipModel { return result.message ?? "未识别出有效消费，请核对。" }
        guard draft.valid, let gross = Money.cents(draft.amount), let net = draft.cents, net > 0 else {
            return result.message ?? "商户或实付金额不完整，请核对。"
        }
        let normalized = Receipt.normalizeOCR(text).trimmed
        guard !normalized.isEmpty, !Receipt.isShortcutLibrary(normalized) else { return "未识别到账单，请核对。" }
        let local = Receipt.local(normalized, now: now, source: draft.source == .text ? .text : .image)
        if local.skipModel { return local.message ?? "交易状态不明确，请核对。" }
        let raw = local.transfer?.text ?? normalized
        let compact = raw.filter { !$0.isWhitespace }
        if compact.contains(
            #/(?:当前状态|(?:支付|付款|交易|订单)(?:状态)?):?(?:已)?(?:失败|撤销|取消|关闭|超时|未成功)|等待付款|待付款|待支付|未付款|未支付|支付中(?!国)|交易处理中|收款成功|收款到账|转账收入|已收款|已收钱|全额退款|全部退款|退款到账|退款成功|交易类型:?收入|收支类型:?收入/#
        )
            || raw.contains(#/(?m)^[ \t]*(?:收入|\+\s*¥?\s*\d+(?:\.\d{1,2})?\s*元?)[ \t]*$/#)
        {
            return "这可能不是成功的支出，请核对交易状态。"
        }
        let merchant = draft.product.filter { !$0.isWhitespace }
        let missingName = "商户或商品名称不明确，请核对。"
        if merchant.contains(
            #/^(?:未知(?:商户|商品)?|未识别|商户(?:名称|全称)?|商家(?:名称)?|商品(?:名称|说明|费用)?|费用|进商家粉丝群|交易对方|支付成功|账单详情|微信支付|支付宝|零钱|余额|[\d.¥+-]+)$/#
        ) {
            return missingName
        }

        if let input = try? Receipt.structuredLine(raw, now: now) {
            guard input.cents == net, input.product == draft.product, sameMinute(input.time, draft.time) else {
                return "识别结果与输入的账单不一致，请核对。"
            }
            return nil
        }
        if merchant.contains(#/交易时间|支付时间|付款时间|实付|支付金额|付款金额|订单金额|交易单号|商户单号|支付方式|当前状态/#) {
            return missingName
        }
        let multiple = ReceiptTime.multiple
        if raw.matches(of: #/支付成功/#).count > 1 || raw.matches(of: #/\|[^|\n]+\|[^|\n]+\|/#).count > 1 {
            return multiple
        }
        let stamp = ReceiptTime(raw, now: now)
        if let problem = stamp.problem { return problem }
        if !sameMinute(stamp.date ?? now, draft.time) {
            return "交易时间与原文不一致，请核对。"
        }
        if let transfer = local.transfer {
            // DeepSeek can infer the purpose and direction from the full receipt. The
            // amount must still agree with the payer's section, even for a model result.
            guard draft.category == .transfer, transfer.outgoing || result.usedModel else {
                return "请核对交易状态和收支方向。"
            }
            guard transfer.amount == gross, net == gross else { return "本人实付金额与原文不一致，请核对。" }
            return nil
        }
        if let order = local.order {
            guard order.matches(draft.product) || draft.product == local.draft.product else { return missingName }
        } else if !compact.localizedCaseInsensitiveContains(merchant) && draft.product != local.draft.product {
            return missingName
        }

        // Compare gross paid and refund separately. A discounted order total is not the amount paid.
        let conflict = "实付金额或退款与原文不一致，请核对。"
        let payments = raw.matches(
            of:
                #/(实际支付金额|实际支付|实际付款|实付款|实付金额|实付合计|实付|支付金额|付款金额|扣款金额|交易金额)\s*:?\s*[-−]?\s*¥?\s*(\d[\d,]*(?:\.\d{1,2})?)(?![\d.,:\/-])/#
        )
        let discounted = compact.contains(#/优惠|折扣|立减|减免/#)
        if let totals = local.order?.totals, let total = totals.first {
            if totals.count > 1 { return multiple }
            if (payments.isEmpty || !discounted) && Money.cents(total) != gross { return conflict }
        }
        let finalPrice = payments.contains { $0.1.hasPrefix("实") }
        var labels = Set<Substring>()
        for payment in payments {
            guard labels.insert(payment.1).inserted else { return multiple }
            if finalPrice && discounted && payment.1 == "交易金额" { continue }
            if Money.cents(String(payment.2)) != gross { return conflict }
        }
        if local.draft.returnedCents != draft.returnedCents { return conflict }
        if payments.isEmpty {
            if compact.contains(#/账户余额|可用余额|剩余余额|原价|积分余额/#), local.order?.totals.first == nil {
                return conflict
            }
            let standalone = raw.matches(
                of: #/(?m)^[ \t]*(?:人民币)?[ \t]*[-−]?[ \t]*¥?[ \t]*(\d[\d,]*\.\d{2})[ \t]*元?[ \t]*$/#)
            if standalone.count > 1 { return multiple }
            if let value = standalone.first?.1 {
                if Money.cents(String(value)) != gross { return conflict }
            } else if let localGross = Money.cents(local.draft.amount) {
                if localGross != gross || discounted { return conflict }
            } else {
                if compact.contains(#/余额|原价|优惠|立减|积分/#) { return conflict }
                let amounts = raw.matches(
                    of: #/(?:¥|(?:^|\s)[-−]|金额\s*:?|支出\s*:?)\s*(\d[\d,]*(?:\.\d{1,2})?)(?![\d.,:\/-])/#)
                guard amounts.count == 1, amounts.first.flatMap({ Money.cents(String($0.1)) }) == gross else {
                    return "未找到唯一的实付金额，请核对。"
                }
            }
        }
        return nil
    }

    private static func sameMinute(_ lhs: Date, _ rhs: Date) -> Bool {
        Calendar.current.isDate(lhs, equalTo: rhs, toGranularity: .minute)
    }
}
