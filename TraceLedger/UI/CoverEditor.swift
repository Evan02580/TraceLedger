import PhotosUI
import SwiftUI

struct PhotoBackdrop: View {
    let choice: CoverChoice
    @Environment(\.colorScheme) private var scheme
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let wash = theme.coverColor(scheme == .dark ? 0x122443 : 0xEAF3FF)
        let crop = choice.file.crop
        GeometryReader { proxy in
            let card = proxy.size
            let overflow = crop.overflow(image: choice.image.size, card: card)
            ZStack(alignment: .topLeading) {
                Image(uiImage: choice.image).resizable()
                    .frame(width: card.width + overflow.width, height: card.height + overflow.height)
                    .offset(x: -overflow.width * crop.horizontal, y: -overflow.height * crop.vertical)
                LinearGradient(
                    stops: [
                        .init(color: wash.opacity(0.99), location: 0),
                        .init(color: wash.opacity(0.95), location: 0.31),
                        .init(color: wash.opacity(0.78), location: 0.50),
                        .init(color: wash.opacity(type >= .xxLarge ? 0.82 : 0.05), location: 0.79),
                        .init(color: wash.opacity(type >= .xxLarge ? 0.8 : 0), location: 1),
                    ], startPoint: .leading, endPoint: .trailing
                )
                .frame(width: card.width, height: card.height)
            }.frame(width: card.width, height: card.height, alignment: .topLeading).clipped()
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct CoverEditor: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @State private var working: CoverChoice?
    @State private var dragStart: CoverCrop?
    @State private var previewSize: CGSize = .zero
    @State private var picker: PhotosPickerItem?
    @State private var loading = false
    @State private var initial = false
    @State private var problem: String?
    @State private var discard = false

    private var changed: Bool { working != state.covers.choice }
    private var zoom: Binding<Double> {
        Binding(get: { working?.file.crop.zoom ?? 1 }, set: { working?.file.crop.zoom = $0 })
    }
    private var pan: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                guard let choice = working else { return }
                let start = dragStart ?? choice.file.crop
                dragStart = start
                working?.file.crop = start.moved(by: value.translation, image: choice.image.size, card: previewSize)
            }
            .onEnded { _ in dragStart = nil }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TotalCard(
                        day: .now, total: 12660, month: 294190, count: 5, editingCover: true, preview: working
                    )
                    .allowsHitTesting(false)
                    .onGeometryChange(for: CGSize.self) {
                        $0.size
                    } action: {
                        previewSize = $0
                    }
                    .overlay {
                        if working != nil { Color.clear.contentShape(Rectangle()).gesture(pan) }
                    }
                    .accessibilityElement(children: .ignore).accessibilityLabel("账本封面预览，使用示例金额")
                    if working != nil {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("拖动图片调整取景").font(.subheadline.weight(.medium))
                                Spacer()
                                Button("居中") { working?.file.crop = CoverCrop() }.frame(minWidth: 44, minHeight: 44)
                            }
                            HStack(spacing: 12) {
                                Image(systemName: "minus.magnifyingglass")
                                Slider(value: zoom, in: 1...3).accessibilityLabel("图片缩放")
                                Image(systemName: "plus.magnifyingglass")
                            }.foregroundStyle(Ink.sub).frame(minHeight: 44)
                        }.panel()
                    }
                    PhotosPicker(selection: $picker, matching: .images) {
                        ActionLabel(
                            text: loading ? "正在读取照片…" : working == nil ? "从相册选择封面" : "更换照片",
                            symbol: "photo.on.rectangle", loading: loading)
                    }.disabled(loading).buttonStyle(Press())
                    if let problem { Message(text: problem, warning: true) }
                    if working != nil {
                        Button {
                            working = nil
                            problem = nil
                            picker = nil
                        } label: {
                            ActionLabel(text: "恢复默认插画", symbol: "arrow.counterclockwise", primary: false)
                        }.buttonStyle(Press()).disabled(loading)
                    }
                    Message(
                        text: state.demo ? "示例金额仅供预览。本次选择只在示例账本打开期间有效。" : "预览使用示例金额。封面只保存在本机，不会用于账单识别或上传到模型。",
                        symbol: "lock.shield")
                }.screenMargins()
            }
            .sheetStyle().navigationTitle("账本封面")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { if changed { discard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do {
                            try state.covers.save(working)
                            dismiss()
                            state.show(working == nil ? "已恢复默认插画" : "封面已更新")
                        } catch { problem = "暂时无法保存封面，请检查设备空间。" }
                    }.disabled(!changed || loading).accessibilityIdentifier("saveCover")
                }
            }
            .onAppear {
                if !initial {
                    working = state.covers.choice
                    initial = true
                }
            }
            .task(id: picker) { if let picker { await load(picker) } }
            .alert("放弃封面修改？", isPresented: $discard) {
                Button("放弃修改", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
            .interactiveDismissDisabled(changed)
        }
    }

    private func load(_ item: PhotosPickerItem) async {
        loading = true
        problem = nil
        defer {
            if !Task.isCancelled {
                loading = false
                picker = nil
            }
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw LedgerError.unrecognized
            }
            let jpeg = try await CoverChoice.thumbnail(data)
            try Task.checkCancellation()
            guard let selection = CoverChoice(jpeg: jpeg) else { throw LedgerError.unrecognized }
            working = selection
        } catch {
            if !Task.isCancelled { problem = "无法读取照片，请重新选择或换一张图片。" }
        }
    }
}
