import Foundation

/// Only automatically save a single expense whose essential fields can be checked against the input.
/// Duplicate detection is a separate database check performed immediately before saving.
enum AutomaticReview {
    static func reason(for result: Recognition, text: String, now: Date = .now) -> String? {
        let draft = result.draft
        if let message = result.message, !message.trimmed.isEmpty { return message }
        if result.skipModel { return "未识别出有效消费，请核对。" }
        guard draft.valid, let gross = Money.cents(draft.amount), let net = draft.cents, net > 0 else {
            return "商户或实付金额不完整，请核对。"
        }
        let raw = Receipt.normalizeOCR(text).trimmed
        let compact = raw.filter { !$0.isWhitespace }
        guard !compact.isEmpty, !Receipt.isShortcutLibrary(raw) else { return "未识别到账单，请核对。" }
        if compact.contains(
            #/(?:支付|付款|交易|订单)(?:已)?(?:失败|撤销|取消|关闭|超时)|等待付款|待付款|待支付|未付款|未支付|支付中(?!国)|交易处理中|收款成功|收款到账|转账收入|已收款|已收钱|全额退款|全部退款|退款到账|退款成功|交易类型:?收入|收支类型:?收入/#
        )
            || raw.contains(#/(?m)^[ \t]*(?:收入|\+\s*¥?\s*\d+(?:\.\d{1,2})?\s*元?)[ \t]*$/#)
        {
            return "这可能不是成功的支出，请核对交易状态。"
        }
        guard draft.time <= now.addingTimeInterval(300) else { return "交易时间在未来，请核对。" }
        let merchant = draft.product.filter { !$0.isWhitespace }
        let missingName = "商户或商品名称不明确，请核对。"
        if merchant.contains(
            #/^(?:未知(?:商户|商品)?|未识别|商户(?:名称|全称)?|商家(?:名称)?|商品(?:名称|说明)?|交易对方|支付成功|账单详情|微信支付|支付宝|零钱|余额|[\d.¥+-]+)$/#
        ) {
            return missingName
        }

        if let input = try? Receipt.modelLine(raw, now: now) {
            guard input.cents == net, input.product == draft.product, sameMinute(input.time, draft.time) else {
                return "识别结果与输入的账单不一致，请核对。"
            }
            return nil
        }
        let local = Receipt.local(raw, now: now)
        if local.skipModel { return local.message ?? "交易状态不明确，请核对。" }
        guard
            !merchant.contains(#/交易时间|支付时间|付款时间|实付|支付金额|付款金额|订单金额|交易单号|商户单号|支付方式|当前状态/#),
            compact.localizedCaseInsensitiveContains(merchant) || draft.product == local.draft.product
        else { return missingName }

        // Never treat the current clock supplied by a fallback or by a model as a transaction timestamp.
        let times = raw.matches(
            of:
                #/(?:(交易时间|支付时间|付款时间|扣款时间|消费时间)\s*:?\s*)?((?:20\d\d\s*[年.\/-]\s*)?\d{1,2}\s*[月.\/-]\s*\d{1,2}(?:日\s*|T|\s+)\d{1,2}\s*:\s*\d{2})(?!\d)/#
        )
        let labeled = times.filter { $0.1 != nil }
        let evidence = labeled.isEmpty ? times : labeled
        guard !evidence.isEmpty else { return "未找到明确的交易时间，请核对。" }
        let multiple = "疑似包含多笔交易，请核对要记录的账单。"
        if raw.matches(of: #/支付成功/#).count > 1 || raw.matches(of: #/\|[^|\n]+\|[^|\n]+\|/#).count > 1 {
            return multiple
        }
        var labels = Set<Substring>()
        for stamp in evidence {
            if let label = stamp.1, !labels.insert(label).inserted { return multiple }
            let normalized = stamp.2.replacing(#/\s*:\s*/#, with: ":")
            guard let date = Receipt.parseDate(String(normalized), now: now), sameMinute(date, draft.time) else {
                return evidence.count > 1 ? multiple : "交易时间与原文不一致，请核对。"
            }
        }

        // Compare gross paid and refund separately. A discounted order total is not the amount paid.
        let conflict = "实付金额或退款与原文不一致，请核对。"
        let payments = raw.matches(
            of:
                #/(实际支付金额|实际支付|实际付款|实付款|实付金额|实付合计|实付|支付金额|付款金额|扣款金额|交易金额)\s*:?\s*[-−]?\s*¥?\s*(\d[\d,]*(?:\.\d{1,2})?)(?![\d.,:\/-])/#
        )
        let discounted = compact.contains(#/优惠|折扣|立减|减免/#)
        let finalPrice = payments.contains { $0.1.hasPrefix("实") }
        labels.removeAll()
        for payment in payments {
            guard labels.insert(payment.1).inserted else { return multiple }
            if finalPrice && discounted && payment.1 == "交易金额" { continue }
            if Money.cents(String(payment.2)) != gross { return conflict }
        }
        if local.draft.returnedCents != draft.returnedCents { return conflict }
        if payments.isEmpty {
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
