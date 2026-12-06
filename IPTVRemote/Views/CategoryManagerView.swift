import SwiftUI
import XtreamKit

/// "Gestisci categorie": nascondi le categorie che non ti interessano e
/// riordinale trascinandole. Le scelte valgono per l'account attivo e per una
/// sola lista (Canali, Film o Serie). Le categorie nascoste spariscono dai
/// filtri, da "Tutte", dalla ricerca e dalla guida TV.
struct CategoryManagerView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    let kind: CatalogKind
    let categories: [XtreamCategory]

    @State private var search = ""
    @State private var editMode: EditMode = .inactive

    /// Categorie gestibili (quelle bloccate dal controllo genitori non compaiono), nell'ordine scelto.
    private var rows: [XtreamCategory] {
        let blocked = app.hiddenCategoryIDs(categories)
        return app.orderedCategories(categories, kind: kind).filter { !blocked.contains($0.id) }
    }

    private var shownRows: [XtreamCategory] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return rows }
        return rows.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    private var hiddenCount: Int {
        let ids = Set(rows.map { $0.id })
        return (app.userHiddenCats[kind] ?? []).filter { ids.contains($0) }.count
    }

    var body: some View {
        NavigationStack {
            List {
                if rows.isEmpty {
                    Text("Nessuna categoria disponibile.").foregroundStyle(.secondary)
                } else {
                    Section {
                        ForEach(shownRows) { c in
                            Toggle(isOn: Binding(
                                get: { !app.isCategoryUserHidden(c.id, kind: kind) },
                                set: { app.setCategory(c.id, hidden: !$0, kind: kind) }
                            )) {
                                Text(c.name)
                                    .lineLimit(2)
                                    .foregroundStyle(app.isCategoryUserHidden(c.id, kind: kind) ? Color.secondary : Color.primary)
                            }
                        }
                        // Il riordino funziona solo sulla lista completa (non durante la ricerca).
                        .onMove(perform: search.isEmpty ? move : nil)
                    } header: {
                        Text("\(rows.count - hiddenCount) visibili · \(hiddenCount) nascoste")
                    } footer: {
                        Text("Spegni una categoria per nasconderla dai filtri, da \"Tutte\", dalla ricerca e dalla guida TV. Tocca Modifica e trascina per cambiarne l'ordine.")
                    }

                    Section {
                        Button {
                            app.showAllCategories(kind)
                        } label: {
                            Label("Mostra tutte", systemImage: "eye")
                        }
                        .disabled(hiddenCount == 0)
                        Button {
                            app.resetCategoryOrder(kind)
                        } label: {
                            Label("Ripristina ordine", systemImage: "arrow.uturn.backward")
                        }
                        .disabled(app.categoryOrder[kind] == nil)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .environment(\.editMode, $editMode)
            .searchable(text: $search, prompt: "Cerca una categoria")
            .navigationTitle("Categorie · \(kind.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fine") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(editMode.isEditing ? "Fatto" : "Modifica") {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                    }
                    .disabled(!search.isEmpty || rows.count < 2)
                }
            }
            .onChange(of: search) { q in
                if !q.isEmpty && editMode.isEditing { editMode = .inactive }
            }
            // Tocco su un promemoria: chiudi, Live TV deve poter aprire il player.
            .onReceive(app.$pendingLiveStreamID) { id in if id != nil { dismiss() } }
            // Link tecno://tab/… o ricerca (widget, Siri): chiudi, la scheda richiesta deve vedersi.
            .onReceive(app.$pendingTab) { t in if t != nil { dismiss() } }
            .onReceive(app.$pendingSearch) { q in if q != nil { dismiss() } }
        }
    }

    private func move(from: IndexSet, to: Int) {
        var ids = rows.map { $0.id }
        ids.move(fromOffsets: from, toOffset: to)
        app.setCategoryOrder(shownIDs: ids, allCategories: categories, kind: kind)
    }
}
