import Foundation
import Network
import Observation

/// Discovers VNC / Screen Sharing servers (`_rfb._tcp`) on the local network.
@MainActor
@Observable
final class BonjourBrowser {
    struct Service: Identifiable, Hashable {
        let name: String
        let domain: String
        var id: String { "\(name).\(domain)" }
    }

    private(set) var services: [Service] = []
    private(set) var isBrowsing = false
    private(set) var errorMessage: String?
    private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: "_rfb._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let services = results.compactMap { result -> Service? in
                guard case let .service(name, _, domain, _) = result.endpoint else { return nil }
                return Service(name: name, domain: domain)
            }
            Task { @MainActor in
                self?.services = Array(Set(services)).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .ready:
                    self?.isBrowsing = true
                    self?.errorMessage = nil
                case .failed(let error), .waiting(let error):
                    self?.isBrowsing = false
                    self?.errorMessage = error.localizedDescription
                case .cancelled: self?.isBrowsing = false
                default: break
                }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
        isBrowsing = false
    }
}
