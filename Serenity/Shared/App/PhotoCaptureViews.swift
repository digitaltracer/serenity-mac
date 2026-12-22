import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

struct CapturePhotoThumbnail: View {
  let photo: CapturePhoto
  let size: CGSize
  var onRemove: (() -> Void)?

  var body: some View {
    Image(decorative: photo.preview, scale: 1)
      .resizable()
      .scaledToFill()
      .frame(width: size.width, height: size.height)
      .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(SerenityPalette.border, lineWidth: 1))
      .accessibilityElement()
      .accessibilityLabel("Attached photo")
      .overlay(alignment: .topTrailing) {
        if let onRemove {
          Button(action: onRemove) {
            Image(systemName: "xmark")
              .font(.system(size: 10, weight: .bold))
              .foregroundStyle(.white)
              .frame(width: 24, height: 24)
              .background(Color.black.opacity(0.72), in: Circle())
              .overlay(Circle().stroke(Color.white.opacity(0.3), lineWidth: 1))
              .frame(width: Self.removeTarget, height: Self.removeTarget)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .hoverCursor(.pointingHand)
          .offset(x: (Self.removeTarget - 12) / 2, y: -(Self.removeTarget - 12) / 2)
          .accessibilityLabel("Remove photo")
        }
      }
  }

#if os(macOS)
  private static let removeTarget: CGFloat = 24
#else
  private static let removeTarget: CGFloat = 44
#endif
}

/// The tasks a photo held, to check before saving. Used by the capture box on Today.
struct PhotoCaptureReviewCard: View {
  @EnvironmentObject private var appState: AppState
  @Binding var preview: PhotoCapturePreview
  var onSaved: () -> Void

  @State private var saving = false

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(preview.items.count == 1 ? "1 task found" : "\(preview.items.count) tasks found")
          .font(SerenityType.sectionTitle)
          .foregroundStyle(SerenityPalette.textPrimary)
        Text("From your \(preview.photoCount == 1 ? "photo" : "photos"). Nothing is saved yet.")
          .font(SerenityType.body)
          .foregroundStyle(SerenityPalette.textSecondary)
      }

      ForEach($preview.items) { $item in
        VoiceCaptureItemRow(item: $item, tasksOnly: true)
      }

      HStack(spacing: 8) {
        Spacer()
        Button("Discard") { appState.pendingPhotoCapture = nil }
          .buttonStyle(SerenitySecondaryButtonStyle())
          .hoverCursor(.pointingHand)
        Button("Save \(preview.items.filter(\.include).count)") {
          saving = true
          Task {
            if await appState.savePendingPhotoCapture() { onSaved() }
            saving = false
          }
        }
        .buttonStyle(SerenityPrimaryButtonStyle())
        .hoverCursor(.pointingHand)
        .disabled(saving || !preview.items.contains(where: \.include))
      }
    }
    .padding(16)
    .background(SerenityPalette.panelBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(SerenityPalette.border, lineWidth: 1)
    )
  }
}

/// Where a dropped, chosen or pasted picture's bytes come from.
enum CapturePhotoSource {
  static func data(at url: URL) -> Data? {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    return try? Data(contentsOf: url)
  }

  static func data(from provider: NSItemProvider) async -> Data? {
    if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
      let data: Data? = await withCheckedContinuation { continuation in
        _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
          continuation.resume(returning: data)
        }
      }
      if let data { return data }
    }
    let url: URL? = await withCheckedContinuation { continuation in
      _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
    }
    guard let url, url.isFileURL else { return nil }
    return data(at: url)
  }

#if os(macOS)
  /// Copied text wins over the picture of it that Word or Excel also puts on the pasteboard. A lone
  /// link does not: browsers add one when copying an image.
  static func data(on pasteboard: NSPasteboard) -> [Data] {
    let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [
      .urlReadingFileURLsOnly: true,
      .urlReadingContentsConformToTypes: [UTType.image.identifier],
    ]) as? [URL] ?? []
    if !files.isEmpty { return files.compactMap(data(at:)) }
    if pasteboard.types?.contains(.fileURL) == true { return [] }

    if let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
      let isLink = !text.contains(where: \.isWhitespace) && ["http", "https"].contains(URL(string: text)?.scheme ?? "")
      guard isLink else { return [] }
    }
    return [NSPasteboard.PasteboardType.png, .tiff].lazy.compactMap(pasteboard.data(forType:)).first.map { [$0] } ?? []
  }
#endif
}
