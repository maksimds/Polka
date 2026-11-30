import SwiftUI

/// What the help window shows: the topic picked and the sidebar's search. A class, so
/// the Help menu can turn to a topic or a search while the window is open.
@MainActor
final class HelpModel: ObservableObject {
    @Published var selection: HelpTopic.ID? = HelpTopic.all.first?.id
    @Published var query = ""
}

/// Polka Help: the topics in a sidebar, the picked one's page beside it.
struct HelpView: View {
    @ObservedObject var model: HelpModel

    static let minSize = CGSize(width: 680, height: 460)

    var body: some View {
        NavigationSplitView {
            List(HelpTopic.search(model.query), selection: $model.selection) { topic in
                Label(topic.title, systemImage: topic.symbol)
                    .tag(topic.id)
            }
            // Wide enough for the longest title, which the column's ideal width alone
            // didn't get it in an AppKit window.
            .frame(minWidth: 250)
            .navigationSplitViewColumnWidth(min: 250, ideal: 250, max: 320)
            .searchable(text: $model.query, placement: .sidebar, prompt: "Search Help")
            .overlay {
                if HelpTopic.search(model.query).isEmpty {
                    Text("No Results")
                        .foregroundStyle(.secondary)
                }
            }
        } detail: {
            if let id = model.selection, let topic = HelpTopic.topic(id) {
                HelpPage(topic: topic)
                    // A fresh scroll view for each topic, so a new page starts at its top.
                    .id(topic.id)
            } else {
                Text("Choose a topic")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: Self.minSize.width, minHeight: Self.minSize.height)
    }
}

/// One topic's page, at a comfortable reading width.
private struct HelpPage: View {
    let topic: HelpTopic

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text(topic.title)
                } icon: {
                    Image(systemName: topic.symbol)
                        .foregroundStyle(.tint)
                }
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
                Text(topic.summary)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 6)
                ForEach(Array(topic.blocks.enumerated()), id: \.offset) { _, block in
                    HelpBlockView(block: block)
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
        .navigationTitle(topic.title)
    }
}

private struct HelpBlockView: View {
    let block: HelpBlock

    var body: some View {
        switch block {
        case .heading(let text):
            Text(text)
                .font(.title3.weight(.semibold))
                .padding(.top, 10)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            Text(Self.markdown(text))
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
        case .bullets(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items, id: \.self) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                            .foregroundStyle(.secondary)
                        Text(Self.markdown(item))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.leading, 4)
        case .shortcuts(let shortcuts):
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                ForEach(shortcuts, id: \.self) { shortcut in
                    GridRow {
                        // The same width in every section, so the keys line up down the page.
                        KeyCaps(keys: shortcut.keys)
                            .frame(minWidth: 96, alignment: .trailing)
                            .gridColumnAlignment(.trailing)
                        Text(shortcut.action)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    /// `**bold**` for what you click. Text that isn't valid Markdown shows as it is.
    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }
}

/// A shortcut drawn as keys on a light rounded block, like the ones in macOS's own
/// help. Keys apart by two spaces ("⌘1  ⌘2") each get a block.
private struct KeyCaps: View {
    let keys: String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(keys.components(separatedBy: "  "), id: \.self) { key in
                Text(key)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.quaternary))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.separator))
            }
        }
        .accessibilityElement(children: .combine)
    }
}
