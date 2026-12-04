import 'package:data_repository/data_repository.dart';
import 'package:unified_map_view/unified_map_view.dart';

/// A job's pick-up or drop-off point, looked up in the venue's map data by
/// its GeoJSON feature id (a job's `sourceId` / `destinationId`).
class JobPlace {
  const JobPlace({required this.id, required this.name, required this.location, this.floor, this.buildingId});

  final String id;

  /// The landmark's name; its id when the map data has none.
  final String name;
  final MapLocation location;
  final int? floor;
  final String? buildingId;

  /// "Ground floor" or "Floor N". The map's own floor names, where it has
  /// them, come from [UnifiedMapController.getFloorName].
  String? get floorLabel => floor == null ? null : (floor == 0 ? 'Ground floor' : 'Floor $floor');

  /// Looks [id] up in [venueName]'s map data. Null when it isn't there or
  /// the data can't be loaded.
  static Future<JobPlace?> resolve(String venueName, String? id) async {
    if (id == null || id.isEmpty) return null;
    try {
      await ensureMapPackage(venueName);
      final data = await UnifiedMapViewPackage.getVenueGeoJson(venueName);
      return fromGeoJson(data, id);
    } catch (_) {
      return null;
    }
  }

  /// Every named place in [venueName]'s map data, by the id a job uses for
  /// it: a room's polygon id, named by the point that labels it. Empty when
  /// the data can't be loaded.
  static Future<List<JobPlace>> all(String venueName) async {
    try {
      await ensureMapPackage(venueName);
      final features = (await UnifiedMapViewPackage.getVenueGeoJson(venueName))?['data'];
      if (features is! List) return const [];
      final labels = <String, Map>{};
      final polygons = <Map>[];
      for (final f in features) {
        if (f is! Map) continue;
        final props = f['properties'] is Map ? f['properties'] as Map : const {};
        final type = f['geometry'] is Map ? (f['geometry'] as Map)['type'] : null;
        if (type == 'Point') {
          final poly = props['polyId']?.toString();
          if (poly != null) labels.putIfAbsent(poly, () => f);
        } else if (f['id'] != null) {
          polygons.add(f);
        }
      }
      return [
        for (final polygon in polygons)
          if (fromGeoJson({
                'data': [polygon, ?labels['${polygon['id']}']],
              }, '${polygon['id']}')
              case final place? when place.name != place.id)
            place,
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Finds [id] among the features of a venue GeoJSON response
  /// (`{data: [feature, ...]}`). A room is a polygon, and its name and
  /// marker usually sit on a point feature that names the polygon in
  /// `polyId`: that point wins; otherwise the polygon's centre is used.
  static JobPlace? fromGeoJson(Map<String, dynamic>? response, String id) {
    final features = response?['data'];
    if (features is! List) return null;
    Map? point;
    Map? other;
    for (final f in features) {
      if (f is! Map) continue;
      final props = f['properties'] is Map ? f['properties'] as Map : const {};
      final matches =
          f['id']?.toString() == id || props['polyId']?.toString() == id || props['clientId']?.toString() == id;
      if (!matches) continue;
      final type = (f['geometry'] is Map) ? (f['geometry'] as Map)['type'] : null;
      if (type == 'Point') {
        point ??= f;
      } else {
        other ??= f;
      }
      if (point != null) break;
    }
    final feature = point ?? other;
    if (feature == null) return null;
    final location = _location(feature['geometry']);
    if (location == null) return null;
    final props = feature['properties'] is Map ? feature['properties'] as Map : const {};
    final otherProps = other?['properties'] is Map ? other!['properties'] as Map : const {};
    return JobPlace(
      id: id,
      name: _name(props) ?? _name(otherProps) ?? id,
      location: location,
      floor: _int(props['floor']) ?? _int(otherProps['floor']),
      buildingId: (feature['building_ID'] ?? props['building_ID'] ?? other?['building_ID'])?.toString(),
    );
  }

  static String? _name(Map props) {
    String? pick(Object? v) {
      if (v is String && v.trim().isNotEmpty) return v.trim();
      if (v is Map) return pick(v['en']) ?? (v.values.isEmpty ? null : pick(v.values.first));
      return null;
    }

    final poi = props['poiRef'] is Map ? props['poiRef'] as Map : const {};
    return pick(props['renderName']) ?? pick(props['name']) ?? pick(poi['name']) ?? pick(poi['locationName']);
  }

  static int? _int(Object? v) => v is int ? v : (v is num ? v.toInt() : int.tryParse('$v'));

  /// GeoJSON coordinates are `[longitude, latitude]`.
  static MapLocation? _location(Object? geometry) {
    if (geometry is! Map) return null;
    final c = geometry['coordinates'];
    MapLocation? at(Object? pair) {
      if (pair is List && pair.length >= 2 && pair[0] is num && pair[1] is num) {
        return MapLocation(latitude: (pair[1] as num).toDouble(), longitude: (pair[0] as num).toDouble());
      }
      return null;
    }

    final single = at(c);
    if (single != null) return single;
    // Polygon: the first ring; MultiPolygon: the first polygon's first ring.
    Object? ring = c is List && c.isNotEmpty ? c.first : null;
    if (ring is List && ring.isNotEmpty && ring.first is List && (ring.first as List).firstOrNull is List) {
      ring = ring.first;
    }
    if (ring is! List || ring.isEmpty) return null;
    final points = [for (final p in ring) at(p)].whereType<MapLocation>().toList();
    if (points.isEmpty) return null;
    return MapLocation(
      latitude: points.map((p) => p.latitude).reduce((a, b) => a + b) / points.length,
      longitude: points.map((p) => p.longitude).reduce((a, b) => a + b) / points.length,
    );
  }
}

/// Sets unified_map_view up for [venueName] with the server and API key of
/// the DataRepository the app set up. Safe to call more than once.
Future<void> ensureMapPackage(String venueName) async {
  final config = DataRepository.isReady ? DataRepository.instance.config : null;
  UnifiedMapViewPackage.setApiKey(config?.apiKey);
  await UnifiedMapViewPackage.initialize(venueName: venueName, url: config?.baseUrl);
}
