import SwiftUI
import PDFKit

/// Full-screen manual: one page at a time, swipe or tap the big arrows to turn, and it
/// reopens on the builder's page. The PDF is saved on the device the first time.
struct ReaderView: View {
    let target: ReaderTarget
    let builder: String
    @Environment(\.dismiss) private var dismiss
    @State private var document: PDFDocument?
    @State private var failure: String?
    @State private var page = 0
    @State private var chrome = true
    @State private var pager = PagerControl()

    var body: some View {
        ZStack {
            Color(white: 0.96).ignoresSafeArea()
            if let document {
                PDFPager(document: document, page: $page, start: page, control: pager)
                    .ignoresSafeArea()
                    .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { chrome.toggle() } }
                if chrome { controls(pages: document.pageCount) }
            } else if let failure {
                ContentUnavailableView {
                    Label("Can't open this manual", systemImage: "wifi.slash")
                } description: { Text(failure) } actions: {
                    Button("Close") { dismiss() }.buttonStyle(.borderedProminent)
                }
            } else {
                VStack(spacing: 14) {
                    ProgressView().controlSize(.large)
                    Text(target.booklet.size.map { "Getting the manual (\(ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)))…" }
                         ?? "Getting the manual…").foregroundStyle(.secondary)
                }
            }
        }
        // The page sits on a light ground whatever the phone's theme, so the controls must too.
        .environment(\.colorScheme, .light)
        .statusBarHidden(!chrome)
        .task { await open() }
        #if DEBUG
        .task {   // screenshot runs: tap "next" this many times once the manual is open
            let n = UserDefaults.standard.integer(forKey: "screenshotNext")
            guard n > 0 else { return }
            try? await Task.sleep(for: .seconds(4))
            for _ in 0..<n { pager.next(); try? await Task.sleep(for: .seconds(1)) }
        }
        #endif
        .onChange(of: page) { _, p in
            guard let n = document?.pageCount else { return }
            Bookmarks.save(builder, target.booklet.pdf, page: p, of: n, set: target.set.number)
        }
    }

    private func open() async {
        do {
            let url = try await Library.fetch(target.booklet.pdf)
            guard let doc = PDFDocument(url: url) else {
                try? FileManager.default.removeItem(at: url)   // a broken file shouldn't stick
                failure = "The file didn't open. Try again on the home Wi-Fi."
                return
            }
            let saved = Bookmarks.page(builder, target.booklet.pdf)
            page = min(saved, max(doc.pageCount - 1, 0))
            document = doc
        } catch {
            failure = "This manual isn't saved on this device yet, and the shelf can't be reached. Connect to the home Wi-Fi and try again."
        }
    }

    private func controls(pages: Int) -> some View {
        VStack {
            HStack(spacing: 12) {
                Button { dismiss() } label: {
                    Label("Shelf", systemImage: "chevron.left").font(Theme.display(17))
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(target.set.title).font(Theme.display(16)).lineLimit(1)
                    if target.set.booklets.count > 1 {
                        Text(target.booklet.label).font(Theme.text(.caption)).foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                Spacer()
                if builder != everyone { OwnerChip(name: builder) }
            }
            .padding(.horizontal, 16).padding(.top, 8)
            Spacer()
            HStack(spacing: 16) {
                turn("chevron.left", label: "Previous page", enabled: page > 0) { pager.previous() }
                VStack(spacing: 6) {
                    Text("Page \(page + 1) of \(pages)").font(Theme.display(17).monospacedDigit())
                    if pages > 1 {
                        Slider(value: Binding(get: { Double(page) }, set: { pager.go(to: Int($0.rounded())) }),
                               in: 0...Double(pages - 1))
                            .accessibilityLabel("Page")
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .frame(maxWidth: 520)
                turn("chevron.right", label: "Next page", enabled: page < pages - 1) { pager.next() }
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
        }
        .transition(.opacity)
    }

    /// Big turn buttons: the slider is fiddly for small hands.
    private func turn(_ icon: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 28, weight: .bold))
                .frame(width: 72, height: 72)
                .foregroundStyle(.white)
                .background(Theme.brick.opacity(enabled ? 1 : 0.35), in: Circle())
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// Lets the buttons and slider drive the PDFView directly. (A SwiftUI binding didn't:
/// changing it never re-ran updateUIView, so the arrows did nothing.)
@MainActor final class PagerControl {
    weak var view: PDFView?

    func next() { if let v = view, v.canGoToNextPage { v.goToNextPage(nil) } }
    func previous() { if let v = view, v.canGoToPreviousPage { v.goToPreviousPage(nil) } }
    func go(to index: Int) {
        guard let v = view, let doc = v.document,
              let p = doc.page(at: max(0, min(index, doc.pageCount - 1))), p != v.currentPage else { return }
        v.go(to: p)
    }
}

/// PDFKit's page-curl-free horizontal pager, one page per screen.
struct PDFPager: UIViewRepresentable {
    let document: PDFDocument
    @Binding var page: Int
    let start: Int
    let control: PagerControl

    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.displayMode = .singlePage
        v.displayDirection = .horizontal
        v.usePageViewController(true)
        v.autoScales = true
        v.backgroundColor = UIColor(white: 0.96, alpha: 1)
        v.document = document
        control.view = v
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.changed(_:)),
                                               name: .PDFViewPageChanged, object: v)
        // Open on the saved page once the view has a size.
        let start = start
        DispatchQueue.main.async { control.go(to: start) }
        return v
    }

    func updateUIView(_ v: PDFView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(page: $page) }

    final class Coordinator: NSObject {
        let page: Binding<Int>
        init(page: Binding<Int>) { self.page = page }
        @objc func changed(_ n: Notification) {
            guard let v = n.object as? PDFView, let p = v.currentPage, let doc = v.document else { return }
            let i = doc.index(for: p)
            if page.wrappedValue != i { page.wrappedValue = i }
        }
    }
}
