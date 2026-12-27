import SwiftUI

/// What the reader opens: one booklet of one set, for one builder.
struct ReaderTarget: Identifiable, Hashable {
    let set: BrickSet
    let booklet: Booklet
    var id: String { booklet.pdf }
}

struct SetDetailView: View {
    let number: String
    @Environment(ShelfStore.self) private var store
    @AppStorage("builder") private var builder = everyone
    @State private var reading: ReaderTarget?
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmRemove = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize
    @State private var trailingInset: CGFloat = 0
    /// The iPhone Duo reserves a trailing status column (see StandardBack). Its left
    /// physical edge sits under the device case, so nudge the content clear of it —
    /// Duo only, so iPads and candybar phones keep the plain 20pt gutter.
    private var onDuo: Bool { trailingInset > 20 && vSize == .regular }

    var body: some View {
        Group {
            if let s = store.set(number) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        header(s)
                        books(s)
                        if store.isAdmin { grownUps(s) }
                    }
                    .padding(20)
                    .padding(.leading, onDuo ? 28 : 0)
                    .frame(maxWidth: 900)
                    .frame(maxWidth: .infinity)
                }
                .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.trailing }, action: { trailingInset = $0 })
                .background(Theme.ground)
                .navigationTitle(s.displayNumber)
                .navigationBarTitleDisplayMode(.inline)
                .modifier(StandardBack())
                .fullScreenCover(item: $reading) { ReaderView(target: $0, builder: builder) }
                .alert("Name this set", isPresented: $renaming) {
                    TextField("Name", text: $newName)
                    Button("Save") { Task { await store.perform { try await API.rename(s.number, to: newName) } } }
                    Button("Cancel", role: .cancel) {}
                }
                .confirmationDialog("Remove \(s.title) from the shelf?", isPresented: $confirmRemove,
                                    titleVisibility: .visible) {
                    Button("Remove", role: .destructive) {
                        Task { await store.perform { try await API.remove(s.number) }; dismiss() }
                    }
                } message: { Text("Its manuals go to the shelf's trash, so it can be brought back.") }
                #if DEBUG
                .task {
                    if UserDefaults.standard.bool(forKey: "screenshotReader"), let b = s.books.first {
                        reading = ReaderTarget(set: s, booklet: b)
                    }
                }
                #endif
            } else {
                ContentUnavailableView("Not on the shelf", systemImage: "shippingbox")
            }
        }
    }

    private func header(_ s: BrickSet) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 24) { picture(s).frame(width: 320); facts(s) }
            VStack(alignment: .leading, spacing: 16) { picture(s); facts(s) }
        }
    }

    private func picture(_ s: BrickSet) -> some View {
        ShelfImage(path: s.image ?? s.booklets.first?.cover)
            .frame(maxWidth: .infinity).frame(height: 240)
            .padding(16)
            .background(Theme.tile, in: RoundedRectangle(cornerRadius: 14))
    }

    private func facts(_ s: BrickSet) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                BrandBadge(brand: s.brand, height: 28)
                ThemeBadge(theme: s.themeName, height: 28)
                Text(s.displayNumber).font(Theme.text(.title3).monospacedDigit()).foregroundStyle(Theme.ink2)
            }
            Text(s.title).font(Theme.display(30)).foregroundStyle(Theme.ink)
            if !s.facts.isEmpty { Text(s.facts).foregroundStyle(Theme.ink2) }
            if !s.owners.isEmpty {
                FlowLayout(spacing: 6) { ForEach(s.owners, id: \.self) { OwnerChip(name: $0) } }
            }
            if s.isDownloading {
                Label("Fetching the manuals…", systemImage: "arrow.down.circle").foregroundStyle(Theme.busy)
            } else if s.isFailed {
                Label(s.error ?? "The manuals didn't download.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.bad)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func books(_ s: BrickSet) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !s.books.isEmpty {
                Text(s.books.count == 1 ? "Instructions" : "Instructions · \(s.books.count) books").font(Theme.display(22))
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 240), spacing: 16)], spacing: 16) {
                ForEach(s.books) { b in
                    Button { reading = ReaderTarget(set: s, booklet: b) } label: {
                        BookletCard(booklet: b, builder: builder, single: s.booklets.count == 1)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func grownUps(_ s: BrickSet) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Grown-ups", systemImage: "lock.open.fill").font(Theme.display(18)).foregroundStyle(Theme.ink2)
            Text("Whose set is it?").font(Theme.text(.subheadline)).foregroundStyle(Theme.ink2)
            HStack(spacing: 10) {
                ForEach(store.owners, id: \.self) { o in
                    let on = s.owners.contains(o)
                    Button {
                        let next = on ? s.owners.filter { $0 != o } : s.owners + [o]
                        Task { await store.perform { try await API.setOwners(s.number, next) } }
                    } label: { OwnerChip(name: o, selected: on, big: true) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            HStack(spacing: 12) {
                if s.isFailed {
                    Button { Task { await store.perform { try await API.retry(s.number) } } } label: {
                        Label("Try again", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button { newName = s.name; renaming = true } label: { Label("Rename", systemImage: "pencil") }
                    .buttonStyle(.bordered)
                Button(role: .destructive) { confirmRemove = true } label: { Label("Remove", systemImage: "trash") }
                    .buttonStyle(.bordered)
            }
            Text("PDFs for sets the makers don't host can be uploaded on the website.")
                .font(Theme.text(.footnote)).foregroundStyle(Theme.ink2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line))
    }
}

struct BookletCard: View {
    let booklet: Booklet
    let builder: String
    let single: Bool

    var body: some View {
        let page = Bookmarks.page(builder, booklet.pdf), pages = Bookmarks.pages(booklet.pdf)
        VStack(alignment: .leading, spacing: 8) {
            ShelfImage(path: booklet.cover)
                .frame(maxWidth: .infinity).frame(height: 200)
                .background(Theme.tile, in: RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .topTrailing) {
                    if Library.has(booklet.pdf) {
                        Image(systemName: "arrow.down.circle.fill").foregroundStyle(Theme.ink2)
                            .padding(8).accessibilityLabel("Saved on this device")
                    }
                }
            Text(single ? "Open the instructions" : booklet.label).font(Theme.display(16)).lineLimit(2)
            if page > 0 && pages > 0 {
                ProgressView(value: Double(page + 1), total: Double(pages)).tint(Theme.brick)
                Text(builder == everyone ? "Page \(page + 1) of \(pages)" : "\(builder): page \(page + 1) of \(pages)")
                    .font(Theme.text(.caption).monospacedDigit()).foregroundStyle(Theme.ink2)
            } else if let size = booklet.size {
                Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                    .font(Theme.text(.caption)).foregroundStyle(Theme.ink2)
            }
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line))
        .contentShape(Rectangle())
    }
}
/// Replaces the system back button (whose label is the previous screen's title, so
/// it reads inconsistently as the title, "Back", or nothing) with a steady "Back".
struct StandardBack: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize
    @State private var trailingInset: CGFloat = 0

    /// The iPhone Duo reserves a trailing status column (clock/battery), which shows up
    /// as a trailing safe-area inset. Candybar phones and iPads have none in portrait,
    /// and landscape phones are compact-height — so this is Duo-only. On the Duo the back
    /// control belongs in that right column; everywhere else it stays top-left.
    private var onDuo: Bool { trailingInset > 20 && vSize == .regular }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self, of: { $0.safeAreaInsets.trailing }, action: { trailingInset = $0 })
            .navigationBarBackButtonHidden(true)
            .toolbar {
                ToolbarItem(placement: onDuo ? .topBarTrailing : .topBarLeading) {
                    Button { dismiss() } label: {
                        if onDuo {
                            // Duo: a bare chevron in the right control column, matching Safari.
                            Image(systemName: "chevron.backward").fontWeight(.semibold)
                        } else {
                            // Candybar/iPad: the full "‹ Back" so the label never reads as a title.
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.backward").fontWeight(.semibold)
                                Text("Back")
                            }
                        }
                    }
                    .accessibilityLabel("Back")
                }
            }
    }
}
