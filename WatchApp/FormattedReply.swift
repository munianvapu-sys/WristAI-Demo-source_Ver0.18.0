import SwiftUI
import CoreGraphics
import Foundation

@MainActor
struct FormattedReply: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale
    @Environment(\.legibilityWeight) private var legibilityWeight
    @ScaledMetric(relativeTo: .body) private var inlineSize: CGFloat = 16
    @State private var selectedEquation: SelectedEquation?
    @State private var showsFormulas = false
    private let blocks: [ReplyBlock]
    private let formulas: [String]
    let tint: Color
    private let messageID: UUID?

    init(source: String, tint: Color, messageID: UUID? = nil) {
        self.init(blocks: ReplyFormatting.blocks(source), tint: tint, messageID: messageID)
    }

    init(blocks: [ReplyBlock], tint: Color, messageID: UUID? = nil) {
        self.blocks = blocks
        formulas = ReplyFormatting.mathSources(in: blocks)
        self.tint = tint
        self.messageID = messageID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(blocks.indices, id: \.self) { index in
                if let messageID {
                    blockView(blocks[index]).id("\(messageID.uuidString).\(index)")
                } else {
                    blockView(blocks[index])
                }
            }
            if !formulas.isEmpty {
                Button { showsFormulas = true } label: {
                    Label("查看公式（\(formulas.count)）", systemImage: "function")
                        .font(.footnote)
                }
                .buttonStyle(.bordered).tint(tint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(item: $selectedEquation) { selection in
            NavigationStack { EquationDetail(source: selection.source, tint: tint) }
        }
        .sheet(isPresented: $showsFormulas) {
            NavigationStack {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(formulas.indices, id: \.self) { index in
                            NavigationLink {
                                EquationDetail(source: formulas[index], tint: tint)
                            } label: {
                                Text(Formula.parse(formulas[index])?.inlineText ?? formulas[index])
                                    .font(.system(.callout, design: .serif)).lineLimit(3)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.bordered)
                        }
                    }.padding(.horizontal, 8)
                }
                .navigationTitle("公式").tint(tint)
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: ReplyBlock) -> some View {
        switch block {
        case .paragraph(let source):
            inline(source).font(.body)
        case .heading(let level, let title):
            inline(title)
                .font(level < 3 ? .headline : .callout.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
        case .item(let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker).font(.footnote.weight(.semibold)).foregroundStyle(tint)
                inline(text).font(.body)
            }
        case .quote(let source):
            inline(source)
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.leading, 8)
                .overlay(alignment: .leading) {
                    Capsule().fill(tint.opacity(0.65)).frame(width: 2)
                }
        case .code(let language, let text):
            VStack(alignment: .leading, spacing: 4) {
                if !language.isEmpty {
                    Text(language).font(.caption2).foregroundStyle(.secondary)
                }
                ScrollView(.horizontal) {
                    Text(text).font(.system(.footnote, design: .monospaced))
                        .fixedSize(horizontal: true, vertical: true)
                }
            }
            .padding(8)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        case .equation(let source):
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal) {
                    if let formula = Formula.parse(source) {
                        EquationView(formula: formula)
                            .accessibilityLabel(Text(formula.inlineText))
                    } else {
                        Text(source).font(.system(.footnote, design: .monospaced))
                            .fixedSize(horizontal: true, vertical: true)
                    }
                }
                Button { selectedEquation = SelectedEquation(source: source) } label: {
                    Label("放大查看", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption2)
                }
                .buttonStyle(.bordered).tint(tint)
            }
            .padding(10)
            .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(tint.opacity(contrast == .increased ? 0.8 : 0.2), lineWidth: 0.5)
            }
        case .table(let headers, let rows):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows.indices, id: \.self) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(headers.indices, id: \.self) { column in
                            VStack(alignment: .leading, spacing: 2) {
                                inline(headers[column]).font(.caption2.weight(.semibold))
                                    .foregroundStyle(tint)
                                inline(rows[row][column]).font(.callout)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                }
                if rows.isEmpty {
                    inline(headers.joined(separator: " · ")).font(.callout)
                }
            }
        case .rule:
            Divider()
        }
    }

    private func inline(_ source: String) -> Text {
        var markdown = ""
        var start = source.startIndex
        var formulas: [(token: String, source: String)] = []
        for (index, span) in ReplyFormatting.inlineMathRanges(source).enumerated() {
            let token = "\u{E000}math\(index)\u{E001}"
            markdown.append(contentsOf: source[start..<span.range.lowerBound])
            markdown.append(contentsOf: token)
            start = span.range.upperBound
            formulas.append((token, span.formula))
        }
        markdown.append(contentsOf: source[start...])
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        var value = (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
        let unsafeLinks: [Range<AttributedString.Index>] = value.runs.compactMap { run in
            guard let link = run.link, !["https", "http"].contains(link.scheme?.lowercased() ?? "")
            else { return nil }
            return run.range
        }
        for range in unsafeLinks { value[range].link = nil }
        var result = Text("")
        var cursor = value.startIndex
        for (token, source) in formulas {
            guard let range = value.range(of: token), range.lowerBound >= cursor else { continue }
            result = result + Text(AttributedString(value[cursor..<range.lowerBound]))
            result = result + InlineMathImages.text(source: source, size: inlineSize, scale: displayScale,
                dark: colorScheme == .dark, bold: legibilityWeight == .bold)
            cursor = range.upperBound
        }
        return result + Text(AttributedString(value[cursor..<value.endIndex]))
    }
}

private struct SelectedEquation: Identifiable {
    let id = UUID()
    let source: String
}

private struct EquationDetail: View {
    let source: String
    let tint: Color
    @State private var scale = 1.25
    @State private var showsSource = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if showsSource {
                    Text(source).font(.system(.footnote, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView(.horizontal) {
                        if let formula = Formula.parse(source) {
                            EquationView(formula: formula, zoom: scale)
                                .accessibilityLabel(Text(formula.inlineText))
                        } else {
                            Text(source).font(.system(.callout, design: .monospaced))
                                .fixedSize(horizontal: true, vertical: true)
                        }
                    }.padding(.vertical, 12)
                    Stepper(value: $scale, in: 0.75...2.5, step: 0.25) {
                        Text(scale, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                    }
                    .accessibilityLabel("公式缩放")
                }
                Toggle("LaTeX 源码", isOn: $showsSource)
            }.padding(10)
        }
        .background(.black).navigationTitle("公式详情").tint(tint)
    }
}

@MainActor
private enum InlineMathImages {
    private final class Entry: NSObject {
        let image: CGImage?
        init(_ image: CGImage?) { self.image = image }
    }
    private static let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 64
        cache.totalCostLimit = 6 * 1_024 * 1_024
        return cache
    }()

    static func text(source: String, size: CGFloat, scale: CGFloat, dark: Bool, bold: Bool) -> Text {
        guard let formula = Formula.parse(source) else { return Text(source) }
        if case .text = formula { return Text(formula.inlineText) }
        guard source.count <= 140 else { return Text(formula.inlineText) }
        let key = "\(source)|\(size)|\(scale)|\(dark)|\(bold)" as NSString
        let entry: Entry
        if let existing = cache.object(forKey: key) { entry = existing }
        else {
            let content = EquationView(formula: formula, pointSize: size)
                .foregroundStyle(dark ? Color.white : .black)
                .environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.legibilityWeight, bold ? .bold : .regular)
            let renderer = ImageRenderer(content: content)
            renderer.scale = scale
            let image = renderer.cgImage
            let fits = image.map { CGFloat($0.width) / scale <= 140 && CGFloat($0.height) / scale <= 64 } ?? false
            entry = Entry(fits ? image : nil)
            cache.setObject(entry, forKey: key, cost: entry.image.map { $0.bytesPerRow * $0.height } ?? 1)
        }
        guard let image = entry.image else { return Text(formula.inlineText) }
        let attachment = Image(image, scale: scale, label: Text(formula.inlineText))
        return Text("\(attachment)")
            .baselineOffset(-(CGFloat(image.height) / scale - size) / 2 - size * 0.12)
    }
}

private struct EquationView: View {
    @Environment(\.legibilityWeight) private var legibilityWeight
    let formula: Formula
    var zoom: Double = 1
    var pointSize: CGFloat? = nil
    @ScaledMetric(relativeTo: .body) private var baseSize: CGFloat = 16

    var body: some View {
        render(formula, size: (pointSize ?? baseSize) * CGFloat(zoom))
            .fixedSize(horizontal: true, vertical: true)
            .accessibilityElement(children: .ignore)
    }

    private func render(_ formula: Formula, size: CGFloat) -> AnyView {
        switch formula {
        case .text(let value):
            AnyView(Text(value).font(.system(
                size: ["∑", "∏", "∫", "∬", "∭", "∮", "⋃", "⋂"].contains(value) ? size * 1.35 : size,
                weight: legibilityWeight == .bold ? .semibold : .regular, design: .serif)))
        case .row(let elements):
            AnyView(HStack(spacing: 1) {
                ForEach(elements.indices, id: \.self) { index in
                    render(elements[index], size: size)
                }
            })
        case .fraction(let numerator, let denominator):
            AnyView(VStack(spacing: 2) {
                render(numerator, size: size * 0.85)
                Rectangle().fill(.primary).frame(height: 0.75)
                render(denominator, size: size * 0.85)
            }.fixedSize(horizontal: true, vertical: false))
        case .radical(let expression, let index):
            AnyView(HStack(alignment: .top, spacing: 1) {
                if let index { render(index, size: size * 0.65) }
                delimit(AnyView(VStack(spacing: 1) {
                    Rectangle().fill(.primary).frame(height: 0.75)
                    render(expression, size: size)
                }.fixedSize(horizontal: true, vertical: false)), left: "√", right: "", size: size)
            })
        case .scripts(let base, let lower, let upper):
            if case .text(let name) = base, ["∑", "∏", "⋃", "⋂", "lim", "lim inf", "lim sup", "sup", "inf", "max", "min"].contains(name) {
                render(.stacked(base: base, lower: lower, upper: upper), size: size)
            } else {
                AnyView(HStack(alignment: upper == nil ? .top : lower == nil ? .bottom : .center, spacing: 1) {
                    render(base, size: size)
                    VStack(alignment: .leading, spacing: 0) {
                        if let upper { render(upper, size: size * 0.68) }
                        if let lower { render(lower, size: size * 0.68) }
                    }.offset(y: lower == nil ? -size * 0.30 : upper == nil ? size * 0.40 : 0)
                })
            }
        case .matrix(let rows, let left, let right, let aligned):
            delimit(AnyView(
                Grid(alignment: aligned ? .leading : .center, horizontalSpacing: 8, verticalSpacing: 6) {
                    ForEach(rows.indices, id: \.self) { row in
                        GridRow {
                            ForEach(rows[row].indices, id: \.self) { column in
                                render(rows[row][column], size: size)
                            }
                        }
                    }
                }
            ), left: left, right: right, size: size)
        case .accent(let expression, let name):
            AnyView(VStack(spacing: 1) {
                if name == "underline" { render(expression, size: size) }
                if ["bar", "overline", "underline"].contains(name) {
                    Rectangle().fill(.primary).frame(height: 0.75)
                } else {
                    Text(["vec":"→", "hat":"ˆ", "widehat":"ˆ", "dot":"˙", "ddot":"¨"][name] ?? "")
                        .font(.system(size: size * 0.75, design: .serif))
                        .frame(height: size * 0.45)
                }
                if name != "underline" { render(expression, size: size) }
            }.fixedSize(horizontal: true, vertical: false))
        case .boxed(let expression):
            AnyView(render(expression, size: size).padding(4).overlay {
                RoundedRectangle(cornerRadius: 3).strokeBorder(.primary, lineWidth: 0.75)
            })
        case .delimited(let left, let body, let right):
            delimit(render(body, size: size), left: left, right: right, size: size)
        case .stacked(let base, let lower, let upper):
            AnyView(VStack(spacing: 2) {
                if let upper { render(upper, size: size * 0.65) }
                render(base, size: size)
                if let lower { render(lower, size: size * 0.65) }
            })
        }
    }

    private func delimit(_ content: AnyView, left: String, right: String, size: CGFloat) -> AnyView {
        AnyView(content
            .padding(.leading, left.isEmpty ? 0 : size * 0.6)
            .padding(.trailing, right.isEmpty ? 0 : size * 0.6)
            .overlay(alignment: .leading) { if !left.isEmpty { delimiter(left, size: size) } }
            .overlay(alignment: .trailing) { if !right.isEmpty { delimiter(right, size: size) } })
    }

    private func delimiter(_ symbol: String, size: CGFloat) -> some View {
        GeometryReader { geometry in
            Text(symbol).font(.system(size: size, design: .serif))
                .scaleEffect(x: 1, y: max(1, geometry.size.height / (size * 1.2)))
                .frame(width: geometry.size.width, height: geometry.size.height)
        }.frame(width: size * 0.5)
    }
}
