# job_service_worker

The Porter worker's online mode. While the worker is online it:

- keeps Data_Repository's Porter socket connected as the signed-in worker,
  listening to **`location-asked-<venue>`** (e.g. `location-asked-DEPwd`) and
  **`service-alert-<userId>`**,
- does **not** scan while idle. When `location-asked-<venue>` carries
  `{"message": "Send location"}`, it starts BLE + GPS (localization_engine),
  takes one position (the first beacon fix; a GPS-only fix after 10 s; gives
  up after 30 s), posts it to **`update-locations-bulk`** as
  `{trackingRecords: [{id: <userId>, t, buildingId, pts: {nb, gp}}]}`, and
  stops scanning,
- on a job offer (`service-alert-<userId>`) shows a pop-up notification over
  whatever app is open: job type, venue, source and destination ids, with
  **Accept** and **Reject**. The buttons call Data_Repository's
  `porter.worker.acceptJob` / `rejectJob` without opening the app, and the
  notification then shows the result. Offers also reach the app through
  `JobServiceWorker.serviceAlerts`,
- after an accept, starts scanning again and sends every position on
  **`send-tracking`** (`id` = the
  worker's user id, so the requester sees `device-tracking-<workerId>`) until
  the job is completed (`JobServiceWorker.completeJob`), the requester
  cancels it (`job-canceled-<userId>`), or the worker goes offline. Going
  online again resumes tracking for an accepted job that isn't finished.
  Scanning stops when the job ends.

Without an accepted job nothing is streamed on `send-tracking`; the position
goes out only when the server asks.

All of this runs in an Android foreground service (type
`location|connectedDevice`) with an ongoing notification, so it continues with
the app in the background or swiped away. **Android only**: `goOnline` throws
`UnsupportedError` elsewhere.

## Quick start

Three steps; the whole worker app (sign-in, going online with the phone's
ready checks, job offers, the accepted job on the map, delivered) comes as
one widget.

**1. Depend on it** (`pubspec.yaml`):

```yaml
dependencies:
  job_service_worker:
    git:
      url: https://github.com/iisthehimanshu/job_service_worker.git
```

**2. Enable desugaring** in `android/app/build.gradle.kts`
(flutter_local_notifications needs it; a library can't turn it on for the app):

```kotlin
android { compileOptions { isCoreLibraryDesugaringEnabled = true } }
dependencies { coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4") }
```

**3. Show it** (`lib/main.dart`):

```dart
import 'package:flutter/material.dart';
import 'package:job_service_worker/job_service_worker.dart';

Future<void> main() async {
  await JobServiceWorker.init(const DataConfig(baseUrl: 'https://maps.iwayplus.in', apiKey: '<key>'));
  runApp(const MaterialApp(home: JobWorkerScreen(venueName: 'DEPwd')));
}
```

No manifest changes: the package's own manifest brings the permissions and
the notification action receiver, and localization_engine's brings the
foreground service.

### Options

`JobWorkerScreen`:

| Parameter | Default | |
|---|---|---|
| `venueName` | null | Fixed venue. Null: home asks for it |
| `defaultVenueName` | null | Prefill for that field (then the worker's last venue) |
| `mode` | null | Fixed `LocalizationMode`. Null: home offers all three |
| `appId` | `'cms'` | Sent with the built-in sign-in |
| `title` | `'Worker'` | Name in the home header |
| `signedOutBuilder` | null | Your own sign-in screen. Null: `WorkerSignInView` |
| `onSignedOut` | null | Called after Sign out from the menu |
| `showPreview` | debug builds | "Preview job screens" in the menu, with a made-up job |

It uses its own theme (`workerTheme()`), whatever the app's is.

An app that already sets up `DataRepository` itself must pass
`auth: await JobServiceWorker.authStore()`; `init` then leaves it alone.

### Building your own screens

The pieces `JobWorkerScreen` is made of are exported too:

- Screens: `JobOfferView`, `ActiveJobView`, `JobDeliveredView`,
  `WorkerSignInView`, `JobScreensPreview`.
- Parts: `ActiveJobMap` (map, pins, floor column, recenter),
  `WorkerStatusCard`, `ReadyChecksList`, `PlaceLine`, `SlideToConfirm`,
  `WorkerButton`, `PlaceBadge`, `MapChip`, `WorkerColors`, `workerTheme()`.
- Data: `WorkerReadiness` (`check` / `fix`), `JobPlace` (`resolve`, `all`),
  and the `JobServiceWorker` API below.

## Using the API directly

```dart
// Hive, and DataRepository with the token store the service shares.
await JobServiceWorker.init(config);
await DataRepository.instance.auth.signIn(username: u, password: p);

final granted = await JobServiceWorker.goOnline(venueName: 'DEPwd');
// granted.backgroundLocation / granted.notifications are optional extras;
// location and Bluetooth are required and throw AdapterException if refused.

final online = await JobServiceWorker.isOnline; // e.g. after the app is reopened
JobServiceWorker.serviceAlerts.listen((job) => print(job['_id']));

// The job accepted from the notification, if any; show a "Delivered" button.
final job = await JobServiceWorker.activeJob;
JobServiceWorker.activeJobChanges.listen((job) => /* update the UI */ null);
final result = await JobServiceWorker.completeJob(); // porter.worker.completeJob over REST

await JobServiceWorker.goOffline();
```

`goOnline` asks, from the foreground: location, Bluetooth (scan/connect), GPS and
Bluetooth switched on, then background location ("Allow all the time", a
settings page on Android 11+) and notifications (Android 13+).

`LocalizationMode.onlyGps` / `onlyBle` / `bothGPSandBLE` choose the sensors.
For BLE the venue's beacons are loaded in the app (cache-first) and handed to
the service, which can't open the app's Hive cache.

## Tokens

The backend deletes a refresh token when it is used, so the app and the
service can't each keep a copy. `SharedAuthStore` keeps one pair in
SharedPreferences and tells the other isolate about every refresh. Pass
`JobServiceWorker.authStore()` to `DataRepository.init` in the app.

## Host setup

Covered by the Quick start. For reference, what the package's manifest
merges into the app: `INTERNET`, fine / coarse / background location,
Bluetooth scan and connect (and the legacy pre-Android-12 ones),
`FOREGROUND_SERVICE` with its location and connectedDevice types,
`POST_NOTIFICATIONS`, `WAKE_LOCK`, and flutter_local_notifications'
`ActionBroadcastReceiver` for Accept / Reject. Don't strip any of them with
`tools:node="remove"`.

If the app's Android Gradle Plugin can't find SDK 37, pin
`permission_handler: ^12.0.1` (13.x pulls permission_handler_android 14,
which compiles against it).

## Known limits

- Started from a debugger (an IDE debug run), the service's isolate can be
  held paused, so the service exists but does nothing. `goOnline` waits for
  the service to confirm its session and throws after 15 s if it doesn't,
  rather than reporting success. Close the app and go online again, or run without the
  debugger. Logs are tagged `[JobServiceWorker]`.
- Only one flutter_background_service configuration per app: don't run
  localization_engine's `LocalizationBackgroundService` alongside.
- The POST goes to `/secured/update-locations-bulk` (Data_Repository's
  `porter.worker.uploadLocations`, `api_key` auth).
  `/admin/update-locations-bulk` returns 404 on dev even with a super_admin
  token.
- On dev (origin/dev 890c8cbf) that handler fails every record with
  `parseCoord is not defined` (HTTP 500): `controllers/LocationController.js`
  calls `parseCoord` without defining or importing it, and passes Express's
  `res` to `updatePositions` as the H3 resolution. The worker logs
  `update-locations-bulk failed` until the backend is fixed.
- Job offers reach `serviceAlerts` only while the app's isolate is alive; the
  pop-up notification shows either way. A failed POST is not retried.
- The pop-up stays on screen for a few seconds (Android decides), then the
  offer stays in the notification shade with its buttons. An offer for a job
  someone else took stays there too; Accept then shows the server's
  "no longer available".
- `completeJob` runs in the app over REST (it works offline). The accepted
  job is kept in SharedPreferences, so a job accepted while the app was
  closed shows up when it opens.
- flutter_local_notifications is pinned to `^21.0.0`: 23 needs
  `compileSdk 37`, which AGP can't resolve from the SDK's `android-37.0`.
- localization_engine is taken from its `bridge` branch, which has the
  background-isolate support `main` lacks.
