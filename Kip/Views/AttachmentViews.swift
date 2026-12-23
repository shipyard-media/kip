import KipKit
import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The + beside the message field: Photo Library, Take Photo on iPhone and iPad, and Files.
struct AttachButton: View {
    /// How many more the message can take.
    var remaining: Int
    var onAdd: ([IncomingItem]) -> Void

    @State private var choosingPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var choosingFiles = false
    #if os(iOS)
    @State private var takingPhoto = false
    #endif

    var body: some View {
        Menu {
            Button("Photo Library", systemImage: "photo.on.rectangle") { choosingPhotos = true }
            #if os(iOS)
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Take Photo", systemImage: "camera") { takingPhoto = true }
            }
            Button("Choose Files", systemImage: "folder") { choosingFiles = true }
            #else
            Button("Choose Files…", systemImage: "folder") { choosingFiles = true }
            #endif
        } label: {
            Image(systemName: "plus")
                .font(.body.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 32)
                .background(Color.secondary.opacity(0.15), in: Circle())
                #if os(iOS)
                // Apple's minimum for something you tap.
                .frame(width: 44, height: 44)
                #endif
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(remaining <= 0)
        .help("Add Photos and Files")
        .accessibilityLabel("Add Photos and Files")
        // Photos sends what you pick without Kip seeing the rest of your library, so Kip never
        // asks for access to it. `.compatible` has Photos hand over JPEGs rather than HEIC,
        // and videos in a format every device plays.
        .photosPicker(isPresented: $choosingPhotos, selection: $photos, maxSelectionCount: max(1, remaining),
                      matching: .any(of: [.images, .videos]), preferredItemEncoding: .compatible)
        .onChange(of: photos) { _, picked in
            guard !picked.isEmpty else { return }
            onAdd(picked.map(IncomingItem.photo))
            photos = []
        }
        .fileImporter(isPresented: $choosingFiles, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                onAdd(urls.map(IncomingItem.file))
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $takingPhoto) {
            CameraPicker { data in
                onAdd([.data(data, name: String(localized: "Photo") + ".jpg", type: .jpeg)])
            }
            .ignoresSafeArea()
        }
        #endif
    }
}

/// What you've added to the message, above the text, each with a button to take it out again.
struct AttachmentTray: View {
    @Binding var attachments: [OutgoingAttachment]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(attachments) { attachment in
                    PendingAttachment(attachment: attachment) {
                        withAnimation(.snappy) {
                            attachments.removeAll { $0.id == attachment.id }
                        }
                    }
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)
        }
    }
}

private struct PendingAttachment: View {
    let attachment: OutgoingAttachment
    var onRemove: () -> Void

    var body: some View {
        preview
            .padding(.top, 6)
            .padding(.trailing, 6)
            .overlay(alignment: .topTrailing) {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.black.opacity(0.55))
                }
                .buttonStyle(.plain)
                .help("Remove")
                .accessibilityLabel(Text("Remove \(attachment.name)"))
            }
    }

    @ViewBuilder
    private var preview: some View {
        if let data = attachment.thumbnail, let image = Image(data: data) {
            image
                .resizable()
                .scaledToFill()
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    if attachment.kind == .video { PlayGlyph(size: 22) }
                }
                .accessibilityLabel(Text(attachment.name))
        } else {
            FileChip(name: attachment.name, type: attachment.type, size: attachment.data.count)
                .frame(maxWidth: 200, minHeight: 64)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

/// A file: its kind's symbol, its name, and its size.
struct FileChip: View {
    let name: String
    let type: String
    let size: Int

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: FileSymbol.name(for: type))
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

/// A white play button on a dark disc, over a video's first frame.
struct PlayGlyph: View {
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.white)
            .offset(x: size * 0.04)
            .frame(width: size, height: size)
            .background(.black.opacity(0.45), in: Circle())
            .accessibilityHidden(true)
    }
}

/// Photos, videos and files in a message, yours or the agent's: photos as pictures, videos as
/// their first frame with a play button, files as chips. Tap one to open it in Quick Look,
/// which plays a video full screen and lets you share or save anything.
struct MessageAttachments: View {
    @Environment(ChatStore.self) private var store
    let attachments: [Attachment]
    let conv: String?
    var run: String? = nil
    let isMine: Bool
    var isSending = false

    @State private var looking: URL?

    var body: some View {
        VStack(alignment: isMine ? .trailing : .leading, spacing: 4) {
            ForEach(attachments) { attachment in
                if !isMine, attachment.isHTMLPage, let conv {
                    PreviewCard(preview: attachment.asAgentPreview(in: conv, run: run), conv: conv)
                } else {
                    Button {
                        open(attachment)
                    } label: {
                        if attachment.isImage {
                            photo(attachment)
                        } else if attachment.isVideo {
                            video(attachment)
                        } else {
                            FileChip(name: attachment.displayName, type: attachment.type, size: attachment.size)
                                .foregroundStyle(isMine ? Color.white : Color.primary)
                                .background(isMine ? Color.accentColor : Color("IncomingBubble"),
                                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                    }
                    .buttonStyle(.plain)
                    .opacity(isSending ? 0.7 : 1)
                    .accessibilityHint("Opens it")
                }
            }
        }
        .quickLookPreview($looking)
    }

    @ViewBuilder
    private func photo(_ attachment: Attachment) -> some View {
        if let data = store.thumbnails[attachment.id], let image = Image(data: data) {
            image
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 240, maxHeight: 240)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityLabel(Text(attachment.displayName))
        } else {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.secondary.opacity(0.15))
                .frame(width: 180, height: 135)
                .overlay {
                    Image(systemName: "photo")
                        .font(.title)
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel(Text(attachment.displayName))
                // Tries again once the Mac is back, so a picture shown while offline fills in.
                .task(id: "\(attachment.id)|\(store.isConnected)") {
                    if let conv { await store.loadPreview(of: attachment, in: conv) }
                }
        }
    }

    @ViewBuilder
    private func video(_ attachment: Attachment) -> some View {
        Group {
            if let data = store.thumbnails[attachment.id], let image = Image(data: data) {
                image
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 240, maxHeight: 240)
            } else {
                Rectangle()
                    .fill(Color.secondary.opacity(0.25))
                    .frame(width: 200, height: 150)
                    .task(id: "\(attachment.id)|\(store.isConnected)") {
                        if let conv { await store.loadPreview(of: attachment, in: conv) }
                    }
            }
        }
        .overlay { PlayGlyph() }
        .overlay(alignment: .bottomLeading) {
            if store.thumbnails[attachment.id] == nil {
                Text(attachment.sizeText)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.45), in: Capsule())
                    .padding(8)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(Text(attachment.displayName))
        .accessibilityAddTraits(.startsMediaSession)
    }

    private func open(_ attachment: Attachment) {
        guard let conv else { return }
        Task {
            if let url = await QuickLookFile.copy(of: attachment, in: conv, store: store) { looking = url }
        }
    }
}

/// A copy on this device of something from a conversation, ready for Quick Look and Share:
/// a photo or file in a message, or a file in the inspector. When it can't be had, the store's
/// alert says why and the result is nil.
@MainActor
enum QuickLookFile {
    static func copy(of attachment: Attachment, in conv: String, store: ChatStore) async -> URL? {
        do {
            let url = try await store.file(for: attachment, in: conv)
            // A big video's first frame only comes once it's been fetched.
            if attachment.isVideo { await store.loadPoster(of: attachment, in: conv) }
            return url
        } catch {
            store.alert = message(for: error)
            return nil
        }
    }

    static func copy(of asset: ConversationAsset, in conv: String, store: ChatStore) async -> URL? {
        #if os(macOS)
        // On the Mac that has it, the file itself: nothing to fetch.
        if let local = localFile(for: asset) { return local }
        #endif
        if let attachment = asset.attachment { return await copy(of: attachment, in: conv, store: store) }
        do {
            return try await store.file(for: asset, in: conv)
        } catch {
            store.alert = message(for: error)
            return nil
        }
    }

    #if os(macOS)
    /// The file on this Mac's disk, when the agent runs here and it's still there.
    static func localFile(for asset: ConversationAsset) -> URL? {
        var isFolder: ObjCBool = false
        guard let path = asset.absolutePath, path.hasPrefix("/"),
              FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), !isFolder.boolValue else { return nil }
        return URL(fileURLWithPath: path)
    }
    #endif

    private static func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

#if os(iOS)
/// The camera, for Take Photo. Hands back a JPEG; Kip resizes it like any other photo.
struct CameraPicker: UIViewControllerRepresentable {
    var onTaken: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.9) {
                parent.onTaken(data)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
#endif

#if os(macOS)
/// ⌘V in the message field with a photo or file on the clipboard adds it to the message.
/// Plain text still pastes as text. (A text field would otherwise ignore the picture, and
/// write a copied file out as its path.)
struct PasteAttachments: ViewModifier {
    /// Whether your Mac takes photos and files at all.
    var canAttach: Bool
    /// Whether the message field has the keyboard, so ⌘V is meant for it.
    var isFocused: Bool
    @Binding var text: String
    var onPaste: ([IncomingItem]) -> Void
    @State private var monitor = Monitor()

    func body(content: Content) -> some View {
        content
            .onAppear {
                monitor.isActive = canAttach && isFocused
                monitor.onPaste = onPaste
                monitor.start()
            }
            .onChange(of: canAttach && isFocused) { _, active in monitor.isActive = active }
            // However the paste got in (⌘V, Edit > Paste, the field's own menu), copied files
            // never stay in the message as their paths: take the text back out and attach them.
            .onChange(of: text) { old, new in
                guard canAttach, let files = monitor.pastedFiles(old: old, new: new) else { return }
                text = files.text
                if let items = files.items { onPaste(items) }
            }
            .onDisappear { monitor.stop() }
    }

    @MainActor
    final class Monitor {
        var isActive = false
        var onPaste: (([IncomingItem]) -> Void)?
        private var token: Any?
        /// The clipboard's change count when its files were last attached, so one paste
        /// never attaches them twice.
        private var attachedChange: Int?
        /// The clipboard's file URLs, read once per change rather than on every keystroke.
        private var seenChange: Int?
        private var seenFiles: [URL] = []

        func start() {
            guard token == nil else { return }
            // Key events arrive on the main thread.
            token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) ?? event }
            }
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            let pasteboard = NSPasteboard.general
            guard isActive,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "v",
                  let items = Self.attachments(on: pasteboard)
            else { return event }
            attachedChange = pasteboard.changeCount
            onPaste?(items)
            // The whole paste is Kip's: nothing goes on to the field.
            return nil
        }

        func stop() {
            if let token { NSEvent.removeMonitor(token) }
            token = nil
        }

        /// When the field's text just changed by pasting the clipboard's files as text: the
        /// text without them, and the files to attach unless ⌘V already attached them.
        func pastedFiles(old: String, new: String) -> (text: String, items: [IncomingItem]?)? {
            // Typing adds a letter at a time; only a paste adds a whole path at once.
            guard new.count - old.count > 1 else { return nil }
            let pasteboard = NSPasteboard.general
            let change = pasteboard.changeCount
            if seenChange != change {
                seenChange = change
                seenFiles = Self.fileURLs(on: pasteboard)
            }
            guard let text = PastedFiles.textWithout(seenFiles, old: old, new: new) else { return nil }
            if attachedChange == change { return (text, nil) }
            attachedChange = change
            return (text, seenFiles.map(IncomingItem.file))
        }

        static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
            pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        }

        static func attachments(on pasteboard: NSPasteboard) -> [IncomingItem]? {
            let urls = fileURLs(on: pasteboard)
            if !urls.isEmpty { return urls.map(IncomingItem.file) }
            if pasteboard.string(forType: .string) != nil { return nil }
            if let png = pasteboard.data(forType: .png) { return [.data(png, name: nil, type: .png)] }
            if let tiff = pasteboard.data(forType: .tiff) { return [.data(tiff, name: nil, type: .tiff)] }
            return nil
        }
    }
}
#endif
