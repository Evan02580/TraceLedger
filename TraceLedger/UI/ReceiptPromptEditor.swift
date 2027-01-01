import SwiftUI

struct ReceiptPromptEditor: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var source = ReceiptPromptSource.image
    @State private var prompts: ReceiptPrompts
    @FocusState private var editing: Bool
    @ScaledMetric(relativeTo: .body) private var editorHeight: CGFloat = 246

    init(initial: ReceiptPrompts) {
        _prompts = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("记账方式", selection: $source) {
                        ForEach(ReceiptPromptSource.allCases, id: \.self) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: source) { editing = false }
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text("识别要求").font(.headline)
                            Spacer()
                            if prompts[source] != source.defaultPrompt {
                                Button("恢复默认") {
                                    editing = false
                                    prompts[source] = source.defaultPrompt
                                }
                                .font(.subheadline).frame(minHeight: 44)
                                .accessibilityHint("只恢复\(source.title)的提示词，保存后生效")
                            }
                        }.frame(minHeight: 44).padding(.horizontal, 4)
                        TextEditor(text: $prompts[source])
                            .font(.body).lineSpacing(4)
                            .scrollContentBackground(.hidden)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .frame(height: min(editorHeight, 420))
                            .focused($editing)
                            .accessibilityLabel(source.title + "提示词")
                            .accessibilityIdentifier("receiptPrompt")
                            .id(source)
                    }.panel(12)
                    if let empty = prompts.emptySource {
                        Message(text: "\(empty.title)的提示词不能为空，可以恢复默认。", warning: true)
                    } else {
                        Text("启用 DeepSeek 后，识别时会发送对应的提示词。请勿填写密钥等隐私信息。")
                            .font(.footnote).foregroundStyle(Ink.sub).lineSpacing(2)
                        DisclosureGroup("查看完整提示词") {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("迹账会在识别时补上当前时间和账单格式。")
                                    .font(.footnote).foregroundStyle(Ink.sub)
                                Text(Receipt.prompt(now: .now, source: source, prompts: prompts))
                                    .textSelection(.enabled).lineSpacing(4)
                            }.padding(.top, 8)
                        }.font(.subheadline).panel()
                    }
                }.screenMargins()
            }
            .scrollDismissesKeyboard(.interactively)
            .sheetStyle().navigationTitle("自定义提示词")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        state.receiptPrompts = prompts
                        dismiss()
                    }.disabled(prompts.emptySource != nil || prompts == state.receiptPrompts)
                }
            }
        }
        .interactiveDismissDisabled(prompts != state.receiptPrompts)
    }
}
