import AppKit
import QuickLookThumbnailing
import SwiftUI

/// One Info window's file: what's read about it, a folder's total once it's added up,
/// and a preview. Everything slow happens off the main thread.
@MainActor
final class ItemInfoModel: ObservableObject {
    let url: URL
    let icon: NSImage
    /// Files get a preview. Folders and packages such as apps show their icon in the
    /// header, and a preview of an app would only be that icon again.
    let showsPreview: Bool
    /// Nil until read, and if the file can't be read (`isUnreadable`).
    @Published private(set) var info: FileInfo?
    @Published private(set) var isUnreadable = false
    /// A folder's or package's contents added up. Nil while counting.
    @Published private(set) var total: FolderTotal?
    @Published private(set) var preview: NSImage?

    private var measuring: Task<FolderTotal, Never>?

    init(url: URL) {
        self.url = url
        icon = NSWorkspace.shared.icon(forFile: url.path)
        showsPreview = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true
    }

    func load() {
        let url = url
        Task {
            guard let info = await Task.detached(operation: { FileInfo.read(url) }).value else {
                isUnreadable = true
                return
            }
            self.info = info
            if info.isFolder || info.isPackage {
                let measuring = Task.detached(priority: .utility) {
                    FolderTotal.measure(url, isCancelled: { Task.isCancelled })
                }
                self.measuring = measuring
                let total = await measuring.value
                if !measuring.isCancelled { self.total = total }
            }
        }
        if showsPreview {
            Task { preview = await Self.thumbnail(of: url) }
        }
    }

    /// The window closed: stop adding up a big folder.
    func stop() {
        measuring?.cancel()
    }

    private static func thumbnail(of url: URL) async -> NSImage? {
        let request = QLThumbnailGenerator.Request(fileAt: url,
                                                   size: ItemInfoView.previewSize,
                                                   scale: 2,
                                                   representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
    }
}

/// Polka's Get Info window, after Finder's: the icon and name, then General (kind,
/// size, where, dates, version, tags) and a preview. Read-only, but the values can be selected and copied.
struct ItemInfoView: View {
    @ObservedObject var model: ItemInfoModel

    static let width: CGFloat = 340
    static let previewSize = CGSize(width: 300, height: 190)
    private static let iconSide: CGFloat = 48

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if model.isUnreadable {
                Divider()
                Text("Polka couldn't read this item. It may have been moved or deleted.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let info = model.info {
                Divider()
                section("General", rows: generalRows(info))
                if model.showsPreview {
                    Divider()
                    previewSection
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 18)
        .frame(width: Self.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(nsImage: model.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: Self.iconSide, height: Self.iconSide)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.info?.name ?? model.url.lastPathComponent)
                    .font(.headline)
                    .lineLimit(3)
                    .textSelection(.enabled)
                if let line = subtitle {
                    Text(line)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// "PDF document · 16 KB".
    private var subtitle: String? {
        guard let info = model.info else { return nil }
        let bytes = info.bytes ?? model.total?.bytes
        guard let bytes else { return info.kind }
        return "\(info.kind) · \(FileInfo.shortSize(bytes))"
    }

    // MARK: - Sections

    private struct Row: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    private func section(_ title: String, rows: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 5) {
                ForEach(rows) { row in
                    GridRow {
                        Text(row.label + ":")
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.trailing)
                        Text(row.value)
                            .textSelection(.enabled)
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .font(.callout)
        }
    }

    private func generalRows(_ info: FileInfo) -> [Row] {
        var rows = [Row(label: "Kind", value: info.kind), Row(label: "Size", value: sizeValue(info))]
        rows.append(Row(label: "Where", value: info.whereText))
        if let created = info.created { rows.append(Row(label: "Created", value: Self.date(created))) }
        if let modified = info.modified { rows.append(Row(label: "Modified", value: Self.date(modified))) }
        if let opened = info.lastOpened { rows.append(Row(label: "Last opened", value: Self.date(opened))) }
        if let version = info.version { rows.append(Row(label: "Version", value: version)) }
        if !info.tags.isEmpty { rows.append(Row(label: "Tags", value: info.tags.joined(separator: ", "))) }
        return rows
    }

    private func sizeValue(_ info: FileInfo) -> String {
        if info.isFolder || info.isPackage {
            guard let total = model.total else { return "Calculating…" }
            return FileInfo.sizeText(bytes: total.bytes, onDisk: total.bytesOnDisk,
                                     items: info.isFolder ? total.items : nil)
        }
        return FileInfo.sizeText(bytes: info.bytes ?? 0, onDisk: info.bytesOnDisk ?? 0)
    }

    /// "Tuesday, December 2, 2026 at 10:42 AM", in the Mac's own language and format.
    private static func date(_ date: Date) -> String {
        date.formatted(date: .complete, time: .shortened)
    }

    // MARK: - Preview

    /// Always the same height, so the window doesn't jump when the preview arrives.
    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Preview")
                .font(.subheadline.weight(.semibold))
            Group {
                if let preview = model.preview {
                    Image(nsImage: preview)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                } else {
                    Image(nsImage: model.icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 96, height: 96)
                }
            }
            .frame(width: Self.previewSize.width, height: Self.previewSize.height)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Preview")
        }
    }
}
