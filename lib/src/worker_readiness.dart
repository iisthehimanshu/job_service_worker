import 'package:localization_engine/localization_engine.dart';

/// Something the worker's phone needs for jobs.
enum ReadinessCheck { bluetooth, location, alerts }

/// Whether the phone is set up to work: the radios and permissions the
/// service relies on. Read it with [check], and let the worker fix a failing
/// item with [fix]. Call both from the app's foreground: [fix] shows system
/// dialogs or opens Settings.
class WorkerReadiness {
  const WorkerReadiness({
    required this.bluetooth,
    required this.locationOn,
    required this.locationGranted,
    required this.locationAlways,
    required this.alerts,
  });

  /// Bluetooth is switched on. Null when the localization mode doesn't use it.
  final bool? bluetooth;

  /// The phone's location switch is on.
  final bool locationOn;

  /// Location permission, at least while the app is in use.
  final bool locationGranted;

  /// "Allow all the time", which keeps locating with the app in the
  /// background.
  final bool locationAlways;

  /// Notifications are allowed, so job offers pop up.
  final bool alerts;

  bool get location => locationOn && locationGranted && locationAlways;

  bool get ready => (bluetooth ?? true) && location && alerts;

  bool ok(ReadinessCheck c) => switch (c) {
        ReadinessCheck.bluetooth => bluetooth ?? true,
        ReadinessCheck.location => location,
        ReadinessCheck.alerts => alerts,
      };

  /// A short state for [c], e.g. "On" or "Only while using the app".
  String describe(ReadinessCheck c) => switch (c) {
        ReadinessCheck.bluetooth => bluetooth == null ? 'Not needed' : (bluetooth! ? 'On' : 'Off'),
        ReadinessCheck.location => !locationOn
            ? 'Off'
            : !locationGranted
                ? 'Not allowed'
                : locationAlways
                    ? 'Allowed all the time'
                    : 'Only while using the app',
        ReadinessCheck.alerts => alerts ? 'On' : 'Off',
      };

  static Future<WorkerReadiness> check(LocalizationMode mode) async {
    final usesBluetooth = mode != LocalizationMode.onlyGps;
    final results = await Future.wait([
      usesBluetooth ? _safe(AdapterManager.isBluetoothEnabled) : Future.value(true),
      _safe(AdapterManager.isGpsEnabled),
      _safe(AdapterManager.isLocationPermissionGranted),
      _safe(AdapterManager.isLocationAlwaysGranted),
      _safe(() => Permission.notification.isGranted),
    ]);
    return WorkerReadiness(
      bluetooth: usesBluetooth ? results[0] : null,
      locationOn: results[1],
      locationGranted: results[2],
      locationAlways: results[3],
      alerts: results[4],
    );
  }

  /// Asks the worker to fix [c]: switches a radio on through the system
  /// dialog, asks for a permission, or opens Settings when Android no longer
  /// shows the dialog.
  static Future<void> fix(ReadinessCheck c) async {
    switch (c) {
      case ReadinessCheck.bluetooth:
        await _safe(AdapterManager.promptEnableBluetooth);
      case ReadinessCheck.location:
        if (!await _safe(AdapterManager.isGpsEnabled)) {
          await _safe(AdapterManager.promptEnableGps);
        } else if (!await _safe(AdapterManager.isLocationPermissionGranted)) {
          final status = await AdapterManager.requestLocationPermission();
          if (status.isPermanentlyDenied) await AdapterManager.openAppSettings();
        } else {
          // Android 11+ grants this only on the app's settings page.
          await Permission.locationAlways.request();
        }
      case ReadinessCheck.alerts:
        final status = await Permission.notification.request();
        if (status.isPermanentlyDenied) await AdapterManager.openAppSettings();
    }
  }

  static Future<bool> _safe(Future<bool> Function() read) async {
    try {
      return await read();
    } catch (_) {
      return false;
    }
  }
}
