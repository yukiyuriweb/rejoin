import Charts
import SwiftUI

/// The local days on which the user wrote to a session; the first is the day it was started
struct SessionActivity: Codable, Sendable {
    let updated: Double
    let days: [String]
}

/// "2026-12-06" in the local calendar; its first 7 characters name the month
func dayKey(_ date: Date) -> String {
    let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}

enum ActivityCache {
    /// Bump when the transcript readers find user messages differently
    static let version = 1

    static var file: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appending(path: Bundle.main.bundleIdentifier ?? "local.rejoin").appending(path: "activity-v\(version).json")
    }

    /// Reads each changed session's transcript for the times of the user's messages and keeps the rest from the cache.
    /// A session whose transcript cannot be read counts only on the day it was last updated, and is read again next time.
    /// When cancelled, it stops reading and caches what it has read so far.
    static func load(_ sessions: [Session], onProgress: @Sendable (Int, Int) -> Void) -> [String: SessionActivity] {
        let cached = (try? JSONDecoder().decode([String: SessionActivity].self, from: Data(contentsOf: file))) ?? [:]
        var result: [String: SessionActivity] = [:], toCache: [String: SessionActivity] = [:]
        let stale = sessions.filter { cached[$0.id]?.updated != $0.updated.timeIntervalSince1970 }
        for session in sessions {
            if let hit = cached[session.id], hit.updated == session.updated.timeIntervalSince1970 {
                result[session.id] = hit
                toCache[session.id] = hit
            }
        }
        onProgress(0, stale.count)
        for (index, session) in stale.enumerated() {
            if Task.isCancelled { break }
            let dates = ((try? loadTranscript(session)) ?? []).compactMap { $0.role == .user ? $0.date : nil }
            let days = Array(Set(dates.map(dayKey))).sorted()
            if days.isEmpty {
                result[session.id] = SessionActivity(updated: session.updated.timeIntervalSince1970, days: [dayKey(session.updated)])
            } else {
                let activity = SessionActivity(updated: session.updated.timeIntervalSince1970, days: days)
                result[session.id] = activity
                toCache[session.id] = activity
            }
            onProgress(index + 1, stale.count)
        }
        if !stale.isEmpty, let data = try? JSONEncoder().encode(toCache) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        return result
    }
}

enum StatisticsRange: String, CaseIterable, Identifiable {
    case week, month, year
    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }

    var unit: Calendar.Component { self == .year ? .month : .day }

    /// The start of each bar, oldest first, ending with today or this month
    var buckets: [Date] {
        let cal = Calendar.current
        let count = switch self { case .week: 7; case .month: 30; case .year: 12 }
        let now = self == .year ? cal.dateInterval(of: .month, for: .now)!.start : cal.startOfDay(for: .now)
        return (0..<count).reversed().compactMap { cal.date(byAdding: unit, value: -$0, to: now) }
    }

    func key(_ date: Date) -> String {
        self == .year ? String(dayKey(date).prefix(7)) : dayKey(date)
    }
}

struct ActivityBucket: Identifiable {
    var id: Date { date }
    let date: Date
    let worked: Int
    let new: Int
}

struct StatisticsView: View {
    @EnvironmentObject private var store: Store
    @AppStorage("statisticsRange") private var range = StatisticsRange.month
    @State private var activity: [String: SessionActivity]?
    @State private var progress: (done: Int, total: Int)?
    @State private var selected: Date?

    var body: some View {
        content
            .frame(minWidth: 520, minHeight: 320)
            .task(id: store.hasLoaded ? store.sessions.map { "\($0.id)@\($0.updated.timeIntervalSince1970)" } : nil) {
                guard store.hasLoaded else { return }
                let sessions = store.sessions
                let (updates, continuation) = AsyncStream<(Int, Int)>.makeStream(bufferingPolicy: .bufferingNewest(1))
                let progressTask = Task {
                    for await (done, total) in updates where total > 0 { progress = (done, total) }
                }
                // A newer list of sessions cancels this task; the detached read must stop too
                let load = Task.detached(priority: .userInitiated) {
                    ActivityCache.load(sessions) { continuation.yield(($0, $1)) }
                }
                let loaded = await withTaskCancellationHandler { await load.value } onCancel: { load.cancel() }
                continuation.finish()
                progressTask.cancel()
                progress = nil
                guard !Task.isCancelled else { return }
                activity = loaded
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Range", selection: $range) {
                        ForEach(StatisticsRange.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
    }

    @ViewBuilder var content: some View {
        if let activity {
            let buckets = self.buckets(activity)
            let totals = self.totals(activity)
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 32) {
                    figure(totals.worked, "Sessions worked on")
                    figure(totals.new, "New sessions")
                }
                chart(buckets)
            }
            .padding(20)
        } else if let progress {
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))) {
                Text("Reading conversations… \(progress.done) of \(progress.total)")
            }
            .frame(maxWidth: 320)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    func figure(_ value: Int, _ label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value, format: .number).font(.title.weight(.semibold)).monospacedDigit()
            Text(label).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    var newLabel: String { String(localized: "New") }
    var continuedLabel: String { String(localized: "Continued") }

    func chart(_ buckets: [ActivityBucket]) -> some View {
        Chart {
            ForEach(buckets) { bucket in
                // New sessions sit on the baseline; the rest of the bar is the sessions carried over from earlier
                BarMark(x: .value("Date", bucket.date, unit: range.unit), y: .value("Sessions", bucket.new))
                    .foregroundStyle(by: .value("Kind", newLabel))
                BarMark(x: .value("Date", bucket.date, unit: range.unit), y: .value("Sessions", bucket.worked - bucket.new))
                    .foregroundStyle(by: .value("Kind", continuedLabel))
            }
            if let selected, let bucket = buckets.first(where: { range.key($0.date) == range.key(selected) }) {
                RuleMark(x: .value("Date", bucket.date, unit: range.unit))
                    .foregroundStyle(.secondary.opacity(0.15))
                    .lineStyle(StrokeStyle(lineWidth: barWidth(buckets.count)))
                    .zIndex(-1)
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        tooltip(bucket)
                    }
            }
        }
        .chartForegroundStyleScale([newLabel: Color.accentColor, continuedLabel: Color.gray.opacity(0.45)])
        .chartLegend(position: .top, alignment: .leading)
        .chartXSelection(value: $selected)
        .chartXAxis {
            if range == .year {
                AxisMarks(values: .stride(by: .month)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true)
                }
            } else {
                AxisMarks(values: .stride(by: .day, count: range == .week ? 1 : 7)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: range == .week ? .dateTime.weekday(.abbreviated).day() : .dateTime.month(.defaultDigits).day(),
                                   centered: true)
                }
            }
        }
        .chartYAxis {
            AxisMarks { _ in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel()
            }
        }
    }

    /// Wide enough for the highlight behind a bar to cover it
    func barWidth(_ count: Int) -> CGFloat { count <= 12 ? 36 : 14 }

    func tooltip(_ bucket: ActivityBucket) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(bucket.date, format: range == .year ? .dateTime.year().month(.wide) : .dateTime.year().month().day().weekday())
                .font(.caption.weight(.semibold))
            Text("Worked on: \(bucket.worked)").font(.caption)
            Text("New: \(bucket.new)").font(.caption)
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    func buckets(_ activity: [String: SessionActivity]) -> [ActivityBucket] {
        var worked: [String: Int] = [:], new: [String: Int] = [:]
        for session in activity.values {
            // A session counts once per bar, however many of its days fall in it
            for key in Set(session.days.map { range == .year ? String($0.prefix(7)) : $0 }) { worked[key, default: 0] += 1 }
            if let first = session.days.first { new[range == .year ? String(first.prefix(7)) : first, default: 0] += 1 }
        }
        return range.buckets.map { date in
            let key = range.key(date)
            return ActivityBucket(date: date, worked: worked[key] ?? 0, new: new[key] ?? 0)
        }
    }

    /// Distinct sessions across the whole range, so a session worked on over several days counts once
    func totals(_ activity: [String: SessionActivity]) -> (worked: Int, new: Int) {
        let keys = Set(range.buckets.map(range.key))
        func inRange(_ day: String) -> Bool { keys.contains(range == .year ? String(day.prefix(7)) : day) }
        let worked = activity.values.filter { $0.days.contains(where: inRange) }.count
        let new = activity.values.filter { $0.days.first.map(inRange) ?? false }.count
        return (worked, new)
    }
}
