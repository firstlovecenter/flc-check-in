import Foundation
#if canImport(Combine)
import Combine
#endif
#if canImport(Network)
import Network
#endif

#if canImport(Combine)
@MainActor
final class NetworkMonitor: ObservableObject {
    @Published private(set) var isOffline = false

    #if canImport(Network)
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.firstlovecenter.hineni.network")

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let offline = path.status != .satisfied
            Task { @MainActor [weak self] in
                self?.isOffline = offline
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
    #endif
}
#endif
