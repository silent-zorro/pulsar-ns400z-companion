# Reverse-engineering the NS400Z BLE protocol

The app currently uses placeholder UUIDs and a guessed byte layout in
`lib/core/ble/bike_protocol.dart`. Nothing will actually work against the real
bike until you replace those with real values. Two complementary approaches —
do both if you can, they cross-check each other.

## Approach A: nRF Connect (fastest, no PC needed)

1. Install "nRF Connect for Mobile" (Nordic Semiconductor) from the Play Store.
2. Turn the bike's ignition to ON (BLE module is usually only powered then).
3. Open nRF Connect, scan, find the bike's advertised name (note it — this
   goes into `BikeProtocol.targetDeviceNamePrefix`).
4. Connect. nRF Connect lists all GATT services and characteristics with
   their UUIDs — note every one, especially any with NOTIFY or READ
   properties (these are your telemetry sources; WRITE-only ones are likely
   commands, e.g. "request odometer").
5. Enable notifications (the down-arrow icon) on each NOTIFY characteristic,
   then physically interact with the bike (rev the engine, check the stock
   Bajaj app's battery reading) and watch which characteristic's bytes
   change in response. Screenshot/log the raw hex for each event.
6. If a characteristic looks like a command channel, try writing values the
   stock app is known to send (see Approach B to capture those exact bytes)
   and watch what comes back on the NOTIFY characteristics.

## Approach B: Android Bluetooth HCI snoop log (captures the real app's traffic)

This captures every BLE packet exchanged between the official Bajaj app and
the bike, so you get the exact bytes the app sends/receives — the ground
truth for decoding.

1. On the Android phone: Settings → About phone → tap "Build number" 7 times
   to enable Developer Options.
2. Settings → System → Developer options → enable **Bluetooth HCI snoop
   log**.
3. Fully close and reopen the phone's Bluetooth (or reboot) so logging
   starts clean.
4. Open the stock Bajaj app, connect to the bike, and deliberately trigger
   each data point one at a time with a short pause between each so they're
   easy to tell apart in the log:
   - view battery voltage
   - view odometer / trip
   - view mileage
   - trigger a maintenance/service reminder screen
   - rev the engine or ride briefly (for RPM/speed)
5. Disconnect, then pull the log. Either:
   - `adb bugreport bugreport.zip` and extract
     `FS/data/misc/bluetooth/logs/btsnoop_hci.log`, or
   - on newer Android, `adb pull /sdcard/Android/data/btsnoop_hci.log` (path
     varies by OEM — search Developer Options for "export" if unsure).
6. Open the `.log` file in **Wireshark** (it understands btsnoop natively).
   Filter with `btatt` to show only ATT/GATT traffic.
7. Look for `Write Request` / `Handle Value Notification` packets. Wireshark
   resolves the GATT handle to a UUID if you also capture a "Discover All
   Characteristics" exchange (happens automatically on connect) — check the
   "Read by Type Response" packets near the start of the capture for the
   handle → UUID mapping.
8. For each notification you triggered in step 4, note:
   - which UUID it came from
   - the raw bytes, and how they correlate with what the app displayed
     (e.g. if the app showed "12.6 V" and the bytes are `76 04`, that's
     `0x0476 = 1142`, so the scale is likely `value / 100.0` → try that
     against a second reading to confirm)

## Wiring the results back into the app

Once you have real UUIDs and a decoded byte layout:

1. Update `BikeProtocol.telemetryServiceUuid` and
   `telemetryCharacteristicUuid` in `lib/core/ble/bike_protocol.dart`.
2. Rewrite `BikeProtocol.parseTelemetry` to match the real offsets/scales
   you found. If different data points live on different characteristics
   (common — e.g. one for engine data, one for trip/odometer), extend
   `BleManager.connect` in `lib/core/ble/ble_manager.dart` to subscribe to
   each and merge into `BikeTelemetry` via `copyWith`.
3. Turn off Demo mode in the app and test against the real bike.

Keep raw capture notes (hex dumps + what they corresponded to) in this repo
as you go — they're the only record of how the protocol was decoded if you
need to revisit it later (e.g. after a firmware update changes the layout).
