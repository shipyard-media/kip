import KipKit
import SwiftUI

/// Where a long answer's document is: the reply it's in, by what stays the same when the
/// conversation's saved messages come in again.
struct DocumentPlace: Hashable, Identifiable {
    var message: String
    var run: String?
    var title: String
    var conv: String

    var id: Self { self }

    init(message: ChatMessage, title: String, conv: String) {
        self.message = message.id
        run = message.run
        self.title = title
        self.conv = conv
    }
}

/// The card under a short answer that opens the whole of it (kip#230), as quiet as a table's.
struct DocumentCard: View {
    @Environment(PreviewOpener.self) private var opener
    @Environment(\.openDocumentBeside) private var openBeside
    let document: ReplyDocument
    let place: DocumentPlace
    let isWriting: Bool

    private static let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    var body: some View {
        Button {
            if let openBeside { openBeside(place) } else { opener.document = place }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "doc.text")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(document.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Text(isWriting ? String(localized: "Writing\u{2026}") : document.length)
                        #if os(macOS)
                        .font(.subheadline)
                        #else
                        .font(.caption)
                        #endif
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: Self.shape)
            .overlay { Self.shape.strokeBorder(.separator, lineWidth: 0.5) }
            .contentShape(Self.shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Document: \(document.title)"))
        .accessibilityValue(Text(isWriting ? String(localized: "Writing\u{2026}") : document.length))
        .accessibilityIdentifier("documentCard")
    }
}

private extension ReplyDocument {
    /// "3 minute read"
    var length: String { String(localized: "\(minutes) minute read") }
}

/// What's left of a document's card once Kip has written a newer version of it, as for a page.
struct OlderDocumentLine: View {
    let title: String
    let showNewest: () -> Void

    var body: some View {
        Button(action: showNewest) {
            HStack(spacing: 10) {
                Image(systemName: "doc.text")
                    .font(.footnote)
                Text("Before your change")
                    .font(.subheadline)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(title), before your change"))
        .accessibilityHint(Text("Goes to the newest version."))
    }
}

/// A document open to read, in Kip's one look for them: full screen on iPhone, beside the
/// conversation on the Mac. It fills in while Kip is still writing it.
struct DocumentViewer: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let place: DocumentPlace
    /// Set where it has a bar of its own, beside the conversation or on a sheet.
    var onClose: (() -> Void)?

    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 28
    /// What it showed last, for the moment the conversation loads again.
    @State private var kept: ReplyDocument?

    /// The reply as it is now. Its id changes when the saved conversation takes its place.
    private var message: ChatMessage? {
        let replies = (store.messages[place.conv] ?? []).filter(ReplySegments.isReplyText)
        return replies.first { $0.id == place.message } ?? replies.last { message in
            message.run == place.run && self.document(in: message)?.title == place.title
        }
    }

    private func document(in message: ChatMessage) -> ReplyDocument? {
        ReplyDocument.find(in: message.text, isWriting: message.status == .streaming)?.document
    }

    var body: some View {
        let message = message
        let document = message.flatMap { self.document(in: $0) } ?? kept
        let isWriting = message?.status == .streaming
        Group {
            if let onClose {
                VStack(spacing: 0) {
                    bar(document, close: onClose)
                    Divider()
                    page(document, isWriting: isWriting)
                }
            } else {
                #if os(iOS)
                NavigationStack {
                    page(document, isWriting: isWriting)
                        .solidTitleBar()
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { dismiss() }
                            }
                            ToolbarItem(placement: .primaryAction) { share(document) }
                        }
                }
                #else
                page(document, isWriting: isWriting)
                #endif
            }
        }
        .onChange(of: document, initial: true) { _, now in kept = now }
    }

    private func page(_ document: ReplyDocument?, isWriting: Bool) -> some View {
        ScrollView {
            if let document {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(document.title)
                            .font(.system(size: titleSize, weight: .bold))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text(isWriting ? String(localized: "Writing\u{2026}") : document.length)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    RichText(text: document.text, isDocument: true)
                        .font(.body)
                        .tint(Color.accentColor)
                }
                #if os(macOS)
                .textSelection(.enabled)
                #endif
                // About as many letters on a line as a book has.
                .frame(maxWidth: 640, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity)
            } else {
                ContentUnavailableView("This answer isn\u{2019}t in the conversation anymore", systemImage: "doc.text")
                    .padding(.top, 80)
            }
        }
        .background(.background)
        .accessibilityIdentifier("documentPage")
    }

    private func bar(_ document: ReplyDocument?, close: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Text(document?.title ?? place.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .accessibilityHidden(true)
            Spacer(minLength: 8)
            Group {
                share(document)
                Button("Close", systemImage: "xmark", action: close)
                    .help("Close")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            #if os(iOS)
            .frame(minWidth: 44, minHeight: 44)
            #endif
        }
        .padding(.horizontal, 12)
        #if os(macOS)
        .padding(.vertical, 8)
        #endif
        .background(.bar)
    }

    @ViewBuilder
    private func share(_ document: ReplyDocument?) -> some View {
        if let document {
            ShareLink(item: document.whole, subject: Text(document.title))
        }
    }
}
