# Findings from the stock app (static decompile)

Source: `com.bajajconnect.rideapp` v1.11.57 (versionCode 264), pulled from a phone.
React Native (Hermes bytecode v96) UI, with the BLE layer in native Java,
decompiled with JADX (jadx-headless-mcp 0.7.1 JAR) (182 `com.bajajconnect.*` classes).

Key classes: `ble.BleService`, `ble.Controls`, `variables.GlobalVar`,
`ble.protocol.NewGeneralPacketV2`, `ble.protocol.NewAlertsPacketV2`,
`ble.protocol.NewMissedCallPacketV2`, `ble.CallFrame`, `utils.TbtNavFrame`,
`ble.FavContactsFrame`, `ble.RecentCallsFrame`, `features.VehicleFeature`.

## Headline: the bike does not send telemetry over BLE

The BLE link exists so the **phone can drive the instrument cluster** (navigation,
calls, music, notifications), plus a channel carrying **cluster button presses**
back to the phone. The stock app never receives speed, RPM, odometer, fuel or
battery voltage from the bike. "Odometer" in the app is only a
manually entered field for service records. The only vehicle-health value in
the code is `VehicleFaults { NONE, BATTERY_HEALTH_CRITICAL }`.

So the telemetry dashboard planned in `bike_protocol.dart` can't be fed from
this BLE service. The realistic scope for the companion app is cluster
features: turn-by-turn, caller ID, music, alerts, and handling the cluster's buttons.

## Characteristic map (base `XX10676e-6972-6565-6e69-676e4543544f`)

| XX | Name in app | Direction |
|---|---|---|
| 00 | MAIN_SERVICE | service |
| 01 | TBT_INFO | phone → cluster (nav turn-by-turn) |
| 02 | GENERAL (also TBT_DATA) | phone → cluster, 89-byte status packet |
| 03 | MISSED_CALL | phone → cluster |
| 04 | ALERTS_INFO | phone → cluster |
| 05 | PLAYLIST_INFO | phone → cluster (not present on this bike) |
| 06 | MEDIA_INFO | phone → cluster |
| 09 | FAV_CONTACTS | phone → cluster (not present on this bike) |
| 0A | CONTROL | cluster → phone: **READ + notifications on this one** |
| 0B | RECENT_CALLS | phone → cluster (not present on this bike) |

The `00000000-0000-...` "notify" characteristic from the nRF capture is not used
by the stock app at all.

## Connection sequence (from `BleService`)

1. Bond (`createBond()`).
2. `discoverServices()`, then (API < 35) `requestConnectionPriority(HIGH)`.
3. **`requestMtu(256)`** — every packet is gated on `GlobalVar.isMTUIncreased`.
4. ~2.5 s later: enable notifications on **CONTROL (0A)** — write
   `ENABLE_NOTIFICATION_VALUE` to its 0x2902 CCCD — then read CONTROL.
5. On MTU change: push the GENERAL status packet, then fav/recent contacts and media.

## Why the blind writes jammed (Sessions 2–5)

Every channel expects a full, fixed-length frame, e.g. GENERAL is 89 bytes ending
in a checksum. Our 1-byte writes were malformed, and without MTU 256 a full frame
can't even be sent in one write. The firmware queue filling on garbage is
consistent with that.

## CONTROL (0A) frame — cluster → phone (`Controls.processData`, len ≥ 20)

Each field is a counter or toggle; the phone acts when a value **changes**, then
echoes it back in the GENERAL packet's ack bytes.

| Byte | Meaning |
|---|---|
| 0 bits 7-6 | dial source (0 = no dial) |
| 0 nibble (`bitExtracted(b0,4,1)`) | requested volume |
| 1 | call accept |
| 2 | call reject |
| 3 | call reject with SMS |
| 4 bit 6 / bits 8-7 | page playlist / new playlist request |
| 5 | take me home |
| 6 / 7 | resume / pause song |
| 8 / 9 | skip next / skip prev |
| 10 | stop song |
| 11 | missed-call list request |
| 12 | alert request |
| 13 | launch media player |
| 14 / 15 | playlist song select / selected song |
| 16 | dial index (clamped 0-4) |
| 17 | dial transaction id |

## GENERAL packet v2 — phone → cluster on 02 (89 bytes, `NewGeneralPacketV2.build`)

Used when `VehicleFeature.BLE_GENERAL_PACKET_V2` is enabled for the model code.
Older models use a legacy layout (not yet extracted).

| Byte(s) | Content |
|---|---|
| 0 | `0xC0 \| (headset<<4) \| (volume & 0x0F)` |
| 1 | `(DND<<7) \| ((phoneBattery clamp 0-3)<<4) \| (callState & 0x0F)` |
| 2 | `(signal 0-7) \| (birthdayDay<<3)` |
| 3 | birthdayMonth & 0x0F |
| 4-12 | acks: callAccept, callReject, rejectSms, resume, pause, next, prev, stop, launchMedia |
| 13 | missed call count |
| 14 | missed-call-get ack |
| 15 | SMS count |
| 16 | alerts-get ack |
| 17 | playlist song select ack |
| 18 | caller name present (0/1) |
| 19 | caller name length |
| 20-51 | caller name/number, UTF-8, zero-padded (32) |
| 52-53 | call progress counter, little-endian |
| 54 | heartbeat counter (increments every build) |
| 55 | phone model length |
| 56-87 | phone model string (`Build.MODEL`) |
| 88 | checksum = sum of bytes 0-87 & 0xFF |

## Still to extract

- Legacy GENERAL layout and which model codes use v2 (`features.VehicleFeature`,
  `SkuFeatureRegistry`) — the NS400Z's model code decides this.
- TBT nav frame (`utils.TbtNavFrame`), media frame, alerts/missed-call v2 packets.
