import Foundation
import CoreLocation
import SystemConfiguration.CaptiveNetwork

/// Builds a configuration profile that points the current Wi-Fi network's HTTP
/// proxy at FlowLens (127.0.0.1:<port>). Installing it makes traffic from other
/// apps on this device flow through the capture proxy with a single tap.
enum WiFiProxyProfile {
    static func make(ssid: String, port: Int) -> String {
        let uuid1 = UUID().uuidString
        let uuid2 = UUID().uuidString
        let safeSSID = xmlEscape(ssid)
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>PayloadContent</key>
            <array>
                <dict>
                    <key>AutoJoin</key>
                    <true/>
                    <key>EncryptionType</key>
                    <string>Any</string>
                    <key>HIDDEN_NETWORK</key>
                    <false/>
                    <key>ProxyServerPort</key>
                    <integer>\(port)</integer>
                    <key>ProxyServer</key>
                    <string>127.0.0.1</string>
                    <key>ProxyType</key>
                    <string>Manual</string>
                    <key>SSID_STR</key>
                    <string>\(safeSSID)</string>
                    <key>PayloadDescription</key>
                    <string>Routes Wi-Fi traffic through the FlowLens capture proxy on this device.</string>
                    <key>PayloadDisplayName</key>
                    <string>Wi-Fi Proxy — \(safeSSID)</string>
                    <key>PayloadIdentifier</key>
                    <string>com.flowlens.wifi.proxy</string>
                    <key>PayloadType</key>
                    <string>com.apple.wifi.managed</string>
                    <key>PayloadUUID</key>
                    <string>\(uuid1)</string>
                    <key>PayloadVersion</key>
                    <integer>1</integer>
                </dict>
            </array>
            <key>PayloadDisplayName</key>
            <string>FlowLens Wi-Fi Proxy</string>
            <key>PayloadIdentifier</key>
            <string>com.flowlens.wifi.profile</string>
            <key>PayloadOrganization</key>
            <string>FlowLens</string>
            <key>PayloadRemovalDisallowed</key>
            <false/>
            <key>PayloadType</key>
            <string>Configuration</string>
            <key>PayloadUUID</key>
            <string>\(uuid2)</string>
            <key>PayloadVersion</key>
            <integer>1</integer>
        </dict>
        </plist>
        """
    }

    private static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}

/// Reads the SSID of the Wi-Fi network this device is currently joined to.
/// iOS only exposes it after the user grants When In Use location access.
final class CurrentNetworkSSID: NSObject, CLLocationManagerDelegate {
    static let shared = CurrentNetworkSSID()

    private let manager = CLLocationManager()
    private var completions: [(String?) -> Void] = []
    private var requested = false

    private override init() {
        super.init()
        manager.delegate = self
    }

    func fetch(_ completion: @escaping (String?) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { completion(nil); return }
            if let ssid = Self.readSSID() {
                completion(ssid)
                return
            }
            self.completions.append(completion)
            let status = self.manager.authorizationStatus
            if status == .notDetermined {
                self.manager.requestWhenInUseAuthorization()
            } else if status == .authorizedWhenInUse || status == .authorizedAlways {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.flush() }
            } else {
                self.flush()
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.flush() }
        } else if status == .denied || status == .restricted {
            flush()
        }
    }

    private func flush() {
        let ssid = Self.readSSID()
        let cbs = completions
        completions.removeAll()
        DispatchQueue.main.async { cbs.forEach { $0(ssid) } }
    }

    static func readSSID() -> String? {
        if let info = CNCopyCurrentNetworkInfo("en0" as CFString) as? [String: Any],
           let ssid = info[kCNNetworkInfoKeySSID as String] as? String,
           !ssid.isEmpty {
            return ssid
        }
        return nil
    }
}
