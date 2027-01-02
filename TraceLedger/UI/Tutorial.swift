import SwiftUI

struct TutorialRow: View {
    @Environment(AppState.self) private var state

    var body: some View {
        NavigationRow(title: "使用教程", symbol: "book") { state.open(.tutorial) }
    }
}

private enum Lesson: Int, CaseIterable {
    case manual, recognition, shortcuts, automatic, residents, permissions, backup

    var title: String {
        switch self {
        case .manual: "手动记一笔"
        case .recognition: "从图片或文字记账"
        case .shortcuts: "导入两个快捷指令"
        case .automatic: "自动入账和补充地点"
        case .residents: "给常去的地方取名"
        case .permissions: "按需开启权限"
        case .backup: "定期备份本机账本"
        }
    }
}

struct TutorialView: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = Lesson.manual
    let firstLaunch: Bool
    let finish: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                let progress = Text("\(page.rawValue + 1) / \(Lesson.allCases.count)")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(Ink.sub)
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text("使用教程").font(.headline)
                        progress
                    }.fixedSize()
                    progress
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("使用教程，第 \(page.rawValue + 1) 步，共 \(Lesson.allCases.count) 步")
                Spacer(minLength: 8)
                Button(firstLaunch ? "跳过" : "关闭", action: finish)
                    .frame(minWidth: 44, minHeight: 44).foregroundStyle(palette.accent).layoutPriority(1)
            }.padding(.horizontal, 24).padding(.top, 10)
            HStack(spacing: 5) {
                ForEach(Lesson.allCases, id: \.self) { item in
                    Capsule().fill(item.rawValue <= page.rawValue ? palette.accent : Ink.line)
                        .frame(height: 4)
                }
            }.padding(.horizontal, 24).padding(.vertical, 6).accessibilityHidden(true)
            TabView(selection: $page) {
                ForEach(Lesson.allCases, id: \.self) { lesson in
                    LessonPage(lesson: lesson).tag(lesson)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            HStack(spacing: 12) {
                if let previous = Lesson(rawValue: page.rawValue - 1) {
                    Button {
                        go(to: previous)
                    } label: {
                        ActionLabel(text: "上一步", primary: false)
                    }
                }
                if let next = Lesson(rawValue: page.rawValue + 1) {
                    Button {
                        go(to: next)
                    } label: {
                        ActionLabel(text: "下一步")
                    }
                } else {
                    Button(action: finish) { ActionLabel(text: "完成", symbol: "checkmark") }
                }
            }
            .lineLimit(1).minimumScaleFactor(0.65)
            .buttonStyle(Press()).padding(.horizontal, 24).padding(.vertical, 12)
        }
        .frame(maxWidth: 540).frame(maxWidth: .infinity)
        .background(palette.canvas.ignoresSafeArea())
        .interactiveDismissDisabled(firstLaunch)
        .presentationDragIndicator(.hidden)
    }

    private func go(to next: Lesson) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { page = next }
    }
}

// Examples are display-only. The tutorial never opens an editor or touches a model context.
private struct LessonPage: View {
    @Environment(\.ledgerPalette) private var palette
    @Environment(\.dynamicTypeSize) private var type
    let lesson: Lesson

    var body: some View {
        GeometryReader { frame in
            let compact = frame.size.height < 550
            let textFirst = frame.size.height < 300 || type.isAccessibilitySize
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 14 : 20) {
                    if !textFirst { diagram(compact: compact) }
                    Text(lesson.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    instructions
                    if textFirst { diagram(compact: compact) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24).padding(.vertical, compact ? 12 : 20)
            }
            .defaultScrollAnchor(.center, for: .alignment)
        }
    }

    @ViewBuilder private func diagram(compact: Bool) -> some View {
        if lesson != .permissions {
            illustration
                .dynamicTypeSize(...DynamicTypeSize.large)
                .frame(maxWidth: .infinity, minHeight: compact ? 144 : 170)
                .background(palette.chip, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var instructions: some View {
        switch lesson {
        case .manual:
            tip("plus.circle", "在「账本」点「记一笔」，填入金额和商户或商品名称，选好类别和时间，点「保存」。")
            tip("equal.circle", "金额栏可以直接加减乘除。三人平摊 100 元，输入 100 ÷ 3，保存时会算成 33.33 元。")
        case .recognition:
            tip("photo", "在「记一笔」顶部点图片图标，从相册选择付款截图，或点「拍照」拍下小票。图片会先在本机提取文字。")
            tip("text.cursor", "也可以在「粘贴并识别」里输入或粘贴账单文字，点向上箭头。核对金额、商户和时间再保存。")
            tip("lock", "启用 DeepSeek 后，识别会发送账单文字、当前时间和提示词，原图不上传。")
        case .shortcuts:
            tip("square.and.arrow.down", "在「设置 → 快捷指令」分别导入「截屏记账」和「记录位置」，按系统提示添加。")
            tip("hand.tap", "在 iPhone「设置 → 辅助功能 → 触控 → 轻点背面」绑定「迹账截屏记账」，在付款页触发。支持操作按钮的机型也可用它触发。")
            tip("location", "「迹账记录位置」能单独记录足迹。先在系统「快捷指令」中运行一次，按提示允许定位。")
        case .automatic:
            tip("bolt", "在「设置 → 快捷指令」开启「快捷指令自动入账」，明确的单笔支出会在后台保存。信息不全或疑似重复时，请到「账本」核对。")
            tip("mappin.and.ellipse", "开启「记账时补充地点」并允许定位，在「识别服务」启用高德地图。只为 15 分钟内的餐饮、超市、娱乐、医疗消费查找地点。")
            tip("storefront", "识别出商户名且匹配到 500 米内的门店，才随账单保存地点。匹配失败也能记账。")
        case .residents:
            tip("house", "常驻地点是你为家、公司等常去的地方划定的范围。单独记录足迹时，迹账在本机匹配名称，保留实际坐标。")
            tip("map", "在「设置 → 常驻地点」点「添加常驻点」。搜索或拖动地图选中心，填写名称，设定 10 到 500 米的半径并保存。")
            tip("hand.draw", "范围重叠时优先选最近的中心。长按列表中的地点可以编辑、删除或拖动排序。")
        case .permissions:
            Text("两项都可以跳过。以后也可以在系统设置中更改。")
                .font(.subheadline).foregroundStyle(Ink.sub)
            LocationPermissionRow()
            NotificationPermissionRow(inTutorial: true)
        case .backup:
            tip("iphone", "账单、足迹和封面只保存在本机。换机或清理记录前，请先导出并核对备份。")
            tip("square.and.arrow.up", "到「设置 → 数据管理 → 导出账单和位置」，将范围改为「全部」，勾选两张表，保存 Excel 文件。CSV 每次只能导出一张表。")
            tip("doc.text", "记得先处理待确认账单。导出文件不含封面、常驻地点和密钥，请另行保管。")
        }
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            SettingsIcon(symbol: symbol)
            Text(text).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var illustration: some View {
        switch lesson {
        case .manual:
            VStack(spacing: 10) {
                HStack {
                    CategoryIcon(category: .food)
                    Text("午餐").font(.headline)
                    Spacer()
                    Text("100 ÷ 3").monospacedDigit().foregroundStyle(Ink.sub)
                }
                Divider()
                Text("¥33.33").font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(palette.accent).frame(maxWidth: .infinity, alignment: .trailing)
            }.panel(14).frame(maxWidth: 260).padding(.horizontal, 20)
        case .recognition:
            VStack(spacing: 14) {
                HStack(spacing: 26) {
                    Image(systemName: "photo")
                    Image(systemName: "camera")
                    Image(systemName: "doc.on.clipboard")
                }.font(.title).foregroundStyle(palette.accent)
                HStack {
                    Text("午饭花了 20 元")
                    Spacer()
                    Image(systemName: "arrow.up.circle.fill").font(.title).foregroundStyle(palette.accent)
                }.panel(12).frame(maxWidth: 260).padding(.horizontal, 20)
            }
        case .shortcuts, .automatic:
            VStack(spacing: 14) {
                if lesson == .shortcuts {
                    exampleRow("viewfinder", "截屏记账", "arrow.down.circle")
                    exampleRow("location.circle", "记录位置", "arrow.down.circle")
                } else {
                    exampleRow("bolt", "快捷指令自动入账", "checkmark.circle.fill")
                    exampleRow("location", "记账时补充地点", "checkmark.circle.fill")
                }
            }.panel().frame(maxWidth: 288).padding(.horizontal, 12)
        case .residents:
            ZStack {
                Circle().fill(palette.accent.opacity(0.08)).frame(width: 136)
                Circle().stroke(palette.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])).frame(width: 136)
                VStack(spacing: 6) {
                    Image(systemName: "house.fill").font(.largeTitle)
                    Text("家 · 100 米").font(.subheadline.weight(.medium))
                }
                Circle().fill(palette.accent).frame(width: 12).overlay(Circle().stroke(palette.panel, lineWidth: 2))
                    .offset(x: 43, y: -30)
            }.foregroundStyle(palette.accent).frame(height: 140)
        case .permissions: EmptyView()
        case .backup:
            HStack(spacing: 18) {
                Image(systemName: "iphone").font(.system(size: 54))
                Image(systemName: "arrow.right").font(.title3.weight(.medium))
                VStack(spacing: 8) {
                    Image(systemName: "doc.text.fill").font(.largeTitle)
                    Text("账单和位置.xlsx").font(.caption.bold())
                }.padding(14).background(palette.panel, in: RoundedRectangle(cornerRadius: 16))
            }.foregroundStyle(palette.accent)
        }
    }

    private func exampleRow(_ symbol: String, _ title: String, _ accessory: String) -> some View {
        HStack {
            SettingsIcon(symbol: symbol)
            Text(title).font(.subheadline.weight(.medium))
            Spacer()
            Image(systemName: accessory).font(.title3).foregroundStyle(palette.accent)
        }.frame(minHeight: 32)
    }
}
