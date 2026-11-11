import Foundation

/// Выходы VPN-приложений против сервисов в Системных настройках. Переустановка VPN создаёт сервис
/// с новым ID, а старый исчезает: правила должны переехать на новый, а мёртвые выходы — пропасть.
extension Profile {
    /// Ссылается ли что-нибудь в профиле на выход.
    public func references(exitID id: String) -> Bool {
        routes.contains { $0.exitID == id }
            || rules.contains { $0.exitID == id }
            || presets.contains { $0.exitID == id }
            || defaultExitID == id
            || exits.contains { $0.fallbackID == id }
    }

    /// Все маршруты, правила, наборы, выход по умолчанию и резервы — с одного выхода на другой.
    /// Резерв «на Авто» не бывает: он становится «любой подключённый VPN» (nil).
    public mutating func retargetExit(from old: String, to new: String) {
        for i in routes.indices where routes[i].exitID == old { routes[i].exitID = new }
        for i in rules.indices where rules[i].exitID == old { rules[i].exitID = new }
        for i in presets.indices where presets[i].exitID == old { presets[i].exitID = new }
        if defaultExitID == old { defaultExitID = new }
        for i in exits.indices where exits[i].fallbackID == old {
            exits[i].fallbackID = (new == Exit.autoID || new == exits[i].id) ? nil : new
        }
    }

    /// Сверить VPN-выходы с сервисами системы (`services` — все VPN-сервисы, подключённые и нет).
    /// - Сервис выхода есть — выход не трогаем, даже если VPN отключён.
    /// - Сервиса нет, но есть другой с тем же именем (VPN переустановили) — всё переезжает на него.
    /// - Сервиса нет и замены нет: без ссылок выход удаляется, со ссылками остаётся «удалённым из
    ///   системы» — вдруг новый сервис ещё не создан, а правила терять нельзя.
    /// `alsoReferenced` — ссылки извне профиля (неактивные сценарии).
    /// Возвращает переезды «старый ID → новый», чтобы применить их и к сценариям.
    @discardableResult
    public mutating func reconcileVPNExits(services: [VPNServiceInfo], alsoReferenced: Set<String> = []) -> [String: String] {
        let present = Set(services.map(\.id))
        var moves: [String: String] = [:]
        for old in exits {
            guard case .vpnApp(let serviceID) = old.kind, !present.contains(serviceID) else { continue }
            if let service = services.first(where: { $0.name.caseInsensitiveCompare(old.name) == .orderedSame }) {
                let newID = adoptExit(for: service, replacing: old)
                retargetExit(from: old.id, to: newID)
                exits.removeAll { $0.id == old.id }
                moves[old.id] = newID
            } else if !references(exitID: old.id), !alsoReferenced.contains(old.id) {
                exits.removeAll { $0.id == old.id }
            }
        }
        return moves
    }

    /// Выход для сервиса: уже существующий или новый на месте старого. Настройки старого переносятся,
    /// если у нового их ещё нет.
    private mutating func adoptExit(for service: VPNServiceInfo, replacing old: Exit) -> String {
        if let i = exits.firstIndex(where: { $0.kind == .vpnApp(serviceID: service.id) }) {
            if exits[i].autoConnect == nil { exits[i].autoConnect = old.autoConnect }
            if exits[i].fallbackID == nil, old.fallbackID != exits[i].id { exits[i].fallbackID = old.fallbackID }
            return exits[i].id
        }
        let fresh = Exit(id: "vpn-" + service.id.lowercased(), name: service.name, kind: .vpnApp(serviceID: service.id),
                         fallbackID: old.fallbackID, autoConnect: old.autoConnect)
        let at = exits.firstIndex(where: { $0.id == old.id }) ?? exits.endIndex
        exits.insert(fresh, at: at)
        return fresh.id
    }
}

extension Scenario {
    public func references(exitID id: String) -> Bool {
        routes.contains { $0.exitID == id } || rules.contains { $0.exitID == id }
            || presets.contains { $0.exitID == id } || defaultExitID == id
    }

    public mutating func retargetExit(from old: String, to new: String) {
        for i in routes.indices where routes[i].exitID == old { routes[i].exitID = new }
        for i in rules.indices where rules[i].exitID == old { rules[i].exitID = new }
        for i in presets.indices where presets[i].exitID == old { presets[i].exitID = new }
        if defaultExitID == old { defaultExitID = new }
    }
}

extension ScenarioStore {
    /// ID выходов, на которые ссылается хоть один сценарий.
    public func referencedExitIDs(among ids: [String]) -> Set<String> {
        Set(ids.filter { id in scenarios.contains { $0.references(exitID: id) } })
    }

    public mutating func retargetExit(from old: String, to new: String) {
        for i in scenarios.indices { scenarios[i].retargetExit(from: old, to: new) }
    }
}
