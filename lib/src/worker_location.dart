/// One position of the worker, as the service computed it.
class WorkerLocation {
  const WorkerLocation({
    required this.latitude,
    required this.longitude,
    required this.floor,
    required this.buildingId,
    required this.time,
  });

  final double latitude;
  final double longitude;

  /// The beacon's floor; 0 for a GPS fix.
  final int floor;

  /// The beacon's building. Null for a GPS fix, which has no building.
  final String? buildingId;

  final DateTime time;

  /// From a beacon fix, as opposed to GPS.
  bool get indoor => buildingId != null;

  /// The latest engine location (`{beaconLocation, gpsLocation}`), beacon
  /// first; null when it has neither fix.
  static WorkerLocation? fromEngine(Map<String, dynamic> location) {
    final beacon = location['beaconLocation'] as Map?;
    final gps = location['gpsLocation'] as Map?;
    final fix = beacon ?? gps;
    final lat = fix?['latitude'];
    final lon = fix?['longitude'];
    if (lat is! num || lon is! num) return null;
    return WorkerLocation(
      latitude: lat.toDouble(),
      longitude: lon.toDouble(),
      floor: beacon == null ? 0 : (beacon['floor'] as int? ?? 0),
      buildingId: beacon?['bid'] as String?,
      time: DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'latitude': latitude,
        'longitude': longitude,
        'floor': floor,
        'buildingId': buildingId,
        't': time.millisecondsSinceEpoch,
      };

  factory WorkerLocation.fromJson(Map<String, dynamic> json) => WorkerLocation(
        latitude: (json['latitude'] as num).toDouble(),
        longitude: (json['longitude'] as num).toDouble(),
        floor: (json['floor'] as num?)?.toInt() ?? 0,
        buildingId: json['buildingId'] as String?,
        time: DateTime.fromMillisecondsSinceEpoch((json['t'] as num?)?.toInt() ?? 0),
      );

  @override
  String toString() => 'WorkerLocation($latitude, $longitude, floor $floor, ${buildingId ?? 'GPS'})';
}
