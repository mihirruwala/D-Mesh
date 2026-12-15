import Foundation
import CryptoKit
import DMeshCore

public enum SecurityVerificationResult: Sendable {
    case valid
    case invalidSignature
    case replayExpired(TimeInterval)
    case untrustedSource(String)
}

public final class DMeshSecurity: @unchecked Sendable {
    public static let shared = DMeshSecurity()
    
    // Default symmetric pre-shared mesh cluster key for authentication & integrity
    // In production, this can be derived via QR-code bootstrap or local key agreement
    private var meshSymmetricKey: SymmetricKey
    private let maxClockSkewSeconds: TimeInterval = 86400 // 24 hours replay window for store-and-forward
    
    public init(preSharedKeyHex: String = "444d4553482d454d455247454e43592d4b45592d323032362d53454355524521") {
        let keyData = Data(preSharedKeyHex.utf8)
        self.meshSymmetricKey = SymmetricKey(data: SHA256.hash(data: keyData))
    }
    
    public func sign(packet: inout DMeshPacket) {
        let canonicalString = "\(packet.messageId)|\(packet.sourceNode)|\(packet.destinationNode)|\(packet.messageType.rawValue)|\(packet.timestamp.timeIntervalSince1970)|\(packet.payload)"
        let signatureData = HMAC<SHA256>.authenticationCode(for: Data(canonicalString.utf8), using: meshSymmetricKey)
        packet.signature = Data(signatureData).base64EncodedString()
    }
    
    public func verify(packet: DMeshPacket) -> SecurityVerificationResult {
        // 1. Clock skew / replay check
        let age = abs(Date().timeIntervalSince(packet.timestamp))
        if age > maxClockSkewSeconds {
            return .replayExpired(age)
        }
        
        // 2. Signature verification
        guard let signatureStr = packet.signature, let signatureData = Data(base64Encoded: signatureStr) else {
            return .invalidSignature
        }
        
        let canonicalString = "\(packet.messageId)|\(packet.sourceNode)|\(packet.destinationNode)|\(packet.messageType.rawValue)|\(packet.timestamp.timeIntervalSince1970)|\(packet.payload)"
        if HMAC<SHA256>.isValidAuthenticationCode(signatureData, authenticating: Data(canonicalString.utf8), using: meshSymmetricKey) {
            return .valid
        } else {
            return .invalidSignature
        }
    }
}
