import SwiftUI

@main
struct JadeApp: App {
    var body: some Scene { WindowGroup { Board() } }
}

private let ink = Color(red: 0.045, green: 0.105, blue: 0.19)
private let yellow = Color(red: 1, green: 0.81, blue: 0.12)
private let green = Color(red: 0, green: 0.38, blue: 0.25)

struct Board: View {
    @StateObject private var guide = Guide()
    @State private var diagnostics = false
    @State private var choosing = false
    @State private var query = ""
    @Environment(\.scenePhase) private var phase
    @ScaledMetric private var large = 52.0
    private var heading: CGFloat { min(large, 62) }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        Text("Jade").font(.largeTitle.weight(.black)).foregroundStyle(green)
                        Button { diagnostics = true } label: {
                            Image(systemName: "waveform.path.ecg").font(.title2.bold())
                                .frame(width: 48, height: 48).background(yellow, in: Circle())
                        }.accessibilityLabel("Diagnostyka")
                        Spacer()
                        Button(action: guide.locate) {
                            Label("Użyj GPS", systemImage: "location.fill")
                                .font(.title3.bold()).frame(minHeight: 50)
                        }.disabled(guide.searching || guide.stops.isEmpty)
                    }.id("top")
                    if let stop = guide.selected {
                        route(stop)
                        Text("Odjazdy").font(.title.bold()).accessibilityAddTraits(.isHeader)
                        if !guide.message.isEmpty { Text(guide.message).font(.title2) }
                        ForEach(Array(guide.trips.prefix(8).enumerated()), id: \.offset) { _, trip in
                            departure(trip, Date())
                            Divider()
                        }
                    } else {
                        Text(guide.status).font(.largeTitle.bold())
                        if !guide.choices.isEmpty {
                            Text("GPS nie rozróżnia słupków. Wybierz przystanek.").font(.title3)
                            ForEach(guide.choices) { choice in
                                choiceButton(choice)
                            }
                        }
                    }
                    if guide.selected == nil && !guide.stops.isEmpty {
                        Button("Wybierz przystanek") { query = ""; choosing = true }.font(.title2.bold())
                    }
                    if guide.stops.isEmpty && !guide.loading {
                        Button("Spróbuj ponownie") { Task { await guide.load() } }.font(.title2.bold())
                    }
                    Link("Dane ZTM Gdańsk · CC BY", destination: URL(string: "https://ckan.multimediagdansk.pl/dataset/c24aa637-3619-4dc2-a171-a23eec8f2172")!)
                        .font(.headline).foregroundStyle(green)
                }.padding(.horizontal, 20).padding(.bottom)
            }
            .onChange(of: guide.selected?.id) { reader.scrollTo("top", anchor: .top) }
        }
        .sheet(isPresented: $diagnostics) { Diagnostics(log: .shared) }
        .onChange(of: phase, initial: true) { FieldLog.shared.scene(phase) }
        .task { await guide.load() }
        .task(id: phase == .active ? guide.selected?.id : nil) {
            if phase == .active, let id = guide.selected?.id { await guide.monitor(id) }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            var loaded = ""
            while !Task.isCancelled {
                let day = ZTM.day()
                if day != loaded {
                    guide.routes = [:]
                    if let paths = try? await ZTM.routes(for: day), !Task.isCancelled {
                        guide.routes = paths
                        FieldLog.shared.record("routes", "\(paths.count) tras")
                        loaded = day
                    }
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
                    .background(yellow, in: RoundedRectangle(cornerRadius: 20))
            }.padding(.horizontal, 20).padding(.vertical, 10).background(.white.shadow(.drop(color: ink.opacity(0.12), radius: 8)))
        }
        .buttonStyle(.plain).foregroundStyle(ink).background(.white)
        .environment(\.locale, Locale(identifier: "pl_PL"))
        .preferredColorScheme(.light)
    }

    func choiceButton(_ choice: Nearby) -> some View {
        Button { guide.choose(choice.stop) } label: {
            VStack(alignment: .leading, spacing: 9) {
                Label(choice.stop.name, systemImage: choice.stop.icon)
                    .font(.title2.bold()).foregroundStyle(yellow)
                Text(guide.direction(choice.id)).font(.title.bold())
                if let details = guide.details(choice.id) {
                    Text(details).font(.title3.bold())
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18).foregroundStyle(.white)
            .background(ink, in: RoundedRectangle(cornerRadius: 20))
        }
        .task(id: phase) {
            if phase == .active { await guide.preview(choice.id) }
        }
    }

    func route(_ stop: Stop) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { query = ""; choosing = true } label: {
                VStack(alignment: .leading) {
                    Label(guide.status, systemImage: stop.icon).font(.title3.bold())
                    ViewThatFits(in: .horizontal) {
                        Text(stop.name).font(.system(size: heading, weight: .black)).fixedSize()
                        Text(stop.name).font(.system(size: heading * 0.78, weight: .black)).fixedSize()
                        Text(stop.name).font(.system(size: heading * 0.78, weight: .black))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Label("Zmień przystanek", systemImage: "magnifyingglass").font(.title3.bold()).foregroundStyle(green)
                }
            }
            if let trip = guide.trips.first {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Linia \(trip.routeShortName) · Kierunek", systemImage: "arrow.right.circle.fill")
                        .font(.title2.bold()).foregroundStyle(yellow)
                    Text(trip.headsign).font(.system(size: heading, weight: .heavy))
                        .minimumScaleFactor(0.65)
                    if let next = guide.next(trip) {
                        Divider().overlay(.white.opacity(0.55)).padding(.vertical, 8)
                        Text("Następny przystanek").font(.title3)
                        Text(next).font(.largeTitle.bold())
                    }
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(.white).background(ink, in: RoundedRectangle(cornerRadius: 22))
                    .padding(.top, 6)
            }
        }
    }

    func departure(_ trip: Departure, _ now: Date) -> some View {
        let line = Text(trip.routeShortName).font(.title.bold()).foregroundStyle(.white)
            .padding(8).background(ink, in: RoundedRectangle(cornerRadius: 10))
        let destination = Text(trip.headsign).font(.title2.bold())
        let remaining = Text(trip.remaining(now)).font(.title.bold())
        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack { line; destination.fixedSize(); Spacer(); remaining.fixedSize() }.fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading) { line; destination; remaining }
            }
            if trip.live {
                Label("Na żywo  \(trip.expected, style: .time)", systemImage: "wave.3.right")
                    .foregroundStyle(green)
            }
            Text("Rozkład  \(trip.theoreticalTime, style: .time)")
            if let next = guide.next(trip) { Text("Następny: \(next)") }
        }.font(.title3.bold()).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 16).padding(.top, 8).accessibilityElement(children: .combine)
    }
}
