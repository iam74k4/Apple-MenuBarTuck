import SwiftUI

struct BoxView: View {
    let shelf: Shelf
    let press: (Shelf.Entry) -> Void
    let takeOut: (Shelf.Entry) -> Void
    let grant: () -> Void
    let grantIcons: () -> Void

    var body: some View {
        content
            .padding(9)
            .fixedSize()
            .glassEffect(.regular, in: .rect(cornerRadius: 22))
            .padding(24)   // 影のぶん
    }

    @ViewBuilder private var content: some View {
        if !shelf.trusted {
            VStack(alignment: .leading, spacing: 8) {
                Text("許可が必要です").font(.headline)
                Text("アイコンをしまって押すために、「アクセシビリティ」と「画面収録」を使います。画面収録は、アイコンの絵を読むためだけに使い、保存しません。")
                    .font(.callout).foregroundStyle(.secondary).frame(width: 250, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                Button("許可の画面を開く", action: grant).buttonStyle(.glassProminent)
            }.padding(8)
        } else if shelf.entries.isEmpty {
            Text("しまったアイコンはありません。\n⌘を押しながら、隠したいアイコンを「⌄」の左へ動かします。").font(.callout).foregroundStyle(.secondary).padding(8)
        } else {
            VStack(spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(38), spacing: 3), count: Layout.columns(for: shelf.entries.count)), spacing: 3) {
                ForEach(shelf.entries) { entry in
                    Cell(entry: entry, press: { press(entry) }, takeOut: { takeOut(entry) })
                }
            }
            if !shelf.canSeeIcons {
                Divider()
                Text("メニューバーと同じ絵で出すには、「画面収録」の許可が必要です。今はアプリのロゴで代用しています。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("許可する…", action: grantIcons).controlSize(.small)
            }
            }.frame(width: shelf.canSeeIcons ? nil : 176)
        }
    }
}

private struct Cell: View {
    let entry: Shelf.Entry
    let press: () -> Void
    let takeOut: () -> Void
    @State private var hover = false
    @State private var drag = CGSize.zero

    var body: some View {
        Group {
            if let g = entry.glyph, g.isTemplate { Image(nsImage: g) } else if let g = entry.glyph { Image(nsImage: g).resizable().scaledToFit().frame(width: 22, height: 22) } else { Image(systemName: "app.dashed") }
        }
        .foregroundStyle(.primary)
        .frame(width: 38, height: 38)
        .background(.primary.opacity(hover ? 0.12 : 0), in: .rect(cornerRadius: 12))
        .contentShape(.rect)
        .offset(drag)
        .onHover { hover = $0 }
        .help(entry.name)
        .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { drag = $0.translation }
            .onEnded { value in
                drag = .zero
                if value.location.y < 24 { takeOut() }   // 箱の上、メニューバーで離した
            })
        .onTapGesture(perform: press)
        .accessibilityElement().accessibilityLabel(entry.name).accessibilityAddTraits(.isButton).accessibilityAction(.default, press)
        .contextMenu { Button("メニューバーに出す", action: takeOut) }
    }
}
