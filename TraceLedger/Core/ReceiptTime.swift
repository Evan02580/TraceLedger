import Foundation

/// Use the same evidence for the draft, the model response and automatic review.
struct ReceiptTime {
    static let multiple = "疑似包含多笔交易，请核对要记录的账单。"
    private static let invalid = "交易时间无法识别，请核对。"
    private(set) var date: Date?
    private(set) var problem: String?

    init(_ normalized: String, now: Date) {
        // Prefer payment to order creation, and ignore delivery windows and the status bar clock.
        let times = normalized.matches(
            of:
                #/(?:(交易时间|支付时间|付款时间|扣款时间|消费时间|下单时间|创建时间|预计送达(?:时间)?|配送时间|送达时间)\s*:?\s*)?(?:((?:20\d\d\s*[年.\/-]\s*)?\d{1,2}\s*[月.\/-]\s*\d{1,2})(?:日\s*|T|\s+)|(今天|昨天|前天)\s*)?(\d{1,2})\s*:\s*(\d{2})(?!\d)/#
        )
        var best = Int.max
        var labels = Set<Substring>()
        for stamp in times {
            let priority: Int
            switch stamp.1 {
            case "预计送达", "预计送达时间", "配送时间", "送达时间": continue
            case "下单时间": priority = 1
            case "创建时间": priority = 2
            case nil:
                guard stamp.2 != nil || stamp.3 != nil else { continue }
                let suffix = normalized[stamp.range.upperBound...]
                if suffix.contains(#/^(?:\s*[-~至]\s*\d{1,2}:\d{2})?\s*预计送达/#) { continue }
                priority = 3
            default: priority = 0
            }
            guard priority <= best else { continue }
            if priority < best {
                best = priority
                labels.removeAll()
                date = nil
                problem = nil
            }
            let offset = stamp.3 == "昨天" ? -1 : stamp.3 == "前天" ? -2 : 0
            let day = stamp.2.map(String.init) ?? now.addingDays(offset).label("yyyy/MM/dd")
            guard let parsed = Receipt.parseDate("\(day) \(stamp.4):\(stamp.5)", now: now) else {
                problem = Self.invalid
                continue
            }
            if let label = stamp.1, !labels.insert(label).inserted { problem = Self.multiple }
            if let date, date != parsed { problem = Self.multiple }
            if date == nil { date = parsed }
        }
        if date == nil, normalized.contains(#/(?:交易|支付|付款|扣款|消费|下单|创建)时间\s*:?\s*(?:\d|今天|昨天|前天)/#) {
            problem = Self.invalid
        }
    }
}
