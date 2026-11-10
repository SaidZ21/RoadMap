import SwiftUI
import SwiftData

struct EventEditorView: View {
    @Bindable var event: Event
    /// День конкретного повторения, из которого открыт редактор.
    var occurrenceDay: Date?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    private static let reminders: [(Int, String)] = [
        (-1, "Нет"), (0, "В момент начала"), (5, "За 5 минут"), (15, "За 15 минут"),
        (30, "За 30 минут"), (60, "За 1 час"), (1440, "За 1 день")
    ]

    private var isBlank: Bool { event.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        Form {
            Section {
                TextField("Название события", text: $event.title, axis: .vertical)
                    .font(.title3.weight(.semibold))
            }

            Section {
                Toggle("Весь день", isOn: $event.isAllDay)
                DatePicker("Начало", selection: $event.start, displayedComponents: event.isAllDay ? [.date] : [.date, .hourAndMinute])
                if !event.isAllDay {
                    DatePicker("Конец", selection: $event.end, in: event.start..., displayedComponents: [.date, .hourAndMinute])
                }
            }
            .onChange(of: event.start) { old, new in
                // Сдвиг начала сохраняет длительность.
                let length = max(event.end.timeIntervalSince(old), 300)
                event.end = new.addingTimeInterval(length)
            }

            Section("Повторение") {
                Picker("Повторять", selection: $event.recurrence) {
                    ForEach(Recurrence.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if event.recurrence != .none {
                    Stepper("Интервал: \(event.interval) \(event.recurrence.unit)", value: $event.interval, in: 1...30)
                    if event.recurrence == .weekly {
                        WeekdayPicker(selection: $event.weekdays, color: Palette.color(event.colorKey))
                    }
                    OptionalDatePicker(title: "Закончить повтор", date: $event.recurrenceEnd,
                                       defaultDate: event.start.adding(months: 1))
                }
            }

            Section {
                Picker("Напоминание", selection: $event.reminderMinutes) {
                    ForEach(Self.reminders, id: \.0) { Text($0.1).tag($0.0) }
                }
            }

            Section("Цвет") { ColorPickerRow(selection: $event.colorKey) }

            Section("Заметки") {
                TextField("Заметки", text: $event.detail, axis: .vertical).lineLimit(2...10)
            }

            LinksSection(owner: EntityRef(kind: .event, id: event.uid))
            AttachmentsSection(owner: EntityRef(kind: .event, id: event.uid))

            Section {
                Button("Удалить событие", role: .destructive) {
                    if event.recurrence != .none, occurrenceDay != nil {
                        confirmDelete = true
                    } else {
                        deleteAll()
                    }
                }
            }
        }
        .editorChrome("Событие", isValid: !isBlank)
        .interactiveDismissDisabled(isBlank)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if isBlank { Button("Отмена", action: deleteAll) }
            }
        }
        .confirmationDialog("Это повторяющееся событие", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить только это") {
                if let day = occurrenceDay { event.skippedDays.append(day.startOfDay) }
                dismiss()
            }
            Button("Удалить все повторения", role: .destructive, action: deleteAll)
        }
        .onChange(of: event.reminderMinutes) { old, new in
            guard old < 0, new >= 0 else { return }
            Task { _ = await NotificationService.requestAuthorization() }
        }
        .onDisappear { NotificationService.refresh(context) }
    }

    private func deleteAll() {
        DataService.delete(event, context)
        dismiss()
    }
}

struct WeekdayPicker: View {
    @Binding var selection: [Int]
    var color: Color = .accentColor

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Weekdays.ordered, id: \.self) { day in
                let isOn = selection.contains(day)
                Text(Weekdays.shortName(day))
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .foregroundStyle(isOn ? Color.white : Color.primary)
                    .background(isOn ? AnyShapeStyle(color) : AnyShapeStyle(Color(.tertiarySystemFill)), in: Circle())
                    .contentShape(Circle())
                    .onTapGesture {
                        if isOn { selection.removeAll { $0 == day } } else { selection.append(day) }
                    }
                    .accessibilityLabel(Weekdays.name(day))
                    .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}
