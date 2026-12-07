import Foundation

/// Wereldwijde Top 10: de officiële weekcijfers van Netflix (films en series).
/// De app toont daaruit alleen titels die ook in de eigen playlist staan.
final class WorldTop10: ObservableObject {
    static let shared = WorldTop10()

    @Published private(set) var films: [String] = []
    @Published private(set) var series: [String] = []

    private let url = URL(string: "https://www.netflix.com/tudum/top10/data/all-weeks-global.tsv")!
    private let filmsKey = "kx.world.films"
    private let seriesKey = "kx.world.series"
    private let fetchedKey = "kx.world.fetched"
    private var loading = false

    private init() {
        let d = UserDefaults.standard
        films = d.stringArray(forKey: filmsKey) ?? []
        series = d.stringArray(forKey: seriesKey) ?? []
    }

    /// Hoogstens twee keer per dag ophalen.
    func refreshIfNeeded() {
        let last = UserDefaults.standard.double(forKey: fetchedKey)
        guard !loading, Date().timeIntervalSince1970 - last > 12 * 3600 else { return }
        loading = true
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, response, _ in
            guard let self else { return }
            defer { DispatchQueue.main.async { self.loading = false } }
            guard let data, (response as? HTTPURLResponse)?.statusCode == 200,
                  let text = String(data: data, encoding: .utf8) else { return }
            let (f, s) = Self.parse(text)
            guard !f.isEmpty || !s.isEmpty else { return }
            DispatchQueue.main.async {
                self.films = f
                self.series = s
                let d = UserDefaults.standard
                d.set(f, forKey: self.filmsKey)
                d.set(s, forKey: self.seriesKey)
                d.set(Date().timeIntervalSince1970, forKey: self.fetchedKey)
            }
        }.resume()
    }

    /// Nieuwste weken eerst; per week gesorteerd op aantal weergaven.
    static func parse(_ text: String) -> ([String], [String]) {
        var weeks: [String] = []
        var films: [String: [(String, Double)]] = [:]
        var series: [String: [(String, Double)]] = [:]
        var first = true
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if first { first = false; continue }
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 8 else { continue }
            let week = f[0], cat = f[1], title = f[3].trimmingCharacters(in: .whitespaces)
            if !weeks.contains(week) {
                if weeks.count >= 8 { break }
                weeks.append(week)
            }
            let views = Double(f[7]) ?? Double(f[5]) ?? 0
            if cat.hasPrefix("Films") { films[week, default: []].append((title, views)) }
            else if cat.hasPrefix("TV") { series[week, default: []].append((title, views)) }
        }
        func order(_ m: [String: [(String, Double)]]) -> [String] {
            var out: [String] = []
            var seen = Set<String>()
            for w in weeks {
                for (t, _) in (m[w] ?? []).sorted(by: { $0.1 > $1.1 }) where seen.insert(t.lowercased()).inserted {
                    out.append(t)
                }
            }
            return out
        }
        return (order(films), order(series))
    }

    /// Titels uit de wereldlijst die in de bibliotheek staan, in volgorde van de ranglijst (max. 10).
    func matches(in lib: Library) -> (films: [HomeItem], series: [HomeItem]) {
        func key(_ s: String) -> String { M3UParser.seriesKey(Library.withoutYear(s)) }
        var movieIndex: [String: MediaEntry] = [:]
        for m in lib.movies where m.logo != nil {
            let k = key(m.name)
            if movieIndex[k] == nil { movieIndex[k] = m }
        }
        var seriesIndex: [String: Series] = [:]
        for s in lib.series where s.poster != nil && !s.isCollection {
            let k = key(s.name)
            if seriesIndex[k] == nil { seriesIndex[k] = s }
        }
        var f: [HomeItem] = [], s: [HomeItem] = []
        var usedF = Set<String>(), usedS = Set<String>()
        for t in films {
            if let m = movieIndex[key(t)], usedF.insert(m.url).inserted { f.append(.movie(m)) }
            if f.count >= 10 { break }
        }
        for t in series {
            if let x = seriesIndex[key(t)], usedS.insert(x.id).inserted { s.append(.series(x)) }
            if s.count >= 10 { break }
        }
        return (f, s)
    }
}
