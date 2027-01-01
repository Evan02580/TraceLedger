import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

struct ReceiptInputBar: View {
    @Environment(\.ledgerPalette) private var palette
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let isBusy: Bool
    @Binding var loading: Bool
    let demo: Bool
    let onInput: (ReceiptInput) -> Void
    let onError: (String) -> Void

    @Environment(\.openURL) private var openURL
    @State private var showProgress = false
    @State private var showLibrary = false
    @State private var photo: PhotosPickerItem?
    @State private var requestingCamera = false
    @State private var showCamera = false
    @State private var cameraAlert = false
    @State private var capture: UIImage?
    @State private var reading: Task<Void, Never>?

    private var busy: Bool { isBusy || loading || requestingCamera }

    var body: some View {
        HStack(spacing: 0) {
            TextField("粘贴并识别", text: $text, prompt: Text("粘贴并识别").foregroundStyle(Ink.sub))
                .focused(focused).textFieldStyle(.plain).font(.body).foregroundStyle(Ink.main)
                .lineLimit(1).submitLabel(.go).onSubmit(submit)
                .frame(maxWidth: .infinity, minHeight: 48).padding(.leading, 14)
                .accessibilityHint("可以打字、粘贴或使用键盘听写，输入后点识别。")
                .accessibilityIdentifier("receiptInput")
            if !text.trimmed.isEmpty {
                Button(action: submit) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 27))
                        .foregroundStyle(palette.accent).frame(width: 44, height: 48)
                }.buttonStyle(Press()).accessibilityLabel("识别文字").accessibilityIdentifier("recognizeText")
            }
            Rectangle().fill(Ink.line).frame(width: 1, height: 22).accessibilityHidden(true)
            photoMenu.opacity(showProgress ? 0 : 1).overlay {
                if showProgress {
                    ProgressView().tint(palette.accent)
                        .accessibilityLabel(loading ? "正在读取照片" : "正在处理")
                }
            }
        }
        .disabled(busy)
        .task(id: busy) {
            guard busy else {
                showProgress = false
                return
            }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            showProgress = true
        }
        .background(palette.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .photosPicker(isPresented: $showLibrary, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            readPhoto { try await item.loadTransferable(type: Data.self) }
        }
        .task(id: requestingCamera) {
            guard requestingCamera else { return }
            let allowed = await cameraAllowed()
            guard !Task.isCancelled else { return }
            requestingCamera = false
            if allowed { showCamera = true } else { cameraAlert = true }
        }
        .fullScreenCover(isPresented: $showCamera, onDismiss: finishCamera) {
            ReceiptCamera { image in
                capture = image
                loading = image != nil
                showCamera = false
            }.ignoresSafeArea()
        }
        .alert("无法使用相机", isPresented: $cameraAlert) {
            if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                Button("前往设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
            Button("从相册选择") { showLibrary = true }
            Button("取消", role: .cancel) {}
        } message: {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .denied: Text("请在系统设置中允许迹账使用相机，或从相册选择图片。")
            case .restricted: Text("此设备限制了相机使用，可以从相册选择图片。")
            default: Text("当前设备无法拍照，可以从相册选择图片。")
            }
        }
        .onDisappear {
            reading?.cancel()
            reading = nil
            loading = false
        }
    }

    private var photoMenu: some View {
        Menu {
            Button {
                focused.wrappedValue = false
                showLibrary = true
            } label: {
                Label("从相册选择", systemImage: "photo.on.rectangle")
            }
            .accessibilityIdentifier("chooseReceiptPhoto")
            Button {
                focused.wrappedValue = false
                requestingCamera = true
            } label: {
                Label("拍照", systemImage: "camera")
            }
            .accessibilityIdentifier("takeReceiptPhoto")
            if demo {
                Button {
                    focused.wrappedValue = false
                    onInput(.example)
                } label: {
                    Label("试用示例账单", systemImage: "doc.text")
                }
                .accessibilityIdentifier("sampleReceipt")
            }
        } label: {
            Image(systemName: "photo").font(.title3.weight(.medium))
                .foregroundStyle(palette.accent).frame(width: 48, height: 48).contentShape(Rectangle())
        }.accessibilityLabel("识别照片").accessibilityIdentifier("receiptPhoto")
    }

    private func submit() {
        let value = text.trimmed
        guard !value.isEmpty, !busy else { return }
        focused.wrappedValue = false
        onInput(.text(value))
    }

    private func cameraAllowed() async -> Bool {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return false }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    private func finishCamera() {
        guard let image = capture else { return }
        capture = nil
        readPhoto { await Self.encode(image) }
    }

    nonisolated private static func encode(_ image: UIImage) async -> Data? {
        let preview = await image.byPreparingThumbnail(ofSize: CGSize(width: 3600, height: 3600))
        return (preview ?? image).jpegData(compressionQuality: 0.92)
    }

    private func readPhoto(_ load: @escaping () async throws -> Data?) {
        reading?.cancel()
        loading = true
        reading = Task {
            let data = try? await load()
            guard !Task.isCancelled else { return }
            loading = false
            reading = nil
            guard let data, !data.isEmpty else {
                onError("无法读取照片，请检查网络或重新选择。")
                return
            }
            guard data.count < 36_000_000 else {
                onError("图片过大，请裁剪到账单区域后重试。")
                return
            }
            onInput(.image(data))
        }
    }
}

private struct ReceiptCamera: UIViewControllerRepresentable {
    let complete: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(complete: complete) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let complete: (UIImage?) -> Void
        init(complete: @escaping (UIImage?) -> Void) { self.complete = complete }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { complete(nil) }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            complete(info[.originalImage] as? UIImage)
        }
    }
}
