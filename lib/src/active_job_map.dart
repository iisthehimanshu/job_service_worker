import 'dart:async';

import 'package:data_repository/data_repository.dart';
import 'package:flutter/material.dart';
import 'package:unified_map_view/maplibre.dart';
import 'package:unified_map_view/unified_map_view.dart';

import 'job_service_worker.dart';
import 'worker_location.dart';

/// A unified_map_view map of [venueName] with the worker's live position
/// ([JobServiceWorker.locations]) drawn as the user puck. The camera moves to
/// the worker's first position, then stays where the viewer leaves it. Meant
/// for the accepted job, shown small, e.g. at the bottom of the screen.
///
/// Positions come from the service, so the puck only moves while the worker
/// is online. Uses the DataRepository the app set up: its server and API key.
class ActiveJobMap extends StatefulWidget {
  const ActiveJobMap({super.key, required this.venueName, this.zoom = 19});

  final String venueName;

  /// The zoom of the camera's first move to the worker.
  final double zoom;

  @override
  State<ActiveJobMap> createState() => _ActiveJobMapState();
}

/// The puck's building for a GPS fix. The map only switches floors for its
/// own building ids, so with this one it leaves the floors alone and always
/// draws the puck.
const _outdoorBuilding = 'job_service_worker.outdoor';

class _ActiveJobMapState extends State<ActiveJobMap> {
  UnifiedMapController? _controller;
  StreamSubscription<WorkerLocation>? _locations;
  WorkerLocation? _latest;
  bool _venueRendered = false;

  /// The camera has been moved to the worker.
  bool _focused = false;

  /// The building and floor of the last position drawn.
  String? _place;
  String? _error;

  @override
  void initState() {
    super.initState();
    _locations = JobServiceWorker.locations.listen(_onLocation);
    _start();
  }

  Future<void> _start() async {
    final config = DataRepository.isReady ? DataRepository.instance.config : null;
    try {
      // The map's requests go to the app's server with the app's key.
      UnifiedMapViewPackage.setApiKey(config?.apiKey);
      await UnifiedMapViewPackage.initialize(venueName: widget.venueName, url: config?.baseUrl);
    } catch (e) {
      if (mounted) setState(() => _error = 'Map unavailable: $e');
      return;
    }
    if (!mounted) return;
    final latest = _latest;
    setState(() {
      _controller = UnifiedMapController(
        initialProvider: MapProvider.mapLibre,
        providers: {MapProvider.mapLibre: MaplibreMapProvider()},
        venueName: widget.venueName,
        url: config?.baseUrl,
        initialLocation: UnifiedCameraPosition(
          // India until the venue is drawn, which fits the camera to it.
          mapLocation: latest == null
              ? MapLocation(latitude: 21.7679, longitude: 78.8718)
              : MapLocation(latitude: latest.latitude, longitude: latest.longitude),
          zoom: latest == null ? 3 : widget.zoom,
          bearing: 0,
          tilt: 0,
        ),
        onVenueRendered: () {
          // Drawing the venue fits the camera to it; go back to the worker.
          _venueRendered = true;
          final l = _latest;
          if (l != null) _show(l);
        },
      );
    });
  }

  void _onLocation(WorkerLocation location) {
    final first = _latest == null;
    _latest = location;
    if (first && mounted) setState(() {});
    _show(location);
  }

  /// Draws the puck at [l] and moves the camera to it. Positions that arrive
  /// before the venue is drawn wait for it: the puck needs the floors.
  void _show(WorkerLocation l) {
    final controller = _controller;
    if (controller == null || !_venueRendered) return;
    final point = MapLocation(latitude: l.latitude, longitude: l.longitude);
    // A beacon fix shows its building on the worker's floor, but only when
    // the worker's building or floor changes: a floor picked on the dial
    // stays until then. Meanwhile the puck is hidden on other floors and
    // comes back when the dial returns to the worker's.
    final place = '${l.buildingId}|${l.floor}';
    final moved = place != _place;
    _place = place;
    controller.localizeUser(
      User(point, l.buildingId ?? _outdoorBuilding, l.floor),
      changeFloor: l.indoor && moved,
    );
    // Focus on the worker once; after that the viewer pans freely.
    if (_focused) return;
    _focused = true;
    controller.animateCamera(point, zoom: widget.zoom, duration: const Duration(milliseconds: 600));
  }

  @override
  void dispose() {
    _locations?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final theme = Theme.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (controller != null) ...[
          UnifiedMapWidget(controller: controller),
          // Opens its floors in an overlay, so they aren't clipped to the
          // small map. Hidden while the focused building has one floor.
          Positioned(right: 8, bottom: 8, child: FloorSpeedDial(controller: controller)),
        ] else
          ColoredBox(
            color: theme.colorScheme.surfaceContainerHighest,
            child: Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(_error!, textAlign: TextAlign.center),
                    ),
            ),
          ),
        if (controller != null && _latest == null)
          Positioned(
            left: 8,
            top: 8,
            child: Material(
              color: theme.colorScheme.surface,
              elevation: 2,
              borderRadius: BorderRadius.circular(16),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Text('Waiting for your location…'),
              ),
            ),
          ),
      ],
    );
  }
}
