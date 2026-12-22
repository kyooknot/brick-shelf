import SwiftUI

/// "Everyone" isn't an owner: it shows the whole shelf and keeps its own page bookmarks.
let everyone = "Everyone"

/// Open/close animation for the unfolded two-pane (matches GameVault/Bond).
let brickSlide: Animation = .easeInOut(duration: 0.3)

struct ShelfView: View {
    @Environment(ShelfStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var vSize

    /// The unfolded iPhone Duo (phone idiom, regular in both axes): nav goes on a
    /// right-edge rail. iPhones and iPads keep their controls in the top toolbar.
    private var isDuo: Bool {
        UIDevice.current.userInterfaceIdiom == .phone && sizeClass == .regular && vSize == .regular
    }
    /// Who's building: filters the shelf to their sets and picks whose page bookmarks to use.
    @AppStorage("builder") private var builder = everyone
    @AppStorage("brand") private var brand = "all"
    @AppStorage("theme") private var themeFilter = "all"
    @AppStorage("setsPerRow") private var setsPerRow = 0   // 0 = automatic (adaptive)
    @State private var query = ""
    @State private var showPIN = false
    @State private var showAdd = false
    @State private var showSettings = false
    /// Unfolded (regular width): the chosen set fills the detail pane. Phone-width
    /// (and the folded Duo): tapping a set pushes it.
    @State private var selected: String?
    @State private var reading: ReaderTarget?

    private var shown: [BrickSet] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return store.sets.filter { s in
            (builder == everyone || s.owners.contains(builder))
                && (brand == "all" || s.brandTag == brand)
                && (activeTheme == nil || s.themeName == activeTheme)
                && (q.isEmpty || "\(s.title) \(s.number) \(s.theme ?? "")".lowercased().contains(q))
        }
    }

    /// Themes among this builder's sets, biggest first, "Other" last.
    private var themes: [(name: String, count: Int)] {
        let mine = store.sets.filter { builder == everyone || $0.owners.contains(builder) }
        return Dictionary(grouping: mine, by: \.themeName).map { ($0.key, $0.value.count) }
            .sorted { a, b in
                if (a.name == "Other") != (b.name == "Other") { return b.name == "Other" }
                return a.count != b.count ? a.count > b.count : a.name < b.name
            }
    }

    /// The picked theme, if this builder still has sets in it.
    private var activeTheme: String? {
        themeFilter != "all" && themes.contains(where: { $0.name == themeFilter }) ? themeFilter : nil
    }

    /// This builder's sets with a booklet started, most recent first.
    private var keepBuilding: [(set: BrickSet, booklet: Booklet)] {
        guard builder != everyone, query.isEmpty else { return [] }
        return store.sets.filter { $0.owners.contains(builder) }
            .compactMap { s -> (BrickSet, Booklet, Date)? in
                guard let last = Bookmarks.last(builder, set: s.number),
                      let b = s.booklets.first(where: { $0.pdf == last.pdf }) else { return nil }
                let page = Bookmarks.page(builder, b.pdf), pages = Bookmarks.pages(b.pdf)
                guard page > 0, pages == 0 || page < pages - 1 else { return nil }   // finished books drop off
                return (s, b, last.when)
            }
            .sorted { $0.2 > $1.2 }.prefix(4).map { ($0.0, $0.1) }
    }

    var body: some View {
        shelf
            // Right rail only on the Duo; iPhone/iPad put controls in the toolbar.
            // On the Duo it sits out in the right status strip, flush to the edge.
            .safeAreaInset(edge: .trailing, spacing: 0) { if isDuo { rightRail.ignoresSafeArea(edges: .trailing) } }
            .fullScreenCover(item: $reading) { ReaderView(target: $0, builder: builder) }
            .sheet(isPresented: $showPIN) { PINSheet() }
            .sheet(isPresented: $showAdd) { AddSetView(onAdded: { selected = $0 }) }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .alert("Something went wrong", isPresented: Binding(get: { store.message != nil },
                                                                 set: { if !$0 { store.message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(store.message ?? "") }
            #if DEBUG
            .task {
                if let n = UserDefaults.standard.string(forKey: "screenshotSet") { selected = n }
                if UserDefaults.standard.bool(forKey: "screenshotAdd") { showAdd = true }
            }
            #endif
    }

    @ViewBuilder private var shelf: some View {
        if sizeClass == .regular {
            // Filters stay at the top (not a side rail) so the grid uses the full
            // width; selecting a set slides the detail in beside it.
            duoTwoPane
        } else {
            // Compact (folded Duo / iPhone): a plain stack; tapping a set pushes it,
            // which slides natively.
            NavigationStack {
                shelfList
                    .navigationDestination(item: $selected) { SetDetailView(number: $0) }
            }
        }
    }

    /// The grid + detail two-pane that fills the space to the right of the rail.
    /// Hand-built so opening/closing the detail slides (like GameVault and Bond):
    /// the grid narrows to a sidebar while the set's detail slides in from the right.
    private var duoTwoPane: some View {
        GeometryReader { geo in
            let sidebar = min(460, max(320, geo.size.width * 0.44))
            let open = selected != nil
            HStack(spacing: 0) {
                NavigationStack { shelfList }
                    .frame(width: open ? sidebar : geo.size.width)
                if let sel = selected {
                    Divider()
                    NavigationStack {
                        SetDetailView(number: sel)
                            .toolbar {
                                // On the Duo the rail carries Back; on an iPad two-pane
                                // the detail needs its own (there's no push to pop).
                                if !isDuo {
                                    ToolbarItem(placement: .topBarLeading) {
                                        Button { withAnimation(brickSlide) { selected = nil } } label: {
                                            Image(systemName: "chevron.left")
                                        }
                                        .accessibilityLabel("Back to the shelf")
                                    }
                                }
                            }
                    }
                    .id(sel)   // a fresh detail per selection
                    .frame(width: max(0, geo.size.width - sidebar - 1))
                    .transition(.move(edge: .trailing))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
            .clipped()
            .animation(brickSlide, value: selected)
        }
    }

    private var shelfList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                filters
                if store.offline { offlineNote }
                if !keepBuilding.isEmpty { keepBuildingRow }
                grid
            }
            .padding(.horizontal, 20).padding(.bottom, 40)
        }
        .background(Theme.ground)
        .refreshable { await store.load() }
        .searchable(text: $query, prompt: "Find a set on the shelf")
        .navigationTitle("BRICK Shelf")
        .toolbar { toolbar }
        .overlay { emptyState }
    }

    // MARK: pieces

    // Three dropdowns — Builder, Brand, Set — instead of long chip rows, so the
    // header stays compact as the shelf grows. Brand/Set appear only when there's
    // more than one to choose from. Scrolls sideways if they don't fit.
    // Shared picker contents, used by both the inline filters (compact) and the rail (regular).
    @ViewBuilder private var builderPicker: some View {
        Picker("Builder", selection: $builder) {
            Text("Everyone").tag(everyone)
            ForEach(store.owners, id: \.self) { Text($0).tag($0) }
        }
    }
    @ViewBuilder private var brandPicker: some View {
        Picker("Brand", selection: $brand) {
            Text("All brands").tag("all")
            ForEach(store.brandChoices, id: \.tag) { Text($0.label).tag($0.tag) }
        }
    }
    @ViewBuilder private var setPicker: some View {
        Picker("Set", selection: $themeFilter) {
            Text("All sets").tag("all")
            ForEach(themes, id: \.name) { Text("\($0.name) (\($0.count))").tag($0.name) }
        }
    }
    private var builderValue: String { builder == everyone ? "Everyone" : builder }
    private var brandValue: String { brand == "all" ? "All brands" : (store.brandChoices.first { $0.tag == brand }?.label ?? "All brands") }
    private var setValue: String { activeTheme ?? "All sets" }

    // Compact: a horizontal row of dropdown pills.
    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Menu { builderPicker } label: { dropdown("person.2.fill", builderValue) }
                if store.brandChoices.count > 1 { Menu { brandPicker } label: { dropdown("shippingbox.fill", brandValue) } }
                if themes.count > 1 { Menu { setPicker } label: { dropdown("square.grid.2x2.fill", setValue) } }
            }
            .padding(.vertical, 2)
        }
        .padding(.top, 6)
    }

    /// Navigation on a right-edge bar (UniFi-style), not the top: Back when a set
    /// is open on the unfolded screen, then Add and Settings. Reserved via
    /// safeAreaInset so content never slides under it or under the Duo's status strip.
    private var rightRail: some View {
        VStack(spacing: 18) {
            if sizeClass == .regular, selected != nil {
                barButton("chevron.left", "Back to the shelf") { withAnimation(brickSlide) { selected = nil } }
            }
            if store.isAdmin { barButton("plus", "Add a set") { showAdd = true } }
            barButton("gearshape.fill", "Settings") { showSettings = true }
        }
        .frame(maxHeight: .infinity, alignment: .center)
        .padding(.leading, 12)
        .padding(.trailing, 14)
        .padding(.vertical, 16)
    }

    private func barButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.brick)
                .frame(width: 46, height: 46)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Theme.line.opacity(0.6), lineWidth: 1))
        }
        .accessibilityLabel(label)
    }

    // Regular (Duo/iPad): the same filters stacked in a persistent left nav rail.
    private func dropdown(_ icon: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.ink2)
            Text(value).font(Theme.display(15)).foregroundStyle(Theme.ink).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.ink2)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(Theme.tile, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 2))
    }

    private var offlineNote: some View {
        Label("Can't reach the shelf, so this is the last copy saved on this device. Manuals you've opened before still work.",
              systemImage: "wifi.slash")
            .font(Theme.text(.callout)).foregroundStyle(Theme.ink2)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
    }

    private var keepBuildingRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Keep building, \(builder)").font(Theme.display(22))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(keepBuilding, id: \.booklet.pdf) { item in
                        Button { reading = ReaderTarget(set: item.set, booklet: item.booklet) } label: {
                            KeepBuildingCard(set: item.set, booklet: item.booklet, builder: builder)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// Two across on a phone; as many as fit on an iPad. Cards stretch to fill the row.
    private var grid: some View {
        let compact = sizeClass == .compact
        let gap: CGFloat = compact ? 12 : 16
        let columns: [GridItem]
        if setsPerRow > 0 {
            columns = Array(repeating: GridItem(.flexible(), spacing: gap), count: setsPerRow)
        } else {
            columns = compact ? Array(repeating: GridItem(.flexible(), spacing: gap), count: 2)
                              : [GridItem(.adaptive(minimum: 200), spacing: gap)]
        }
        return LazyVGrid(columns: columns, spacing: gap) {
            ForEach(shown) { s in
                Button { selected = s.number } label: { SetCard(set: s, compact: compact) }.buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if store.loaded && shown.isEmpty {
            if store.sets.isEmpty && store.offline {
                ContentUnavailableView("Can't reach the shelf", systemImage: "wifi.slash",
                                       description: Text("Connect to the home Wi-Fi and pull down to try again."))
            } else if !query.isEmpty {
                ContentUnavailableView.search(text: query)
            } else if builder != everyone {
                ContentUnavailableView("No sets for \(builder) yet", systemImage: "shippingbox",
                                       description: Text("A grown-up can tag sets for \(builder)."))
            }
        } else if !store.loaded {
            ProgressView()
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) { BrickMark(size: 30) }
        // Off the Duo, Add + Settings live in the toolbar (the Duo has them on the rail).
        if !isDuo {
            if store.isAdmin {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add a set")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { Image(systemName: "gearshape.fill") }
                    .accessibilityLabel("Settings")
            }
        }
    }
}

struct SetCard: View {
    let set: BrickSet
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            ShelfImage(path: set.image ?? set.booklets.first?.cover)
                .frame(maxWidth: .infinity).frame(height: compact ? 110 : 150)
                .padding(compact ? 8 : 12)
                .background(Theme.tile, in: RoundedRectangle(cornerRadius: 10))
            Text(set.title).font(Theme.display(compact ? 15 : 17)).foregroundStyle(Theme.ink)
                .lineLimit(2, reservesSpace: true)
            HStack(spacing: 6) {
                Text(set.displayNumber).font(Theme.text(.subheadline).monospacedDigit()).foregroundStyle(Theme.ink2)
                Spacer()
                BrandBadge(brand: set.brand, height: compact ? 18 : 22)
                ThemeBadge(theme: set.themeName, height: compact ? 18 : 22)
            }
            HStack(spacing: 5) {
                ForEach(set.owners, id: \.self) { OwnerChip(name: $0) }
                Spacer(minLength: 0)
                status
            }
            .frame(minHeight: 24)
        }
        .padding(compact ? 10 : 12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var status: some View {
        if set.isDownloading {
            ProgressView().controlSize(.small)
        } else if set.isFailed {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.bad)
                .accessibilityLabel("Manuals didn't download")
        } else if !set.booklets.isEmpty && set.booklets.allSatisfy({ Library.has($0.pdf) }) {
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(Theme.ink2)
                .accessibilityLabel("Saved on this device")
        }
    }
}

struct KeepBuildingCard: View {
    let set: BrickSet
    let booklet: Booklet
    let builder: String

    var body: some View {
        let page = Bookmarks.page(builder, booklet.pdf), pages = Bookmarks.pages(booklet.pdf)
        HStack(spacing: 12) {
            ShelfImage(path: booklet.cover ?? set.image).frame(width: 64, height: 80)
            VStack(alignment: .leading, spacing: 4) {
                Text(set.title).font(Theme.display(15)).lineLimit(2)
                Text(set.booklets.count > 1 ? booklet.label : "Instructions")
                    .font(Theme.text(.caption)).foregroundStyle(Theme.ink2)
                if pages > 0 {
                    ProgressView(value: Double(page + 1), total: Double(pages)).tint(Theme.brick)
                    Text("Page \(page + 1) of \(pages)").font(Theme.text(.caption).monospacedDigit()).foregroundStyle(Theme.ink2)
                }
            }
        }
        .padding(12)
        .frame(width: 280, alignment: .leading)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line))
    }
}
