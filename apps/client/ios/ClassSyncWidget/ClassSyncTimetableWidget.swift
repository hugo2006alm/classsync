import OSLog
import SwiftUI
import WidgetKit

extension TimetableEntry: TimelineEntry {}

private struct TimetableProvider: TimelineProvider {
    private let log = Logger(subsystem: "app.classsync.classsync", category: "WidgetTimeline")

    private func load(at now: Date) -> (Schedule?, String?) {
        #if CLASSSYNC_WIDGET_DEMO
        let seconds = Int64(now.timeIntervalSince1970)
        let first = (seconds - seconds % 120) * 1000
        let slots = (0..<12).map { index in
            let start = first + Int64(index) * 120_000
            return Lesson(
                start: start, end: start + 90_000, subject: "Demo class \((start / 120_000) % 100)",
                type: "Lab", room: "A.101", teacher: "Demo teacher", group: "T1"
            )
        }
        return (Schedule(savedAt: seconds * 1000, fixture: true, slots: slots), nil)
        #else
        do {
            let schedule = try JSONDecoder().decode(Schedule.self, from: TimetableWidgetStorage.read())
            guard schedule.slots.count <= 120 else { return (nil, "Invalid timetable") }
            return (schedule, nil)
        } catch TimetableWidgetStorage.Failure.containerUnavailable {
            return (nil, "Widget container unavailable")
        } catch {
            log.notice("Timetable snapshot unavailable or invalid")
            return (nil, "Open ClassSync to sync timetable")
        }
        #endif
    }

    func placeholder(in context: Context) -> TimetableEntry {
        TimetableEntry(date: .now, schedule: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (TimetableEntry) -> Void) {
        let now = Date.now
        let (schedule, status) = load(at: now)
        completion(TimetableEntry(date: now, schedule: schedule, status: status))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TimetableEntry>) -> Void) {
        let now = Date.now
        let (schedule, status) = load(at: now)
        let entries = TimetableEntry.dates(from: now, schedule: schedule).map {
            TimetableEntry(date: $0, schedule: schedule, status: status)
        }
        #if CLASSSYNC_WIDGET_DEMO
        let refresh = now.addingTimeInterval(20 * 60)
        #else
        let refresh = now.addingTimeInterval(24 * 3600)
        #endif
        completion(Timeline(entries: entries, policy: .after(refresh)))
    }
}

private struct TimetableView: View {
    let entry: TimetableEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.colorScheme) private var colorScheme

    private var primary: Lesson? { entry.current.first ?? entry.next }
    private var following: [Lesson] {
        guard let first = primary else { return [] }
        return entry.lessons.filter { $0.id != first.id }
    }
    private var title: String { entry.current.isEmpty ? "Next class" : "Current class" }
    private func dayLabel(for lesson: Lesson) -> String {
        let calendar = Calendar.current
        if calendar.isDate(lesson.begins, inSameDayAs: entry.date) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: entry.date),
           calendar.isDate(lesson.begins, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        return lesson.begins.formatted(.dateTime.weekday(.abbreviated))
    }
    private var paperBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.082, green: 0.098, blue: 0.094)
            : Color(red: 0.996, green: 0.988, blue: 0.973)
    }
    private var accentColor: Color {
        colorScheme == .dark
            ? Color(red: 0.612, green: 0.820, blue: 0.788)
            : Color(red: 0.141, green: 0.325, blue: 0.310)
    }
    private var emptyLabel: String {
        if let status = entry.status { return status }
        guard let schedule = entry.schedule, entry.date < schedule.expires else {
            return "Open ClassSync to refresh"
        }
        return "No upcoming class"
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .containerBackground(for: .widget) {
                if renderingMode == .fullColor {
                    paperBackground
                }
            }
            .widgetURL(URL(string: "classsync://timetable/academic?section=0"))
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryInline:
            if let lesson = primary {
                Label([lesson.subject, lesson.room].filter { !$0.isEmpty }.joined(separator: " \u{00B7} "), systemImage: "calendar")
                    .privacySensitive()
            } else {
                Text(emptyLabel)
            }
        case .accessoryRectangular:
            if let lesson = primary {
                VStack(alignment: .leading, spacing: 1) {
                    Text(lesson.subject).font(.headline).lineLimit(1)
                    (Text(lesson.begins, style: .time) + Text(lesson.room.isEmpty ? "" : " \u{00B7} " + lesson.room))
                        .font(.caption).lineLimit(1)
                    Text(lesson.teacher).font(.caption2).lineLimit(1)
                }
                .privacySensitive()
            } else {
                Text(emptyLabel)
            }
        case .systemLarge:
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(entry.today.isEmpty ? "Up next" : "Today")
                        .font(.headline)
                        .foregroundStyle(accentColor)
                        .widgetAccentable()
                    Spacer()
                    Text("Timetable").font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                if let lesson = primary {
                    heroLessonBlock(lesson, label: title)
                    if !following.isEmpty {
                        Divider()
                        let rest = Array(following.prefix(3))
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Following")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(Array(rest.enumerated()), id: \.element.id) { index, item in
                                compactLessonRow(item)
                                if index < rest.count - 1 {
                                    Divider()
                                }
                            }
                        }
                    } else {
                        Spacer(minLength: 8)
                        Divider()
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle")
                                .font(.caption)
                                .foregroundStyle(accentColor)
                                .widgetAccentable()
                            Text("No other classes in the next 4 days")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                } else {
                    Spacer(minLength: 4)
                    emptyCard
                    Spacer(minLength: 4)
                }
            }
        case .systemMedium:
            if let lesson = primary {
                if let second = following.first {
                    HStack(alignment: .top, spacing: 12) {
                        lessonRow(lesson, title: title, detailed: true)
                        Divider()
                        let secondDay = dayLabel(for: second)
                        let secondTitle = !entry.current.isEmpty
                            ? "Next class"
                            : (secondDay == "Today" ? "Following" : secondDay)
                        lessonRow(second, title: secondTitle, detailed: true)
                    }
                } else {
                    singleMediumHero(lesson, label: title)
                }
            } else {
                emptyCard
            }
        default:
            if let lesson = primary {
                lessonRow(lesson, title: title, detailed: false)
            } else {
                emptyCard
            }
        }
    }

    private func singleMediumHero(_ lesson: Lesson, label: String) -> some View {
        let day = dayLabel(for: lesson)
        let meta = [lesson.type, lesson.group, lesson.teacher]
            .filter { !$0.isEmpty }
            .joined(separator: " \u{00B7} ")
        let deadline = lesson.begins > entry.date ? lesson.begins : lesson.ends
        return HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accentColor)
                    .widgetAccentable()
                Text(lesson.subject)
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)
                if !meta.isEmpty {
                    Text(meta)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Text(day)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                (Text(lesson.begins, style: .time) + Text(verbatim: "\u{2013}") + Text(lesson.ends, style: .time))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if !lesson.room.isEmpty {
                    Text("Room \(lesson.room)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accentColor)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(timerInterval: entry.date...deadline, countsDown: true)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(width: 112, alignment: .leading)
        }
        .privacySensitive()
    }

    private func heroLessonBlock(_ lesson: Lesson, label: String) -> some View {
        let day = dayLabel(for: lesson)
        let meta = [lesson.type, lesson.group, lesson.teacher]
            .filter { !$0.isEmpty }
            .joined(separator: " \u{00B7} ")
        let deadline = lesson.begins > entry.date ? lesson.begins : lesson.ends
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accentColor)
                    .widgetAccentable()
                Spacer()
                Text(timerInterval: entry.date...deadline, countsDown: true)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(lesson.subject)
                .font(.headline.weight(.semibold))
                .lineLimit(2)
            HStack(spacing: 8) {
                (Text(day == "Today" ? "" : "\(day) \u{00B7} ")
                    + Text(lesson.begins, style: .time)
                    + Text(verbatim: "\u{2013}")
                    + Text(lesson.ends, style: .time))
                    .font(.caption.monospacedDigit())
                    .lineLimit(1)
                if !lesson.room.isEmpty {
                    Text("Room \(lesson.room)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accentColor)
                        .lineLimit(1)
                }
            }
            if !meta.isEmpty {
                Text(meta)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .privacySensitive()
    }

    private func compactLessonRow(_ lesson: Lesson) -> some View {
        let day = dayLabel(for: lesson)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(lesson.subject)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                (Text(day == "Today" ? "" : "\(day) \u{00B7} ")
                    + Text(lesson.begins, style: .time)
                    + Text(verbatim: "\u{2013}")
                    + Text(lesson.ends, style: .time))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !lesson.room.isEmpty {
                Text(lesson.room)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accentColor)
                    .lineLimit(1)
            }
        }
        .privacySensitive()
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "calendar")
                .font(.subheadline)
                .foregroundStyle(accentColor)
                .widgetAccentable()
            Text(emptyLabel)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
    }

    private func lessonRow(_ lesson: Lesson, title: String?, detailed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let title {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accentColor)
                    .widgetAccentable()
            }
            Text(lesson.subject).font(.subheadline.weight(.semibold)).lineLimit(2)
            (Text(lesson.begins, style: .time) + Text(verbatim: "\u{2013}") + Text(lesson.ends, style: .time))
                .font(.caption.monospacedDigit())
                .lineLimit(1)
            if !lesson.room.isEmpty {
                Text("Room \(lesson.room)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accentColor)
                    .lineLimit(1)
            }
            if detailed {
                let meta = [lesson.group, lesson.type, lesson.teacher].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
                if !meta.isEmpty {
                    Text(meta)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if family == .systemMedium {
                    let deadline = lesson.begins > entry.date ? lesson.begins : lesson.ends
                    Text(timerInterval: entry.date...deadline, countsDown: true)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .privacySensitive()
    }
}

@main
struct ClassSyncTimetableWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ClassSyncTimetable", provider: TimetableProvider()) {
            TimetableView(entry: $0)
        }
        .configurationDisplayName("ClassSync Timetable")
        .description("See your current and upcoming classes.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryInline, .accessoryRectangular])
    }
}
