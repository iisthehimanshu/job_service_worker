import 'dart:async';

import 'package:data_repository/data_repository.dart';
import 'package:flutter/material.dart';
import 'package:unified_map_view/maplibre.dart';
import 'package:unified_map_view/unified_map_view.dart';

import 'job_place.dart';
import 'job_service_worker.dart';
import 'ui/worker_style.dart';
import 'worker_location.dart';

/// Which of a job's two places the worker is heading for.
enum JobTarget { pickup, delivery }

/// A unified_map_view map of [venueName] with the worker's live position
/// ([JobServiceWorker.locations]) drawn as the user puck, the job's
/// [pickup] and [destination] pinned, a column of the floors on the right
/// and a button that brings the camera back to the worker.
///
/// The camera moves to the worker's first position, then stays where the
/// viewer leaves it, except when [target] changes: then it shows that place
/// on its floor. [padding] is the part of the map covered by the host's own
/// overlays (a bottom sheet, a top bar); the camera centres in the rest, and
/// the map's controls stay out of it.
///
/// Positions come from the service, so the puck only moves while the worker
/// is online. Uses the DataRepository the app set up: its server and API key.
class ActiveJobMap extends StatefulWidget {
  const ActiveJobMap({
    super.key,
    required this.venueName,
    this.pickup,
    this.destination,
    this.target,
    this.route = const [],
    this.padding = EdgeInsets.zero,
  });

  final String venueName;
  final JobPlace? pickup;
  final JobPlace? destination;

  /// The place to show. Changing it moves the camera there.
  final JobTarget? target;

  /// The path to draw (Data_Repository's `routing.masterPath3d`), across
  /// floors. Only the part on the floor the map shows is drawn; a new list
  /// replaces the old path.
  final List<PathPoint> route;

  final EdgeInsets padding;

  @override
  State<ActiveJobMap> createState() => _ActiveJobMapState();
}

/// The puck's building for a GPS fix. The map only switches floors for its
/// own building ids, so with this one it leaves the floors alone and always
/// draws the puck.
const _outdoorBuilding = 'job_service_worker.outdoor';

/// Pin marker ids. They hold no building id on purpose: changing a floor
/// removes every marker whose id contains the building's, and the pins are
/// shown and hidden here instead, by [_ActiveJobMapState._syncPins].
const _pickupPin = 'jobpinpickup';
const _destinationPin = 'jobpindestination';

/// Route polyline ids: `jobroute<n>`, one per run of the path on the shown
/// floor. No "path" and no building id in them: the map removes polylines
/// by substring on its own path redraws and floor changes. `path: true` in
/// the properties still puts them on the path layer (white casing, arrows).
const _routePrefix = 'jobroute';
const _routeColor = '#448AFF';

/// The zoom of the camera's moves to the worker or a place.
const _zoom = 19.0;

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

  /// The pins on the map now, and what they were drawn for.
  final _shownPins = <String, JobPlace>{};

  /// The route polylines on the map now, and what they were drawn for.
  final _routeIds = <String>[];
  String? _routeDrawn;
  bool _drawingRoute = false;

  @override
  void initState() {
    super.initState();
    _locations = JobServiceWorker.locations.listen(_onLocation);
    _start();
  }

  Future<void> _start() async {
    final config = DataRepository.isReady ? DataRepository.instance.config : null;
    try {
      await ensureMapPackage(widget.venueName);
    } catch (e) {
      if (mounted) setState(() => _error = 'Map unavailable: $e');
      return;
    }
    if (!mounted) return;
    final latest = _latest;
    final controller = UnifiedMapController(
      initialProvider: MapProvider.mapLibre,
      providers: {MapProvider.mapLibre: MaplibreMapProvider()},
      venueName: widget.venueName,
      url: config?.baseUrl,
      initialLocation: UnifiedCameraPosition(
        // India until the venue is drawn, which fits the camera to it.
        mapLocation: latest == null
            ? MapLocation(latitude: 21.7679, longitude: 78.8718)
            : MapLocation(latitude: latest.latitude, longitude: latest.longitude),
        zoom: latest == null ? 3 : _zoom,
        bearing: 0,
        tilt: 0,
      ),
      onVenueRendered: _onVenueRendered,
    );
    controller.addListener(_syncPins);
    controller.addListener(_syncRoute);
    setState(() => _controller = controller);
  }

  Future<void> _onVenueRendered() async {
    _venueRendered = true;
    final controller = _controller;
    if (controller == null) return;
    await controller.setContentInsets(widget.padding, animated: false);
    // Drawing the venue fits the camera to it; go to the worker, or to the
    // place to head for until the worker's position arrives.
    final l = _latest;
    if (l != null) {
      _show(l);
    } else {
      await _showTarget();
    }
    _syncPins();
    _syncRoute();
  }

  @override
  void didUpdateWidget(ActiveJobMap old) {
    super.didUpdateWidget(old);
    final controller = _controller;
    if (controller == null || !_venueRendered) return;
    if (old.padding != widget.padding) controller.setContentInsets(widget.padding);
    if (old.pickup != widget.pickup || old.destination != widget.destination) _syncPins();
    if (old.target != widget.target) _showTarget();
    if (!identical(old.route, widget.route)) _syncRoute();
  }

  /// The floor the map shows for the route: that of the target place's
  /// building, else of the building in focus.
  int? get _shownFloor {
    final controller = _controller;
    if (controller == null) return null;
    final bid = _targetPlace?.buildingId ?? widget.pickup?.buildingId ?? widget.destination?.buildingId;
    return (bid == null ? null : controller.selectedFloor[bid]) ?? controller.focusBuildingSelectedFloor;
  }

  /// Draws the route's runs on the shown floor, replacing what was drawn.
  /// Runs on every map change, so it only redraws when the route or the
  /// floor changed.
  Future<void> _syncRoute() async {
    final controller = _controller;
    if (controller == null || !_venueRendered || _drawingRoute) return;
    final route = widget.route;
    final floor = _shownFloor;
    final key = '${identityHashCode(route)}|$floor';
    if (key == _routeDrawn) return;
    _drawingRoute = true;
    try {
      for (final id in _routeIds) {
        await controller.removePolyline(id);
      }
      _routeIds.clear();
      final runs = <List<MapLocation>>[];
      for (var i = 0; i < route.length; i++) {
        if (route[i].level != floor) continue;
        final at = MapLocation(latitude: route[i].latitude, longitude: route[i].longitude);
        if (i == 0 || route[i - 1].level != floor) runs.add([]);
        runs.last.add(at);
      }
      for (final run in runs.where((r) => r.length >= 2)) {
        final id = '$_routePrefix${_routeIds.length}';
        _routeIds.add(id);
        await controller.addPolyline(GeoJsonPolyline(
          id: id,
          points: run,
          properties: const {'path': true, 'style': 'solid', 'fillColor': _routeColor, 'width': 8.0, 'fillOpacity': 1.0},
        ));
      }
      _routeDrawn = key;
    } finally {
      _drawingRoute = false;
    }
    // The route or floor may have changed while drawing.
    if (mounted && '${identityHashCode(widget.route)}|$_shownFloor' != _routeDrawn) _syncRoute();
  }

  JobPlace? get _targetPlace => switch (widget.target) {
        JobTarget.pickup => widget.pickup,
        JobTarget.delivery => widget.destination,
        null => null,
      };

  /// Puts the target place's building on its floor and the camera on it.
  Future<void> _showTarget() async {
    final controller = _controller;
    final place = _targetPlace;
    if (controller == null || place == null || !_venueRendered) return;
    await _switchFloor(place.buildingId, place.floor);
    await controller.animateCamera(place.location, zoom: _zoom, duration: const Duration(milliseconds: 600));
  }

  Future<void> _switchFloor(String? bid, int? floor) async {
    final controller = _controller;
    if (controller == null || bid == null || floor == null) return;
    if (controller.selectedFloor[bid] == floor) return;
    await controller.changeBuildingFloor(buildingID: bid, floor: floor);
  }

  /// Draws each pin while its building shows its floor, and removes it
  /// otherwise. Runs whenever the map changes, a floor change included.
  void _syncPins() {
    final controller = _controller;
    if (controller == null || !_venueRendered) return;
    void sync(String id, JobPlace? place, GeoJsonMarker Function(JobPlace) marker) {
      final bid = place?.buildingId;
      final visible = place != null &&
          (bid == null || place.floor == null || controller.selectedFloor[bid] == place.floor);
      final shown = _shownPins[id];
      if (visible && shown != place) {
        _shownPins[id] = place;
        controller.addUserMarker(marker(place));
      } else if (!visible && shown != null) {
        _shownPins.remove(id);
        controller.removeMarker(id);
      }
    }

    sync(_pickupPin, widget.pickup, (p) => PredefinedMarkers.getSourceMarker(p.location, _pickupPin));
    sync(_destinationPin, widget.destination,
        // No title: the map labels the place itself.
        (p) => PredefinedMarkers.getDestinationMarker(p.location, _destinationPin));
  }

  void _onLocation(WorkerLocation location) {
    _latest = location;
    if (mounted) setState(() {});
    _show(location);
  }

  /// Draws the puck at [l] and, the first time, moves the camera to it.
  /// Positions that arrive before the venue is drawn wait for it: the puck
  /// needs the floors.
  void _show(WorkerLocation l) {
    final controller = _controller;
    if (controller == null || !_venueRendered) return;
    final point = MapLocation(latitude: l.latitude, longitude: l.longitude);
    // A beacon fix shows its building on the worker's floor, but only when
    // the worker's building or floor changes: a floor picked in the column
    // stays until then. Meanwhile the puck is hidden on other floors and
    // comes back when the viewer returns to the worker's.
    final place = '${l.buildingId}|${l.floor}';
    final moved = place != _place;
    _place = place;
    controller.localizeUser(
      User(point, l.buildingId ?? _outdoorBuilding, l.floor),
      changeFloor: l.indoor && moved,
    );
    if (_focused) return;
    _focused = true;
    controller.animateCamera(point, zoom: _zoom, duration: const Duration(milliseconds: 600));
  }

  /// The recenter button: the worker's floor, and the camera on the worker.
  Future<void> _recenter() async {
    final l = _latest;
    final controller = _controller;
    if (l == null || controller == null) return;
    if (l.indoor) await _switchFloor(l.buildingId, l.floor);
    await controller.animateCamera(
      MapLocation(latitude: l.latitude, longitude: l.longitude),
      zoom: _zoom,
      duration: const Duration(milliseconds: 600),
    );
  }

  @override
  void dispose() {
    _locations?.cancel();
    _controller?.removeListener(_syncPins);
    _controller?.removeListener(_syncRoute);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final pad = widget.padding;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (controller != null)
          UnifiedMapWidget(controller: controller)
        else
          ColoredBox(
            color: WorkerColors.background,
            child: Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)),
            ),
          ),
        if (controller != null)
          Positioned(
            right: 12,
            top: pad.top + 12,
            bottom: pad.bottom + 84,
            child: Align(
              alignment: Alignment.topRight,
              child: _FloorColumn(
                controller: controller,
                worker: _latest,
                pickup: widget.pickup,
                destination: widget.destination,
              ),
            ),
          ),
        if (controller != null)
          Positioned(
            right: 12,
            bottom: pad.bottom + 16,
            child: Tooltip(
              message: 'Show my location',
              child: Material(
                color: WorkerColors.surface,
                shape: const CircleBorder(),
                elevation: 3,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _latest == null ? null : _recenter,
                  child: SizedBox(
                    width: 56,
                    height: 56,
                    child: Icon(Icons.my_location, color: _latest == null ? WorkerColors.line : WorkerColors.you),
                  ),
                ),
              ),
            ),
          ),
        if (controller != null && _latest == null)
          Positioned(
            left: 12,
            bottom: pad.bottom + 22,
            child: const MapChip(child: Text('Waiting for your location…')),
          ),
      ],
    );
  }
}

/// The floors of the building in view, top floor first, with dots for the
/// floors the worker (blue), the pick-up (green) and the delivery (amber)
/// are on. Tapping one shows that floor.
class _FloorColumn extends StatelessWidget {
  const _FloorColumn({
    required this.controller,
    required this.worker,
    required this.pickup,
    required this.destination,
  });

  final UnifiedMapController controller;
  final WorkerLocation? worker;
  final JobPlace? pickup;
  final JobPlace? destination;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final floors = controller.focusedBuildingAvailableFloors;
        final selected = controller.focusBuildingSelectedFloor;
        final bid = controller.focusedBuilding ?? '';
        if (floors == null || floors.length < 2 || selected == null) return const SizedBox.shrink();
        final allBuildings = controller.floorSwitchesAllBuildings;
        bool here(String? placeBid) => allBuildings || placeBid == null || placeBid == bid;
        final w = worker;
        final ordered = floors.toList()..sort((a, b) => b.compareTo(a));
        return Material(
          color: WorkerColors.surface,
          elevation: 3,
          borderRadius: BorderRadius.circular(26),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final floor in ordered)
                  _FloorButton(
                    label: _label(floor, bid),
                    name: controller.getFloorName(floor, bid),
                    selected: floor == selected,
                    dots: [
                      if (w != null && w.indoor && w.floor == floor && here(w.buildingId)) WorkerColors.you,
                      if (pickup?.floor == floor && here(pickup?.buildingId)) WorkerColors.green,
                      if (destination?.floor == floor && here(destination?.buildingId)) WorkerColors.amber,
                    ],
                    onTap: () {
                      if (allBuildings) {
                        controller.changeAllBuildingsFloor(floor: floor);
                      } else if (bid.isNotEmpty) {
                        controller.changeBuildingFloor(buildingID: bid, floor: floor);
                      }
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _label(int floor, String bid) {
    final level = controller.getFloorRenderLevel(floor, bid);
    return level == 0 ? 'G' : '$level';
  }
}

class _FloorButton extends StatelessWidget {
  const _FloorButton({
    required this.label,
    required this.name,
    required this.selected,
    required this.dots,
    required this.onTap,
  });

  final String label;
  final String? name;
  final bool selected;
  final List<Color> dots;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: name ?? (label == 'G' ? 'Ground floor' : 'Floor $label'),
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 52,
          height: 52,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: selected ? WorkerColors.ink : null, shape: BoxShape.circle),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : WorkerColors.ink,
                  ),
                ),
              ),
              if (dots.isNotEmpty)
                Positioned(
                  bottom: 3,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final c in dots)
                        Container(
                          width: 7,
                          height: 7,
                          margin: const EdgeInsets.symmetric(horizontal: 1),
                          decoration: BoxDecoration(
                            color: c,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
