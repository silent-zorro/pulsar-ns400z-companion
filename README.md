# Pulsar NS400Z Companion

An unofficial Flutter companion app for the Bajaj Pulsar NS400Z. It talks to the
instrument cluster over Bluetooth LE. Android is the supported platform.

## Screenshots

| Ride | Bike | Service | History |
|---|---|---|---|
| <img src="docs/screenshots/ride.png" width="200" alt="Speed, directions and trip"> | <img src="docs/screenshots/bike.png" width="200" alt="What the cluster shows"> | <img src="docs/screenshots/service.png" width="200" alt="Service reminders"> | <img src="docs/screenshots/history.png" width="200" alt="Ride history"> |

All data shown is made up.

## Features

- Calls, music, alerts and phone status on the cluster
- Google Maps directions on the cluster (experimental)
- GPS speed, trip, ride history, lean angle and launch timer
- Crash detection with a countdown and an SOS text message
- Fuel log and service reminders
- Optional backup to your own Google Drive

The bike sends no speed, RPM or fuel data over Bluetooth, so ride figures come
from the phone's GPS and sensors.

## Build

```
flutter pub get
flutter test
flutter run
```

Google Drive backup needs your own Google Cloud project: turn on the Drive API
and create an Android OAuth client for your application ID and signing key.
Change the `com.example` application ID before you distribute the app.

## Protocol notes

- `STOCK_APP_FINDINGS.md`: how the cluster's Bluetooth protocol works
- `BLE_CAPTURE_NOTES.md`: early capture sessions, kept as history
- `REVERSE_ENGINEERING.md`: how to capture the traffic yourself

Not affiliated with Bajaj Auto. Crash detection is experimental: do not rely on
it in an emergency.
