# NS400Z BLE capture notes

Captured via nRF Connect for Mobile.

## Device

- Advertised name: `PULSARxxxx` (digits differ per bike)
- Bonded: yes
- BLE chip: Texas Instruments (PnP ID company `0x000D`, product id 0, product version 272)

## Custom service

- Service UUID: `0010676e-6972-6565-6e69-676e4543544f`
- The 128-bit UUID base decodes (bytes 3-16 as ASCII, reversed) to `OTCEngineering`
  — this is the vendor's BLE SDK UUID base, not random. Characteristics in this
  family share the base and vary only in the first UUID byte.

| UUID (short form `XX10676e-...`) | Properties | Notes |
|---|---|---|
| `00` (service) | — | Custom service root |
| `01` | WRITE | Unknown command channel |
| `02` | WRITE | Unknown command channel |
| `03` | WRITE | Unknown command channel |
| `04` | WRITE | Unknown command channel |
| `06` | WRITE | Unknown command channel |
| `0A` | READ | Unknown static/pollable value |
| `00000000-0000-0000-0000-000000000000` | NOTIFY | Likely telemetry stream — only NOTIFY characteristic in the service. (Corrected: earlier note had a wrong trailing byte; confirmed all-zero from `gatt.setCharacteristicNotification(00000000-0000-0000-0000-000000000000, true)` in the raw log.) |

Each WRITE characteristic has a `Characteristic User Description` (0x2901)
descriptor — nRF Connect may be able to read these to reveal a human-readable
label; worth checking (tap the descriptor row) since it could name each
command channel directly.

## Standard services (not useful for telemetry, informational only)

- `0x1800` Generic Access, `0x1801` Generic Attribute, `0x180A` Device
  Information — all standard BLE housekeeping services with placeholder
  string values (Model/Serial/Firmware/Hardware/Software all literally read
  back their own field name, e.g. Model Number String value = "Model Number"
  — device hasn't been provisioned with real strings, or nRF Connect
  couldn't parse them).

## Session 2 (later): write tests

Subscribed to NOTIFY (`00000000-0000-0000-0000-000000000000`), then tried
single-byte writes to the WRITE characteristics:

- Wrote `0x1A` to characteristic `01`
- Wrote `0x2A` to characteristic `02`
- Wrote `0x3B` to characteristic `03`
- Wrote `0x4A` to characteristic `04`

No corresponding value arrived on the NOTIFY characteristic after any of
these writes in the captured log. Byte pattern (0x1A, 0x2A, 0x3B, 0x4A) does
not look like a deliberately chosen command sequence — worth re-testing with
`0x01`, `0x02`, etc. deliberately typed, one at a time, confirming NOTIFY is
still subscribed after each.

Also observed: the `0A` characteristic was **not actually read** this
session — the log shows reads of `00002a01-0000-1000-8000-00805f9b34fb`
instead, which is the *standard* Generic Access "Appearance" characteristic
(value `0x0000`, i.e. unset), not the custom `0a10676e-6972-6565-6e69-676e4543544f`
one. Easy mix-up since both start with characters that look similar in a
scrolled list — the custom `0A` characteristic lives under "Unknown Service"
(`0010676e-...`), not under "Generic Access" (`0x1800`).

Connection stability: several `GATT_ERROR` (133), `GATT_CONN_TERMINATE_LOCAL_HOST`
(22), and `GATT_CONN_TIMEOUT` (147) disconnects occurred across the session,
roughly every 30-90s. `GATT_WRITE_NOT_PERMIT` (3) on `0x2A01` is expected/
benign (that characteristic is READ-only per spec). The repeated drops are
more concerning — could indicate the device expects some
authentication/bonding handshake beyond simple BLE bonding before it keeps
the link open under load, or could just be signal/interference. Worth noting
if this repeats consistently.

## Session 3 (automated via in-app Diagnostics screen)

- All `0x2901` User Description descriptors resolved cleanly this time —
  they're generic vendor SDK placeholders: "Characteristic 1" through
  "Characteristic 6", and "Characteristic A" for the NOTIFY one. No hidden
  command names; this line of investigation is closed.
- `0A` (`0a10676e-...`) READ returned 26 bytes, all zero. Unpopulated until
  something else (correct command, or just streaming state) sets it.
- NOTIFY produced nothing during 3s of passive listening.
- Wrote `0x00`-`0x04` (Write Request) to characteristic `01` — all
  "succeeded" (acked) but triggered no NOTIFY response.
- Write `0x05` then failed with `GATT_PREPARE_QUEUE_FULL` (ATT error 9),
  and every write after that failed the same way, including on a different
  characteristic (`02`) — the acknowledged-write queue backed up and never
  recovered. Root-caused to using "Write Request" (acked) too fast for this
  stack; diagnostics tool now uses "Write Command" (unacknowledged,
  `withoutResponse: true`) with an 800ms pace instead, and skips to the
  next characteristic after 3 failures instead of aborting the whole sweep.

## Session 4 (later): write-type correction

The "switch to unacknowledged Write Command" fix from Session 3 was wrong —
every write failed instantly with `WRITE_NO_RESPONSE property is not
supported by this BLE characteristic`. The custom characteristics only
declare plain `WRITE` (needs a response), matching the original nRF Connect
capture. Reverted to `withoutResponse: false`. The real fix for the
`GATT_PREPARE_QUEUE_FULL` seen in Session 2 is a forced disconnect/reconnect
to reset the stuck ATT queue when that specific error is hit, then retry the
same byte once — added to the diagnostics tool. Descriptor labels and the
all-zero `0A` read were identical to Session 3 (consistent, expected).

## Session 5 (later): confirmed the queue-full wall is bike-side, not phone-side

Reproduced identically to Session 2: writes `0x00`-`0x04` to characteristic
`01` succeed, `0x05` fails with `GATT_PREPARE_QUEUE_FULL` (ATT error 9).
This time the diagnostics tool forced a full disconnect/reconnect on that
error and retried — **the retry failed immediately too**, and every write
after that failed immediately as well, including the very first write to
each subsequent characteristic (02, 03, 04, 06) on a fresh GATT connection.

This rules out "Android's write queue backed up" as the cause (a clean
reconnect would have reset that). The failure state survives reconnects, so
it must be held on the bike's side — most likely a small (~5-slot) internal
command buffer in the BLE module's firmware that fills up with our
unrecognized bytes and never drains them, then rejects everything further
until reset (most likely by power-cycling the bike's ignition).

**Conclusion: blind single-byte guessing is a dead end**, not just
under-tried. Each further guess effectively costs one ignition power-cycle
to clear the bike-side queue, buying only ~5 more guesses before hitting the
wall again — brute-forcing even a 256-value single-byte space this way is
impractical (would need ~50 power cycles per characteristic). The HCI snoop
log of the stock Bajaj app is no longer just the "better" next step, it's
the only realistic one left for finding the correct command bytes.

## Open questions / next steps

1. What command byte(s) do `01`/`02`/`03`/`04`/`06` expect? First write
   tests (see Session 2) produced no visible NOTIFY response — either wrong
   payload, wrong characteristic, or a required handshake across multiple
   characteristics.
2. What does a raw READ of the *custom* `0A` (`0a10676e-...`) return? Not
   yet actually captured — see mix-up note above.
3. Read the `0x2901` "Characteristic User Description" descriptor under
   each characteristic (01, 02, 03, 04, 06, 0A, and the NOTIFY one) — not
   yet done. If populated, this could name each channel directly with no
   guessing needed.
4. Once notify data is flowing, correlate raw bytes against real bike state
   (rev engine, check battery, etc.) to work out the byte layout.
5. Given blind writes haven't produced results, **HCI snoop log of the
   stock Bajaj app is now the higher-priority next step** — see
   REVERSE_ENGINEERING.md Approach B. It gives the exact WRITE payloads and
   their order/timing instead of guessing.
