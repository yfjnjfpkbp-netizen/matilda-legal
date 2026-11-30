import SwiftUI
import AppKit

struct LegalUpdatesView: View {
    @EnvironmentObject private var runtime: WorkspaceRuntime
    let createWatchlist: () -> Void
    let openConnections: () -> Void
    let perform: NativeAction
    @State private var editing: LegalWatchlist?
    @State private var digest: LegalUpdatesDigest?
    @State private var showDigest = false
    @State private var preferences = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NativePageHeading(title: "Legal Updates", subtitle: "Permitted primary sources, explicit destinations, recoverable feed records") {
                Button("New watchlist") { createWatchlist() }.buttonStyle(.borderedProminent)
            }
            VStack(spacing: 0) {
                HStack {
                    Toggle("Allow in-app notification records", isOn: Binding(get: {
                        runtime.snapshot?.updatePreferences?.first?.inAppNotifications ?? false
                    }, set: { enabled in perform { try await runtime.toggleInAppNotifications(enabled) } }))
                        .toggleStyle(.switch)
                    Spacer()
                    Button("Settings → Connections") { openConnections() }
                }.padding(20)
                Divider()
                if let watchlists = runtime.snapshot?.watchlists, !watchlists.isEmpty {
                    ScrollView {
                        VStack(spacing: 16) {
                            ForEach(watchlists) { watchlist in
                                WatchlistCard(watchlist: watchlist, perform: perform,
                                    edit: { editing = watchlist },
                                    digest: { id in showPreview(id) })
                            }
                        }.padding(20)
                    }
                } else {
                    NativeEmptyState(title: "Choose what to watch", detail: "No schedules, public downloads or notifications are enabled by default. Add a watchlist with its own sources and destination.")
                }
            }
            if let deliveries = runtime.snapshot?.deliveries, !deliveries.isEmpty {
                DisclosureGroup("Delivery queue") {
                    ScrollView(.horizontal) {
                        ForEach(deliveries) { delivery in
                            VStack(alignment: .leading) {
                                Text(delivery.status.rawValue).bold()
                                Text("Attempts: \(delivery.attempts)")
                                if let error = delivery.error { Text(error).lineLimit(3) }
                            }.frame(width: 220, alignment: .leading).padding(10)
                        }
                    }
                }
                .padding(20)
                Text("Workspace acceptance is not external provider delivery. Email, Slack and Teams remain unavailable until their provider and permissions are actually connected.")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 20)
            }
        }
        .sheet(item: $editing) { watchlist in
            WatchlistEditorView(watchlist: watchlist, perform: perform)
                .environmentObject(runtime)
                .frame(minWidth: 840, minHeight: 750)
        }
        .sheet(isPresented: $showDigest) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Stored digest preview").font(.title2.bold())
                Text("Stored feed and checkpoints only — no live research is performed for this preview.").foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(digest?.alerts ?? []) { AlertCard(alert: $0) }
                        if digest?.alerts.isEmpty != false { Text("No stored alerts yet. The first successful source check establishes a baseline; it does not notify as if a new law had passed.").foregroundStyle(.secondary) }
                    }
                }
            }.padding(24).frame(width: 650, height: 550)
        }
    }

    private func showPreview(_ id: String) {
        perform { digest = try await runtime.digestUpdates(watchlistId: id); showDigest = true }
    }
}

private struct WatchlistCard: View {
    let watchlist: LegalWatchlist
    let perform: NativeAction
    let edit: () -> Void
    let digest: (String) -> Void
    @EnvironmentObject private var runtime: WorkspaceRuntime
    @State private var checking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading) { Text(watchlist.name).font(.title3.bold()); Text(watchlist.enabled ? "Enabled" : "Paused").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button(watchlist.enabled ? "Pause" : "Enable") {
                    var next = watchlist
                    next.enabled = !watchlist.enabled
                    perform { try await runtime.saveWatchlist(next) }
                }
                Button("Edit") { edit() }
            }
            Text("Topics: \(watchlist.topics.joined(separator: ", "))").font(.callout)
            Text("Jurisdictions: \(watchlist.jurisdictions.joined(separator: ", "))").font(.caption)
            Text("Events: \(watchlist.eventTypes.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary)
            Text("Destinations: \(watchlist.destinations.map { $0.kind.rawValue }.joined(separator: ", "))").font(.caption)
            if !watchlist.sources.isEmpty {
                ForEach(watchlist.sources) { source in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(source.label).font(.subheadline.bold())
                        Text(source.url).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        Text("Last attempt: \(source.lastAttemptAt ?? "Never")").font(.caption)
                        Text("Last successful check: \(source.lastSuccessfulAt ?? "Never")").font(.caption)
                        if let version = source.retrievedVersionOrDate { Text("Retrieved version/date: \(version)").font(.caption) }
                        if let error = source.lastError { Text(error).font(.caption).foregroundStyle(.orange).lineLimit(5) }
                        if let excerpt = source.excerpt { Text(excerpt).font(.callout).lineLimit(8) }
                    }.padding(10).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
                }
            }
            HStack {
                Button(checking ? "Checking…" : "Check now") {
                    checking = true
                    perform {
                        _ = try await runtime.checkUpdates(watchlistId: watchlist.id)
                        checking = false
                    }
                }.disabled(checking || !watchlist.enabled)
                Button("Start scheduler") { perform { _ = try await runtime.startUpdates() } }
                Button("Recover queued records") { perform { _ = try await runtime.recoverUpdates(watchlistId: watchlist.id) } }
                Button("Preview digest") { digest(watchlist.id) }
                Button("Test feed only") { perform { _ = try await runtime.testUpdates(watchlistId: watchlist.id) } }
            }
            .controlSize(.small)
            Text("Checks read only the configured permitted HTTPS sources. The test feed is explicitly a test event, not proof of a legal change.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(18).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct WatchlistEditorView: View {
    @EnvironmentObject private var runtime: WorkspaceRuntime
    let perform: NativeAction
    @State private var model: LegalWatchlist
    @State private var topics = ""
    @State private var otherJurisdictions = ""
    @State private var keywords = ""
    @State private var authorities = ""
    @State private var instruments = ""
    @State private var includeInApp = true
    @State private var email = false
    @State private var slack = false
    @State private var teams = false
    @State private var emailTarget = ""
    @State private var slackTarget = ""
    @State private var teamsTarget = ""
    @State private var inAppPermission = false
    @State private var validationMessage = ""

    init(watchlist: LegalWatchlist?, perform: @escaping NativeAction) {
        self.perform = perform
        let initial = watchlist
        _model = State(initialValue: initial ?? LegalWatchlist(id: "watchlist-\(UUID().uuidString.lowercased())", workspaceId: "", name: "", topics: [], jurisdictions: [], keywords: [], authorities: [], instruments: [], eventTypes: ["enactment", "commencement"], destinations: [], frequency: .weekly, timeZone: TimeZone.current.identifier, sendTime: "09:00", weekday: 5, enabled: false, sources: []))
        _topics = State(initialValue: initial?.topics.joined(separator: ", ") ?? "")
        _otherJurisdictions = State(initialValue: initial?.jurisdictions.filter { !australianRegisterJurisdictions.contains($0) }.joined(separator: ", ") ?? "")
        // Keep the supportive editor free of invented source coverage.
        _keywords = State(initialValue: initial?.keywords.joined(separator: ", ") ?? "")
        _authorities = State(initialValue: initial?.authorities.joined(separator: ", ") ?? "")
        _instruments = State(initialValue: initial?.instruments.joined(separator: ", ") ?? "")
        _includeInApp = State(initialValue: initial?.destinations.contains { $0.kind == .inApp } ?? true)
        _email = State(initialValue: initial?.destinations.contains { $0.kind == .email } ?? false)
        _slack = State(initialValue: initial?.destinations.contains { $0.kind == .slack } ?? false)
        _teams = State(initialValue: initial?.destinations.contains { $0.kind == .teams } ?? false)
        _emailTarget = State(initialValue: initial?.destinations.first { $0.kind == .email }?.target ?? "")
        _slackTarget = State(initialValue: initial?.destinations.first { $0.kind == .slack }?.target ?? "")
        _teamsTarget = State(initialValue: initial?.destinations.first { $0.kind == .teams }?.target ?? "")
    }

    private static let events = ["proposal", "enactment", "amendment", "commencement", "repeal", "decision", "guidance", "correction"]

    var body: some View {
        VStack(spacing: 0) {
            HStack { Text("Edit watchlist").font(.title2.bold()); Spacer() }.padding(20)
            Form {
                Section("Scope") {
                    TextField("Name", text: $model.name)
                    TextField("Topics, comma separated", text: $topics, axis: .vertical)
                    TextField("Keywords", text: $keywords)
                    TextField("Authorities", text: $authorities)
                    TextField("Instruments or cases", text: $instruments)
                    LabeledContent("Updates to include") {
                        VStack(alignment: .leading) {
                            ForEach(Self.events, id: \.self) { event in
                                Toggle(event, isOn: Binding(get: { model.eventTypes.contains(event) }, set: { enabled in
                                    if enabled && !model.eventTypes.contains(event) { model.eventTypes.append(event) }
                                    else if !enabled { model.eventTypes.removeAll { $0 == event } }
                                }))
                            }
                        }
                    }
                }
                Section("Jurisdictions") {
                    ForEach(australianRegisterJurisdictions, id: \.self) { jurisdiction in
                        Toggle(jurisdiction, isOn: Binding(get: { model.jurisdictions.contains(jurisdiction) }, set: { enabled in
                            if enabled && !model.jurisdictions.contains(jurisdiction) { model.jurisdictions.append(jurisdiction) }
                            else if !enabled { model.jurisdictions.removeAll { $0 == jurisdiction } }
                        }))
                    }
                    TextField("Other countries, states or legal systems", text: $otherJurisdictions, axis: .vertical)
                }
                Section("Primary-source HTTPS URLs") {
                    ForEach($model.sources) { $source in
                        TextField("Source name", text: $source.label)
                        TextField("https://issuing-authority.example/current-version", text: $source.url)
                        Text("Last successful check: \(source.lastSuccessfulAt ?? "Never") · \(source.retrievedVersionOrDate ?? "Version not established")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Add source") {
                        model.sources.append(LegalWatchSource(id: "source-\(UUID().uuidString.lowercased())", label: "Configured primary source", kind: .official, url: "", status: "not-checked", coverage: "Not checked"))
                    }
                    Text("Source changes are not automatic legal conclusions. Current-force status and later treatment must be checked with available authoritative material.")
                        .font(.caption)
                }
                Section("Delivery and schedule") {
                    Toggle("In-app workspace feed", isOn: $includeInApp)
                    if includeInApp { Toggle("Allow in-app notification records", isOn: $inAppPermission) }
                    Toggle("Email", isOn: $email)
                    if email { TextField("Destination email", text: $emailTarget) }
                    Toggle("Slack", isOn: $slack)
                    if slack { TextField("Channel, such as #legal-updates", text: $slackTarget) }
                    Toggle("Microsoft Teams", isOn: $teams)
                    if teams { TextField("Team / channel", text: $teamsTarget) }
                    Picker("Frequency", selection: $model.frequency) {
                        Text("On source change (bounded checks)").tag(LegalWatchFrequency.immediate)
                        Text("Daily").tag(LegalWatchFrequency.daily)
                        Text("Weekly").tag(LegalWatchFrequency.weekly)
                    }
                    TextField("Send time (24-hour, such as 09:00)", text: $model.sendTime)
                    Picker("Weekday", selection: $model.weekday) {
                        ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                    }
                    Picker("Time zone", selection: $model.timeZone) {
                        Text(TimeZone.current.identifier).tag(TimeZone.current.identifier)
                        Text("Australia/Sydney").tag("Australia/Sydney")
                        Text("Australia/Brisbane").tag("Australia/Brisbane")
                        Text("Australia/Perth").tag("Australia/Perth")
                        Text("UTC").tag("UTC")
                    }
                    Text("Email, Slack and Teams require an actually authorised provider account. Choosing one here does not enable notification delivery or message import.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Enable this watchlist", isOn: $model.enabled)
                if !validationMessage.isEmpty { Text(validationMessage).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button("Save watchlist") { save() }.buttonStyle(.borderedProminent)
                }
            }.formStyle(.grouped)
        }
        .onAppear { inAppPermission = runtime.snapshot?.updatePreferences?.first?.inAppNotifications ?? false }
    }

    private func save() {
        var next = model
        next.workspaceId = runtime.workspaceId
        next.topics = split(topics)
        next.keywords = split(keywords)
        next.authorities = split(authorities)
        next.instruments = split(instruments)
        next.jurisdictions.append(contentsOf: split(otherJurisdictions))
        var destinations: [WatchDestination] = []
        if includeInApp { destinations.append(WatchDestination(id: stableDestination(.inApp), kind: .inApp, target: "Workspace feed")) }
        if email { destinations.append(WatchDestination(id: stableDestination(.email), kind: .email, target: emailTarget)) }
        if slack { destinations.append(WatchDestination(id: stableDestination(.slack), kind: .slack, target: slackTarget)) }
        if teams { destinations.append(WatchDestination(id: stableDestination(.teams), kind: .teams, target: teamsTarget)) }
        next.destinations = destinations
        if !next.enabled { next.destinations = next.destinations.map { $0 } }
        guard validation(next) else { return }
        perform {
            try await runtime.saveWatchlist(next)
            if includeInApp && inAppPermission { try await runtime.toggleInAppNotifications(true) }
        }
    }

    private func validation(_ value: LegalWatchlist) -> Bool {
        if value.enabled && (value.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || value.sources.isEmpty || value.destinations.isEmpty) {
            validationMessage = "An enabled watchlist needs a name, at least one primary source and a chosen destination."
            return false
        }
        for source in value.sources {
            guard let url = URL(string: source.url), url.scheme == "https", url.host != nil, url.user == nil, url.password == nil else {
                validationMessage = "Each source must be an explicit HTTPS URL without embedded credentials."
                return false
            }
        }
        if value.sendTime.range(of: "^(?:[01][0-9]|2[0-3]):[0-5][0-9]$", options: .regularExpression) == nil {
            validationMessage = "Enter a 24-hour send time such as 09:00."
            return false
        }
        for destination in value.destinations where destination.kind != .inApp && destination.target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            validationMessage = "Enter the exact target for each selected external destination. It is still not activated without provider authorisation."
            return false
        }
        validationMessage = ""
        return true
    }

    private func stableDestination(_ kind: WatchDestinationKind) -> String {
        model.destinations.first { $0.kind == kind }?.id ?? "destination-\(UUID().uuidString.lowercased())"
    }
}

private let australianRegisterJurisdictions = [
    "Australia (Commonwealth)", "New South Wales", "Victoria", "Queensland", "Western Australia",
    "South Australia", "Tasmania", "Australian Capital Territory", "Northern Territory"
]

private func split(_ value: String) -> [String] {
    value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
}

private struct AlertCard: View {
    let alert: LegalAlert
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(alert.title).font(.headline)
            Text(alert.statusLabel.rawValue).font(.caption).foregroundStyle(.secondary)
            Text(alert.body)
            Text(alert.effectiveText).foregroundStyle(.secondary)
            Text(alert.matchReason).font(.caption)
            Text(alert.createdAt).font(.caption).foregroundStyle(.secondary)
            if let url = URL(string: alert.citation.url), url.scheme == "https" {
                Button("Open primary source") { _ = NSWorkspace.shared.open(url) }
            }
        }.padding(14).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }
}
