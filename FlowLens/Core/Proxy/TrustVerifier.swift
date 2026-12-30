import Foundation
import Security

/// Checks whether the FlowLens root CA is installed *and* trusted for SSL on
/// this device, using the same trust evaluation iOS performs for TLS.
enum TrustVerifier {
    static let probeHost = "trustcheck.flowlens.test"

    static func isRootTrusted() -> Bool {
        let ca = CertificateAuthority.shared
        _ = ca.ensureCA()
        guard let identity = ca.identity(for: probeHost) else { return false }
        var leaf: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &leaf) == errSecSuccess, let leafCert = leaf else { return false }
        let chain = [leafCert] + ca.rootCertificates
        var trust: SecTrust?
        let policy = SecPolicyCreateSSL(true, probeHost as CFString)
        guard SecTrustCreateWithCertificates(chain as CFArray, policy, &trust) == errSecSuccess, let t = trust else { return false }
        SecTrustSetNetworkFetchAllowed(t, false)
        return SecTrustEvaluateWithError(t, nil)
    }
}
