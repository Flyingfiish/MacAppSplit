import MacAppSplitCore
import MacAppSplitDesktop

extension SessionFailure {
    var message: String {
        switch self {
        case .authorization:
            L("macOS не разрешила запуск сеанса. Проверь права администратора или повтори попытку.",
              "macOS did not authorize this session. Check administrator access or try again.")
        case .busy:
            L("На этом Mac уже работает другой сеанс MacAppSplit.",
              "Another MacAppSplit session is already running on this Mac.")
        case .noTunnel:
            L("Exit Node изменился или интерфейс Tailscale недоступен. Проверь выбор в Tailscale.",
              "The exit changed or the Tailscale interface is unavailable. Check your selection in Tailscale.")
        case .noInterface:
            L("Не удалось определить активный Wi-Fi или Ethernet.", "No active Wi-Fi or Ethernet interface found.")
        case .noAddress:
            L("Не осталось свободной подсети для туннеля. Проверь другие VPN.",
              "No free tunnel subnet is available. Check for other VPNs.")
        case .unsupported:
            L("Скопируй MacAppSplit.app в «Программы» и открой оттуда.",
              "Copy MacAppSplit.app to Applications and open it there.")
        case .integrity:
            L("Проверка целостности не пройдена. Используй чистую сборку MacAppSplit.",
              "Integrity check failed. Use a clean build of MacAppSplit.")
        case .invalidRequest, .config:
            L("Движок не принял правила. Проверь выбранные приложения.",
              "The engine rejected the rules. Check the selected apps.")
        case .engine:
            L("Движок остановился или не создал туннель. Проверь другие VPN и маршрут Tailscale.",
              "The engine stopped or could not create a tunnel. Check other VPNs and your Tailscale route.")
        case .interrupted, .unavailable:
            L("Нет связи со служебным процессом. Проверь маршрут в Tailscale перед повторным запуском.",
              "The session helper is unavailable. Check the Tailscale route before trying again.")
        }
    }
}

extension AppModel {
    var heading: String {
        if busy { return running ? L("Остановка…", "Stopping…") : L("Запуск…", "Starting…") }
        if recovering && !blocked { return L("Восстанавливаю соединение…", "Restoring connection…") }
        if syncing { return L("Применяю правила…", "Applying rules…") }
        switch state {
        case .active: return L("Исключения включены", "Exceptions enabled")
        case .blocked: return L("Трафик туннеля заблокирован", "Captured traffic blocked")
        case .failed: return L("Сеанс прерван", "Session interrupted")
        case .stopped:
            if reading == nil { return L("Проверяю Tailscale…", "Checking Tailscale…") }
            if reading?.ready == false { return L("Проверь Tailscale", "Check Tailscale") }
            return L("Исключения выключены", "Exceptions off")
        }
    }

    var detail: String {
        if busy && !running {
            return L("Разреши macOS создать временный туннель.", "Allow macOS to create a temporary tunnel.")
        }
        if blocked, let reading {
            if reading.network.physical == nil {
                return L("Жду подключения к Wi-Fi или Ethernet.", "Waiting for Wi-Fi or Ethernet.")
            }
            if reading.status == .offline {
                return L("Жду, пока выбранный Exit Node вернётся в сеть.", "Waiting for the selected exit node to come online.")
            }
            if reading.status == .disconnected || reading.status == .unavailable {
                return L("Жду подключения Tailscale.", "Waiting for Tailscale to reconnect.")
            }
            if reading.status.identity != nil && !reading.ready {
                return L("Жду восстановления туннеля Tailscale.", "Waiting for the Tailscale tunnel.")
            }
            return L("Верни прежний Exit Node или останови сеанс и выбери другой.",
                     "Restore the original exit or stop the session to use another.")
        }
        if case .active(let tunnel, let physical) = state {
            return L("Напрямую через \(physical)   ·   Остальные через \(tunnel)",
                     "Direct via \(physical)   ·   Other apps via \(tunnel)")
        }
        guard let reading else { return L("Читаю локальный статус.", "Reading local status.") }
        switch reading.status {
        case .missingCLI:
            return L("Установи Tailscale с поддержкой командной строки.", "Install Tailscale with its command-line tools.")
        case .unavailable:
            return L("Локальная команда tailscale status недоступна.", "The local tailscale status command is unavailable.")
        case .disconnected:
            return L("Подключи Tailscale и выбери Exit Node.", "Connect Tailscale and select an exit node.")
        case .noExit:
            return L("Выбери Exit Node в меню Tailscale.", "Select an exit node in the Tailscale menu.")
        case .offline:
            return L("Выбранный Exit Node недоступен.", "The selected exit node is offline.")
        case .unsupportedAddress:
            return L("Нужен IPv4-адрес Tailscale в сети 100.64.0.0/10.", "A Tailscale IPv4 address in 100.64.0.0/10 is required.")
        case .connected:
            if reading.network.physical == nil { return SessionFailure.noInterface.message }
            if !reading.ready { return SessionFailure.noTunnel.message }
            if selected.isEmpty { return L("Выбери приложения для прямого выхода.", "Choose which apps should connect directly.") }
            return L("Сейчас маршрутами управляют macOS и Tailscale.", "macOS and Tailscale currently control routing.")
        }
    }

    var actionTitle: String {
        running ? L("Остановить", "Stop") : L("Включить", "Enable")
    }
}
