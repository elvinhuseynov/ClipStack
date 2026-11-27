import AppKit
import SwiftUI

/// Create, rename, reorder and delete collections.
struct CollectionsSettingsPane: View {
    let environment: AppEnvironment
    @State private var collections: [CollectionSummary] = []
    @State private var selection: UUID?
    @State private var names: [UUID: String] = [:]

    var body: some View {
        Form {
            Section {
                if collections.isEmpty {
                    Text("No collections yet. Create one here, or in the panel with ⌘L › New Collection….")
                        .foregroundStyle(.secondary)
                } else {
                    List(selection: $selection) {
                        ForEach(collections) { collection in
                            HStack(spacing: DesignTokens.Spacing.s) {
                                Image(systemName: "folder").foregroundStyle(.secondary)
                                TextField(
                                    "Name",
                                    text: Binding(
                                        get: { names[collection.id] ?? collection.name },
                                        set: { names[collection.id] = $0 })
                                )
                                .textFieldStyle(.plain)
                                .onSubmit { rename(collection) }
                                Spacer()
                                Text(collection.itemCount == 1 ? "1 item" : "\(collection.itemCount) items")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .tag(collection.id)
                        }
                        .onMove { source, destination in
                            guard let from = source.first else { return }
                            let id = collections[from].id
                            let target = destination > from ? destination - 1 : destination
                            perform { try await $0.moveCollection(id: id, toIndex: target) }
                        }
                    }
                    .listStyle(.bordered(alternatesRowBackgrounds: true))
                    .frame(height: 200)
                }

                HStack {
                    Button {
                        perform { _ = try await $0.createCollection(name: "New Collection") }
                    } label: {
                        Label("New Collection", systemImage: "plus")
                    }
                    Button("Delete…", role: .destructive) { confirmDelete() }
                        .disabled(selection == nil)
                    Spacer()
                    Button {
                        move(by: -1)
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .disabled(selection == nil)
                    .accessibilityLabel("Move up")
                    Button {
                        move(by: 1)
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .disabled(selection == nil)
                    .accessibilityLabel("Move down")
                }
            } header: {
                Text("Collections")
            } footer: {
                Text(
                    "Collections group items you reuse, like SQL queries or reply templates. Items in a collection are permanent: they never expire and are kept when history is cleared. Deleting a collection keeps its items in history. Rename a collection by editing its name and pressing Return."
                )
                .settingsFootnote()
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .task { await reload() }
    }

    private func reload() async {
        collections = (try? await environment.repository.collections()) ?? []
        names = [:]
        if let selection, !collections.contains(where: { $0.id == selection }) { self.selection = nil }
    }

    private func perform(_ operation: @escaping @Sendable (ClipboardRepository) async throws -> Void) {
        Task {
            try? await operation(environment.repository)
            await reload()
            environment.collectionsDidChange()
        }
    }

    private func rename(_ collection: CollectionSummary) {
        guard let name = names[collection.id], name != collection.name else { return }
        let id = collection.id
        perform { try await $0.renameCollection(id: id, to: name) }
    }

    private func move(by offset: Int) {
        guard let selection, let index = collections.firstIndex(where: { $0.id == selection }) else { return }
        perform { try await $0.moveCollection(id: selection, toIndex: index + offset) }
    }

    private func confirmDelete() {
        guard let selection, let collection = collections.first(where: { $0.id == selection }) else { return }
        let alert = NSAlert()
        alert.messageText = "Delete “\(collection.name)”?"
        alert.informativeText =
            "Its \(collection.itemCount) items stay in your history. Unless they are pinned, they will expire like other items."
        alert.addButton(withTitle: "Delete Collection").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        perform { try await $0.deleteCollection(id: selection) }
    }
}
