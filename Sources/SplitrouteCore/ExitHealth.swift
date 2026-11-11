import Foundation

/// Итог одного круга проверки выхода.
public enum HealthProbe: Equatable, Sendable {
    /// Ответил, задержка в миллисекундах.
    case alive(Int)
    /// Ядро работает, но запрос через выход не прошёл.
    case dead
    /// Проверка не состоялась: само ядро не ответило (например, перезагружается).
    case unknown
}

/// Считает круги проверки и решает, какие выходы не отвечают. Один таймаут на загруженном
/// туннеле или обрыв сети не должны уводить программы с рабочего VPN.
public struct ExitHealthTracker: Sendable {
    public static let downAfter = 3
    public static let backAfter = 2

    public private(set) var down: Set<String> = []
    /// Подряд удачных (>0) или неудачных (<0) кругов.
    private var streak: [String: Int] = [:]

    public init() {}

    /// Есть неотвечающий выход или только что была неудача — проверяем чаще.
    public var isSuspicious: Bool { !down.isEmpty || streak.values.contains { $0 < 0 } }

    /// `countDead == false` — неудачи этого круга не считаются (нет сети, ядро только что перезагрузилось).
    /// Выхода нет в `results` — туннель отключён: это уже не «не отвечает», а просто отключён.
    @discardableResult
    public mutating func update(_ results: [String: HealthProbe], countDead: Bool = true) -> (down: [String], back: [String]) {
        var newlyDown: [String] = [], back: [String] = []
        for (id, probe) in results {
            var s = streak[id] ?? 0
            switch probe {
            case .alive: s = max(s, 0) + 1
            case .dead where countDead: s = min(s, 0) - 1
            case .dead, .unknown: continue
            }
            streak[id] = s
            if s <= -Self.downAfter, down.insert(id).inserted { newlyDown.append(id) }
            if s >= Self.backAfter, down.remove(id) != nil { back.append(id) }
        }
        down = down.filter { results[$0] != nil }
        streak = streak.filter { results[$0.key] != nil }
        return (newlyDown.sorted(), back.sorted())
    }

    /// После пробуждения Mac старые серии ничего не значат; уже неотвечающие выходы остаются такими до двух удач.
    public mutating func forgetStreaks() {
        streak = [:]
    }
}

extension ClashAPI {
    public static let probeURL = "https://www.gstatic.com/generate_204"
    /// `1.1.1.1` — без DNS: сбой резолвера не должен выглядеть как мёртвый туннель.
    static let spareProbeURLs = ["https://cp.cloudflare.com/generate_204", "http://captive.apple.com/hotspot-detect.html", "https://1.1.1.1/cdn-cgi/trace"]
    /// Есть ли сеть вообще. Только IP: DNS прямого выхода (DHCP) бывает сломан при живой сети.
    /// 223.5.5.5 отвечает из Китая, где 1.1.1.1 закрыт; 1.1.1.1 — там, куда не дотягивается 223.5.5.5.
    static let directProbeURLs = ["https://223.5.5.5/", "https://1.1.1.1/cdn-cgi/trace"]

    /// Один запрос через выход. 503 и 504 — ответ ядра «через выход не прошло», всё остальное — ядро не ответило.
    public func probe(tag: String, url: String, timeoutMs: Int) async -> HealthProbe {
        struct R: Decodable { var delay: Int }
        let req = request("proxies/\(tag)/delay", query: [.init(name: "timeout", value: "\(timeoutMs)"), .init(name: "url", value: url)])
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let status = (response as? HTTPURLResponse)?.statusCode else { return .unknown }
        if status == 200, let r = try? JSONDecoder().decode(R.self, from: data) { return .alive(r.delay) }
        return status == 503 || status == 504 ? .dead : .unknown
    }

    /// Круг проверки: обычно один запрос, он же даёт пинг. Не прошёл и `thorough` — параллельно запасные адреса
    /// с большим таймаутом: хватит одного ответа, чтобы выход считался живым.
    public func check(tag: String, thorough: Bool = true) async -> HealthProbe {
        let head = await probe(tag: tag, url: Self.probeURL, timeoutMs: 5000)
        guard head == .dead, thorough else { return head }
        return await race(tag: tag, urls: Self.spareProbeURLs, timeoutMs: 8000)
    }

    /// Прямой выход: пинг и признак «сеть есть». Побеждает ближайший адрес.
    public func checkDirect() async -> HealthProbe {
        await race(tag: "direct", urls: Self.directProbeURLs, timeoutMs: 5000)
    }

    /// Первый ответ из нескольких адресов. Никто не ответил — `dead`; ядро не ответило хотя бы раз — `unknown`.
    private func race(tag: String, urls: [String], timeoutMs: Int) async -> HealthProbe {
        await withTaskGroup(of: HealthProbe.self) { group in
            for url in urls { group.addTask { await probe(tag: tag, url: url, timeoutMs: timeoutMs) } }
            var result = HealthProbe.dead
            for await r in group {
                if case .alive = r {
                    group.cancelAll()
                    return r
                }
                if r == .unknown { result = .unknown }
            }
            return result
        }
    }
}
