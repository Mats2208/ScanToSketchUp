import SwiftUI

/// In-app viewer for a bundled legal markdown document (Privacy Policy / Terms). Apple
/// requires these to be reachable from within the app. Parses the markdown into blocks
/// (headings, paragraphs, bullets, dividers, tables) — joining hard-wrapped source lines
/// back into flowing paragraphs so it reads cleanly.
struct LegalDocumentView: View {
    let title: String
    let resource: String   // bundled markdown file name, without extension

    private var blocks: [Block] { Self.parse(loadMarkdown()) }

    private func loadMarkdown() -> String {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "No se pudo cargar el documento."
        }
        return text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.md) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    view(for: block)
                }
            }
            .padding(Space.lg)
            .padding(.bottom, Space.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(AppColor.canvas.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .textSelection(.enabled)
    }

    // MARK: - Rendering

    @ViewBuilder private func view(for block: Block) -> some View {
        switch block {
        case .h1(let t):
            Text(t).font(AppFont.title).foregroundStyle(AppColor.textPrimary).padding(.top, Space.sm)
        case .h2(let t):
            Text(t).font(AppFont.headline).foregroundStyle(AppColor.textPrimary).padding(.top, Space.sm)
        case .h3(let t):
            Text(t).font(AppFont.subheadline).fontWeight(.semibold).foregroundStyle(AppColor.textPrimary)
        case .paragraph(let t):
            inline(t)
        case .bullet(let t):
            HStack(alignment: .top, spacing: Space.sm) {
                Text("•").foregroundStyle(AppColor.accent)
                inline(t)
            }
        case .divider:
            Rectangle().fill(AppColor.separator).frame(height: 1).padding(.vertical, Space.xs)
        case .tableRow(let cells):
            Text(cells.joined(separator: "  ·  "))
                .font(AppFont.caption).foregroundStyle(AppColor.textSecondary)
        }
    }

    private func inline(_ s: String) -> some View {
        let attributed = (try? AttributedString(
            markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
        return Text(attributed).font(AppFont.callout).foregroundStyle(AppColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Parsing

    enum Block {
        case h1(String), h2(String), h3(String)
        case paragraph(String), bullet(String)
        case divider
        case tableRow([String])
    }

    /// Group hard-wrapped lines into blocks. A blank line ends a paragraph/bullet;
    /// headings, dividers and table rows are standalone.
    private static func parse(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph = ""        // accumulating plain paragraph
        var bullet: String?       // accumulating a bullet's wrapped lines

        func flush() {
            if let b = bullet { blocks.append(.bullet(b.trimmingCharacters(in: .whitespaces))); bullet = nil }
            let p = paragraph.trimmingCharacters(in: .whitespaces)
            if !p.isEmpty { blocks.append(.paragraph(p)) }
            paragraph = ""
        }

        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush() }
            else if line.hasPrefix("# ") { flush(); blocks.append(.h1(String(line.dropFirst(2)))) }
            else if line.hasPrefix("## ") { flush(); blocks.append(.h2(String(line.dropFirst(3)))) }
            else if line.hasPrefix("### ") { flush(); blocks.append(.h3(String(line.dropFirst(4)))) }
            else if line == "---" { flush(); blocks.append(.divider) }
            else if line.hasPrefix("|") {
                flush()
                let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                // Skip markdown separator rows like |---|---|.
                if !cells.allSatisfy({ $0.allSatisfy { $0 == "-" || $0 == ":" } }) {
                    blocks.append(.tableRow(cells))
                }
            }
            else if line.hasPrefix("- ") {
                flush()
                bullet = String(line.dropFirst(2))
            }
            else if bullet != nil {
                bullet! += " " + line   // continuation of a wrapped bullet
            }
            else {
                paragraph += paragraph.isEmpty ? line : " " + line
            }
        }
        flush()
        return blocks
    }
}
