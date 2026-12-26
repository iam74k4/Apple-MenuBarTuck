import SwiftUI

/// 箱の中で、キーボードやポインタが指しているもの。
@MainActor @Observable
final class Selection {
    var index: Int?
    var dragging: String?
    var shown = false
    var squeezed = false
    var tip = false    // 出し入れのしかたを添える（初めて開いたとき）
    var down = true    // メニューバーの矢印が、下を向いているか
    var update = false // 新しい版がある
}

struct BoxView: View {
    static let shadow: CGFloat = 24

    let shelf: Shelf
    let selection: Selection
    let press: (Shelf.Entry, Bool) -> Void   // true は右クリック
    let drag: (Shelf.Entry) -> Void
    let spread: () -> Void
    let update: () -> Void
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
        if shelf.entries.isEmpty {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: "command").font(.title3).frame(width: 34, height: 34).background(.primary.opacity(0.14), in: .rect(cornerRadius: 9))
                    Image(systemName: "plus").font(.callout).foregroundStyle(.secondary)
                    Image(systemName: "cloud.fill").font(.title3)
                    Image(systemName: "arrow.right").font(.callout).foregroundStyle(.secondary)
                    Image(systemName: "chevron.backward.2").font(.title3).rotationEffect(.degrees(selection.down ? -90 : 0))   // メニューバーに見えている向き
                }.accessibilityHidden(true)
                Text("⌘を押しながら、アイコンを\n矢印へドラッグすると、しまえます").multilineTextAlignment(.center)
                if selection.update {
                    Divider()
                    Button("アップデートがあります…", action: update).controlSize(.small)
                }
            }.padding(.horizontal, 20).padding(.vertical, 8)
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
                if selection.update {
                    Divider()
                    Button("アップデートがあります…", action: update).controlSize(.small)
                }
                if selection.tip {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        tip("しまう", "⌘を押しながら矢印へドラッグ")
                        tip("出す", "箱からメニューバーへドラッグ")
                    }
                }
            }
        }
    }

    private func tip(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.callout.weight(.semibold))
            Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.frame(width: 172, alignment: .leading)   // 1行に収まる幅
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
            ZStack {
                Image(nsImage: glyph.base).resizable()
                if let color = glyph.color { Image(nsImage: color).resizable() }
            }
            .frame(width: glyph.size.width, height: glyph.size.height)
        } else { Image(systemName: "app.dashed") }
    }
}
