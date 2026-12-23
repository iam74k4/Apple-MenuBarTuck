import SwiftUI

/// 箱の中で、キーボードやポインタが指しているもの。
@MainActor @Observable
final class Selection { var index: Int?; var dragging: String?; var shown = false; var squeezed = false }

struct BoxView: View {
    static let shadow: CGFloat = 24

    let shelf: Shelf
    let selection: Selection
    let press: (Shelf.Entry, Bool) -> Void   // true は右クリック
    let drag: (Shelf.Entry) -> Void
    let grant: () -> Void
    let grantIcons: () -> Void
    let spread: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        content
            .padding(9)
            .fixedSize()
            .glassEffect(.regular, in: .rect(cornerRadius: 21))   // 中の角丸 12 ＋ 余白 9
            .scaleEffect(selection.shown || still ? 1 : 0.88, anchor: .top)   // 「«」から出てきて、「«」へ戻る
            .opacity(selection.shown ? 1 : 0)
            .padding(Self.shadow)
    }

    @ViewBuilder private var content: some View {
        if !shelf.trusted {
            VStack(alignment: .leading, spacing: 8) {
                Text("許可が必要です").font(.headline)
                note("アイコンをしまって押すために「アクセシビリティ」を、同じ絵で出すために「画面収録」を使います。画面は保存も送信もしません。", width: 250)
                Button("許可の画面を開く", action: grant).buttonStyle(.glassProminent)
            }.padding(8)
        } else if shelf.entries.isEmpty {
            note("しまったアイコンはありません。\n⌘を押しながら、メニューバーのアイコンを「«」へドラッグします。", width: 250).padding(8)
        } else {
            VStack(spacing: 8) {
                let columns = Layout.columns(for: shelf.entries.count)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(Layout.cell), spacing: Layout.gap), count: columns), spacing: Layout.gap) {
                    ForEach(Array(shelf.entries.enumerated()), id: \.element.id) { index, entry in
                        Cell(entry: entry, selected: selection.index == index, pressed: shelf.pressing == entry.id,
                             dragged: selection.dragging == entry.id, press: { press(entry, $0) }, drag: { drag(entry) })
                            .onHover { if $0 { selection.index = index } else if selection.index == index { selection.index = nil } }
                    }
                }.fixedSize()
                if selection.squeezed {
                    // Wi-Fi など、箱に出せないものまで macOS が畳んでいるとき
                    Divider()
                    Button("ほかのアイコンも表示", action: spread).controlSize(.small)
                }
                if !shelf.canSeeIcons {
                    Divider()
                    note("メニューバーと同じ絵で出すには、「画面収録」の許可が必要です。", width: 160)
                    Button("許可する…", action: grantIcons).controlSize(.small)
                }
            }
        }
    }

    private func note(_ text: String, width: CGFloat) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .frame(width: width, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }
}

private struct Cell: View {
    let entry: Shelf.Entry
    let selected: Bool
    let pressed: Bool
    let dragged: Bool
    let press: (Bool) -> Void
    let drag: () -> Void

    var body: some View {
        glyph
            .foregroundStyle(.primary)
            .frame(width: Layout.cell, height: Layout.cell)
            .background(.primary.opacity(pressed ? 0.22 : selected ? 0.12 : 0), in: .rect(cornerRadius: 12))
            .contentShape(.rect)
            .opacity(dragged ? 0.3 : 1)
            .onTapGesture { press(false) }
            .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { _ in if !dragged { drag() } })
            .help(entry.name)
            .accessibilityElement().accessibilityLabel(entry.name).accessibilityAddTraits(.isButton).accessibilityAction { press(false) }
            .accessibilityAction(named: "右クリック") { press(true) }
    }

    @ViewBuilder private var glyph: some View {
        if let glyph = entry.glyph {
            let fits = glyph.base.isTemplate && glyph.base.size.width <= Layout.cell
            ZStack {
                Image(nsImage: glyph.base).resizable()
                if let color = glyph.color { Image(nsImage: color).resizable() }
            }
            .aspectRatio(glyph.base.size, contentMode: .fit)
            .frame(width: fits ? glyph.base.size.width : 22, height: fits ? glyph.base.size.height : 22)
        } else { Image(systemName: "app.dashed") }
    }
}
