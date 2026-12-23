import SwiftUI

@main
struct JadeApp: App {
    var body: some Scene { WindowGroup { Board() } }
}

private let ink = Color(red: 0.045, green: 0.105, blue: 0.19)
private let yellow = Color(red: 1, green: 0.81, blue: 0.12)


struct Board: View {
    @Environment(\.colorScheme) private var scheme
    private var green: Color { scheme == .dark ? Color(red: 0.38, green: 0.94, blue: 0.74) : Color(red: 0, green: 0.38, blue: 0.25) }
    private var surface: Color { scheme == .dark ? Color(red: 0.025, green: 0.07, blue: 0.09) : .white }
    private var panel: Color { scheme == .dark ? Color(red: 0.06, green: 0.24, blue: 0.23) : ink }
    @StateObject private var guide = Guide()
    @State private var expanded = false
    @State private var diagnostics = false
    @State private var choosing = false
    @State private var query = ""
    @Environment(\.scenePhase) private var phase
    @ScaledMetric private var large = 52.0
    private var heading: CGFloat { min(large, 62) }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        HStack(spacing: 4) {
                            Image("Gem").resizable().frame(width: 36, height: 36).accessibilityHidden(true)
                            Text("Jade").font(.system(size: 34, weight: .regular, design: .serif))
                                .foregroundStyle(green)
                        }.fixedSize()
                        Button { diagnostics = true } label: {
                            Image(systemName: "waveform.path.ecg").font(.title2.bold())
                                .frame(width: 48, height: 48).foregroundStyle(green).background(green.opacity(0.12), in: Circle())
                        }.accessibilityLabel("Diagnostyka")
                        Spacer()
                        if guide.manual {
                            Button("Wróć do GPS", action: guide.locate).font(.title3.bold())
                        } else {
                            Button { query = ""; choosing = true } label: {
                                Label("Szukaj", systemImage: "magnifyingglass").font(.title3.bold())
                                    .frame(minHeight: 48)
                            }.disabled(guide.stops.isEmpty)
                        }
                    }.id("top")
                    if let stop = guide.selected {
                        route(stop).onAppear { guide.visible("firstStop", id: stop.id) }
                        Text("Najbliższe odjazdy").font(.title.bold()).accessibilityAddTraits(.isHeader)
                        if !guide.message.isEmpty { Text(guide.message).font(.title2) }
                        ForEach(Array(guide.trips.prefix(expanded ? 8 : 3).enumerated()), id: \.offset) { index, trip in
                            if index == 0 {
                                firstDeparture(trip, Date()).onAppear { guide.visible("firstDeparture", id: stop.id) }
                            } else {
                                departure(trip, Date())
                                Divider()
                            }
                        }
                        if guide.trips.count > 3 {
                            Button(expanded ? "Pokaż mniej" : "Więcej odjazdów") { expanded.toggle() }
                                .font(.title2.bold()).foregroundStyle(green)
                        }
                    } else if !guide.options.isEmpty {
                        alternatives()
                    } else {
                        Text(guide.status).font(.largeTitle.bold())
                    }
                    if guide.stops.isEmpty && !guide.loading {
                        Button("Spróbuj ponownie") { Task { await guide.load() } }.font(.title2.bold())
                    }
                    Link("Dane ZTM Gdańsk · CC BY", destination: URL(string: "https://ckan.multimediagdansk.pl/dataset/c24aa637-3619-4dc2-a171-a23eec8f2172")!)
                        .font(.headline).foregroundStyle(green)
                    Link("© OpenStreetMap contributors · ODbL", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                        .font(.headline).foregroundStyle(green)
                }.padding(.horizontal, 20).padding(.bottom)
            }
            .observeValue(guide.selected?.id) { _ in expanded = false; reader.scrollTo("top", anchor: .top) }
        }
        .sheet(isPresented: $diagnostics) { Diagnostics(log: .shared) }
        .onAppear { updatePhase(phase) }
        .observeValue(phase) { newPhase in updatePhase(newPhase) }
        .task { await guide.load() }
        .task(id: phase) {
            guard phase == .active else { return }
            var loaded = ""
            var indexed = ""
            while !Task.isCancelled {
                let day = ZTM.day()
                if day != loaded {
                    guide.routes = [:]
                    guide.lines = nil
                    if let paths = try? await ZTM.routes(for: day), !Task.isCancelled {
                        guide.routes = paths
                        FieldLog.shared.record("routes", "\(paths.count) tras")
                        loaded = day
                    }
                }
                if loaded == day && indexed != day,
                   let lines = try? await ZTM.lines(for: day, paths: guide.routes), !Task.isCancelled {
                    guide.lines = lines
                    indexed = day
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .environment(\.timeZone, ZTM.zone)
        .sheet(isPresented: $choosing) {
            NavigationStack {
                List(guide.stops.filter { query.isEmpty || $0.name.localizedStandardContains(query) }) { stop in
                    Button { guide.choose(stop); choosing = false } label: {
                        Label(stop.name, systemImage: stop.icon).font(.title2.bold()).padding(.vertical, 8)
                    }
                }
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Nazwa przystanku")
                .navigationTitle("Gdańsk")
                .toolbar { Button("Zamknij") { choosing = false } }
            }.tint(green)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: guide.read) {
                Label(guide.reading ? "Zatrzymaj" : "Czytaj na głos",
                      systemImage: guide.reading ? "stop.fill" : "speaker.wave.3.fill")
                    .font(.title.bold()).padding(14).frame(maxWidth: .infinity, minHeight: 76)
                    .foregroundStyle(ink).background(yellow, in: RoundedRectangle(cornerRadius: 20))
            }.padding(.horizontal, 20).padding(.vertical, 10).background(surface.shadow(.drop(color: ink.opacity(0.12), radius: 8)))
        }
        .buttonStyle(.plain).foregroundStyle(scheme == .dark ? Color.white : ink).background(surface)
        .environment(\.locale, Locale(identifier: "pl_PL"))
    }

    private func updatePhase(_ newPhase: ScenePhase) {
        FieldLog.shared.scene(newPhase)
        guide.setActive(newPhase == .active)
    }

    @ViewBuilder private func alternatives() -> some View {
        let common = Set(guide.options.map(\.stopName)).count == 1
        VStack(alignment: .leading, spacing: 5) {
            if common && !guide.status.hasPrefix("Oddalasz"), let first = guide.options.first {
                Text(first.stopName).font(.largeTitle.weight(.heavy))
            }
            Text(guide.status).font(.title2.bold()).foregroundStyle(green)
        }
        .onAppear { guide.visible("firstStop", id: guide.options.first?.id ?? -1) }
        ForEach(guide.options) { stop in
            VStack(alignment: .leading, spacing: 12) {
                Label(common ? "Słupek " + stop.stopCode : stop.name, systemImage: stop.icon)
                    .font(.title2.bold()).foregroundStyle(yellow).accessibilityAddTraits(.isHeader)
                if guide.previousID == stop.id {
                    Text("Ostatnio rozpoznany").font(.headline)
                }
                let notice = guide.notice(stop.id)
                if !notice.isEmpty { Text(notice).font(.title3) }
                ForEach(Array(guide.departures(stop.id).prefix(2).enumerated()), id: \.offset) { index, trip in
                    if index > 0 { Divider().overlay(.white.opacity(0.5)) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(trip.routeShortName) → \(trip.headsign)").font(.title.bold())
                        Text("\(trip.remaining(Date())) · \(trip.live ? "Na żywo" : "Plan") \(trip.expected, style: .time)")
                            .font(.title3.bold())
                    }.accessibilityElement(children: .combine)
                        .onAppear { guide.visible("firstDeparture", id: stop.id) }
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(.white).background(panel, in: RoundedRectangle(cornerRadius: 20))
        }
    }

    @ViewBuilder func route(_ stop: Stop) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            let title = guide.distanceText.isEmpty ? guide.status : guide.status + " · " + guide.distanceText
            Label(title, systemImage: stop.icon).font(.title3.bold()).foregroundStyle(green)
            ViewThatFits(in: .horizontal) {
                Text(stop.name).font(.system(size: heading, weight: .black)).fixedSize()
                Text(stop.name).font(.system(size: heading * 0.78, weight: .black)).fixedSize()
                Text(stop.name).font(.system(size: heading * 0.78, weight: .black))
                    .fixedSize(horizontal: false, vertical: true)
            }.accessibilityAddTraits(.isHeader)
            if !guide.lineSummary.isEmpty {
                Text(guide.lineSummary).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func firstDeparture(_ trip: Departure, _ now: Date) -> some View {
        let line = Text(trip.routeShortName).font(.title.bold()).foregroundStyle(ink)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(yellow, in: RoundedRectangle(cornerRadius: 10))
        let remaining = Text(trip.remaining(now)).font(.largeTitle.bold()).foregroundStyle(yellow)
        return VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack { line; Spacer(); remaining.fixedSize() }
                VStack(alignment: .leading) { line; remaining }
            }
            Text(trip.headsign).font(.largeTitle.weight(.heavy))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { times(trip, highlighted: true) }.fixedSize()
                VStack(alignment: .leading) { times(trip, highlighted: true) }
            }.font(.title3.bold())
            if let next = guide.next(trip) {
                Divider().overlay(.white.opacity(0.55)).padding(.vertical, 3)
                Text("Następny przystanek").font(.title3)
                Text(next).font(.title.bold())
            }
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white).background(panel, in: RoundedRectangle(cornerRadius: 22))
            .accessibilityElement(children: .combine)
    }

    func departure(_ trip: Departure, _ now: Date) -> some View {
        let line = Text(trip.routeShortName).font(.title.bold()).foregroundStyle(.white)
            .padding(8).background(panel, in: RoundedRectangle(cornerRadius: 10))
        let destination = Text(trip.headsign).font(.title2.bold())
        let remaining = Text(trip.remaining(now)).font(.title.bold())
        return VStack(alignment: .leading, spacing: 7) {
            ViewThatFits(in: .horizontal) {
                HStack { line; destination.fixedSize(); Spacer(); remaining.fixedSize() }
                VStack(alignment: .leading) { HStack { line; remaining }; destination }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { times(trip) }.fixedSize()
                VStack(alignment: .leading) { times(trip) }
            }
        }.font(.title3.bold()).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder func times(_ trip: Departure, highlighted: Bool = false) -> some View {
        if trip.live {
            Text("Na żywo \(trip.expected, style: .time)").foregroundStyle(highlighted ? Color.white : green)
        }
        Text("Plan \(trip.theoreticalTime, style: .time)")
    }
}

private extension View {
    @ViewBuilder func observeValue<T: Equatable>(_ value: T, perform action: @escaping (T) -> Void) -> some View {
        if #available(iOS 17, *) {
            onChange(of: value) { _, newValue in action(newValue) }
        } else {
            onChange(of: value, perform: action)
        }
    }
}
