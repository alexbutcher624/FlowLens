import Foundation
import Security

// MARK: - Minimal DER / X.509 encoder

enum ASN1 {
    static func length(_ n: Int) -> Data {
        if n < 0x80 { return Data([UInt8(n)]) }
        var bytes: [UInt8] = []
        var v = n
        while v > 0 { bytes.insert(UInt8(v & 0xff), at: 0); v >>= 8 }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }
    static func tlv(_ tag: UInt8, _ content: Data) -> Data {
        Data([tag]) + length(content.count) + content
    }
    static func seq(_ items: [Data]) -> Data {
        tlv(0x30, items.reduce(Data(), +))
    }
    static func set(_ items: [Data]) -> Data {
        tlv(0x31, items.reduce(Data(), +))
    }
    static func integer(_ bytes: Data) -> Data {
        var b = bytes
        while b.count > 1 && b.first == 0 { b.removeFirst() }
        if let first = b.first, first & 0x80 != 0 { b.insert(0, at: 0) }
        return tlv(0x02, b)
    }
    static func integer(_ value: Int) -> Data {
        var v = value
        var bytes: [UInt8] = []
        if v == 0 { bytes = [0] }
        while v > 0 { bytes.insert(UInt8(v & 0xff), at: 0); v >>= 8 }
        if let first = bytes.first, first & 0x80 != 0 { bytes.insert(0, at: 0) }
        return tlv(0x02, Data(bytes))
    }
    static func oid(_ raw: [UInt8]) -> Data { tlv(0x06, Data(raw)) }
    static func null() -> Data { Data([0x05, 0x00]) }
    static func boolean(_ value: Bool) -> Data { Data([0x01, 0x01, value ? 0xff : 0x00]) }
    static func bitString(_ bytes: Data, unused: UInt8 = 0) -> Data { tlv(0x03, Data([unused]) + bytes) }
    static func octetString(_ data: Data) -> Data { tlv(0x04, data) }
    static func utf8(_ string: String) -> Data { tlv(0x0c, Data(string.utf8)) }
    static func explicit(_ tag: UInt8, _ content: Data) -> Data { tlv(0xa0 | (tag & 0x1f), content) }

    private static let utcFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyMMddHHmmss'Z'"
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    static func utcTime(_ date: Date) -> Data {
        tlv(0x17, Data(utcFormatter.string(from: date).utf8))
    }

    static func name(commonName: String, organization: String?) -> Data {
        var rdns: [Data] = []
        let cn = seq([oid([0x55, 0x04, 0x03]), utf8(commonName)])
        rdns.append(set([cn]))
        if let org = organization {
            let o = seq([oid([0x55, 0x04, 0x0a]), utf8(org)])
            rdns.append(set([o]))
        }
        return seq(rdns)
    }
}

final class CertificateAuthority {
    static let shared = CertificateAuthority()

    private let lock = NSLock()
    private var caKey: SecKey?
    private var caCert: SecCertificate?
    private var caDER: Data?
    private var identityCache: [String: SecIdentity] = [:]

    private let caTag = "com.flowlens.ca.rootkey.v1"
    private let cnName = "FlowLens Root CA"
    private let orgName = "FlowLens Proxy"

    // OIDs
    private let oidRSAEncryption: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01]
    private let oidSHA256RSA: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0b]
    private let oidBasicConstraints: [UInt8] = [0x55, 0x1d, 0x13]
    private let oidKeyUsage: [UInt8] = [0x55, 0x1d, 0x0f]
    private let oidExtKeyUsage: [UInt8] = [0x55, 0x1d, 0x25]
    private let oidSAN: [UInt8] = [0x55, 0x1d, 0x11]
    private let oidServerAuth: [UInt8] = [0x2b, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x01]

    private var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("FlowLens/certs", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    var caCertificateURL: URL { supportDir.appendingPathComponent("FlowLensCA.cer") }
    var caPEMURL: URL { supportDir.appendingPathComponent("FlowLensCA.pem") }
    var mobileConfigURL: URL { supportDir.appendingPathComponent("FlowLens.mobileconfig") }

    private init() {
        _ = ensureCA()
    }

    // MARK: Public API

    @discardableResult
    func ensureCA() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let cert = loadRootCertFromDisk(), let key = findKey(tag: caTag),
           let der = loadDerFromDisk() {
            caKey = key
            caCert = cert
            caDER = der
            return true
        }
        return generateRootCA()
    }

    var rootCertificates: [SecCertificate] {
        _ = ensureCA()
        lock.lock(); defer { lock.unlock() }
        if let c = caCert { return [c] }
        return []
    }

    var rootDER: Data {
        _ = ensureCA()
        lock.lock(); defer { lock.unlock() }
        return caDER ?? Data()
    }

    var rootPEM: String {
        Self.pem(for: rootDER)
    }

    static func pem(for der: Data) -> String {
        guard !der.isEmpty else { return "" }
        return "-----BEGIN CERTIFICATE-----\n" + der.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed]) + "\n-----END CERTIFICATE-----\n"
    }

    /// Returns an identity (cert + private key) for the given host, creating and caching a leaf certificate on demand.
    func identity(for host: String) -> SecIdentity? {
        let key = host.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        _ = ensureCA()
        lock.lock(); defer { lock.unlock() }
        if let cached = identityCache[key] { return cached }
        guard let caCert = caCert, let caKey = caKey else { return nil }
        guard let identity = createLeafIdentity(hostname: key, caCert: caCert, caKey: caKey) else { return nil }
        identityCache[key] = identity
        return identity
    }

    func regenerate() {
        lock.lock(); defer { lock.unlock() }
        if let existing = findKey(tag: caTag) { deleteKey(existing) }
        try? FileManager.default.removeItem(at: caCertificateURL)
        try? FileManager.default.removeItem(at: caPEMURL)
        try? FileManager.default.removeItem(at: mobileConfigURL)
        identityCache.removeAll()
        caKey = nil; caCert = nil; caDER = nil
        _ = generateRootCA()
    }

    func ensureFiles() {
        let der = rootDER
        guard !der.isEmpty else { return }
        try? der.write(to: caCertificateURL)
        try? Self.pem(for: der).write(to: caPEMURL, atomically: true, encoding: .utf8)
        try? mobileConfig(for: der).write(to: mobileConfigURL, atomically: true, encoding: .utf8)
    }

    func mobileConfig() -> String {
        mobileConfig(for: rootDER)
    }

    func mobileConfig(for der: Data) -> String {
        let uuid1 = UUID().uuidString
        let uuid2 = UUID().uuidString
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>PayloadContent</key>
            <array>
                <dict>
                    <key>PayloadCertificateFileName</key>
                    <string>FlowLensCA.cer</string>
                    <key>PayloadContent</key>
                    <data>\(der.base64EncodedString())</data>
                    <key>PayloadDescription</key>
                    <string>Installs the FlowLens Root CA certificate used to decrypt HTTPS traffic for debugging.</string>
                    <key>PayloadDisplayName</key>
                    <string>FlowLens Root CA</string>
                    <key>PayloadIdentifier</key>
                    <string>com.flowlens.ca.certificate</string>
                    <key>PayloadType</key>
                    <string>com.apple.security.root</string>
                    <key>PayloadUUID</key>
                    <string>\(uuid1)</string>
                    <key>PayloadVersion</key>
                    <integer>1</integer>
                </dict>
            </array>
            <key>PayloadDisplayName</key>
            <string>FlowLens CA Trust</string>
            <key>PayloadIdentifier</key>
            <string>com.flowlens.ca.profile</string>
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

    // MARK: Root CA creation

    private func generateRootCA() -> Bool {
        guard let key = makeKey(tag: caTag) else { return false }
        guard let pub = SecKeyCopyPublicKey(key), let pubDER = SecKeyCopyExternalRepresentation(pub, nil) as Data? else { return false }

        let now = Date()
        let serial = randomSerial()
        let subject = ASN1.name(commonName: cnName, organization: orgName)
        let spki = subjectPublicKeyInfo(pkcs1: pubDER)
        let sigAlg = ASN1.seq([ASN1.oid(oidSHA256RSA), ASN1.null()])

        // Extensions
        let basicConstraints = ASN1.seq([ASN1.boolean(true)])
        let keyUsage = ASN1.bitString(Data([0x06]), unused: 1) // keyCertSign | cRLSign
        let extBC = ASN1.seq([ASN1.oid(oidBasicConstraints), ASN1.boolean(true), ASN1.octetString(basicConstraints)])
        let extKU = ASN1.seq([ASN1.oid(oidKeyUsage), ASN1.boolean(true), ASN1.octetString(keyUsage)])
        let extensions = ASN1.seq([extBC, extKU])

        let tbs = ASN1.seq([
            ASN1.explicit(0, ASN1.integer(2)),
            ASN1.integer(serial),
            sigAlg,
            subject,
            ASN1.seq([ASN1.utcTime(now.addingTimeInterval(-86400)), ASN1.utcTime(now.addingTimeInterval(86400 * 3650))]),
            subject,
            spki,
            ASN1.explicit(3, extensions)
        ])

        guard let signature = sign(data: tbs, with: key) else { return false }
        let cert = ASN1.seq([tbs, sigAlg, ASN1.bitString(signature)])
        guard let secCert = SecCertificateCreateWithData(nil, cert as CFData) else { return false }

        caKey = key
        caCert = secCert
        caDER = cert
        try? cert.write(to: caCertificateURL)
        try? Self.pem(for: cert).write(to: caPEMURL, atomically: true, encoding: .utf8)
        try? mobileConfig(for: cert).write(to: mobileConfigURL, atomically: true, encoding: .utf8)
        return true
    }

    // MARK: Leaf creation

    private func createLeafIdentity(hostname: String, caCert: SecCertificate, caKey: SecKey) -> SecIdentity? {
        let leafTag = "com.flowlens.leaf." + hostname
        guard let leafKey = makeKey(tag: leafTag) else { return nil }
        guard let pub = SecKeyCopyPublicKey(leafKey), let pubDER = SecKeyCopyExternalRepresentation(pub, nil) as Data? else { return nil }

        let now = Date()
        let serial = randomSerial()
        let issuer = ASN1.name(commonName: cnName, organization: orgName)
        let subject = ASN1.name(commonName: hostname, organization: nil)
        let spki = subjectPublicKeyInfo(pkcs1: pubDER)
        let sigAlg = ASN1.seq([ASN1.oid(oidSHA256RSA), ASN1.null()])

        let basicConstraints = ASN1.seq([])
        let keyUsage = ASN1.bitString(Data([0xa0]), unused: 5) // digitalSignature | keyEncipherment
        let extKeyUsage = ASN1.seq([ASN1.oid(oidServerAuth)])
        let san = ASN1.seq([generalName(hostname)])

        let extBC = ASN1.seq([ASN1.oid(oidBasicConstraints), ASN1.boolean(true), ASN1.octetString(basicConstraints)])
        let extKU = ASN1.seq([ASN1.oid(oidKeyUsage), ASN1.boolean(true), ASN1.octetString(keyUsage)])
        let extEKU = ASN1.seq([ASN1.oid(oidExtKeyUsage), ASN1.octetString(extKeyUsage)])
        let extSAN = ASN1.seq([ASN1.oid(oidSAN), ASN1.octetString(san)])

        let tbs = ASN1.seq([
            ASN1.explicit(0, ASN1.integer(2)),
            ASN1.integer(serial),
            sigAlg,
            issuer,
            ASN1.seq([ASN1.utcTime(now.addingTimeInterval(-86400)), ASN1.utcTime(now.addingTimeInterval(86400 * 825))]),
            subject,
            spki,
            ASN1.explicit(3, ASN1.seq([extBC, extKU, extEKU, extSAN]))
        ])

        guard let signature = sign(data: tbs, with: caKey) else { return nil }
        let certDER = ASN1.seq([tbs, sigAlg, ASN1.bitString(signature)])
        guard let secCert = SecCertificateCreateWithData(nil, certDER as CFData) else { return nil }

        // Add leaf cert to keychain so SecIdentityCreateWithCertificate can pair it with the leaf key.
        let addQuery: [CFString: Any] = [
            kSecClass: kSecClassCertificate,
            kSecValueData: certDER as CFData,
            kSecAttrLabel: "FlowLens Leaf " + hostname
        ]
        SecItemAdd(addQuery as CFDictionary, nil)

        var identity: SecIdentity?
        let status = SecIdentityCreateWithCertificate(nil, secCert, &identity)
        if status != errSecSuccess { return nil }
        return identity
    }

    private func generalName(_ host: String) -> Data {
        var addr = in_addr()
        if inet_pton(AF_INET, host, &addr) == 1 {
            var a = addr
            let data = withUnsafeBytes(of: &a) { Data($0) }
            return ASN1.tlv(0x87, data)
        }
        return ASN1.tlv(0x82, Data(host.utf8))
    }

    // MARK: Key helpers

    private func makeKey(tag: String) -> SecKey? {
        if let existing = findKey(tag: tag) { return existing }
        let attrs: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: 2048,
            kSecPrivateKeyAttrs: [
                kSecAttrIsPermanent: true,
                kSecAttrApplicationTag: Data(tag.utf8),
                kSecAttrLabel: tag,
                kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            ]
        ]
        var error: Unmanaged<CFError>?
        return SecKeyCreateRandomKey(attrs as CFDictionary, &error)
    }

    private func findKey(tag: String) -> SecKey? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassKey,
            kSecAttrApplicationTag: Data(tag.utf8),
            kSecReturnRef: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let result = item else { return nil }
        return (result as! SecKey)
    }

    private func deleteKey(_ key: SecKey) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassKey,
            kSecValueRef: key
        ]
        SecItemDelete(query as CFDictionary)
    }

    private func sign(data: Data, with key: SecKey) -> Data? {
        var error: Unmanaged<CFError>?
        guard let sig = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, data as CFData, &error) else { return nil }
        return sig as Data
    }

    private func subjectPublicKeyInfo(pkcs1: Data) -> Data {
        let alg = ASN1.seq([ASN1.oid(oidRSAEncryption), ASN1.null()])
        return ASN1.seq([alg, ASN1.bitString(pkcs1)])
    }

    private func randomSerial() -> Data {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        bytes[0] = (bytes[0] & 0x7f) | 0x01
        return Data(bytes)
    }

    private func loadRootCertFromDisk() -> SecCertificate? {
        guard let der = loadDerFromDisk() else { return nil }
        return SecCertificateCreateWithData(nil, der as CFData)
    }

    private func loadDerFromDisk() -> Data? {
        try? Data(contentsOf: caCertificateURL)
    }
}
