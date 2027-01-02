import Foundation

/// In delivery order details, the shop appears under 商品费用, after the address and courier.
struct ReceiptOrder {
    let merchant: String?
    let totals: [String]

    init?(_ text: String) {
        guard let heading = text.firstMatch(of: #/(?m)^商\s*品\s*费\s*用\s*:?\s*/#) else { return nil }
        let section = text[heading.range.upperBound...]
        let row = section.prefix { !$0.isNewline }
        // Vision can join the disclosure arrow and group button to a clipped branch name.
        let name = String(row)
            .replacing(#/^(?:商户名称|商家名称|店铺名称)\s*:?\s*/#, with: "")
            .replacing(#/(?:[>›»…]|\.{2,}|进商家粉丝群|共\s*\d+\s*件|合\s*计).*$/#, with: "")
            .replacing(#/\([^)]*$/#, with: "")
            .replacing(#/\s*[・･•·]\s*/#, with: "·").trimmed
        if (2...90).contains(name.count), name.contains(#/\p{L}/#),
            !name.contains(#/¥|粉丝群|费用明细|配送服务|美团快送|餐具数量|商家按|支付方式|配送地址|订单号|优惠|退款|实付|金额/#)
        {
            merchant = name
        } else {
            merchant = nil
        }
        totals = section.matches(
            of: #/(?m)(?:^|件\s*)合\s*计(?:金额)?\s*:?\s*¥?\s*(\d[\d,]*(?:\.\d{1,2})?)(?![\d.,:\/-])/#
        ).map { String($0.1) }
    }

    func matches(_ product: String) -> Bool {
        guard let merchant else { return false }
        func key(_ name: String) -> String {
            name.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        let shop = key(merchant)
        let proposed = key(product)
        if proposed.count >= 2 && shop.contains(proposed) { return true }
        // A model may complete a clipped branch. Only use the visible name in that case.
        guard !merchant.contains("("), let branch = product.firstIndex(where: { "(（".contains($0) }) else {
            return false
        }
        let brand = key(String(product[..<branch]))
        return brand.count >= 2 && shop.contains(brand)
    }
}

extension Recognition {
    func reconcileOrderMerchant(in draft: inout Draft) {
        guard let order, let shop = order.merchant else { return }
        if order.matches(draft.product)
            || ["美团", "美团外卖", "美团快送", "饿了么", "未知", "未知商户", "未识别"].contains(draft.product)
        {
            draft.product = shop
            if draft.category == .other { draft.category = self.draft.category }
        }
    }
}
