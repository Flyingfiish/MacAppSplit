import Foundation
import SplitrouteCore

// MARK: - Живость выходов

extension AppModel {
    /// Пока какой-то выход не отвечает или только что не ответил — проверяем чаще.
    var healthCheckInterval: TimeInterval {
        healthCheck && healthTracker.isSuspicious ? 15 : 55
    }

    /// Что сейчас выбрал «Авто».
    var autoCurrent: Exit? {
        autoNow.flatMap { tag in profile.exits.first { $0.tag == tag } }
    }

    /// Итог очередного круга проверки. Правила — в `ExitHealthTracker`. Неудачи не считаются, если нет сети
    /// (не ответил и прямой выход) или ядро и сеть ещё не пришли в себя (`healthGraceUntil`).
    func updateHealth(_ results: [String: HealthProbe], networkUp: Bool) {
        guard healthCheck else { return }
        let change = healthTracker.update(results, countDead: networkUp && Date() >= healthGraceUntil)
        guard healthTracker.down != unhealthy else { return }
        writeHealth(healthTracker.down)
        setUnhealthy(healthTracker.down)
        scheduleApply(immediately: true)
        notifyHealth(down: change.down, back: change.back)
    }

    /// Файл читает helper при каждой сборке конфига.
    func writeHealth(_ down: Set<String>) {
        try? JSONEncoder().encode(HealthReport(unhealthy: down.sorted())).write(to: Paths.userHealth, options: .atomic)
    }

    /// Проверку выключили: забываем всё, что она решила, и возвращаем программы на их VPN.
    func resetHealth() {
        healthTracker = ExitHealthTracker()
        writeHealth([])
        guard !unhealthy.isEmpty else { return }
        setUnhealthy([])
        scheduleApply(immediately: true)
    }

    /// Несколько секунд после пробуждения сеть и туннели ещё не работают — это не повод считать VPN мёртвым.
    func noteWake() {
        healthTracker.forgetStreaks()
        healthGraceUntil = Date().addingTimeInterval(Self.healthGrace)
    }

    private func notifyHealth(down: [String], back: [String]) {
        for id in down {
            guard let exit = profile.exit(id: id) else { continue }
            let apps = profile.routes.filter { $0.exitID == exit.id }.map(\.name)
            let who = apps.isEmpty ? L("Его правила") : apps.prefix(2).joined(separator: ", ") + (apps.count > 2 ? L(" и ещё \(apps.count - 2)") : "")
            Notifier.shared.post(.vpn, key: "vpn-dead:" + id, title: L("\(exit.name) не отвечает"),
                                 body: "\(who) — \(fallbackNote(for: exit))", screen: .servers)
        }
        for id in back {
            guard let exit = profile.exit(id: id) else { continue }
            Notifier.shared.post(.vpn, key: "vpn-alive:" + id, title: L("\(exit.name) снова отвечает"),
                                 body: L("Приложения вернулись на него"), screen: .servers)
        }
    }
}

// MARK: - Замер скорости

extension AppModel {
    /// Что меряем: напрямую, «Авто» и все подключённые туннели (даже неотвечающие — увидеть, что там 0).
    var speedTargets: [Exit] {
        var list: [Exit] = [.direct]
        if isAvailable(.auto) { list.append(.auto) }
        list += tunnelExits.filter(isPresent)
        return list
    }

    /// По очереди качаем тестовый файл через каждый выход (вход «probe-in» ядра).
    func runSpeedTest() async {
        guard speedTesting == nil, state == .running else { return }
        guard let creds = APICredentials.load(), let probe = creds.probe else {
            lastError = L("Обновите системный компонент — без него скорость не измерить")
            return
        }
        for exit in speedTargets {
            speedTesting = exit.id
            speedResults[exit.id] = await SpeedTest.run(tag: exit.tag, probe: probe, secret: creds.secret)
        }
        speedTesting = nil
    }
}
