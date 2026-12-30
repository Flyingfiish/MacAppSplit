#if DEBUG
import Foundation
import MacAppSplitCore
import MacAppSplitDesktop
#if !STANDALONE_PREVIEW
@testable import MacAppSplit
#endif

@MainActor
func exampleModel(_ state: SessionState = .stopped, preferences: UserDefaults,
                  client: any SessionServicing = SessionClient(), notifications: NotificationCenter? = nil) -> AppModel {
    let examples = [
        ("Books", "com.apple.iBooksX"), ("Calendar", "com.apple.iCal"),
        ("FaceTime", "com.apple.FaceTime"), ("Mail", "com.apple.mail"),
        ("Maps", "com.apple.Maps"), ("Messages", "com.apple.MobileSMS"),
        ("Music", "com.apple.Music"), ("Notes", "com.apple.Notes"),
        ("Photos", "com.apple.Photos"), ("Preview", "com.apple.Preview")
    ].map { name, id in
        InstalledApp(path: "/System/Applications/\(name).app", name: name, bundleID: id)
    }
    let selected = Dictionary(uniqueKeysWithValues: [examples[2], examples[4]].map { ($0.path, $0.bundleID) })
    let id = ExitIdentity(localID: "example-device", exitID: "example-gateway", address: "100.72.6.1")
    let network = NetworkState(addresses: [.init("en0", "192.168.10.5"), .init("utun5", id.address)],
                               routedInterfaces: ["en0"])
    return AppModel(testApps: examples, selection: selected,
                    reading: .init(status: .connected(id, "home-gateway"), network: network),
                    session: state, preferences: preferences, client: client, notifications: notifications)
}
#endif
