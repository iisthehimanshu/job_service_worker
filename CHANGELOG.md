## Unreleased

* Scanning only on demand: one fix per "Send location", continuous only for an accepted job.

* Online/offline instead of start/stop: `goOnline`, `goOffline`, `isOnline`.
* Positions are posted to `update-locations-bulk` only on `location-asked-<venue>` `{"message": "Send location"}`; no more `send-tracking` stream.
* `serviceAlerts`: job offers from `service-alert-<userId>`.
* Job offers pop up as a notification with Accept / Reject (`acceptJob` / `rejectJob`); an accepted job streams `send-tracking` until completed, canceled or offline.
* `activeJob`, `activeJobChanges`, `completeJob` (Data_Repository `completeJob`); the example shows a Delivered button.

## 0.0.1

* Worker service: Porter socket (`location-asked-<venue>`, `send-tracking`) + localization_engine, in an Android foreground service with notification. Android only.
