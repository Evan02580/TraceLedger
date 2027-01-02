import XCTest

@MainActor
final class JournalUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
    }

    private func button(_ title: String) -> XCUIElement {
        app.buttons[title].firstMatch
    }
    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.exists || element.waitForExistence(timeout: 6), file: file, line: line)
        element.tap()
    }

    func testRecognizedBillSaveRepeatEditDelete() {
        app.launch()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy/MM/dd HH:mm"
        let text = formatter.string(from: .now) + "|餐饮|27.80|Oak Coffee"
        for _ in 0..<2 {
            tap(button("manual"))
            let input = app.textFields["receiptInput"]
            tap(input)
            input.typeText(text)
            tap(button("recognizeText"))
            let amount = app.textFields.matching(NSPredicate(format: "identifier == 'amount' AND value == '27.80'"))
            XCTAssertTrue(amount.firstMatch.waitForExistence(timeout: 5))
            tap(button("save"))
        }
        tap(button("返回核对"))
        tap(button("取消"))
        tap(button("放弃修改"))
        tap(button("搜索账单"))
        let search = app.textFields["搜索账单"]
        tap(search)
        search.typeText("27.80")
        let result = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Oak Coffee'")).firstMatch
        tap(result)
        tap(button("超市"))
        tap(button("save"))
        tap(result)
        XCTAssertTrue(button("超市").isSelected)
        app.swipeUp()
        tap(button("删除账单"))
        XCTAssertTrue(button("撤销").waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["没有找到账单"].waitForExistence(timeout: 5))
    }

    func testSearchJumpsToSavedBillDayAfterConfirmingDiscard() {
        app.launch()
        tap(button("搜索账单"))
        let search = app.textFields["搜索账单"]
        tap(search)
        let year = Calendar.current.component(.year, from: Date()) - 1
        search.typeText("\(year)/6/15")
        let bill = app.buttons.matching(NSPredicate(format: "label CONTAINS '老街早点'")).firstMatch
        tap(bill)
        let jump = button("定位到当天")
        XCTAssertTrue(jump.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(jump.frame.midX, app.frame.midX)
        tap(button("超市"))
        tap(jump)
        tap(button("继续编辑"))
        XCTAssertTrue(button("超市").isSelected)
        tap(jump)
        tap(button("放弃修改并前往"))
        assertLedgerDay(year: year)
        XCTAssertTrue(bill.label.contains("餐饮"))
        tap(bill)
        XCTAssertTrue(app.navigationBars["编辑账单"].waitForExistence(timeout: 5))
        XCTAssertFalse(jump.exists)
    }

    func testCategoryJumpsDirectlyToBillDay() {
        app.launchArguments.append("-report")
        app.launch()
        let year = Calendar.current.component(.year, from: Date()) - 1
        tap(button("reportMonth"))
        tap(button("\(year)年6月"))
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS '餐饮'")).firstMatch)
        XCTAssertTrue(app.navigationBars["餐饮明细"].waitForExistence(timeout: 5))
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS '老街早点'")).firstMatch)
        tap(button("定位到当天"))
        assertLedgerDay(year: year)
    }

    func testSearchRevealsBillHiddenByFilterOnCurrentDay() {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        app.launch()
        tap(button("全部类别"))
        tap(button("超市"))
        let target = app.buttons.matching(NSPredicate(format: "label CONTAINS '早点铺'")).firstMatch
        XCTAssertFalse(target.exists)
        tap(button("搜索账单"))
        let search = app.textFields["搜索账单"]
        tap(search)
        search.typeText("9.80")
        tap(target)
        tap(button("定位到当天"))
        XCTAssertTrue(button("全部类别").waitForExistence(timeout: 5))
        XCTAssertTrue(target.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    private func assertLedgerDay(year: Int) {
        let header = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "\(year)年6月15日")
        ).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 6))
        XCTAssertTrue(button("账本").isSelected)
        XCTAssertTrue(app.navigationBars["编辑账单"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.textFields["搜索账单"].waitForNonExistence(timeout: 5))
        let bill = app.buttons.matching(NSPredicate(format: "label CONTAINS '老街早点'")).firstMatch
        XCTAssertTrue(bill.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    func testManualValidationAndCancel() {
        app.launch()
        tap(button("manual"))
        tap(button("save"))
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS '请填写'")).firstMatch.waitForExistence(
                timeout: 3))
        let amount = app.textFields["amount"]
        tap(amount)
        amount.typeText("31.66")
        tap(button("取消"))
        tap(button("继续编辑"))
        XCTAssertEqual(amount.value as? String, "31.66")
        tap(button("取消"))
        tap(button("放弃修改"))
        XCTAssertTrue(button("manual").waitForExistence(timeout: 4))
    }

    func testCompactTabBarKeepsLabelsAndSelection() {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        app.launch()
        let tabs = ["账本", "足迹", "统计", "设置"].map(button)
        XCTAssertTrue(tabs[0].waitForExistence(timeout: 6))
        let barTop = tabs[0].frame.minY
        for (index, tab) in tabs.enumerated() {
            XCTAssertTrue(tab.isHittable)
            XCTAssertEqual(tab.frame.minY, barTop, accuracy: 1)
            XCTAssertGreaterThanOrEqual(tab.frame.width, 44)
            XCTAssertGreaterThanOrEqual(tab.frame.height, 44)
            XCTAssertLessThanOrEqual(tab.frame.height, 60)
            XCTAssertGreaterThan(tab.frame.midY, app.frame.maxY - 100)
            XCTAssertFalse(tab.staticTexts[tab.label].exists)
            XCTAssertEqual(tab.isSelected, index == 0)
            if index > 0 {
                XCTAssertGreaterThan(tab.frame.midX, tabs[index - 1].frame.midX)
            }
        }
        if app.frame.height >= 870 && app.frame.width >= 400 {
            let lastExpense = app.buttons.matching(NSPredicate(format: "label CONTAINS '早点铺'")).firstMatch
            XCTAssertTrue(lastExpense.isHittable)
            XCTAssertLessThanOrEqual(lastExpense.frame.maxY, barTop)
        }
        tap(tabs[3])
        XCTAssertTrue(button("服务配置").waitForExistence(timeout: 4))
        XCTAssertTrue(tabs[3].isSelected)
        XCTAssertFalse(tabs[0].isSelected)
        tap(tabs[0])
        XCTAssertTrue(button("manual").waitForExistence(timeout: 4))
        XCTAssertTrue(tabs[0].isSelected)
    }

    func testEmptyLedgerImportAndReturn() {
        app.launchArguments = ["-isolated", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        tap(button("导入已有记录"))
        XCTAssertTrue(button("选择文件").waitForExistence(timeout: 5))
        tap(button("取消"))
        tap(button("立刻记一笔"))
        XCTAssertTrue(app.navigationBars["记一笔"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["receiptInput"].exists)
        XCTAssertTrue(button("receiptPhoto").exists)
        XCTAssertTrue(button("pickBillLocation").exists)
        tap(button("取消"))
        XCTAssertTrue(app.navigationBars["记一笔"].waitForNonExistence(timeout: 4))
        XCTAssertTrue(button("立刻记一笔").waitForExistence(timeout: 5))
        XCTAssertTrue(button("账本").isSelected)
    }

    func testLocationHintFollowsLastVisit() {
        app.launch()
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS '盒马鲜生'")).firstMatch
        tap(first)
        tap(button("清除地点"))
        let name = app.textFields["消费地点"]
        tap(name)
        name.typeText("Market")
        tap(button("save"))
        tap(button("足迹"))
        XCTAssertTrue(app.staticTexts["7 条记录"].waitForExistence(timeout: 5))
        app.swipeUp()
        let hint = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '地图只标出'")).firstMatch
        let last = app.buttons.matching(NSPredicate(format: "label CONTAINS '早点铺'")).firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        XCTAssertTrue(last.exists)
        XCTAssertGreaterThan(hint.frame.minY, last.frame.maxY)
    }

    func testBulkCleanupPreviewCancelAndConfirm() {
        app.launch()
        tap(button("设置"))
        tap(button("数据与记录"))
        tap(button("批量删除记录"))
        let remove = button("删除所选记录")
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        XCTAssertTrue(button("按年").isSelected)
        let year = Calendar(identifier: .gregorian).component(.year, from: Date()) - 1
        XCTAssertTrue(app.staticTexts[String(year) + " 年"].exists)
        tap(button("前一年"))
        XCTAssertTrue(app.staticTexts["所选范围内没有记录"].waitForExistence(timeout: 5))
        XCTAssertFalse(remove.isEnabled)
        tap(button("后一年"))
        tap(button("自选时段"))
        XCTAssertTrue(app.datePickers.firstMatch.waitForExistence(timeout: 5))
        tap(button("按年"))
        tap(button("独立位置"))
        tap(remove)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS '1 条独立位置'")).firstMatch.exists)
        XCTAssertFalse(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS '笔账单'")).firstMatch.exists)
        tap(alert.buttons["取消"])

        tap(button("全部类型"))
        tap(remove)
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let counts = "笔账单、1 条关联地点、1 条独立位置"
        XCTAssertTrue(
            alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", counts)).firstMatch.exists)
        tap(alert.buttons["确认删除"])
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '已删除' AND label CONTAINS %@", counts))
                .firstMatch.waitForExistence(timeout: 5))
        tap(button("批量删除记录"))
        XCTAssertTrue(app.staticTexts["所选范围内没有记录"].waitForExistence(timeout: 5))
        XCTAssertFalse(remove.isEnabled)
        tap(button("关闭"))
        tap(button("足迹"))
        XCTAssertTrue(app.staticTexts["7 条记录"].waitForExistence(timeout: 5))
        tap(button("账本"))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '盒马鲜生'")).firstMatch.exists)
    }

    func testTabsAndLocation() {
        app.launch()
        tap(button("足迹"))
        XCTAssertFalse(button("sampling").exists)
        XCTAssertFalse(button("优先地点").exists)
        tap(button("mark"))
        tap(button("confirmPlace"))
        XCTAssertTrue(app.staticTexts["已添加示例足迹"].waitForExistence(timeout: 3))
        tap(button("统计"))
        XCTAssertTrue(app.staticTexts["分类支出"].waitForExistence(timeout: 6))
        tap(button("设置"))
        tap(button("服务配置"))
        tap(button("优先匹配的地点"))
        XCTAssertTrue(app.navigationBars["优先匹配的地点"].waitForExistence(timeout: 4))
        tap(button("完成"))
        tap(app.navigationBars.firstMatch.buttons.firstMatch)
        tap(button("快捷指令配置"))
        XCTAssertTrue(button("一键导入截屏记账").waitForExistence(timeout: 3))
        XCTAssertTrue(button("导入记录位置").exists)
    }

    func testEditWithCalculatorKeepsCategoryTimeAndPlace() {
        app.launch()
        let bill = app.buttons.matching(NSPredicate(format: "label CONTAINS '盒马鲜生'")).firstMatch
        tap(bill)
        XCTAssertTrue(app.navigationBars["编辑账单"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["receiptInput"].exists)
        XCTAssertFalse(button("receiptPhoto").exists)
        XCTAssertFalse(app.textFields["备注"].exists)
        XCTAssertFalse(app.staticTexts["常用商户"].exists)
        XCTAssertTrue(button("超市").isSelected)
        XCTAssertTrue(button("pickBillLocation").isHittable)
        XCTAssertEqual(button("save").label, "保存")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "编辑账单"
        shot.lifetime = .keepAlways
        add(shot)
        let amount = app.textFields["amount"].firstMatch
        XCTAssertEqual(amount.value as? String, "63.80")
        amount.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
        tap(button("amountDivide"))
        amount.typeText("2")
        tap(button("save"))
        XCTAssertTrue(bill.waitForExistence(timeout: 5))
        for value in ["31.90", "超市", "天津大悦城", "18:26"] {
            XCTAssertTrue(bill.label.contains(value), bill.label)
        }
        tap(bill)
        XCTAssertTrue(amount.waitForExistence(timeout: 4))
        XCTAssertEqual(amount.value as? String, "31.90")
        XCTAssertTrue(button("超市").isSelected)
    }

    func testEditActualAmountAndExport() {
        app.launch()
        let store = app.buttons.matching(NSPredicate(format: "label CONTAINS '盒马鲜生'")).firstMatch
        tap(store)
        let amount = app.textFields["amount"].firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertFalse(button("添加退款").exists)
        XCTAssertFalse(app.textFields["refund"].exists)
        amount.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
        tap(button("amountSubtract"))
        amount.typeText("5")
        XCTAssertTrue(app.staticTexts["amountResult"].label.contains("58.80"))
        tap(button("save"))
        XCTAssertTrue(store.waitForExistence(timeout: 5))
        XCTAssertTrue(store.label.contains("58.80"))
        XCTAssertTrue(store.label.contains("超市"))
        XCTAssertFalse(store.label.contains("退款"))
        tap(button("设置"))
        tap(button("数据与记录"))
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS '导出账单'")).firstMatch)
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label CONTAINS '年记录'")).firstMatch.waitForExistence(
                timeout: 4))
    }

    func testLandscapeAndCalendar() {
        app.launch()
        let manual = button("manual")
        XCTAssertTrue(manual.waitForExistence(timeout: 5))
        let portraitFrame = manual.frame
        XCUIDevice.shared.orientation = .landscapeLeft
        tap(app.buttons.matching(NSPredicate(format: "label ENDSWITH '，选择日期'")).firstMatch)
        tap(button("回到今天"))
        XCUIDevice.shared.orientation = .portrait
        // The orientation notification can precede the end of the rotation animation.
        XCTAssertTrue(manual.wait(for: \.frame, toEqual: portraitFrame, timeout: 5))
        tap(manual)
        let name = app.textFields["product"]
        tap(name)
        name.typeText("Cafe")
        let amount = app.textFields["amount"]
        tap(amount)
        amount.typeText("6.66")
        tap(button("save"))
        XCTAssertTrue(
            app.buttons.containing(NSPredicate(format: "label CONTAINS 'Cafe'")).firstMatch.waitForExistence(
                timeout: 5))
    }

    func testReviewImportCancelCommitAndRepeat() {
        app.launch()
        tap(button("设置"))
        tap(button("数据与记录"))
        tap(button("导入账单和位置"))
        tap(button("试用示例工作簿"))
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS '导入净支出' AND label CONTAINS '30.80'"))
                .firstMatch.waitForExistence(timeout: 5))
        tap(button("导入 3 条记录"))
        tap(button("返回核对"))
        tap(button("取消"))
        tap(button("导入账单和位置"))
        tap(button("试用示例工作簿"))
        tap(button("导入 3 条记录"))
        tap(button("确认导入"))
        let result = app.buttons.matching(
            NSPredicate(format: "label CONTAINS '山野 & 面包房' AND label CONTAINS '27.80'")
        ).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 6))
        tap(button("设置"))
        tap(button("数据与记录"))
        XCTAssertTrue(app.navigationBars["数据与记录"].waitForExistence(timeout: 4))
        tap(button("导入账单和位置"))
        tap(button("试用示例工作簿"))
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS '没有新的有效记录'")).firstMatch.waitForExistence(
                timeout: 6))
        XCTAssertFalse(button("导入 3 条记录").exists)
        tap(button("取消"))
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS '导出账单'")).firstMatch)
        tap(button("全部"))
        let bills = button("消费记录")
        let visits = button("位置记录")
        XCTAssertTrue(bills.isSelected && visits.isSelected)
        tap(bills)
        XCTAssertFalse(bills.isSelected)
        XCTAssertTrue(visits.isSelected)
        XCTAssertTrue(button("导出全部记录").wait(for: \.isEnabled, toEqual: true, timeout: 5))
    }

    #if targetEnvironment(simulator) && VERIFY_RECEIPT_PHOTO
    /// The sample library on the isolated simulator contains the receipt and Apple's landscape photos.
    func testNewEntryOnPhotoCover() {
        app.launchArguments.append("-cover")
        app.launch()
        tap(button("从相册选择封面"))
        tap(app.images.matching(identifier: "PXGGridLayout-Info").element(boundBy: 2))
        let save = button("saveCover")
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 6))
        tap(save)
        let message = app.staticTexts["封面已更新"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 4))
        XCTAssertTrue(message.waitForNonExistence(timeout: 6))
        let entry = button("manual")
        XCTAssertTrue(entry.isHittable)
        XCTAssertFalse(entry.frame.intersects(button("更换账本封面").frame))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "自定义封面"
        shot.lifetime = .keepAlways
        add(shot)
        tap(entry)
        XCTAssertTrue(app.navigationBars["记一笔"].waitForExistence(timeout: 4))
    }
    #endif

    func testCoverEditorAndMaskedAmounts() {
        app.launch()
        tap(button("更换账本封面"))
        XCTAssertTrue(button("从相册选择封面").waitForExistence(timeout: 5))
        XCTAssertFalse(button("saveCover").isEnabled)
        tap(button("取消"))
        tap(button("隐藏金额"))
        XCTAssertTrue(button("显示金额").exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS '63.80'")).firstMatch.exists)
        tap(button("统计"))
        XCTAssertTrue(app.staticTexts["分类支出"].waitForExistence(timeout: 5))
        let high = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '支出最高'")).firstMatch
        XCTAssertFalse(high.exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS '%'")).firstMatch.exists)
        tap(button("账本"))
        tap(button("显示金额"))
        tap(button("统计"))
        XCTAssertTrue(high.waitForExistence(timeout: 5))
    }

    func testDayReviewLongNameKeepsRowHeightAndFullLabel() {
        app.launchArguments.append("-recap")
        app.launch()
        let expense = app.buttons.matching(NSPredicate(format: "label CONTAINS '早点铺'")).firstMatch
        XCTAssertTrue(expense.waitForExistence(timeout: 5))
        let height = expense.frame.height
        tap(expense)
        let product = app.textFields["product"]
        tap(product)
        let suffix = String(repeating: "1234567890", count: 6)
        product.typeText(suffix)
        tap(button("save"))
        let updated = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", suffix)).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 5))
        XCTAssertEqual(updated.frame.height, height, accuracy: 1)
        XCTAssertTrue(updated.label.contains("08:09"))
        XCTAssertTrue(updated.label.contains("9.80"))
    }

    func testDayReviewNavigationAndPrivacy() {
        app.launch()
        tap(button("足迹"))
        tap(button("一天回顾"))
        XCTAssertTrue(app.staticTexts["5 笔账单"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["7 条位置"].exists)
        let expense = app.buttons.matching(NSPredicate(format: "label CONTAINS '早点铺'")).firstMatch
        let place = app.buttons.matching(NSPredicate(format: "label CONTAINS '民园广场'")).firstMatch
        tap(expense)
        XCTAssertTrue(app.textFields["amount"].waitForExistence(timeout: 5))
        tap(button("取消"))
        tap(place)
        XCTAssertTrue(app.staticTexts["地点名称"].waitForExistence(timeout: 5))
        tap(button("取消"))
        tap(button("前一天"))
        XCTAssertTrue(app.staticTexts["0 条位置"].waitForExistence(timeout: 5))
        tap(button("后一天"))
        XCTAssertTrue(expense.waitForExistence(timeout: 5))
        tap(button("完成"))
        tap(button("账本"))
        tap(button("隐藏金额"))
        tap(button("足迹"))
        tap(button("一天回顾"))
        XCTAssertTrue(expense.waitForExistence(timeout: 5))
        XCTAssertFalse(expense.label.contains("9.80"))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '126.60'")).firstMatch.exists)
    }
}
