// swiftc Jade/Lines.swift Tools/LineTests.swift -o /tmp/line-tests && /tmp/line-tests
import Foundation

@main
struct LineTests {
    static func main() {
        let catalog = [
            LineIndex.Line(routeId: 3, routeShortName: "3"),
            LineIndex.Line(routeId: 12, routeShortName: "12"),
            LineIndex.Line(routeId: 107, routeShortName: "N7")
        ]
        let index = LineIndex(paths: ["3-10": [101, 102, 103], "3-11": [101, 104],
                                      "12-20": [102, 101], "107-1": [101, 102]], lines: catalog)
        precondition(index.names(at: 101, upcoming: []) == ["3", "N7"])
        precondition(index.names(at: 102, upcoming: ["3", "6", "6"]) == ["3", "6", "12"])
        precondition(index.names(at: 103, upcoming: []).isEmpty)
        precondition(index.names(at: 104, upcoming: ["N4"]) == ["N4"])
        print("Line checks passed")
    }
}
