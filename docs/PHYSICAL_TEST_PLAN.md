# D-MESH Physical Device Test Plan & Verification Protocol

## 1. Physical Device Inventory
* **Node A (Survivor):** iPhone 12 (`NODE-A7F2`)
* **Node B (Relay):** Friend's iPhone (`NODE-B92C`)
* **Node Rescue (Station):** MacBook Pro / Air (`NODE-RESCUE`)

---

## 2. Milestone 1: Physical iPhone ↔ MacBook Verification

### Environment Isolation Checklist (Mandatory Step 0):
- [ ] iPhone: **Cellular Data = OFF** (or Airplane mode ON with Wi-Fi & Bluetooth toggled back ON).
- [ ] iPhone: **Internet Wi-Fi = Disconnected** (Forget any home/office Wi-Fi network, ensuring no IP address / gateway is assigned).
- [ ] iPhone: **Bluetooth = ON**, **Wi-Fi = ON** (enabling AWDL + BLE).
- [ ] MacBook: **Wi-Fi router = Disconnected** (Wi-Fi hardware ON, but not connected to any network; no internet).
- [ ] MacBook: **Bluetooth = ON**.

### Execution Steps:
1. **Launch Rescue Station on MacBook:**
   ```bash
   swift run dmesh-cli rescue
   ```
   MacBook begins advertising and browsing for peers under `serviceType: "dmesh-p2p"`, identifying as `NODE-RESCUE`.
2. **Launch D-MESH on iPhone:**
   The iPhone initializes `MultipeerTransport` as `NODE-A7F2`.
3. **Observation & Timing:**
   - Record time from launch to `[DISCOVERY]` event.
   - Record time to `[CONNECTION] CONNECTED` event.
4. **Packet Dispatch:**
   - iPhone sends test packet:
     ```json
     {
       "messageId": "TEST-001",
       "sourceNode": "NODE-A7F2",
       "destinationNode": "NODE-RESCUE",
       "messageType": "HEARTBEAT",
       "priority": "ROUTINE",
       "ttl": 8,
       "hopCount": 0,
       "payload": "D-MESH TEST"
     }
     ```
5. **MacBook Verification:**
   - MacBook receives packet: verifies message ID, source node, payload.
   - MacBook emits `ACK:TEST-001` back to `NODE-A7F2`.
6. **iPhone Delivery Confirmation:**
   - iPhone receives ACK.
   - Status updates from `FORWARDED` -> `DELIVERED`.
   - Measure round-trip time (RTT in ms).

---

## 3. Milestone 2: Multi-Hop Relay (iPhone A ↔ iPhone B ↔ MacBook)

### Physical Setup:
- Place **iPhone A** in Location 1 (e.g. interior room / basement).
- Place **MacBook (Rescue)** in Location 3 (e.g. outside / across building).
- Verify iPhone A and MacBook are **OUT of direct physical range** of each other (neither discovers the other directly).
- Place **iPhone B** in Location 2 (midpoint within range of both).

### Verification:
1. iPhone A sends SOS packet destined for `NODE-RESCUE`.
2. iPhone B receives packet, validates non-duplicate, decrements TTL ($8 \to 7$), increments hop count ($0 \to 1$), and forwards packet to MacBook.
3. MacBook receives packet showing `Hop Count: 1`.
4. MacBook transmits ACK routed back via iPhone B to iPhone A.
5. iPhone A confirms end-to-end delivery!

---

## 4. Failure Recovery & Store-and-Forward Verification

| Test Case | Scenario | Expected Behavior | Real Log Verification |
| :--- | :--- | :--- | :--- |
| **TEST 1: Normal P2P** | Direct iPhone ↔ MacBook in range | `CREATED` $\to$ `FORWARDED` $\to$ `DELIVERED` | ACK received within < 200ms |
| **TEST 2: Out of Range** | Send SOS when MacBook is closed/offline | Packet stored locally with status `QUEUED` | Local persistent queue holds message |
| **TEST 3: Reconnection** | Bring MacBook back online / open lid | Mesh link establishes; pending queue flushes | Packet sent, ACK received, status updates to `DELIVERED` |
| **TEST 4: Duplicate Drop** | Same packet injected twice | First accepted; second dropped by `DuplicateDetector` | `[ROUTING] Duplicate packet detected and dropped` |
| **TEST 5: TTL Expiration** | Packet crafted with `TTL = 1` | Node drops packet without forwarding | `[ROUTING] Packet expired (TTL = 1)` |
| **TEST 6: App Restart** | Kill D-MESH process on iPhone while message is `QUEUED` | On relaunch, message is restored from `MessageStore` | Record found in `dmesh_messages.json` |
