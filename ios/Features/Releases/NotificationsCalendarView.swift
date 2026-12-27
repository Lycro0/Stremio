import SwiftUI

struct NotificationsCalendarView: View {
    @EnvironmentObject private var tracker: LibraryReleaseTracker
    @EnvironmentObject private var profile: Profile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var zone
    @State private var schedule: Bool
    @State private var selected = Date()
    @State private var all = true
    @State private var settings = false
    @State private var requesting = false

    init(showCalendar: Bool = false) {
        _schedule = State(initialValue: showCalendar)
    }

    private var local: Calendar {
        var value = calendar
        value.timeZone = zone
        return value
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Picker("Show", selection: $schedule) {
                    Text("Updates").tag(false)
                    Text("Calendar").tag(true)
                }.pickerStyle(.segmented).padding(.horizontal)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if schedule { week.padding(.horizontal, -12) }
                        if tracker.loading { ProgressView().tint(NetflixTheme.accent).frame(maxWidth: .infinity) }
                        if let message = tracker.message {
                            Text(message).font(.footnote).foregroundColor(NetflixTheme.secondary)
                        }
                        if schedule { agenda } else { updates }
                    }.padding(.horizontal).padding(.bottom, 24)
                }.refreshable { await tracker.refresh(profile: profile, force: true) }
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { settings = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("Episode notification settings")
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $settings) { preferences }
        }
        .tint(.white)
        .presentationDragIndicator(.visible)
        .onAppear { tracker.tick(); if !schedule { tracker.markRead() } }
        .onChange(of: schedule) { if !$0 { tracker.markRead() } }
        .onChange(of: tracker.unreadCount) { if !schedule && $0 > 0 { tracker.markRead() } }
        .onDisappear { tracker.tick() }
    }

    private var preferences: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Look back", selection: $tracker.lookbackDays) {
                        ForEach([7, 14, 30, 60, 90], id: \.self) { days in
                            Text("\(days) days").tag(days)
                        }
                    }
                    Toggle("Episode reminders", isOn: Binding(
                        get: { tracker.remindersEnabled },
                        set: { value in
                            requesting = true
                            Task { await tracker.setReminders(value); requesting = false }
                        }
                    )).disabled(requesting).tint(NetflixTheme.positive)
                    if let message = tracker.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                } footer: {
                    Text("Opening Updates clears the badge. Episodes stay here until watched or outside the selected time range. Reminders use the release times supplied by your add-ons.")
                }
                Section("Shows") {
                    ForEach(tracker.shows) { show in
                        Toggle(show.name, isOn: Binding(
                            get: { !tracker.isMuted(show.id) },
                            set: { enabled in
                                if enabled == tracker.isMuted(show.id) { tracker.toggleMute(show.id) }
                            }
                        )).tint(NetflixTheme.positive)
                    }
                }
                Section { NavigationLink("Downloads") { DownloadsView() } }
            }
            .navigationTitle("Episode alerts").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { settings = false } } }
        }
    }

    @ViewBuilder private var updates: some View {
        if tracker.updates.isEmpty && !tracker.loading {
            empty("You’re all caught up", "New episodes from series in your library will appear here.", "bell")
        }
        ForEach(tracker.updates) { episode in
            ReleaseRow(item: episode, upcoming: false)
        }
    }

    private func shift(_ days: Int) {
        selected = local.date(byAdding: .day, value: days, to: selected) ?? selected
        all = false
    }

    private var week: some View {
        let start = local.dateInterval(of: .weekOfYear, for: selected)?.start ?? selected
        let days = (0..<7).compactMap { local.date(byAdding: .day, value: $0, to: start) }
        let marked = Set(tracker.upcoming.map { local.startOfDay(for: $0.released) })
        return VStack(spacing: 8) {
            HStack {
                Button { shift(-7) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                    .accessibilityLabel("Previous week")
                Spacer()
                Text(selected.formatted(.dateTime.month(.wide).year())).font(.headline)
                Spacer()
                Button { shift(7) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                    .accessibilityLabel("Next week")
            }
            HStack(spacing: 2) {
                ForEach(days, id: \.self) { date in
                    let active = !all && local.isDate(selected, inSameDayAs: date)
                    let releases = marked.contains(local.startOfDay(for: date))
                    Button {
                        selected = date
                        all = false
                        UISelectionFeedbackGenerator().selectionChanged()
                    } label: {
                        VStack(spacing: 5) {
                            Text(date.formatted(.dateTime.weekday(.abbreviated))).font(.caption2)
                                .foregroundColor(NetflixTheme.secondary).lineLimit(1).minimumScaleFactor(0.7)
                            Text(date.formatted(.dateTime.day())).font(.headline.monospacedDigit())
                            Circle().fill(releases ? NetflixTheme.accent : Color.clear).frame(width: 6, height: 6)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                        .background(active ? NetflixTheme.input : .clear, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? NetflixTheme.accent : .clear))
                    }
                    .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                    .accessibilityValue(releases ? "Episodes scheduled" : "No releases")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }.dynamicTypeSize(...DynamicTypeSize.xLarge)
            ViewThatFits(in: .horizontal) {
                HStack { today; Spacer(); allToggle.fixedSize() }
                VStack { today; allToggle }
            }.font(.subheadline)
            Text("Times in " + zone.identifier.replacingOccurrences(of: "_", with: " "))
                .font(.caption).foregroundColor(NetflixTheme.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.horizontal, 16)
    }

    private var today: some View {
        Button("Jump to Today") { selected = Date(); all = false }.fontWeight(.semibold).frame(minHeight: 44)
    }
    private var allToggle: some View { Toggle("All Upcoming", isOn: $all).tint(NetflixTheme.positive) }

    @ViewBuilder private var agenda: some View {
        let events = tracker.upcoming.filter { all || local.isDate($0.released, inSameDayAs: selected) }
        let grouped = Dictionary(grouping: events) { local.startOfDay(for: $0.released) }
        if events.isEmpty && !tracker.loading {
            empty(all ? "No releases scheduled" : "No upcoming episodes that day",
                  all ? "Add a series to your library or check back when your add-ons publish air dates." : "Select another day or turn on All Upcoming.", "calendar")
        }
        ForEach(grouped.keys.sorted(), id: \.self) { day in
            Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide).year()))
                .font(.headline).padding(.top, 8).accessibilityAddTraits(.isHeader)
            ForEach(grouped[day] ?? []) { episode in
                ReleaseRow(item: episode, upcoming: true)
            }
        }
    }

    private func empty(_ title: String, _ text: String, _ symbol: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.largeTitle).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(text).font(.subheadline).foregroundColor(NetflixTheme.secondary)
        }.multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity)
    }
}

private struct ReleaseRow: View {
    @EnvironmentObject private var tracker: LibraryReleaseTracker
    @Environment(\.dynamicTypeSize) private var size
    let item: LibraryRelease
    let upcoming: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TitleLink(title: item.show, openSources: !upcoming, episodeID: item.episodeID, release: item,
                      onPresentation: { showing in if !showing { tracker.tick() } }) {
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    CachedArtwork(url: item.thumbnail ?? item.show.poster, name: item.show.name, slot: item.thumbnail == nil ? .poster : .episode)
                        .frame(width: item.thumbnail == nil ? 64 : 104, height: item.thumbnail == nil ? 96 : 64)
                        .clipShape(RoundedRectangle(cornerRadius: CinemaLayout.poster))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.show.name).font(.headline).lineLimit(2)
                        Text("S\(item.season) E\(item.episode) · \(item.name)")
                            .font(.subheadline).foregroundColor(NetflixTheme.synopsis).lineLimit(3)
                        Group {
                            if upcoming { Text(item.released, style: .time) }
                            else { Text(item.released, style: .relative) + Text(" ago") }
                        }.font(.caption.monospacedDigit()).foregroundColor(NetflixTheme.secondary)
                    }
                    Spacer(minLength: 0)
                }.multilineTextAlignment(.leading).contentShape(Rectangle())
            }
            HStack {
                if !upcoming {
                    Button {
                        tracker.markWatched(item)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } label: {
                        Label("Mark Watched", systemImage: "checkmark.circle").font(.subheadline.bold())
                    }.frame(minHeight: 44)
                }
                Spacer(minLength: 0)
                Button { tracker.toggleMute(item.show.id) } label: {
                    Image(systemName: tracker.isMuted(item.show.id) ? "bell.slash" : "bell")
                        .frame(width: 44, height: 44)
                }.accessibilityLabel((tracker.isMuted(item.show.id) ? "Unmute " : "Mute ") + item.show.name)
            }
        }.padding(12).background(NetflixTheme.sheet, in: RoundedRectangle(cornerRadius: 14))
    }
}
