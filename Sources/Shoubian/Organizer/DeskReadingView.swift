import SwiftUI
import ImageIO

/// 保留正文、图片、表格的原始阅读顺序，编辑与导出继续使用原文。
struct DeskReadingView: View {
    let item: DeskItem
    @State private var passages = [Passage]()

    private struct Block: Identifiable {
        let id: Int
        var text: AttributedString = ""
        var picture: URL?
        var heading = 0
        var marker = ""
        var code = false
        var language: String?
        var quote: Int?
        var table = [[AttributedString]]()
        var alignments = [TextAlignment]()
    }

    private struct Passage: Identifiable {
        let id: Int
        let quote: Int?
        var blocks: [Block]
    }

    private func parse() -> [Passage] {
        guard let document = try? AttributedString(markdown: item.body) else {
            return [Passage(id: 0, quote: nil, blocks: [Block(id: 0, text: AttributedString(item.body))])]
        }
        var result = [Block]()
        var last: Int?
        for run in document.runs {
            let components = run.presentationIntent?.components ?? []
            let quote = components.last { $0.kind == .blockQuote }?.identity
            if let cell = components.first, case let .tableCell(column) = cell.kind,
               let table = components.first(where: { if case .table = $0.kind { true } else { false } }),
               case let .table(columns) = table.kind {
                if last != table.identity {
                    let alignments: [TextAlignment] = columns.map {
                        switch $0.alignment {
                        case .center: .center
                        case .right: .trailing
                        default: .leading
                        }
                    }
                    result.append(Block(id: result.count, quote: quote, alignments: alignments))
                    last = table.identity
                }
                let row = components.compactMap { component -> Int? in
                    switch component.kind {
                    case .tableHeaderRow: return 0
                    case .tableRow(let index): return index
                    default: return nil
                    }
                }.first ?? 0
                let index = result.count - 1
                while result[index].table.count <= row {
                    result[index].table.append(Array(repeating: "", count: columns.count))
                }
                result[index].table[row][column].append(AttributedString(document[run.range]))
                continue
            }

            let identifier = components.first?.identity
            let isNew = result.isEmpty || identifier != last || run.imageURL != nil || result.last?.picture != nil
            if isNew {
                var block = Block(id: result.count, picture: run.imageURL, quote: quote)
                var number: Int?
                for entry in components {
                    switch entry.kind {
                    case let .header(level): block.heading = level
                    case let .listItem(ordinal): number = ordinal
                    case .orderedList: if let number, block.marker.isEmpty { block.marker = "\(number)." }
                    case .unorderedList: if block.marker.isEmpty { block.marker = "•" }
                    case let .codeBlock(language):
                        block.code = true
                        block.language = language
                    default: break
                    }
                }
                if identifier == last { block.marker = "" }
                result.append(block)
                last = identifier
            }
            result[result.count - 1].text.append(AttributedString(document[run.range]))
        }

        var passages = [Passage]()
        for block in result {
            if let quote = block.quote, passages.last?.quote == quote {
                passages[passages.count - 1].blocks.append(block)
            } else {
                passages.append(Passage(id: block.id, quote: block.quote, blocks: [block]))
            }
        }
        return passages
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(passages) { passage in
                if passage.quote != nil {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(passage.blocks) { blockView($0) }
                    }
                    .padding(.leading, 14).padding(.trailing, 11).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(HandworkStyle.softAccent.opacity(0.65), in: HandworkStyle.shape(HandworkStyle.Radius.field))
                    .overlay(alignment: .leading) {
                        Capsule().fill(HandworkStyle.accent).frame(width: 3).padding(.vertical, 5).accessibilityHidden(true)
                    }
                } else if let block = passage.blocks.first {
                    blockView(block)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: item.body, initial: true) { passages = parse() }
    }

    @ViewBuilder private func blockView(_ block: Block) -> some View {
        if !block.table.isEmpty {
            DeskReadingTable(rows: block.table, alignments: block.alignments)
        } else if let url = block.picture {
            DeskInlinePicture(url: url, data: item.images?[url.absoluteString], alt: String(block.text.characters)).id(url)
        } else if block.code {
            DeskCodeBlock(code: String(block.text.characters), language: block.language)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if !block.marker.isEmpty {
                    Text(verbatim: block.marker).monospacedDigit().foregroundStyle(HandworkStyle.inkAccent)
                }
                Text(block.text).font(font(for: block.heading)).foregroundStyle(HandworkStyle.textPrimary)
                    .lineSpacing(block.heading == 0 ? 4 : 2).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(block.heading > 0 ? .isHeader : [])
            }
            .padding(.top, block.id == 0 ? 0 : topSpacing(for: block.heading))
        }
    }

    private func font(for level: Int) -> Font {
        switch level {
        case 1: .system(size: 23, weight: .bold)
        case 2: .system(size: 19, weight: .semibold)
        case 3: .system(size: 16, weight: .semibold)
        case 4...6: HandworkStyle.cardTitle
        default: .system(size: 13.5)
        }
    }

    private func topSpacing(for level: Int) -> CGFloat {
        switch level {
        case 1: 14
        case 2: 10
        case 3...6: 6
        default: 0
        }
    }
}

private struct DeskCodeBlock: View {
    let code: String
    let language: String?
    @State private var copiedAt: Date?
    @Environment(\.displayScale) private var scale

    var body: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                if let language, !language.isEmpty {
                    Text(verbatim: language).font(HandworkStyle.micro).foregroundStyle(HandworkStyle.textSecondary)
                }
                ScrollView(.horizontal) {
                    Text(verbatim: code.hasSuffix("\n") ? String(code.dropLast()) : code)
                        .font(.system(size: 12, design: .monospaced)).lineSpacing(3)
                        .foregroundStyle(HandworkStyle.textPrimary).textSelection(.enabled)
                        .fixedSize(horizontal: true, vertical: true)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
            Button {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                if pasteboard.setString(code, forType: .string) { copiedAt = .now }
            } label: {
                HandworkIcon(copiedAt == nil ? "copy" : "check", size: 12.5)
                    .foregroundStyle(copiedAt == nil ? HandworkStyle.textSecondary : HandworkStyle.inkAccent)
            }
            .buttonStyle(HandworkGhostIconButtonStyle()).controlSize(.small)
            .accessibilityLabel("复制代码").accessibilityValue(copiedAt == nil ? "" : "已复制")
            .help(copiedAt == nil ? "复制代码" : "已复制")
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(HandworkStyle.surfaceElevated, in: shape)
        .overlay { shape.strokeBorder(HandworkStyle.strokeStrong, lineWidth: HandworkStyle.hairline(scale)).allowsHitTesting(false) }
        .onChange(of: code) { copiedAt = nil }
        .task(id: copiedAt) {
            guard copiedAt != nil else { return }
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { copiedAt = nil }
        }
    }
}

private struct DeskReadingTable: View {
    let rows: [[AttributedString]]
    let alignments: [TextAlignment]
    @Environment(\.displayScale) private var scale

    var body: some View {
        ViewThatFits(in: .horizontal) {
            table
            ScrollView(.horizontal) { table.fixedSize(horizontal: true, vertical: false) }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
    }

    private var table: some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.button)
        return Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(rows.indices, id: \.self) { row in
                GridRow {
                    ForEach(rows[row].indices, id: \.self) { column in cell(row: row, column: column) }
                }
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(HandworkStyle.strokeStrong, lineWidth: HandworkStyle.hairline(scale)).allowsHitTesting(false) }
    }

    private func cell(row: Int, column: Int) -> some View {
        let textAlignment = alignments[column]
        let alignment: Alignment = switch textAlignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
        let fill = row == 0 ? HandworkStyle.softAccent : (row.isMultiple(of: 2) ? HandworkStyle.surfaceElevated : HandworkStyle.surface)
        return Text(rows[row][column]).font(HandworkStyle.bodyFont.weight(row == 0 ? .semibold : .regular))
            .foregroundStyle(row == 0 ? HandworkStyle.inkAccent : HandworkStyle.textPrimary)
            .multilineTextAlignment(textAlignment).textSelection(.enabled)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(minWidth: 30, maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .background(fill)
            .overlay(alignment: .trailing) {
                if column < rows[row].count - 1 { HandworkDivider(vertical: true).allowsHitTesting(false) }
            }
            .overlay(alignment: .bottom) {
                if row < rows.count - 1 { HandworkDivider().allowsHitTesting(false) }
            }
            .accessibilityAddTraits(row == 0 ? .isHeader : [])
    }
}

private struct DeskInlinePicture: View {
    let url: URL
    let data: Data?
    let alt: String
    @State private var image: NSImage?
    @State private var loadRemote = false
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var scheme

    private func framed(_ picture: Image) -> some View {
        let shape = HandworkStyle.shape(HandworkStyle.Radius.field)
        return picture.resizable().scaledToFit().clipShape(shape)
            .overlay { shape.strokeBorder(HandworkStyle.strokeStrong, lineWidth: HandworkStyle.hairline(scale)).allowsHitTesting(false) }
            .shadow(color: HandworkStyle.shadowColor(for: scheme), radius: 3, y: 2)
            .accessibilityLabel(alt.isEmpty ? "图片" : alt)
    }

    var body: some View {
        Group {
            if let image {
                framed(Image(nsImage: image)).frame(maxWidth: min(640, image.size.width), maxHeight: 340, alignment: .leading)
            } else if ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
                if loadRemote {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let picture): framed(picture).frame(maxWidth: 640, maxHeight: 340, alignment: .leading)
                        case .failure: Link(destination: url) { HandworkLabel("打开原图", icon: "arrow-up-right", size: 12) }
                        default: ProgressView().controlSize(.small)
                        }
                    }
                } else {
                    DeskPill(title: alt.isEmpty ? "载入远程图片" : "载入图片 · " + alt, icon: "image") { loadRemote = true }
                }
            } else {
                HandworkLabel(alt.isEmpty ? "图片不可用" : alt, icon: "image", size: 12.5).foregroundStyle(HandworkStyle.textSecondary)
            }
        }
        .task(id: data) {
            guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1280,
                    kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { image = nil; return }
            image = NSImage(cgImage: thumbnail, size: .zero)
        }
    }
}
