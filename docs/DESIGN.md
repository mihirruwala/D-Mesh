# D-Mesh design notes

How the mesh is put together: layers, packet format, routing, store-and-forward and security. For what was measured on real phones, see [the README](../README.md) and [field-test/RESULTS.md](../field-test/RESULTS.md).

## 2. System Architecture

D-MESH separates physical transport mechanics from routing, packet lifecycle, and presentation:

```text
┌────────────────────────────────────────────────────────────────────────┐
│                        PRESENTATION LAYER                              │
│   iOS: SwiftUI (Emergency Home, SOS Triage, Nodes, Diagnostics)        │
│   macOS: SwiftUI Rescue Control Center (Emergency Queue, Topology)     │
└───────────────────────────────────┬────────────────────────────────────┘
                                    │ Publishes state via ObservableObject / MainActor
                                    ▼
┌────────────────────────────────────────────────────────────────────────┐
│                        APPLICATION LAYER                               │
│  ┌──────────────────────┐ ┌──────────────────────┐ ┌─────────────────┐ │
│  │    DMeshViewModel    │ │   EmergencyManager   │ │ LocationService │ │
│  │ (State coordination) │ │(SOS dispatch & triage│ │ (CoreLocation)  │ │
│  └──────────────────────┘ └──────────────────────┘ └─────────────────┘ │
└───────────────────────────────────┬────────────────────────────────────┘
                                    │
                                    ▼
┌────────────────────────────────────────────────────────────────────────┐
│                        MESH ENGINE LAYER                               │
│  ┌──────────────────┐ ┌──────────────────┐ ┌─────────────────────────┐ │
│  │   RoutingEngine  │ │ ForwardingEngine │ │  StoreAndForwardManager │ │
│  │ (BFS / Shortest) │ │(TTL, Hop count)  │ │ (Retry queue & backoff) │ │
│  └──────────────────┘ └──────────────────┘ └─────────────────────────┘ │
│  ┌──────────────────┐ ┌──────────────────┐ ┌─────────────────────────┐ │
│  │ TopologyManager  │ │DuplicateDetector │ │      DMeshSecurity      │ │
│  │ (Adjacency graph)│ │(LRU cache window)│ │ (CryptoKit HMAC-SHA256) │ │
│  └──────────────────┘ └──────────────────┘ └─────────────────────────┘ │
└───────────────────────────────────┬────────────────────────────────────┘
                                    │ Uses TransportProtocol contract
                                    ▼
┌────────────────────────────────────────────────────────────────────────┐
│                        TRANSPORT LAYER                                 │
│  ┌──────────────────────────────────────────────────────────────────┐  │
│  │                   TransportProtocol (Interface)                  │  │
│  │  discoverPeers() | connect() | disconnect() | send() | receive() │  │
│  └──────────────────────────────────┬───────────────────────────────┘  │
│                                     ▼                                  │
│  ┌──────────────────────────────────────────────────────────────────┐  │
│  │                MultipeerTransport (Implementation)               │  │
│  │   MCSession + MCNearbyServiceAdvertiser + MCNearbyServiceBrowser │  │
│  │          (Apple Wireless Direct Link AWDL + Bluetooth LE)        │  │
│  └──────────────────────────────────────────────────────────────────┘  │
└───────────────────────────────────┬────────────────────────────────────┘
                                    │ Local Persistence
                                    ▼
┌────────────────────────────────────────────────────────────────────────┐
│                       PERSISTENCE LAYER                                │
│          MessageStore (JSON/SQLite)  │  DeliveryLog  │  NodeStore      │
└────────────────────────────────────────────────────────────────────────┘
```

---

## 3. Wire Protocol Specification (`DMeshPacket`)

Every frame transmitted across the mesh is serialized as a strict binary or compact JSON packet:

```json
{
  "messageId": "8F91A23C",
  "sourceNode": "NODE-A7F2",
  "destinationNode": "NODE-RESCUE",
  "messageType": "SOS",
  "priority": "CRITICAL",
  "timestamp": 1791100000000,
  "ttl": 8,
  "hopCount": 0,
  "payload": "[TRAPPED] 2 survivors pinned under staircase, water rising",
  "location": {
    "latitude": 37.77492,
    "longitude": -122.41941,
    "altitude": 14.2,
    "accuracy": 4.8,
    "timestamp": 1791100000000
  },
  "signature": "kX7+G/1...HMAC-SHA256"
}
```

### Packet Field Definitions:
- `messageId` (String): Unique 64-bit hexadecimal identifier.
- `sourceNode` (String): Logical pseudo-anonymous node ID (`NODE-XXXX`).
- `destinationNode` (String): Target node (`NODE-RESCUE`) or broadcast (`*`).
- `messageType` (Enum): `SOS`, `MESSAGE`, `ACK`, `HEARTBEAT`, `ROUTE_UPDATE`.
- `priority` (Enum): `CRITICAL` (preempts queue), `URGENT`, `ROUTINE`.
- `timestamp` (Date): Milliseconds since epoch.
- `ttl` (Int): Time-To-Live hop budget (default: 8). Decremented on each forward. Drops at `ttl <= 1`.
- `hopCount` (Int): Traversed hops. Incremented on each forwarding operation.
- `payload` (String): Emergency description and triage payload.
- `location` (Optional): Native CoreLocation GPS fix with coordinate accuracy radius.
- `signature` (Optional): Base64-encoded CryptoKit HMAC-SHA256 authentication code.

---

## 4. Routing & Multi-Hop Forwarding Engine

### Routing Algorithm: BFS Shortest-Path over Known Adjacency Graph
1. `TopologyManager` maintains an internal adjacency graph of known nodes and links through direct discovery and lightweight route advertisements.
2. When routing towards a destination:
   - If destination is a direct physical peer $\to$ forward directly.
   - If destination is multi-hop $\to$ compute shortest path from `LOCAL` to `destination` using Breadth-First Search (BFS).
   - Extract the first-hop neighbor on that path and dispatch via `TransportProtocol`.
   - If destination is unknown $\to$ invoke `StoreAndForwardManager`.

### Packet Ingestion State Machine:
```text
                  Incoming Packet Received
                            │
                            ▼
              ┌───────────────────────────┐
              │  DuplicateDetector Check  │
              └─────────────┬─────────────┘
                            │
               No ──────────┴────────── Yes ───> DROP (Duplicate logged)
                │
                ▼
              ┌───────────────────────────┐
              │       TTL Check (TTL > 1) │
              └─────────────┬─────────────┘
                            │
              Yes ──────────┴────────── No ────> DROP (TTL Expired logged)
                │
                ▼
              ┌───────────────────────────┐
              │ Is Destination == LOCAL?  │
              └─────────────┬─────────────┘
                            │
              Yes ──────────┴────────── No
                │                        │
                ▼                        ▼
       [Local Delivery]          [Decrement TTL]
       Emit End-to-End ACK       [Increment HopCount]
                                 Lookup Next Hop in RoutingEngine
                                         │
                         Route Found ────┴──── No Route Found
                              │                     │
                              ▼                     ▼
                      [Forward to Next Hop]   [Queue in Store-and-Forward]
```

---

## 5. Reliability & Store-and-Forward (DTN)

Disaster networks suffer from high churn: survivor phones move, batteries deplete, or obstacles block radio signals.

1. **Deterministic Delivery States:**
   - `CREATED`: Formed locally in memory.
   - `QUEUED`: Stored in local non-volatile storage because no active route exists.
   - `FORWARDED`: Dispatched to next intermediate hop.
   - `RECEIVED`: Reached destination application.
   - `DELIVERED`: End-to-end `ACK` confirmed by final destination.
   - `EXPIRED`: Dropped due to TTL exhaustion.
2. **Store-and-Forward Loop:**
   - Stored in persistent `MessageStore` (`dmesh_messages.json`).
   - Survives application restarts and device crashes.
   - When a new peer connects or topology updates, `StoreAndForwardManager.drainQueue()` flushes pending messages in order of priority (`CRITICAL` > `URGENT` > `ROUTINE`).

---

## 6. Security & Privacy Model

- **Zero Cloud Dependence:** Standard PKI with OCSP/CRL lookups cannot function during an internet blackout.
- **CryptoKit HMAC-SHA256:** Packets carry message authentication codes verifying that emergency payloads and GPS coordinates were not tampered with in transit.
- **Privacy-Preserving Node Identifiers:** Nodes use pseudo-anonymous IDs (`NODE-A7F2`) rather than personal names or phone numbers.
- **Native Link Encryption:** All MultipeerConnectivity sessions negotiate hardware AES-128 encryption over AWDL/BLE.

---

## 9. Platform Restrictions & Honest Limitations

1. **iOS Background Suspension:** iOS suspends apps in the background after ~30 seconds of inactivity. To keep an emergency relay operational, the application must run primarily in the foreground or utilize active location/Bluetooth background audio modes.
2. **Multipeer Star Limit:** An Apple `MCSession` supports up to 8 direct connected peers. D-MESH handles this by structuring nodes into a degree-bounded clustered overlay and forwarding packets across hops at the application layer.
3. **Physical Radio Range:** AWDL (802.11 P2P Wi-Fi) reaches ~15–30 meters indoors and up to ~80 meters line-of-sight outdoors. Multi-hop relaying is essential to span larger distances.

---
 
