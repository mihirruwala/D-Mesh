# D-MESH Security & Threat Model

## 1. Security Architecture & Threat Surface

In an offline disaster-response mesh network, standard cloud identity providers (OAuth, OpenID Connect) and Public Key Infrastructure (PKI with online OCSP/CRL revocation) are unavailable due to total infrastructure collapse.

### Core Security Objectives:
1. **Message Integrity & Tamper-Proofing:** An intermediate node must not alter emergency coordinates, medical triage priority, or payload in transit.
2. **Replay Attack Resistance:** Attackers recording an old SOS must not be able to re-inject it days later to mislead rescue teams.
3. **Sybil & DoS Mitigation:** High-priority queues must prioritize authentic critical messages while rate-limiting routine broadcasts.
4. **Zero Cloud Dependency:** Authentication and verification must run purely on-device using local cryptographic primitives.

---

## 2. Threat Analysis Matrix

| Threat | Impact | Mitigation in D-MESH |
| :--- | :--- | :--- |
| **Payload Tampering** | High (e.g. altering trapped survivor GPS coordinates) | **HMAC-SHA256 Integrity Verification (`CryptoKit`):** Every packet computes a cryptographic MAC over `(messageId, sourceNode, destinationNode, type, timestamp, payload)`. Any modified byte immediately fails verification and is dropped by `ForwardingEngine`. |
| **Message Replay** | High (falsifying active emergencies with recorded historical packets) | **Timestamp Window + Duplicate Cache:** D-MESH enforces a sliding-window duplicate detector (`DuplicateDetector`) and discards non-store-and-forward packets with excessive clock skew. |
| **Routing Loop / Broadcast Storm** | High (battery drain, channel saturation) | **Strict TTL Decrement:** Packets expire when `TTL == 0`. Duplicate detection drops packets previously seen within the LRU cache window. |
| **Location Privacy Leakage** | Medium (survivor location visible to non-rescue peers) | **Point-to-Point Encryption:** MultipeerConnectivity enforces link-level AES-128 encryption between direct peers (`encryptionPreference = .required`). |
| **Malicious Node Impersonation** | High (rogue node faking rescue status) | **Rescue Key Pre-configuration:** In production deployment, rescue stations hold an authorized Ed25519 signing keypair whose public key is pinned into the survivor app bundle. |

---

## 3. Cryptographic Implementation Details

D-MESH utilizes Apple's native **`CryptoKit`** framework:
- **Hashing & MAC:** `HMAC<SHA256>`
- **Link Encryption:** Handled transparently by `MCSession` using DTLS/TLS link-layer encryption negotiated during peer association.
- **Key Derivation:** `HKDF<SHA256>` for ephemeral session keys when pairing survivor and rescue nodes.
