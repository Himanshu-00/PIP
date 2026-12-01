import AppKit

/// "Visa expires in 7 days": dates your files say something is due on
/// (`FileDates`, content.db `dates`). Each one flashes in the notch once at
/// about 30 days, 7 days and the day before; the nearest within 30 days is
/// the hover panel's "coming up" row. No polling: one timer to the next
/// reminder, and a look again at midnight, on wake, and when a file's dates
/// are saved. Design notes: Docs/history/Sensors.md.
@MainActor
final class ComingUp: ObservableObject {

    /// The hover row: the nearest date and how far off it is, so the row
    /// changes when the day does.
    struct Next: Equatable {
        let due: ContentStore.DueDate
        let when: String
    }

    @Published private(set) var next: Next?

    /// Shows a reminder in the closed notch.
    var flash: ((String) -> Void)?
    /// False while the screen is off: the reminder waits for the wake.
    var canFlash: () -> Bool = { true }

    /// Reminders, in days before.
    private static let stages = [30, 7, 1]
    /// The hour a reminder is due on its day: not at midnight, when nobody's there.
    private static let hour = 9

    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var checking: Task<Void, Never>?

    func start() {
        guard observers.isEmpty else { return }
        for name in [Notification.Name.NSCalendarDayChanged, FileDates.changed] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        refresh()
    }

    /// Looks again: the row, a reminder due now, the next timer.
    func refresh() {
        checking?.cancel()
        checking = Task { [weak self] in await self?.check() }
    }

    func dismiss(_ due: ContentStore.DueDate) {
        ActivityLog.write(.system, "coming up: dismissed one for \((due.path as NSString).lastPathComponent)")
        Task {
            await ContentStore.shared.markDate(path: due.path, date: due.date, dismiss: true)
            refresh()
        }
    }

    /// The moment a reminder `days` before `date` is due.
    private static func moment(_ date: Date, days: Int) -> Date {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: date)) ?? date
        return calendar.date(byAdding: .hour, value: hour, to: day) ?? day
    }

    private func check() async {
        let now = Date()
        let rows = await ContentStore.shared.upcomingDates(until: now.addingTimeInterval(366 * 86_400))
        guard !Task.isCancelled else { return }
        // A file gone since: left out (the indexer drops its rows).
        let present = rows.filter { FileManager.default.fileExists(atPath: $0.path) }

        let nearest = present.first { FileDates.daysLeft(until: $0.date, from: now) <= 30 }
        let wanted = nearest.map { Next(due: $0, when: FileDates.when($0.date, from: now)) }
        if next != wanted { next = wanted }

        var upcoming: Date?
        func soonest(_ date: Date) { if upcoming.map({ date < $0 }) ?? true { upcoming = date } }
        var flashed = false
        for row in present {
            // The reminder for how near it is: the first at once, a later
            // one from its morning (found 7 days off: one, not 30 then 7).
            let days = FileDates.daysLeft(until: row.date, from: now)
            if let stage = Self.stages.filter({ days <= $0 }).min(),
               row.shown == 0 || (row.shown > stage && Self.moment(row.date, days: stage) <= now) {
                if !flashed, canFlash() {
                    flashed = true
                    let text = "\(row.label) \(FileDates.when(row.date, from: now))"
                    ActivityLog.write(.system, "coming up: reminder \(stage) days before, "
                                      + "\((row.path as NSString).lastPathComponent) (\(FileDates.when(row.date, from: now)))")
                    flash?(text)
                    await ContentStore.shared.markDate(path: row.path, date: row.date, shown: stage)
                } else if canFlash() {
                    // One at a time: the next a little later.
                    soonest(now.addingTimeInterval(12))
                }
            }
            for stage in Self.stages where stage < (row.shown == 0 ? 31 : row.shown) && Self.moment(row.date, days: stage) > now {
                soonest(Self.moment(row.date, days: stage))
            }
        }
        schedule(upcoming)
    }

    private func schedule(_ date: Date?) {
        timer?.invalidate()
        timer = nil
        guard let date else { return }
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
