import SwiftUI

struct AboutSettings: View {
    @Environment(AppState.self) private var state
    @Environment(\.ledgerPalette) private var palette

    // App icons are emitted as standalone PNGs, not regular image sets in the asset catalog.
    private static let icon: UIImage? = {
        guard let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any],
            let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
            let files = primary["CFBundleIconFiles"] as? [String], let name = files.last
        else { return nil }
        return UIImage(named: name)
    }()

    var body: some View {
        VStack(spacing: 8) {
            Group {
                if let icon = Self.icon {
                    Image(uiImage: icon).resizable()
                } else {
                    Image(systemName: "book.closed.fill").font(.largeTitle).foregroundStyle(palette.accent)
                }
            }
            .frame(width: 76, height: 76).background(palette.chip)
            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            .accessibilityHidden(true)
            Text("迹账").font(.title2.bold())
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Text("版本 \(version)").font(.subheadline).foregroundStyle(Ink.sub)
            }
        }.padding(.vertical, 14).frame(maxWidth: .infinity)

        SettingsGroup {
            row(.privacy, symbol: "hand.raised")
            row(.agreement, symbol: "doc.text")
        }
        SettingsGroup {
            row(.permissions, symbol: "lock.shield")
            row(.services, symbol: "network")
        }
        SettingsGroup { TutorialRow() }
    }

    private func row(_ document: AboutDocument, symbol: String) -> some View {
        NavigationRow(title: document.rawValue, symbol: symbol) { state.open(.information(document)) }
    }
}

enum AboutDocument: String, CaseIterable {
    case privacy = "隐私政策"
    case agreement = "用户协议"
    case permissions = "数据与权限说明"
    case services = "第三方服务清单"

    // Document revisions stay fixed when a release only changes the app's version.
    static let revision = "生效日期 2027 年 1 月 3 日 · 版本 0.6.0"

    struct Section {
        let title: String
        let text: String
        let policy: URL?

        init(_ title: String, _ text: String, policy: String? = nil) {
            self.title = title
            self.text = text
            self.policy = policy.flatMap(URL.init(string:))
        }
    }

    var sections: [Section] {
        switch self {
        case .privacy:
            [
                Section(
                    "账本保存在你的设备上",
                    """
                    账单、待确认账单、足迹、常驻地点和自选封面只保存在本机，不上传到开发者服务器。无需注册就能手动记账。迹账不提供云端账本，设备的系统备份由你的系统设置决定。

                    账单和足迹没有固定的到期时间。可以在「账本」或「足迹」中查看、修改，长按记录可以删除。同一天在同一处连续记录足迹，符合停留条件时只保留首尾两次，随账单保存的地点不合并。
                    """),
                Section(
                    "图片和文字怎么处理",
                    """
                    相机只在你点「拍照」时用于拍摄账单或小票。系统照片选择器只把你选中的账单图片或封面交给迹账。账单图片在本机提取文字，账本不保存原图和完整识别原文。封面另存为缩小后的图片。
                    """),
                Section(
                    "你可以选择联网识别",
                    """
                    启用 DeepSeek 后，调用模型时会发送账单图片中提取的文字（OCR）或你输入、粘贴的文字，以及当前时间和对应的识别提示词。原图不上传。请先遮挡或删去无关的账号、姓名等信息。
                    """),
                Section(
                    "什么时候使用位置",
                    """
                    只在记录位置、选取账单或常驻地点的位置，以及记账时补充地点时按需定位，不持续跟踪。系统快捷指令也可以在你安排的时间取得一次位置并交给迹账。

                    启用高德地图后，查询附近地点时会发送转换后的坐标，匹配商户时还会发送商户搜索词。手动搜索地点使用系统地图服务，可能发送搜索词和地图区域。
                    """),
                Section(
                    "密钥和服务开关",
                    """
                    两项识别服务都可选，密钥保存在本机钥匙串，请求时用对应密钥验证身份。可在「设置 → 识别服务」移除密钥，停止后续调用。移除密钥不会删除已有记录或撤回已经发送的内容。详见「第三方服务清单」。
                    """),
                Section(
                    "谁能看到提醒和小组件",
                    """
                    本地通知可能在锁屏显示金额、商户或地名。可在「设置 → 通知」按类别关闭。小组件通过本机钥匙串读取汇总、外观和封面缩略图。隐藏金额后，小组件和之后的记账通知会省略金额。
                    """),
                Section("备份和删除", Self.deletion),
            ]
        case .agreement:
            [
                Section(
                    "迹账能做什么",
                    """
                    迹账用于个人记账和记录足迹，不会替你付款或转账。请只使用你有权处理的账单、图片和位置，避免在文字、截图或提示词里留下密码、验证码或他人的隐私。
                    """),
                Section(
                    "请核对识别结果",
                    """
                    识别、分类和附近商户匹配可能出错。开启「快捷指令自动入账」后，符合条件的消费会直接保存。过零点后再打开迹账，已核实的单笔消费可能自动确认。请定期查看账本，处理信息不全或疑似重复的待确认账单。
                    """),
                Section(
                    "权限由你选择",
                    """
                    相机用于拍摄账单，照片选择器用于选择账单图片或封面。定位只用于记录位置、选点和记账时补充地点，不持续跟踪。通知用于提示快捷指令处理结果。不同意某项权限，仍可手动记账。
                    """),
                Section(
                    "使用外部服务前",
                    """
                    启用 DeepSeek 后，模型识别会发送账单 OCR 文字或输入的文字、当前时间和提示词，原图不上传。启用高德地图后，附近地点查询会发送坐标，查找商户时还会发送商户搜索词。

                    请使用自己的密钥并妥善保管。密钥存放在本机钥匙串。测试和使用服务可能消耗配额或产生费用，具体由服务商决定。使用前请阅读「第三方服务清单」中的说明。
                    """),
                Section(
                    "请保管好你的记录",
                    """
                    账单、足迹和封面只保存在本机，不上传开发者服务器。设备丢失、损坏或删除 App 后，开发者无法代你找回账本。

                    \(Self.deletion)
                    """),
            ]
        case .permissions:
            [
                Section(
                    "相机和照片",
                    """
                    点「记一笔」里的「拍照」时才需要相机权限。选付款截图或自选封面使用系统选择器，无需授权读取整个相册。也可以直接输入或粘贴文字。
                    """),
                Section(
                    "位置",
                    """
                    记录足迹、地图选点和自动补充消费地点时会用到位置。允许定位后，选点页可以定位到当前位置。未允许时可搜索或拖动地图选点。常驻地点按中心和半径在本机匹配，不会因为进入范围就自动记录。

                    「记录位置」快捷指令可以把系统获取的位置和地名交给迹账，需在系统「快捷指令」中另行管理相关授权或自动化。
                    """),
                Section(
                    "通知",
                    """
                    「设置 → 通知」显示系统权限和三类提醒开关。关闭某一类会移除该类已送达及待发送的通知。待确认账单仍在「账本」中，关闭通知不等于取消自动入账。
                    """),
                Section(
                    "如何更改授权",
                    """
                    可在 iPhone 或 iPad 的「设置 → App → 迹账」管理相机、定位和通知。尚未请求的权限可能不会显示。第三方识别服务可在迹账「设置 → 识别服务」中关闭。
                    """),
                Section("导出文件和本地数据", Self.deletion),
            ]
        case .services:
            [
                Section(
                    "DeepSeek 开放平台",
                    """
                    由杭州深度求索人工智能基础技术研究有限公司提供，用来从文字中提取商户、金额、类别和时间。

                    使用模型时，迹账直接向 api.deepseek.com 发送本机提取的账单 OCR 文字或输入的文字、当前时间和识别提示词，以你的 API 密钥验证请求。不会发送原图。点「测试」使用虚构消费和默认提示词。

                    根据开放平台的隐私政策，除非另有书面约定，DeepSeek 可能在加密和去标识化后将输入和输出用于模型训练和改进。请勿提交与记账无关的敏感信息。
                    """,
                    policy: "https://cdn.deepseek.com/policies/zh-CN/deepseek-open-platform-privacy-policy.html"),
                Section(
                    "高德地图 Web 服务",
                    """
                    由北京高德图强科技有限公司、高德软件有限公司等提供，帮助查找附近地名和商户。会向 restapi.amap.com 发送转换后的坐标、查询范围和 Web 服务密钥。匹配商户时还会发送商户搜索词。

                    单独记录足迹时优先在本机沿用地名或匹配常驻地点。需要查询附近地点时查找 200 米内的地点。自动补充账单地点须匹配到 500 米内的商户。点「测试」使用固定坐标。
                    """, policy: "https://lbs.amap.com/pages/privacy/"),
                Section(
                    "如何控制调用",
                    """
                    两项服务都由你在「设置 → 识别服务」中保存密钥后启用。移除对应密钥即可关闭。单独点「测试」也会使用输入或已保存的密钥联网。服务商可能将请求与你的密钥所属账号关联并保留相关数据，具体处理方式见其隐私政策。
                    """),
                Section(
                    "系统地图",
                    """
                    显示地图和手动搜索使用 Apple 的系统地图服务。即使没配置高德密钥，加载地图或搜索地点时仍可能联网，发送地图区域和搜索词。
                    """, policy: "https://www.apple.com/legal/privacy/data/zh-cn/apple-maps/"),
            ]
        }
    }

    private static let deletion = """
        在「设置 → 数据管理」中把所需账单和位置导出为 Excel 或 CSV。导出不含待确认账单、常驻地点、封面和密钥。请妥善保管文件，核对后再使用「批量删除记录」。批量删除无法撤销。

        如需清空，请先在「识别服务」移除密钥。用过自选封面的话，到「外观 → 账本封面」点「恢复默认插画」并保存。然后在系统中选择「删除 App」清除本机账本和 App 数据。仅「卸载 App」会保留文稿和数据。

        钥匙串项目（如小组件汇总）可能保留。导出文件、相册原图、系统备份和已导入的快捷指令也需另行管理。
        """
}

struct AboutDocumentView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerPalette) private var palette
    let document: AboutDocument

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(document.sections, id: \.title) { section in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(section.title).font(.headline).accessibilityAddTraits(.isHeader)
                            Text(section.text).lineSpacing(5).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            if let url = section.policy {
                                Link(destination: url) {
                                    Label("查看服务商隐私政策", systemImage: "arrow.up.right")
                                        .font(.subheadline).foregroundStyle(palette.accent).frame(minHeight: 44)
                                }.accessibilityLabel(section.title + "隐私政策")
                            }
                        }
                    }
                    Divider()
                    Text(AboutDocument.revision).font(.footnote).foregroundStyle(Ink.sub)
                }.screenMargins(top: 20)
            }
            .sheetStyle().navigationTitle(document.rawValue)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }
}
