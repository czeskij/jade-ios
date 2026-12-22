import Foundation

struct LineIndex {
    struct Line: Decodable {
        let routeId: Int
        let routeShortName: String
    }
    struct Day: Decodable { let routes: [Line] }

    private var byStop = [Int: Set<String>]()

    init(paths: [String: [Int]] = [:], lines: [Line] = []) {
        let names = Dictionary(lines.map { ($0.routeId, $0.routeShortName) }, uniquingKeysWith: { first, _ in first })
        for (key, path) in paths {
            guard let part = key.split(separator: "-").first, let id = Int(part),
                  let name = names[id], !name.isEmpty else { continue }
            for stop in path.dropLast() { byStop[stop, default: []].insert(name) }
        }
    }

    func names(at stop: Int, upcoming: [String]) -> [String] {
        (byStop[stop] ?? []).union(upcoming).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
