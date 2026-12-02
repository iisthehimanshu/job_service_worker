import 'package:data_repository/data_repository.dart';
import 'package:localization_engine/localization_engine.dart';

/// Everything the worker session needs, saved by the main isolate and read
/// back by the background one (they share no objects).
class WorkerConfiguration {
  const WorkerConfiguration({
    required this.dataConfig,
    required this.venueName,
    required this.mode,
    required this.notificationTitle,
    this.beacons,
  });

  /// Server and API key for Data_Repository in the background isolate.
  final DataConfig dataConfig;

  /// The venue whose `location-asked-<venueName>` is heard and which every
  /// tracking point names as its `buildingId`.
  final String venueName;

  final LocalizationMode mode;

  /// Title of the foreground-service notification.
  final String notificationTitle;

  /// The venue's beacons as the backend sent them, loaded in the main
  /// isolate: the background one must not open the main isolate's cache.
  /// Null when [mode] doesn't scan BLE.
  final List<Map<String, dynamic>>? beacons;

  Map<String, dynamic> toJson() => {
        'dataConfig': dataConfig.toJson(),
        'venueName': venueName,
        'mode': mode.name,
        'notificationTitle': notificationTitle,
        'beacons': beacons,
      };

  factory WorkerConfiguration.fromJson(Map<String, dynamic> json) {
    final beacons = json['beacons'];
    return WorkerConfiguration(
      dataConfig: DataConfig.fromJson(Map<String, dynamic>.from(json['dataConfig'] as Map)),
      venueName: json['venueName'] as String,
      mode: LocalizationMode.values.byName(json['mode'] as String),
      notificationTitle: json['notificationTitle'] as String? ?? 'Sharing your location',
      beacons: beacons is List ? [for (final b in beacons) Map<String, dynamic>.from(b as Map)] : null,
    );
  }
}
