import SwiftUI
import VisionKit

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
    @State private var naming: String?   // a MEGA code that needs a name
    @State private var megaName = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Set number, MEGA code, barcode or name", text: $query)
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
                } footer: {
                    Text("Scan the barcode on the box, or point the camera at the set number and tap it.")
                }
                Section("Whose is it?") {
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
                }
                if let note { Section { Text(note).foregroundStyle(Theme.ink2) } }
                if !hits.isEmpty {
                    Section("Results") {
                        ForEach(hits) { h in hitRow(h) }
                    }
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
            } message: { Text("Older MEGA sets come without a name. You can also leave it blank and name it later.") }
        }
    }

    private var buttonTitle: String {
        switch QueryKind(query) {
        case .setNumber: return "Add set \(query.trimmingCharacters(in: .whitespaces))"
        case .barcode: return "Look up this barcode"
        case .megaCode: return "Add MEGA \(query.trimmingCharacters(in: .whitespaces).uppercased())"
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
                Button("Add") { add(h.number, name: h.brand == "MEGA" ? h.name : "") }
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

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Manuals on the shelf", value: "\(store.allBooklets.count)")
                    LabeledContent("Saved on this device",
                                   value: "\(store.allBooklets.filter { Library.has($0.pdf) }.count)")
                    LabeledContent("Space used", value: ByteCountFormatter.string(fromByteCount: Library.bytesOnDevice, countStyle: .file))
                } footer: {
                    Text("Manuals are saved the first time they're opened. Saving them all lets every set open without Wi-Fi.")
                }
                Section {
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
            .navigationTitle("Manuals on this device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Grown-ups: who builds. Each name is a chip on the shelf and a tag on sets.
struct BuildersView: View {
    @Environment(ShelfStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var renaming: String?
    @State private var renameTo = ""
    @State private var removing: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(store.owners, id: \.self) { name in
                        HStack {
                            OwnerChip(name: name)
                            Spacer()
                            Button("Rename") { renameTo = name; renaming = name }
                                .buttonStyle(.borderless)
                        }
                        .swipeActions {
                            Button("Remove", role: .destructive) { removing = name }
                        }
                    }
                } footer: {
                    Text("Renaming keeps each builder's sets and bookmarks. Removing someone leaves their sets on the shelf, just untagged. Swipe a name to remove it.")
                }
                Section("Add a builder") {
                    HStack {
                        TextField("Name", text: $newName)
                            .textInputAutocapitalization(.words)
                            .submitLabel(.done)
                            .onSubmit(add)
                        Button("Add", action: add)
                            .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                if let m = store.message {
                    Section { Text(m).foregroundStyle(Theme.ink2) }
                }
            }
            .navigationTitle("Builders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { store.message = nil }
            .onDisappear { store.message = nil }
            .alert("Rename \(renaming ?? "")", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $renameTo)
                Button("Rename") {
                    if let old = renaming { Task { await store.renameBuilder(old, to: renameTo) } }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Remove \(removing ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    if let name = removing { Task { await store.removeBuilder(name) } }
                }
            } message: {
                Text("Their sets stay on the shelf, just untagged.")
            }
        }
    }

    private func add() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        newName = ""
        store.message = nil
        Task { await store.addBuilder(name) }
    }
}
