import Foundation
import Security
import CryptoKit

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
    private let oidSKI: [UInt8] = [0x55, 0x1d, 0x0e]
    private let oidAKI: [UInt8] = [0x55, 0x1d, 0x23]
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
        // Stable per-CA UUIDs: re-downloading the profile updates the same
        // profile on iOS instead of queueing a duplicate. A fresh CA
        // (regenerate) produces fresh identifiers.
        let uuid1 = Self.stableUUID(der: der, salt: "cert")
        let uuid2 = Self.stableUUID(der: der, salt: "profile")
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

    /// Deterministic, version-4-shaped UUID derived from the certificate, so the
    /// same CA always yields the exact same configuration profile.
    static func stableUUID(der: Data, salt: String) -> String {
        var bytes = Array(SHA256.hash(data: der + Data(salt.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x40
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        let h = Array(hex)
        return "\(String(h[0..<8]))-\(String(h[8..<12]))-\(String(h[12..<16]))-\(String(h[16..<20]))-\(String(h[20..<32]))"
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
        // Subject Key Identifier — iOS chain building prefers an SKI on the root.
        let ski = keyIdentifier(forPublicKeyDER: pubDER)
        let extSKI = ASN1.seq([ASN1.oid(oidSKI), ASN1.octetString(ASN1.octetString(ski))])
        let extensions = ASN1.seq([extBC, extKU, extSKI])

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
        // Authority Key Identifier — points at the root's SKI so iOS can build
        // the chain leaf → FlowLens Root CA without a network fetch.
        var leafExtensions = [extBC, extKU, extEKU, extSAN]
        if let rootPub = SecKeyCopyPublicKey(caKey),
           let rootPubDER = SecKeyCopyExternalRepresentation(rootPub, nil) as Data? {
            let aki = keyIdentifier(forPublicKeyDER: rootPubDER)
            let extAKI = ASN1.seq([ASN1.oid(oidAKI), ASN1.octetString(ASN1.seq([ASN1.tlv(0x80, aki)]))])
            leafExtensions.append(extAKI)
        }

        let tbs = ASN1.seq([
            ASN1.explicit(0, ASN1.integer(2)),
            ASN1.integer(serial),
            sigAlg,
            issuer,
            ASN1.seq([ASN1.utcTime(now.addingTimeInterval(-86400)), ASN1.utcTime(now.addingTimeInterval(86400 * 365))]),
            subject,
            spki,
            ASN1.explicit(3, ASN1.seq(leafExtensions))
        ])

        guard let signature = sign(data: tbs, with: caKey) else { return nil }
        let certDER = ASN1.seq([tbs, sigAlg, ASN1.bitString(signature)])
        guard SecCertificateCreateWithData(nil, certDER as CFData) != nil else { return nil }

        // iOS has no SecIdentityCreateWithCertificate, so pair cert + key by importing
        // a PKCS#12 blob (empty passphrase, SHA1/RC4-128 PBE) with SecPKCS12Import.
        return importIdentity(certDER: certDER, key: leafKey)
    }

    // MARK: PKCS#12 identity packing (iOS-compatible)

    private func importIdentity(certDER: Data, key: SecKey) -> SecIdentity? {
        guard let keyPKCS1 = SecKeyCopyExternalRepresentation(key, nil) as Data? else { return nil }
        let rsaAlg = ASN1.seq([ASN1.oid(oidRSAEncryption), ASN1.null()])
        let pkcs8 = ASN1.seq([ASN1.integer(0), rsaAlg, ASN1.octetString(keyPKCS1)])

        let rsaOID: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01]
        let pbeRC4: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x0c, 0x01, 0x01] // pbeWithSHA1And128BitRC4
        let dataOID: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x01]
        let encDataOID: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x06]
        let shroudedKeyBagOID: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x0c, 0x0a, 0x01, 0x02]
        let certBagOID: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x0c, 0x0a, 0x01, 0x03]
        let x509OID: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x09, 0x16, 0x01]

        func pbeAlgorithm(_ algOID: [UInt8], salt: Data, iterations: Int) -> Data {
            ASN1.seq([ASN1.oid(algOID), ASN1.seq([ASN1.octetString(salt), ASN1.integer(iterations)])])
        }
        func pbeEncrypt(_ plain: Data, salt: Data, iterations: Int) -> Data {
            let k = PKCS12KDF.derive(password: "", salt: salt, id: 1, iterations: iterations, length: 16)
            return RC4.apply(plain, key: k)
        }

        let iter = 2048
        let keySalt = randomBytes(8)
        let encKey = pbeEncrypt(pkcs8, salt: keySalt, iterations: iter)
        let encPrivKeyInfo = ASN1.seq([pbeAlgorithm(pbeRC4, salt: keySalt, iterations: iter), ASN1.octetString(encKey)])
        let keyBag = ASN1.seq([ASN1.oid(shroudedKeyBagOID), ASN1.explicit(0, encPrivKeyInfo)])
        let keySafeContents = ASN1.seq([keyBag])

        let certBag = ASN1.seq([
            ASN1.oid(certBagOID),
            ASN1.explicit(0, ASN1.seq([ASN1.oid(x509OID), ASN1.explicit(0, ASN1.octetString(certDER))]))
        ])
        let certSafeContents = ASN1.seq([certBag])

        // AuthenticatedSafe item 1: certs as plain data ContentInfo
        let certContentInfo = ASN1.seq([ASN1.oid(dataOID), ASN1.explicit(0, ASN1.octetString(certSafeContents))])

        // AuthenticatedSafe item 2: key safe contents encrypted in EncryptedData
        let contentSalt = randomBytes(8)
        let encContents = pbeEncrypt(keySafeContents, salt: contentSalt, iterations: iter)
        let encContentInfo = ASN1.seq([
            ASN1.oid(dataOID),
            pbeAlgorithm(pbeRC4, salt: contentSalt, iterations: iter),
            ASN1.tlv(0x80, encContents)
        ])
        let encryptedData = ASN1.seq([ASN1.integer(0), encContentInfo])
        let keyContentInfo = ASN1.seq([ASN1.oid(encDataOID), ASN1.explicit(0, encryptedData)])

        let authSafeDER = ASN1.seq([certContentInfo, keyContentInfo])
        let authSafe = ASN1.seq([ASN1.oid(dataOID), ASN1.explicit(0, ASN1.octetString(authSafeDER))])

        // MAC: SHA-1 HMAC keyed with PKCS#12 KDF id 3
        let macSalt = randomBytes(8)
        let macKey = PKCS12KDF.derive(password: "", salt: macSalt, id: 3, iterations: iter, length: 20)
        let hmac = HMAC<Insecure.SHA1>.authenticationCode(for: authSafeDER, using: SymmetricKey(data: macKey))
        let digestInfo = ASN1.seq([
            ASN1.seq([ASN1.oid([0x2b, 0x0e, 0x03, 0x02, 0x1a]), ASN1.null()]),
            ASN1.octetString(Data(hmac))
        ])
        let macData = ASN1.seq([digestInfo, ASN1.octetString(macSalt), ASN1.integer(iter)])

        let pfx = ASN1.seq([ASN1.integer(3), authSafe, macData])
        _ = rsaOID

        var items: CFArray?
        let options: [CFString: Any] = [kSecImportExportPassphrase: ""]
        let status = SecPKCS12Import(pfx as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess, let result = items as? [[String: Any]] else { return nil }
        for item in result {
            if let id = item[kSecImportItemIdentity as String] {
                return (id as! SecIdentity)
            }
        }
        return nil
    }

    private func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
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

    /// RFC 5280 method 1 key identifier: SHA-1 over the subjectPublicKey BIT
    /// STRING contents (the PKCS#1 RSAPublicKey bytes).
    private func keyIdentifier(forPublicKeyDER pubDER: Data) -> Data {
        Data(Insecure.SHA1.hash(data: pubDER))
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


// MARK: - PKCS#12 KDF + RC4 (for on-device identity pairing)

enum PKCS12KDF {
    /// RFC 7292 Appendix B.2 key derivation (SHA-1, u = 20, v = 64).
    static func derive(password: String, salt: Data, id: UInt8, iterations: Int, length: Int) -> Data {
        let u = 20
        let v = 64
        // BMPString password: UTF-16BE plus two zero bytes terminator.
        var pw = Data()
        for ch in password.utf16 { pw.append(UInt8(ch >> 8)); pw.append(UInt8(ch & 0xff)) }
        pw.append(0); pw.append(0)

        func pad(_ data: Data, toMultipleOf n: Int) -> Data {
            if data.isEmpty || data.count == 0 { return Data() }
            var target = n
            while target % data.count != 0 { target += n }
            var out = Data()
            while out.count < target { out.append(data) }
            return out
        }

        let D = Data(repeating: id, count: v)
        let S = pad(salt, toMultipleOf: v)
        let P = pad(pw, toMultipleOf: v)
        var I = S + P

        var out = Data()
        let c = (length + u - 1) / u
        for _ in 0..<c {
            var A = D + I
            for _ in 0..<max(1, iterations) { A = Data(Insecure.SHA1.hash(data: A)) }
            out.append(A)
            // B = A repeated to v bytes
            var B = Data()
            while B.count < v { B.append(A) }
            B = B.prefix(v)
            // I_j = (I_j + B + 1) mod 2^(8v)
            var j = 0
            while j < I.count {
                var block = Data(I[I.startIndex + j ..< I.startIndex + j + v])
                block.append(contentsOf: B)
                var carry: UInt16 = 1
                for k in stride(from: v - 1, through: 0, by: -1) {
                    let sum = UInt16(block[k]) + UInt16(B[k]) + carry
                    block[k] = UInt8(sum & 0xff)
                    carry = sum >> 8
                }
                I.replaceSubrange(j..<j + v, with: block.prefix(v))
                j += v
            }
        }
        return Data(out.prefix(length))
    }
}

enum RC4 {
    static func apply(_ input: Data, key: Data) -> Data {
        guard !key.isEmpty else { return input }
        var s = [UInt8](0...255)
        var j = 0
        for i in 0..<256 {
            j = (j + Int(s[i]) + Int(key[key.index(key.startIndex, offsetBy: i % key.count)])) & 0xff
            s.swapAt(i, j)
        }
        var i = 0; j = 0
        var out = Data(capacity: input.count)
        for byte in input {
            i = (i + 1) & 0xff
            j = (j + Int(s[i])) & 0xff
            s.swapAt(i, j)
            let k = s[(Int(s[i]) + Int(s[j])) & 0xff]
            out.append(byte ^ k)
        }
        return out
    }
}
