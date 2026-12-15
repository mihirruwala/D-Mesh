# D-Mesh field test: what to do on the day

## Before you go (once, at the Mac)
1. Open `DMesh.xcodeproj` in Xcode.
2. Target **DMesh-iOS → Signing & Capabilities**: set Team to your own Apple ID and change the bundle ID to something like `com.mihirruwala.dmesh`.
3. Plug in each iPhone, pick it as the run destination, press Run. On the phone: Settings → General → VPN & Device Management → trust your developer profile. Allow Local Network when the app asks.
4. Give each phone a role: A = sender, B and C = relays. Note each phone's node ID (shown in the app).

## Every phone and the Mac
- Mobile data OFF, not connected to any Wi-Fi network, but Wi-Fi ON and Bluetooth ON.
- Battery above 80%, screen auto-lock set to Never on the sender (so it doesn't sleep mid-run).
- Mac: `swift run dmesh-cli rescue` and leave it running.

## The runs (same place, same day)
| Run | Setup | On phone A |
|---|---|---|
| NORELAY | A far from the Mac, no relay phones on | Diagnostics → Field trial → "No relay" → Run 30 |
| 1HOP | A within a few metres of the Mac | "1 hop" → Run 30 |
| 2HOP | A out of the Mac's range, B halfway between | "2 hop" → Run 30 |
| 3HOP | A → B → C → Mac in a line, each only reaching the next | "3 hop" → Run 30 |

How to find "out of range": walk A away from the Mac with the relays switched off until A shows no peers, then step back a little. Write down the distances and whether there are walls in between.

Each run takes about 2 minutes (30 messages, one every 4 s). Wait about 30 s after it finishes before starting the next.

## After
1. On phone A: Files → On My iPhone → D-MESH → AirDrop `dmesh_trials.csv` and `dmesh_delivery_log.json` to the Mac, into one folder.
2. Run `python3 field-test/analyze_trials.py <that folder>`.
3. You get delivery rate, median and p90 round-trip time, mean hops and battery drain per run, saved as `dmesh_results.csv`.
4. Note anything that failed and why. Failures belong in the write-up.
