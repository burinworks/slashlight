import SlashlightKit

enum RootRanking {
    static let topHit = "Top Hit"

    static func key(_ extensionID: String?, _ item: Item) -> String { "\(extensionID ?? "-")|\(item.id)" }

    static func prior(extensionID: String?, section: String) -> Int {
        switch extensionID {
        case "calculator": return 3000
        case "web-search": return -100_000
        case "files": return -400
        case "apps": return 0
        default: return section == "Extensions" ? 120 : 60
        }
    }

    static func matchScore(_ query: String, _ item: Item) -> Int {
        Fuzzy.score(query, item.title) ?? 300
    }

    static func score(_ query: String, _ extensionID: String?, _ section: String, _ item: Item, boost: (String) -> Int) -> Int {
        matchScore(query, item) + prior(extensionID: extensionID, section: section) + boost(key(extensionID, item))
    }

    static func rank(_ parts: [(String?, Section)], query: String, topHit: Bool, boost: (String) -> Int) -> [(String?, Section)] {
        var lists: [(ext: String?, section: Section, best: Int, order: Int)] = []
        for (i, (ext, section)) in parts.enumerated() where !section.items.isEmpty {
            let scored = section.items.enumerated()
                .map { (score: score(query, ext, section.title, $0.element, boost: boost), offset: $0.offset, item: $0.element) }
                .sorted { $0.score != $1.score ? $0.score > $1.score : $0.offset < $1.offset }
            var s = section
            s.items = scored.map(\.item)
            lists.append((ext, s, scored.first?.score ?? .min, i))
        }
        var groupBest: [String: Int] = [:]
        var groupOrder: [String: Int] = [:]
        for l in lists {
            groupBest[l.section.title] = max(groupBest[l.section.title] ?? .min, l.best)
            groupOrder[l.section.title] = min(groupOrder[l.section.title] ?? .max, l.order)
        }
        lists.sort { a, b in
            let ga = a.section.title, gb = b.section.title
            if ga != gb {
                return groupBest[ga]! != groupBest[gb]! ? groupBest[ga]! > groupBest[gb]! : groupOrder[ga]! < groupOrder[gb]!
            }
            return a.best != b.best ? a.best > b.best : a.order < b.order
        }

        guard topHit, let first = lists.first, first.ext != "web-search", let hit = first.section.items.first else {
            return lists.map { ($0.ext, $0.section) }
        }
        lists[0].section.items.removeFirst()
        return [(first.ext, Section(Self.topHit, [hit]))] + lists.filter { !$0.section.items.isEmpty }.map { ($0.ext, $0.section) }
    }
}
