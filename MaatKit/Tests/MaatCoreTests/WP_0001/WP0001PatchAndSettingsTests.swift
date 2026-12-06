import Foundation
import Testing
import MaatCore

@Suite("WP_0001 C2 und C6 Patch-Typen")
struct WP0001PatchTests {
    @Test("EventPatch(): alle Felder .keep")
    func eventPatchKeepsAll() {
        let patch = EventPatch()
        #expect(patch.title == .keep)
        #expect(patch.start == .keep)
        #expect(patch.end == .keep)
        #expect(patch.isAllDay == .keep)
        #expect(patch.location == .keep)
        #expect(patch.notes == .keep)
        #expect(patch.calendarID == .keep)
        #expect(patch.recurrence == .keep)
    }

    @Test("ReminderPatch(): alle Felder .keep")
    func reminderPatchKeepsAll() {
        let patch = ReminderPatch()
        #expect(patch.title == .keep)
        #expect(patch.due == .keep)
        #expect(patch.priority == .keep)
        #expect(patch.notes == .keep)
        #expect(patch.calendarID == .keep)
        #expect(patch.recurrence == .keep)
        #expect(patch.isCompleted == .keep)
        #expect(patch.completionDate == .keep)
    }

    @Test("TaskPatch(): alle Felder .keep")
    func taskPatchKeepsAll() {
        let patch = TaskPatch()
        #expect(patch.title == .keep)
        #expect(patch.listID == .keep)
        #expect(patch.due == .keep)
        #expect(patch.priority == .keep)
        #expect(patch.notes == .keep)
        #expect(patch.recurrence == .keep)
    }

    @Test("Leere Patches überstehen den Codable-Rundlauf")
    func emptyPatchesRoundTrip() throws {
        #expect(try WP0001Probe.roundTrip(EventPatch()) == EventPatch())
        #expect(try WP0001Probe.roundTrip(ReminderPatch()) == ReminderPatch())
        #expect(try WP0001Probe.roundTrip(TaskPatch()) == TaskPatch())
    }

    @Test("Gesetzte Felder inklusive set(nil) überstehen den Codable-Rundlauf")
    func setPatchesRoundTrip() throws {
        var reminder = ReminderPatch()
        reminder.due = .set(nil)
        reminder.completionDate = .set(WP0001Fixture.base)
        reminder.isCompleted = .set(true)
        reminder.priority = .set(1)
        let decodedReminder = try WP0001Probe.roundTrip(reminder)
        #expect(decodedReminder == reminder)
        #expect(decodedReminder.due == .set(nil))
        #expect(decodedReminder.title == .keep)

        var task = TaskPatch()
        task.notes = .set(nil)
        task.listID = .set("wp0001-list")
        let decodedTask = try WP0001Probe.roundTrip(task)
        #expect(decodedTask == task)
        #expect(decodedTask.notes == .set(nil))
        #expect(decodedTask.recurrence == .keep)
    }
}

@Suite("WP_0001 C9 PlanningSettings")
struct WP0001PlanningSettingsTests {
    @Test("standard: 420, 1320, 10, 5, 7")
    func standardValues() {
        let settings = PlanningSettings.standard
        #expect(settings.dayStartMinutes == 420)
        #expect(settings.dayEndMinutes == 1320)
        #expect(settings.preferredGapMinutes == 10)
        #expect(settings.gridMinutes == 5)
        #expect(settings.searchDays == 7)
    }
}
