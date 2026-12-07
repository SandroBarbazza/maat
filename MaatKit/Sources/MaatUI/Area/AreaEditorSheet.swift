import MaatCore
import SwiftUI

/// Sheet «Bereich bearbeiten»: Name, Quellen, Zielliste, Zielkalender und Löschen mit Rückfrage.
/// Quellen schreiben sofort; Name und Ziele erst mit «Speichern».
struct AreaEditorSheet: View {
    @State private var model: AreaEditorModel
    @State private var isConfirmingRemoval = false
    @State private var isBusy = false
    private let onClose: () -> Void

    init(areaID: MaatID, environment: AppEnvironment, onClose: @escaping () -> Void) {
        self._model = State(initialValue: AreaEditorModel(areaID: areaID, environment: environment))
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 0) {
            MaatSectionHeader("Bereich bearbeiten", systemImage: "folder")
                .padding(MaatDesign.Spacing.l)
            MaatSeparator()
            ScrollView {
                VStack(alignment: .leading, spacing: MaatDesign.Spacing.xl) {
                    if let message = model.errorMessage {
                        MaatNoticeRow(message, systemImage: "exclamationmark.triangle", role: .conflict)
                    }
                    nameSection
                    targetSection
                    sourceSection("Kalender", systemImage: "calendar", sources: model.calendars)
                    sourceSection("Listen", systemImage: "list.bullet", sources: model.lists)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(MaatDesign.Spacing.l)
            }
            MaatSeparator()
            footer
                .padding(MaatDesign.Spacing.l)
        }
        .frame(minWidth: Self.minWidth, minHeight: Self.minHeight)
        .background(MaatDesign.Palette.color(.surface))
        .task {
            await model.load()
        }
        .confirmationDialog("Bereich löschen?", isPresented: $isConfirmingRemoval, titleVisibility: .visible) {
            Button("Bereich löschen", role: .destructive) {
                Task {
                    isBusy = true
                    let removed = await model.remove()
                    isBusy = false
                    if removed {
                        onClose()
                    }
                }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Nur der Bereich und seine Zuordnungen werden entfernt. Termine und Aufgaben bleiben in Apple Kalender und Erinnerungen erhalten.")
        }
    }

    /// Mindestgrösse des Sheets im Raster der Abstände.
    private static let minWidth = MaatDesign.Spacing.xxl * 16
    private static let minHeight = MaatDesign.Spacing.xxl * 16

    // MARK: Abschnitte

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
            MaatSectionHeader("Name")
            TextField("Name des Bereichs", text: $model.name)
                .textFieldStyle(.roundedBorder)
                .font(MaatDesign.Typography.body)
        }
    }

    private var targetSection: some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
            MaatSectionHeader("Ziele für neue Einträge")
            targetPicker("Zielliste", selection: $model.targetListID, options: model.writableLists)
            targetPicker("Zielkalender", selection: $model.targetCalendarID, options: model.writableCalendars)
            Text("Schreibgeschützte Kalender und Listen stehen nicht als Ziel zur Wahl.")
                .font(MaatDesign.Typography.caption)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
        }
    }

    private func targetPicker(_ title: String, selection: Binding<String?>, options: [AppleCalendar]) -> some View {
        let isUnavailable = selection.wrappedValue.map { id in !options.contains { $0.id == id } } ?? false
        return Picker(title, selection: selection) {
            Text("Apple-Standard").tag(String?.none)
            ForEach(options) { calendar in
                Text(Self.label(calendar)).tag(Optional(calendar.id))
            }
            if isUnavailable, let current = selection.wrappedValue {
                Text("Nicht verfügbar").tag(Optional(current))
            }
        }
        .pickerStyle(.menu)
    }

    private func sourceSection(_ title: String, systemImage: String, sources: [AppleCalendar]) -> some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
            MaatSectionHeader(title, systemImage: systemImage)
            if sources.isEmpty {
                Text(title == "Kalender" ? "Keine Kalender verfügbar." : "Keine Listen verfügbar.")
                    .font(MaatDesign.Typography.body)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            } else {
                VStack(alignment: .leading, spacing: MaatDesign.Spacing.xs) {
                    ForEach(sources) { source in
                        sourceRow(source)
                    }
                }
            }
        }
    }

    private func sourceRow(_ source: AppleCalendar) -> some View {
        HStack(spacing: MaatDesign.Spacing.s) {
            Toggle(
                Self.label(source),
                isOn: Binding(
                    get: { model.linkedSourceIDs.contains(source.id) },
                    set: { linked in
                        Task {
                            await model.setSource(source, linked: linked)
                        }
                    }
                )
            )
            #if os(macOS)
            .toggleStyle(.checkbox)
            #endif
            .disabled(model.pendingSourceIDs.contains(source.id))
            if !source.allowsModifications {
                MaatStatusBadge("schreibgeschützt", systemImage: "lock")
            }
            Spacer(minLength: 0)
        }
    }

    private var footer: some View {
        HStack(spacing: MaatDesign.Spacing.s) {
            Button("Löschen …", role: .destructive) {
                isConfirmingRemoval = true
            }
            .disabled(isBusy)
            Spacer()
            Button("Abbrechen") {
                onClose()
            }
            .keyboardShortcut(.cancelAction)
            Button("Speichern") {
                Task {
                    isBusy = true
                    let saved = await model.save()
                    isBusy = false
                    if saved {
                        onClose()
                    }
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(isBusy)
        }
    }

    /// Titel mit Konto, z. B. «Uni (iCloud)».
    private static func label(_ calendar: AppleCalendar) -> String {
        calendar.sourceTitle.isEmpty ? calendar.title : calendar.title + " (" + calendar.sourceTitle + ")"
    }
}
