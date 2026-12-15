# D-Mesh field test, 15 Nov 2026 (first session)

Setup: 3 iPhones running D-Mesh (NODE-CF2D, NODE-937B, NODE-C7A2) and a MacBook as rescue station (`dmesh-cli rescue`), indoors. Each message is classified by the path it actually took, using the relay phones' logs (a phone records FORWARDED when it passes on someone else's message), not by the trial label chosen in the app.

| Path the message actually took | Sent | Delivered | Delivery rate | Median round trip | p90 round trip |
|---|---|---|---|---|---|
| Direct to rescue station, link already up | 138 | 129 | 93% | 146 ms | 365 ms |
| Relayed by one other phone (2 hops), all queued first | 32 | 32 | 100% | 152 s | 225 s |
| No route when sent, held on the phone (store-and-forward) | 233 | 208 | 89% | 134 s | 309 s |
| All trial messages | 371 | 337 | 91% | 46 s | 241 s |

Relays seen: NODE-CF2D relayed 30 messages from NODE-C7A2 and 2 from NODE-937B. No message travelled 3 hops.

## What this shows
- When a phone has a live link to the rescue station, delivery is fast (median ~0.15 s) and reliable (93%).
- Real multi-hop relaying works: 32 messages reached the station through a second phone, and all 32 were delivered.
- The weak point is getting a route in the first place: 233 of 371 messages (63%) were sent while no route existed and had to wait about two minutes on average. Route discovery between phones is slow and links drop in and out (seen in the Mac log as connect/disconnect cycles).
- 34 messages were not confirmed delivered: 9 sent over a live direct link, 25 still waiting in queues when logs were exported.

## Caveats
- One session, one indoor location, distances not recorded. Labels in the app (1HOP/2HOP/3HOP) did not match the real paths, so they were ignored.
- The relayed messages all waited for a route first, so their round-trip time measures waiting, not relay speed.
- Battery figures are invalid (phones were charging).

## Next session
1. Start each run only after the sender's Home screen shows the expected route (e.g. "2 hops").
2. Record distances and walls; phones unplugged; screens on.
3. Repeat 2-hop with the route already up, then try 3 hops with two relays in a line.

---

# Second session, 15 Nov 2026, 14:45 onward (app with real hop recording)

After the first session the app was changed so the rescue station reports back how many relays each message used, and the Field Trial gained a "Route through a relay phone" switch. Phones: NODE-C7A2 (Aryan's iPhone 12) and NODE-CF2D (Mihir's iPhone 14); rescue station: MacBook running `dmesh-cli rescue`; indoors, all devices within direct range of each other.

| Path (measured, not labelled) | Messages | Delivered | Median round trip | p90 | Max |
|---|---|---|---|---|---|
| Direct, phone → rescue station | 60 | 60 (100%) | 68 ms | 310 ms | 365 ms |
| Phone → relay phone → rescue station (relay forced) | 36 | 36 (100%) | 127 ms | 342 ms | 450 ms |

All 96 messages were delivered. The relay adds about 60 ms at the median.

## How to describe this honestly
- The two-hop messages really were received and passed on by a second iPhone (seen in the relay phone's log and as Hop Count 1 at the rescue station).
- The direct link was suppressed in software ("forced relay") because all devices were within radio range indoors. This validates the relaying code on real hardware; it does not yet show performance at the edge of radio range.
- Battery figures are not usable (phones were charging).

## Still to do
- A run where the sender is physically out of the station's range (e.g. different floors or 100 m+ outdoors) with forced relay off.
- Three hops, which needs a third phone with the current build.

---

## Note added 18 Nov 2026
- Per Mihir: the three-phone session was run with phones on different floors of the building. Floor positions and distances were not logged.
- Checked all delivery logs (phone1-3, run1-5): every message reached the rescue station directly or through one relay (hop count 0 or 1). No message used two relays, so a three-hop delivery has not been recorded yet.
- Honest one-line summary: field-tested on three iPhones across different floors; 337 of 371 messages delivered (91%), relaying through a second phone confirmed (32 of 32 relayed messages arrived); a second run delivered 96 of 96, with a relay adding about 60 ms; no message needed more than one relay.
