import SwiftUI
import VisionKit
import UniformTypeIdentifiers

/// The same PIN as the website's Grown-ups button. The token it buys lasts a year.
struct PINSheet: View {
    @Environment(ShelfStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "lock.fill").font(.system(size: 40)).foregroundStyle(Theme.brick)
                Text("Grown-ups only").font(Theme.display(26))
                Text("Enter the PIN to add, tag or remove sets.").foregroundStyle(Theme.ink2)
                SecureField("PIN", text: $pin)
                    .keyboardType(.numberPad).textContentType(.oneTimeCode)
                    .font(Theme.display(28).monospacedDigit())
                    .multilineTextAlignment(.center)
                    .padding(14).frame(maxWidth: 260)
                    .background(Theme.tile, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(error == nil ? Theme.line : Theme.bad, lineWidth: 2))
                    .focused($focused)
                    .onSubmit(unlock)
                if let error { Text(error).foregroundStyle(Theme.bad).multilineTextAlignment(.center) }
                Button(action: unlock) {
                    Group { if busy { ProgressView() } else { Text("Unlock") } }
                        .font(Theme.display(18)).frame(width: 220, height: 30)
                }
                .buttonStyle(.borderedProminent)
                .disabled(pin.count < 4 || busy)
                Spacer()
            }
            .padding(30)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func unlock() {
        guard pin.count >= 4, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await store.unlock(pin: pin)
                dismiss()
            } catch {
                pin = ""
                self.error = error.localizedDescription
            }
        }
    }
}

/// Add a set by number, MEGA code, barcode (typed or scanned) or name.
struct AddSetView: View {
    let onAdded: (String) -> Void
    @Environment(ShelfStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var owners: [String] = []
    @State private var hits: [SearchHit] = []
    @State private var busy = false
    @State private var note: String?
    @State private var scanning = false
    @State private var naming: String?   // a Mattel code that needs a name
    @State private var megaName = ""
    // Upload-only brands (COBI, CaDA, Mould King, Nifeliz): add by attaching a PDF.
    @State private var addBrand = "LEGO"
    private var isUploadBrand: Bool { Brand.uploadBrands.contains(addBrand) }
    @State private var uploadCode = ""
    @State private var uploadName = ""
    @State private var pdfData: Data?
    @State private var pdfName = ""
    @State private var showPicker = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Brand", selection: $addBrand) {
                        ForEach(Brand.order, id: \.self) { Text(Brand.label($0)).tag($0) }
                    }
                } footer: {
                    Text(isUploadBrand
                         ? "\(Brand.label(addBrand)) has no online manuals — type the code from the box and attach its PDF (from the box's QR code or the maker's site)."
                         : "Scan the box, or type the set number, product code, or a name.")
                }

                if !isUploadBrand {
                    Section {
                        HStack {
                            TextField("Set number, MEGA/Brick Shop code, barcode or name", text: $query)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .submitLabel(.search).onSubmit(go)
                            if DataScannerViewController.isSupported {
                                Button { scanning = true } label: { Image(systemName: "barcode.viewfinder").font(Theme.text(.title2)) }
                                    .accessibilityLabel("Scan the box")
                            }
                        }
                        Button(action: go) {
                            HStack { Text(buttonTitle); Spacer(); if busy { ProgressView() } }
                        }
                        .disabled(query.trimmingCharacters(in: .whitespaces).count < 2 || busy)
                    }
                } else {
                    Section {
                        TextField("Set number / code on the box", text: $uploadCode)
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        TextField("Name (e.g. ’84 Audi Sport Quattro)", text: $uploadName)
                        Button { showPicker = true } label: {
                            Label(pdfData == nil ? "Choose the manual PDF"
                                                 : "PDF ready\(pdfName.isEmpty ? "" : " — \(pdfName)")",
                                  systemImage: pdfData == nil ? "doc.badge.plus" : "checkmark.circle.fill")
                        }
                        Button(action: uploadBranded) {
                            HStack { Text("Add \(Brand.label(addBrand)) set"); Spacer(); if busy { ProgressView() } }
                        }
                        .disabled(uploadCode.trimmingCharacters(in: .whitespaces).isEmpty || pdfData == nil || busy)
                    }
                }

                Section("Whose is it?") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(store.owners, id: \.self) { o in
                                let on = owners.contains(o)
                                Button { owners = on ? owners.filter { $0 != o } : owners + [o] } label: {
                                    OwnerChip(name: o, selected: on, big: true)
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                if let note { Section { Text(note).foregroundStyle(Theme.ink2) } }
                if !isUploadBrand, !hits.isEmpty {
                    Section("Results") {
                        ForEach(hits) { h in hitRow(h) }
                    }
                }
            }
            .fileImporter(isPresented: $showPicker, allowedContentTypes: [.pdf]) { result in
                switch result {
                case .success(let f):
                    let ok = f.startAccessingSecurityScopedResource()
                    defer { if ok { f.stopAccessingSecurityScopedResource() } }
                    do { pdfData = try Data(contentsOf: f); pdfName = f.lastPathComponent; note = nil }
                    catch { note = "Couldn't read that PDF." }
                case .failure(let e):
                    note = e.localizedDescription
                }
            }
            .navigationTitle("Add a set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $scanning) {
                ScannerSheet { code in
                    scanning = false
                    query = code
                    go()
                }
            }
            .alert("What's this set called?", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
                TextField("e.g. Jumbo Pikachu", text: $megaName)
                Button("Add") { if let code = naming { add(code, name: megaName) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Some Mattel sets come without a name. You can also leave it blank and name it later.") }
        }
    }

    private var buttonTitle: String {
        switch QueryKind(query) {
        case .setNumber: return "Add set \(query.trimmingCharacters(in: .whitespaces))"
        case .barcode: return "Look up this barcode"
        case .megaCode: return "Add set \(query.trimmingCharacters(in: .whitespaces).uppercased())"
        case .name: return "Search by name"
        }
    }

    private func go() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2, !busy else { return }
        switch QueryKind(q) {
        case .name: search(q)
        case .megaCode:
            // Mattel's list has a name for recent sets; ask only when it doesn't.
            megaName = ""
            if hits.contains(where: { $0.number.uppercased() == q.uppercased() }) { add(q) } else { naming = q.uppercased() }
        default: add(q)
        }
    }

    private func search(_ q: String) {
        busy = true; note = nil
        Task {
            defer { busy = false }
            do {
                hits = try await API.search(q)
                if hits.isEmpty { note = "Nothing found for “\(q)”. Try the set number from the box." }
            } catch {
                hits = []; note = error.localizedDescription
            }
        }
    }

    private func add(_ q: String, name: String = "") {
        busy = true; note = nil
        Task {
            defer { busy = false }
            do {
                let r = try await API.add(q, owners: owners, name: name)
                await store.load()
                dismiss()
                onAdded(r.set.number)
            } catch {
                note = error.localizedDescription
            }
        }
    }

    private func uploadBranded() {
        guard let pdfData, !busy else { return }
        busy = true; note = nil
        Task {
            defer { busy = false }
            do {
                let set = try await API.uploadSet(brand: addBrand, number: uploadCode, name: uploadName,
                                                  owners: owners, pdf: pdfData)
                await store.load()
                dismiss()
                onAdded(set.number)
            } catch {
                note = error.localizedDescription
            }
        }
    }

    private func hitRow(_ h: SearchHit) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: h.image.flatMap { URL(string: $0) }) { $0.resizable().scaledToFit() } placeholder: {
                BrickMark(size: 30).opacity(0.25)
            }
            .frame(width: 64, height: 54)
            VStack(alignment: .leading, spacing: 2) {
                Text(h.name.isEmpty ? h.number : h.name).font(Theme.text(.headline)).lineLimit(2)
                Text([h.number, h.year, h.theme].compactMap { $0 }.joined(separator: " · "))
                    .font(Theme.text(.caption)).foregroundStyle(Theme.ink2)
            }
            Spacer()
            if h.onShelf {
                Text("On the shelf").font(Theme.text(.caption)).foregroundStyle(Theme.ink2)
            } else {
                Button("Add") { add(h.number, name: h.brand == "LEGO" ? "" : h.name) }
                    .buttonStyle(.borderedProminent).disabled(busy)
            }
        }
    }
}

/// Camera scanner: barcodes are taken as soon as they're seen; text (a set number or MEGA
/// code printed on the box) is highlighted and taken when tapped.
struct ScannerSheet: View {
    let found: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Scanner(found: found)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Scan the box")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

private struct Scanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13, .upce, .ean8]), .text()],
            qualityLevel: .balanced, isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        try? vc.startScanning()
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        private var done = false
        init(found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(_ s: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let b) in items { if let v = b.payloadStringValue { finish(v) } }
        }

        func dataScanner(_ s: DataScannerViewController, didTapOn item: RecognizedItem) {
            switch item {
            case .barcode(let b): if let v = b.payloadStringValue { finish(v) }
            case .text(let t):
                // The box shows the number among other text; take the first thing that looks like one.
                let words = t.transcript.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                if let w = words.first(where: { QueryKind($0) != .name }) { finish(w) }
            @unknown default: break
            }
        }

        private func finish(_ v: String) {
            guard !done else { return }
            done = true
            DispatchQueue.main.async { self.found(v) }
        }
    }
}

/// Grown-ups: keep every manual on this device for reading away from home Wi-Fi.
struct SettingsView: View {
    @Environment(ShelfStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("setsPerRow") private var setsPerRow = 0
    @State private var showPIN = false
    @State private var newBuilder = ""
    @State private var renaming: String?
    @State private var renameText = ""
    @State private var note: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Theme", selection: $appearance) {
                        Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark")
                    }
                    Picker("Sets per row", selection: $setsPerRow) {
                        Text("Automatic").tag(0)
                        ForEach(2...6, id: \.self) { Text("\($0)").tag($0) }
                    }
                } header: {
                    Text("Appearance")
                } footer: {
                    Text("“Automatic” fits as many as the screen allows.")
                }

                if store.isAdmin {
                    Section {
                        ForEach(store.owners, id: \.self) { o in
                            HStack {
                                OwnerChip(name: o)
                                Spacer()
                                Button { renaming = o; renameText = o } label: { Image(systemName: "pencil") }
                                    .buttonStyle(.borderless).tint(Theme.ink2)
                            }
                        }
                        .onDelete { idx in
                            let names = idx.map { store.owners[$0] }
                            Task { for n in names { await run { try await store.removeOwner(n) } } }
                        }
                        HStack {
                            TextField("Add a builder", text: $newBuilder)
                                .textInputAutocapitalization(.words)
                            Button("Add") {
                                let n = newBuilder; newBuilder = ""
                                Task { await run { try await store.addOwner(n) } }
                            }
                            .disabled(newBuilder.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    } header: {
                        Text("Builders")
                    } footer: {
                        Text("Renaming a builder re-tags their sets. Removing one leaves their sets on the shelf, just untagged.")
                    }

                    Section {
                        Button(role: .destructive) { store.lock(); dismiss() } label: {
                            Label("Lock grown-ups mode", systemImage: "lock")
                        }
                    }
                } else {
                    Section {
                        Button { showPIN = true } label: { Label("Unlock grown-ups mode", systemImage: "lock.fill") }
                    } footer: {
                        Text("Adding sets and managing builders need the grown-ups PIN.")
                    }
                }

                if let note { Section { Text(note).foregroundStyle(Theme.bad) } }

                Section("Manuals on this device") {
                    LabeledContent("Manuals on the shelf", value: "\(store.allBooklets.count)")
                    LabeledContent("Saved on this device",
                                   value: "\(store.allBooklets.filter { Library.has($0.pdf) }.count)")
                    LabeledContent("Space used", value: ByteCountFormatter.string(fromByteCount: Library.bytesOnDevice, countStyle: .file))
                    if store.savingAll {
                        ProgressView(value: Double(store.savedCount), total: Double(max(store.allBooklets.count, 1))) {
                            Text("Saving \(store.savedCount) of \(store.allBooklets.count)…")
                        }
                    } else if store.missingBytes > 0 {
                        Button {
                            Task { await store.saveAll() }
                        } label: {
                            Label("Save all manuals (\(ByteCountFormatter.string(fromByteCount: Int64(store.missingBytes), countStyle: .file)))",
                                  systemImage: "arrow.down.circle")
                        }
                    } else {
                        Label("Every manual is saved", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.ink2)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $showPIN) { PINSheet() }
            .alert("Rename builder", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $renameText)
                Button("Save") { if let o = renaming { Task { await run { try await store.renameOwner(o, to: renameText) } } } }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func run(_ work: () async throws -> Void) async {
        do { note = nil; try await work() } catch { note = error.localizedDescription }
    }
}
