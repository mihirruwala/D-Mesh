# D-Mesh

Text messages and SOS alerts that hop from iPhone to iPhone until they reach a rescue station, with no cell signal, no Wi-Fi router and no internet. Phones talk to each other directly over Apple's peer-to-peer Wi-Fi and Bluetooth (MultipeerConnectivity), and a Mac running `dmesh-cli rescue` plays the rescue station.

If a phone can't reach the station, it hands the message to a neighbour that can. If nobody can, the message waits on the phone and goes out as soon as a route appears.

## What happened on real phones

I tested it on 15 November 2026 with iPhones and a MacBook as the station, indoors, all radios on and no network. Every message was classified by the path it really took, read from the relay phones' logs, not by the label picked in the app.

**Three phones, on different floors of one building.** 337 of 371 messages arrived (91%).

| Path | Sent | Delivered | Median round trip |
|---|---|---|---|
| Straight to the station, link already up | 138 | 129 (93%) | 146 ms |
| Through a second phone (2 hops) | 32 | 32 (100%) | 152 s, mostly waiting for a route |
| No route when sent, held and sent later | 233 | 208 (89%) | 134 s |

The weak spot showed up clearly: 63% of messages were sent while no route existed, and finding one between phones took about two minutes. The 34 missing messages were 9 lost on a live direct link and 25 still queued when the logs were pulled.

**Two phones, after adding real hop recording to the app.** All 96 messages arrived. Direct ones took 68 ms at the median, and relayed ones took 127 ms, so a relay hop costs about 60 ms. Since every device was in range of every other one, the direct link was switched off in software to force the relay. That proves the relaying code works on real hardware. It doesn't show how it behaves at the edge of radio range.

Still unproven:

- **Three hops.** No logged message used more than one relay.
- **A sender that is really out of the station's range,** with forced relay off.
- **Battery drain.** The phones were charging, so those numbers are useless.

The full write-up is in [`field-test/RESULTS.md`](field-test/RESULTS.md), and [`field-test/PROTOCOL.md`](field-test/PROTOCOL.md) is the checklist used on the day. The raw logs aren't in this repo because they contain the phones' GPS fixes. [`field-test/analyze_trials.py`](field-test/analyze_trials.py) turns a phone's exported logs into the table above.

## How it works

Each message is a small JSON packet with a TTL of 8 hops, a priority (critical, urgent, routine) and an optional location fix. Nodes keep a graph of who can hear whom and route by breadth-first search over it. A duplicate cache stops loops, and an HMAC-SHA256 tag lets the station spot a packet that was changed on the way. Queued messages are saved to disk, so they survive the app being killed, and critical ones go first when a route comes back. The station confirms each delivery with an ACK that travels back through the mesh.

[`docs/DESIGN.md`](docs/DESIGN.md) has the layers, packet format and routing state machine, and [`docs/SECURITY_MODEL.md`](docs/SECURITY_MODEL.md) has the threat model.

## Running it

You need Xcode 15 or newer (Swift 5.9) and macOS 13+.

```bash
swift test                     # 44 tests, all passing, on mock transports
swift run dmesh-cli rescue     # the Mac becomes the rescue station
```

For the iPhone app, open `DMesh.xcodeproj`, choose the `DMesh-iOS` target, set your own team under Signing & Capabilities and run it on a phone. Allow Local Network access when asked. A free Apple developer account works, but its builds expire after 7 days.

| Folder | What's in it |
|---|---|
| `Sources/DMeshCore` | Packet, node and message models |
| `Sources/DMeshTransport` | The MultipeerConnectivity layer |
| `Sources/DMeshMesh` | Routing, forwarding, duplicate detection, store-and-forward |
| `Sources/DMeshPersistence` | Message store and delivery log |
| `Sources/DMeshSecurity` | HMAC signing and checks |
| `Sources/DMeshUI`, `Apps/iOS` | The SwiftUI app |
| `Sources/DMeshCLI` | The Mac rescue station |

## Known limits

iOS suspends background apps after about 30 seconds, so a phone has to keep D-Mesh open to relay. One `MCSession` holds at most 8 peers, and peer-to-peer Wi-Fi reaches only a few tens of metres indoors, which is why hops matter at all.

## Thanks

Thanks to Aryan, whose iPhone 12 was one of the test phones in the field sessions.

Built by [Mihir Ruwala](https://mihirruwala.cv).
