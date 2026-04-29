import AppKit
import Foundation
import Network
import ServiceManagement

struct IPGeoData {
    let city: String?
    let region: String?
    let country: String?
    let isp: String?
}

enum LocationFormatter {
    static func compactDescription(from geo: IPGeoData) -> String {
        let rawValues: [String?] = [geo.city, geo.region, geo.country]
        let parts = rawValues.compactMap(clean)
        return parts.isEmpty ? "Unknown location" : parts.joined(separator: ", ")
    }

    static func clean(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

enum ISPFormatter {
    static func description(from geo: IPGeoData) -> String {
        LocationFormatter.clean(geo.isp) ?? "Unknown ISP"
    }
}

enum MenuBarTitleFormatter {
    static func title(ip: String, location: String, isp: String, showLocation: Bool, showISP: Bool) -> String {
        var parts = [ip]
        if showLocation {
            parts.append(location)
        }
        if showISP {
            parts.append(isp)
        }
        return parts.joined(separator: " · ")
    }
}

enum NetworkLookupError: LocalizedError {
    case invalidResponse
    case emptyIP
    case allProvidersFailed([String])
    case geolocationFailure(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Invalid server response"
        case .emptyIP:
            return "Received an empty IP address"
        case .allProvidersFailed(let failures):
            return failures.isEmpty ? "Failed to fetch public IP" : failures.joined(separator: " | ")
        case .geolocationFailure(let message):
            return message
        }
    }
}

struct IPService {
    private enum ResponseKind {
        case jsonIPField
        case plainText
    }

    private struct Provider {
        let url: URL
        let kind: ResponseKind
    }

    private let session: URLSession
    private let providers: [Provider] = [
        .init(url: URL(string: "https://api.ipify.org?format=json")!, kind: .jsonIPField),
        .init(url: URL(string: "https://api64.ipify.org?format=text")!, kind: .plainText),
        .init(url: URL(string: "https://ifconfig.me/ip")!, kind: .plainText),
    ]

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchPublicIP() async throws -> String {
        var failures: [String] = []

        for provider in providers {
            do {
                var request = URLRequest(url: provider.url)
                request.timeoutInterval = 10
                request.cachePolicy = .reloadIgnoringLocalCacheData

                let (data, response) = try await session.data(for: request)
                guard let httpResponse = response as? HTTPURLResponse,
                      (200...299).contains(httpResponse.statusCode) else {
                    throw NetworkLookupError.invalidResponse
                }

                let ip: String
                switch provider.kind {
                case .jsonIPField:
                    ip = try JSONDecoder().decode(IPAddressResponse.self, from: data).ip
                case .plainText:
                    ip = String(decoding: data, as: UTF8.self)
                }

                let cleaned = ip.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else {
                    throw NetworkLookupError.emptyIP
                }
                return cleaned
            } catch {
                let host = provider.url.host ?? provider.url.absoluteString
                failures.append("\(host): \(error.localizedDescription)")
            }
        }

        throw NetworkLookupError.allProvidersFailed(failures)
    }

    private struct IPAddressResponse: Decodable {
        let ip: String
    }
}

struct GeoService {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchLocation(for ip: String) async throws -> IPGeoData {
        let escapedIP = ip.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ip
        guard let url = URL(string: "https://ipapi.co/\(escapedIP)/json/") else {
            throw NetworkLookupError.invalidResponse
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw NetworkLookupError.invalidResponse
        }

        let payload = try JSONDecoder().decode(GeoPayload.self, from: data)
        if payload.error == true {
            throw NetworkLookupError.geolocationFailure(payload.reason ?? "Geolocation lookup failed")
        }

        return IPGeoData(
            city: payload.city,
            region: payload.region,
            country: payload.countryCode ?? payload.countryName,
            isp: payload.org ?? payload.asn
        )
    }

    private struct GeoPayload: Decodable {
        let city: String?
        let region: String?
        let countryName: String?
        let countryCode: String?
        let org: String?
        let asn: String?
        let error: Bool?
        let reason: String?

        enum CodingKeys: String, CodingKey {
            case city
            case region
            case countryName = "country_name"
            case countryCode = "country"
            case org
            case asn
            case error
            case reason
        }
    }
}

struct LoginItemService {
    enum LoginItemError: LocalizedError {
        case unsupportedPlatform

        var errorDescription: String? {
            "Open at login is unavailable on this macOS version"
        }
    }

    func isEnabled(fallback: Bool) -> Bool {
        guard #available(macOS 13.0, *) else {
            return fallback
        }

        let status = SMAppService.mainApp.status
        if status == .enabled || status == .requiresApproval {
            return true
        }
        if status == .notRegistered || status == .notFound {
            return false
        }
        return fallback
    }

    func setEnabled(_ enabled: Bool) throws {
        guard #available(macOS 13.0, *) else {
            throw LoginItemError.unsupportedPlatform
        }

        let status = SMAppService.mainApp.status
        if enabled {
            if status != .enabled {
                try SMAppService.mainApp.register()
            }
        } else if status == .enabled || status == .requiresApproval {
            try SMAppService.mainApp.unregister()
        }
    }
}

@MainActor
final class AppState {
    private enum PreferenceKey {
        static let showLocationInMenuBar = "MenuIP.showLocationInMenuBar"
        static let showISPInMenuBar = "MenuIP.showISPInMenuBar"
        static let didAskOpenAtLogin = "MenuIP.didAskOpenAtLogin"
        static let openAtLoginEnabled = "MenuIP.openAtLoginEnabled"
    }

    private(set) var currentIP: String?
    private(set) var locationText: String = "Unknown location"
    private(set) var ispText: String = "Unknown ISP"
    private(set) var statusText: String = "Starting..."
    private(set) var lastUpdated: Date?
    private(set) var isLoading = false
    private(set) var showLocationInMenuBar: Bool
    private(set) var showISPInMenuBar: Bool
    private(set) var openAtLoginEnabled: Bool

    var onChange: (() -> Void)?

    private let ipService: IPService
    private let geoService: GeoService
    private let loginItemService: LoginItemService
    private let defaults: UserDefaults
    private let pathMonitor = NWPathMonitor()
    private let pathQueue = DispatchQueue(label: "MenuIP.PathMonitor")
    private var timer: Timer?
    private var refreshTask: Task<Void, Never>?

    init(
        ipService: IPService = IPService(),
        geoService: GeoService = GeoService(),
        loginItemService: LoginItemService = LoginItemService(),
        defaults: UserDefaults = .standard
    ) {
        self.ipService = ipService
        self.geoService = geoService
        self.loginItemService = loginItemService
        self.defaults = defaults

        if let saved = defaults.object(forKey: PreferenceKey.showLocationInMenuBar) as? Bool {
            showLocationInMenuBar = saved
        } else {
            showLocationInMenuBar = true
        }

        if let saved = defaults.object(forKey: PreferenceKey.showISPInMenuBar) as? Bool {
            showISPInMenuBar = saved
        } else {
            showISPInMenuBar = true
        }

        let savedOpenAtLogin = defaults.object(forKey: PreferenceKey.openAtLoginEnabled) as? Bool ?? false
        openAtLoginEnabled = loginItemService.isEnabled(fallback: savedOpenAtLogin)
    }

    func start() {
        configurePathMonitor()
        scheduleRefreshTimer()
        refreshNow()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        pathMonitor.cancel()
        refreshTask?.cancel()
        refreshTask = nil
    }

    func refreshNow() {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            await self?.runRefresh()
        }
    }

    func promptForOpenAtLoginIfNeeded() {
        guard !defaults.bool(forKey: PreferenceKey.didAskOpenAtLogin) else { return }
        defaults.set(true, forKey: PreferenceKey.didAskOpenAtLogin)

        let alert = NSAlert()
        alert.messageText = "Open MenuIP at login?"
        alert.informativeText = "MenuIP can automatically start when you log in."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Open at Login")
        alert.addButton(withTitle: "Not Now")

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            setOpenAtLogin(enabled: true)
        } else {
            statusText = "Open at login disabled"
            notifyChange()
        }
    }

    func toggleShowLocationInMenuBar() {
        showLocationInMenuBar.toggle()
        defaults.set(showLocationInMenuBar, forKey: PreferenceKey.showLocationInMenuBar)
        notifyChange()
    }

    func toggleShowISPInMenuBar() {
        showISPInMenuBar.toggle()
        defaults.set(showISPInMenuBar, forKey: PreferenceKey.showISPInMenuBar)
        notifyChange()
    }

    func toggleOpenAtLogin() {
        setOpenAtLogin(enabled: !openAtLoginEnabled)
    }

    private func setOpenAtLogin(enabled: Bool) {
        do {
            try loginItemService.setEnabled(enabled)
            openAtLoginEnabled = enabled
            defaults.set(enabled, forKey: PreferenceKey.openAtLoginEnabled)
            statusText = enabled ? "Open at login enabled" : "Open at login disabled"
        } catch {
            statusText = "Open at login unavailable: \(error.localizedDescription)"
        }
        notifyChange()
    }

    private func scheduleRefreshTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshNow()
            }
        }
        if let timer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func configurePathMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in
                self?.refreshNow()
            }
        }
        pathMonitor.start(queue: pathQueue)
    }

    private func runRefresh() async {
        isLoading = true
        statusText = "Updating..."
        notifyChange()
        defer {
            isLoading = false
            refreshTask = nil
            notifyChange()
        }

        do {
            let ip = try await ipService.fetchPublicIP()
            let geoData = try await geoService.fetchLocation(for: ip)

            currentIP = ip
            locationText = LocationFormatter.compactDescription(from: geoData)
            ispText = ISPFormatter.description(from: geoData)
            statusText = "OK"
            lastUpdated = Date()
        } catch {
            statusText = error.localizedDescription
        }
    }

    private func notifyChange() {
        onChange?()
    }
}

@MainActor
final class MenuBarController: NSObject {
    private let state: AppState
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let ipItem = NSMenuItem(title: "IP: --", action: nil, keyEquivalent: "")
    private let locationItem = NSMenuItem(title: "Location: --", action: nil, keyEquivalent: "")
    private let ispItem = NSMenuItem(title: "ISP: --", action: nil, keyEquivalent: "")
    private let updatedItem = NSMenuItem(title: "Updated: --", action: nil, keyEquivalent: "")
    private let statusItemMenu = NSMenuItem(title: "Status: Starting...", action: nil, keyEquivalent: "")
    private lazy var refreshItem = NSMenuItem(title: "Refresh now", action: #selector(refreshNow), keyEquivalent: "r")
    private lazy var copyIPItem = NSMenuItem(title: "Copy IP", action: #selector(copyIP), keyEquivalent: "c")
    private lazy var openAtLoginItem = NSMenuItem(
        title: "Open at Login",
        action: #selector(toggleOpenAtLogin),
        keyEquivalent: "o"
    )
    private lazy var showLocationItem = NSMenuItem(
        title: "Show Location in Menu Bar",
        action: #selector(toggleShowLocation),
        keyEquivalent: "l"
    )
    private lazy var showISPItem = NSMenuItem(
        title: "Show ISP in Menu Bar",
        action: #selector(toggleShowISP),
        keyEquivalent: "i"
    )
    private lazy var networkSettingsItem = NSMenuItem(
        title: "Open Network Settings",
        action: #selector(openNetworkSettings),
        keyEquivalent: "n"
    )
    private lazy var quitItem = NSMenuItem(title: "Quit MenuIP", action: #selector(quitApp), keyEquivalent: "q")

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .medium
        formatter.dateStyle = .none
        return formatter
    }()

    init(state: AppState) {
        self.state = state
        super.init()
        configureMenu()
        configureBindings()
        render()
    }

    private func configureMenu() {
        [ipItem, locationItem, ispItem, updatedItem, statusItemMenu].forEach { item in
            item.isEnabled = false
            menu.addItem(item)
        }
        menu.addItem(.separator())

        [refreshItem, copyIPItem, networkSettingsItem].forEach { item in
            item.target = self
            menu.addItem(item)
        }

        menu.addItem(.separator())

        [openAtLoginItem, showLocationItem, showISPItem].forEach { item in
            item.target = self
            menu.addItem(item)
        }

        menu.addItem(.separator())
        quitItem.target = self
        menu.addItem(quitItem)
        statusItem.menu = menu
    }

    private func configureBindings() {
        state.onChange = { [weak self] in
            self?.render()
        }
    }

    private func render() {
        if let currentIP = state.currentIP {
            let compact = MenuBarTitleFormatter.title(
                ip: currentIP,
                location: state.locationText,
                isp: state.ispText,
                showLocation: state.showLocationInMenuBar,
                showISP: state.showISPInMenuBar
            )
            statusItem.button?.title = state.isLoading ? "\(compact) ⟳" : compact
            ipItem.title = "IP: \(currentIP)"
            locationItem.title = "Location: \(state.locationText)"
            ispItem.title = "ISP: \(state.ispText)"
            copyIPItem.isEnabled = true
        } else {
            statusItem.button?.title = state.isLoading ? "Updating..." : "IP unavailable"
            ipItem.title = "IP: --"
            locationItem.title = "Location: --"
            ispItem.title = "ISP: --"
            copyIPItem.isEnabled = false
        }

        locationItem.isHidden = !state.showLocationInMenuBar
        ispItem.isHidden = !state.showISPInMenuBar
        showLocationItem.state = state.showLocationInMenuBar ? .on : .off
        showISPItem.state = state.showISPInMenuBar ? .on : .off
        openAtLoginItem.state = state.openAtLoginEnabled ? .on : .off

        if let lastUpdated = state.lastUpdated {
            updatedItem.title = "Updated: \(Self.timeFormatter.string(from: lastUpdated))"
        } else {
            updatedItem.title = "Updated: --"
        }
        statusItemMenu.title = "Status: \(state.statusText)"
    }

    @objc
    private func refreshNow() {
        state.refreshNow()
    }

    @objc
    private func copyIP() {
        guard let ip = state.currentIP else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ip, forType: .string)
    }

    @objc
    private func toggleOpenAtLogin() {
        state.toggleOpenAtLogin()
    }

    @objc
    private func toggleShowLocation() {
        state.toggleShowLocationInMenuBar()
    }

    @objc
    private func toggleShowISP() {
        state.toggleShowISPInMenuBar()
    }

    @objc
    private func openNetworkSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.Network-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.network",
        ]

        for value in urls {
            guard let url = URL(string: value) else { continue }
            if NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    @objc
    private func quitApp() {
        NSApp.terminate(nil)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var appState: AppState?
    private var menuBarController: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let state = AppState()
        let menuController = MenuBarController(state: state)
        self.appState = state
        self.menuBarController = menuController
        state.start()
        state.promptForOpenAtLoginIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState?.stop()
    }
}

@main
struct MenuIP {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        app.run()
    }
}
