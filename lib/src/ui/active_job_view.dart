import 'dart:async';
import 'dart:math' as math;

import 'package:data_repository/data_repository.dart';
import 'package:flutter/material.dart';
import 'package:localization_engine/localization_engine.dart';

import '../active_job_map.dart';
import '../job_place.dart';
import '../job_service_worker.dart';
import '../worker_location.dart';
import '../worker_readiness.dart';
import 'job_places.dart';
import '../job_person.dart';
import 'person_card.dart';
import 'worker_style.dart';

/// The accepted job, map first: the venue map fills the screen with the
/// worker's live position and the two places pinned; a sheet at the bottom
/// says where to go next. The worker heads for the pick-up first along the
/// path from their position (Data_Repository's `routing.masterPath3d`),
/// taps "Picked up", follows the path from the pick-up to the delivery, and
/// taps "Delivered" ([JobServiceWorker.completeJob]).
///
/// "Picked up" marks the job `PICKED` on the server
/// ([JobServiceWorker.pickUpJob]), which tells the requester; a job that
/// opens `PICKED` heads for the delivery.
///
/// A red banner says when the worker's position can't be shared: offline,
/// Bluetooth off, or no position for a while.
class ActiveJobView extends StatefulWidget {
  const ActiveJobView({
    super.key,
    required this.job,
    required this.venueName,
    required this.onCompleted,
    this.onRemoved,
    this.onGoOnline,
  });

  /// The accepted job ([JobServiceWorker.activeJob]).
  final Map<String, dynamic> job;

  /// The venue to show when the job doesn't name one.
  final String venueName;

  /// Called with the job after the server marked it delivered.
  final void Function(Map<String, dynamic> job) onCompleted;

  /// Called after a job the server refused to pick up or complete was
  /// removed from this phone ([JobServiceWorker.dropActiveJob]).
  final VoidCallback? onRemoved;

  /// Offered on the "You're offline" banner when set.
  final Future<void> Function()? onGoOnline;

  @override
  State<ActiveJobView> createState() => _ActiveJobViewState();
}

/// No position for this long counts as lost.
const _lostAfter = Duration(seconds: 20);

class _ActiveJobViewState extends State<ActiveJobView> with WidgetsBindingObserver {
  JobPlace? _pickup;
  JobPlace? _destination;
  bool _loadingPlaces = true;
  JobTarget _target = JobTarget.pickup;

  bool _online = true;
  bool? _bluetoothOn;
  DateTime? _lastFix;
  late final DateTime _openedAt = DateTime.now();
  Timer? _ticker;
  StreamSubscription<WorkerLocation>? _locations;

  bool _sending = false;
  bool _goingOnline = false;

  /// The path on the map, and what it was asked for.
  List<PathPoint> _route = const [];
  String? _routeStatus;
  WorkerLocation? _latest;

  /// Where the path to the pick-up starts, and when it was asked for: it is
  /// asked again once the worker moves away from there.
  WorkerLocation? _routeFrom;
  DateTime? _routeAt;
  bool _deliveryRouted = false;
  int _routeRequest = 0;

  final _sheetKey = GlobalKey();
  double _sheetHeight = 260;

  String get _venue => jobVenue(widget.job, widget.venueName);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.job['status'] == JobStatus.picked.wire) _target = JobTarget.delivery;
    resolveJobPlaces(_venue, widget.job).then((p) {
      if (!mounted) return;
      setState(() {
        _pickup = p.pickup;
        _destination = p.destination;
        _loadingPlaces = false;
      });
      _updateRoute();
    });
    _locations = JobServiceWorker.locations.listen((l) {
      final wasLost = _lost;
      _lastFix = DateTime.now();
      _latest = l;
      if (wasLost && mounted) setState(() {});
      _updateRoute();
    });
    _checkStatus();
    _ticker = Timer.periodic(const Duration(seconds: 5), (_) => _checkStatus());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkStatus();
  }

  void _setTarget(JobTarget target) {
    setState(() {
      _target = target;
      // The old path goes at once; the new one follows.
      _route = const [];
      _routeStatus = null;
      _routeFrom = null;
      _deliveryRouted = false;
    });
    _updateRoute();
  }

  static PathPoint _point(JobPlace p) =>
      PathPoint(latitude: p.location.latitude, longitude: p.location.longitude, level: p.floor ?? 0);

  /// Asks for the path when there's a new reason to: heading for the
  /// pick-up, from the worker's position (again after they moved 15 m or
  /// changed floor, at most every 10 s); heading for the delivery, once,
  /// from the pick-up.
  void _updateRoute() {
    if (!mounted || _loadingPlaces) return;
    if (_target == JobTarget.delivery) {
      final from = _pickup, to = _destination;
      if (_deliveryRouted) return;
      if (from == null || to == null) {
        setState(() => _routeStatus = 'No path: a place is missing from the map');
        return;
      }
      _deliveryRouted = true;
      _fetchRoute(_point(from), _point(to));
      return;
    }
    final to = _pickup;
    if (to == null) {
      setState(() => _routeStatus = 'No path: the pick-up is missing from the map');
      return;
    }
    final at = _latest;
    if (at == null) {
      if (_route.isEmpty) setState(() => _routeStatus = 'Waiting for your position to show the path');
      return;
    }
    final from = _routeFrom;
    final moved = from == null || from.floor != at.floor || _metres(from, at) > 15;
    final due = _routeAt == null || DateTime.now().difference(_routeAt!) > const Duration(seconds: 10);
    if (!moved || !due) return;
    _routeFrom = at;
    _fetchRoute(
      PathPoint(latitude: at.latitude, longitude: at.longitude, level: at.floor),
      _point(to),
    );
  }

  Future<void> _fetchRoute(PathPoint from, PathPoint to) async {
    final request = ++_routeRequest;
    _routeAt = DateTime.now();
    if (_route.isEmpty) setState(() => _routeStatus = 'Finding the path…');
    final result = await DataRepository.instance.routing.masterPath3d(source: from, destination: to);
    if (!mounted || request != _routeRequest) return;
    setState(() {
      if (result.success) {
        _route = result.path;
        _routeStatus = null;
      } else if (_route.isEmpty) {
        _routeStatus = 'No path found${result.message == null ? '' : ': ${result.message}'}';
      }
    });
    // A failed path to the delivery can be asked for again.
    if (!result.success && _target == JobTarget.delivery) _deliveryRouted = false;
  }

  static double _metres(WorkerLocation a, WorkerLocation b) {
    const r = 6371000.0;
    double rad(double d) => d * math.pi / 180;
    final dLat = rad(b.latitude - a.latitude);
    final dLon = rad(b.longitude - a.longitude);
    final h = math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(a.latitude)) * math.cos(rad(b.latitude)) * math.pow(math.sin(dLon / 2), 2);
    return 2 * r * math.asin(math.sqrt(h));
  }

  /// Online, and Bluetooth when the mode the worker went online with uses it.
  Future<void> _checkStatus() async {
    final settings = await JobServiceWorker.onlineSettings;
    final online = await JobServiceWorker.isOnline && settings != null;
    bool? bluetooth;
    if (online && settings.mode != LocalizationMode.onlyGps) {
      try {
        bluetooth = await AdapterManager.isBluetoothEnabled();
      } catch (_) {
        bluetooth = null;
      }
    }
    if (!mounted) return;
    setState(() {
      _online = online;
      _bluetoothOn = bluetooth;
    });
  }

  bool get _lost {
    final since = _lastFix ?? _openedAt;
    return DateTime.now().difference(since) > _lostAfter;
  }

  /// "Picked up" ([JobServiceWorker.pickUpJob]), then the path to the
  /// delivery; "Delivered" ([JobServiceWorker.completeJob]), then
  /// [ActiveJobView.onCompleted].
  ///
  /// When the server answers no, e.g. "You don't have access to pick up this
  /// job", the job was canceled (maybe while the worker was offline) or isn't
  /// this worker's any more: it's removed from this phone at once, with a
  /// note saying why.
  Future<void> _send({required bool delivered}) async {
    setState(() => _sending = true);
    final result = delivered ? await JobServiceWorker.completeJob() : await JobServiceWorker.pickUpJob();
    if (!mounted) return;
    setState(() => _sending = false);
    final what = delivered ? 'delivered' : 'picked up';
    final messenger = ScaffoldMessenger.of(context);
    if (result.success) {
      delivered ? widget.onCompleted(widget.job) : _setTarget(JobTarget.delivery);
    } else if (result.statusCode == 400) {
      await JobServiceWorker.dropActiveJob();
      messenger.showSnackBar(SnackBar(
        content: Text('Job removed: the server would not mark it $what (${result.message ?? 'no reason given'}). '
            'It may have been canceled.'),
        duration: const Duration(seconds: 6),
      ));
      widget.onRemoved?.call();
    } else {
      messenger.showSnackBar(SnackBar(content: Text('Not marked $what: ${result.message ?? 'unknown error'}')));
    }
  }

  Future<void> _goOnline() async {
    final go = widget.onGoOnline;
    if (go == null) return;
    setState(() => _goingOnline = true);
    try {
      await go();
    } finally {
      if (mounted) setState(() => _goingOnline = false);
      _checkStatus();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _locations?.cancel();
    super.dispose();
  }

  /// Keeps the map's padding in step with the sheet's height.
  void _measureSheet() {
    final box = _sheetKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final h = box.size.height;
    if ((h - _sheetHeight).abs() > 1) setState(() => _sheetHeight = h);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureSheet());
    final top = MediaQuery.paddingOf(context).top;
    final delivery = _target == JobTarget.delivery;
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: ActiveJobMap(
              key: ValueKey('${jobId(widget.job)}/$_venue'),
              venueName: _venue,
              pickup: _pickup,
              destination: _destination,
              target: _loadingPlaces ? null : _target,
              route: _route,
              padding: EdgeInsets.only(top: top + 64, bottom: _sheetHeight),
            ),
          ),
          Positioned(
            left: 12,
            right: 80,
            top: top + 12,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MapChip(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      delivery ? const PlaceBadge.delivery() : const PlaceBadge.pickup(),
                      const SizedBox(width: 10),
                      Text(
                        delivery ? 'Go to delivery' : 'Go to pick-up',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: WorkerColors.ink),
                      ),
                    ],
                  ),
                ),
                if (_routeStatus case final status?) ...[
                  const SizedBox(height: 8),
                  MapChip(
                    child: Flexible(
                      child: Text(
                        status,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, color: WorkerColors.muted),
                      ),
                    ),
                  ),
                ],
                if (_banner() case final banner?) ...[const SizedBox(height: 10), banner],
              ],
            ),
          ),
          Positioned(left: 0, right: 0, bottom: 0, child: _sheet(delivery)),
        ],
      ),
    );
  }

  Widget? _banner() {
    if (!_online) {
      return _LostBanner(
        title: "You're offline",
        message: 'Your position is not being shared.',
        action: widget.onGoOnline == null ? null : 'Go online',
        busy: _goingOnline,
        onAction: _goOnline,
      );
    }
    if (_bluetoothOn == false) {
      return _LostBanner(
        title: 'Bluetooth is off',
        message: 'Indoor position needs it.',
        action: 'Turn on',
        onAction: () async {
          await WorkerReadiness.fix(ReadinessCheck.bluetooth);
          await _checkStatus();
        },
      );
    }
    if (_lost) {
      return const _LostBanner(
        title: 'No location for a while',
        message: 'Keep walking; it comes back near the beacons.',
      );
    }
    return null;
  }

  Widget _sheet(bool delivery) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final job = widget.job;
    return Container(
      key: _sheetKey,
      decoration: const BoxDecoration(
        color: WorkerColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 16, offset: Offset(0, -2))],
      ),
      padding: EdgeInsets.fromLTRB(20, 10, 20, 16 + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: WorkerColors.line, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            jobTypeLabel(job),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: WorkerColors.muted, letterSpacing: 0.4),
          ),
          const SizedBox(height: 10),
          PlaceLine(
            delivery: delivery,
            large: true,
            caption: delivery ? 'Deliver to' : 'Pick up from',
            place: delivery ? _destination : _pickup,
            fallbackId: (delivery ? job['destinationId'] : job['sourceId'])?.toString(),
            loading: _loadingPlaces,
          ),
          const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Divider(height: 1, color: WorkerColors.divider)),
          PlaceLine(
            delivery: !delivery,
            caption: delivery ? 'Picked up from' : 'Then deliver to',
            place: delivery ? _pickup : _destination,
            fallbackId: (delivery ? job['sourceId'] : job['destinationId'])?.toString(),
            loading: _loadingPlaces,
          ),
          if (JobPerson.requesterOf(job) case final requester?) ...[
            const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Divider(height: 1, color: WorkerColors.divider)),
            PersonCard(person: requester, caption: 'Requested by'),
          ],
          const SizedBox(height: 18),
          if (delivery)
            WorkerButton(
              label: 'Delivered',
              icon: const Icon(Icons.check_rounded),
              busy: _sending,
              onPressed: () => _send(delivered: true),
            )
          else
            WorkerButton(
              label: 'Picked up',
              icon: const Icon(Icons.inventory_2_outlined),
              busy: _sending,
              onPressed: () => _send(delivered: false),
            ),
        ],
      ),
    );
  }
}

class _LostBanner extends StatelessWidget {
  const _LostBanner({
    required this.title,
    required this.message,
    this.action,
    this.onAction,
    this.busy = false,
  });

  final String title;
  final String message;
  final String? action;
  final Future<void> Function()? onAction;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Material(
        color: WorkerColors.red,
        elevation: 3,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          child: Row(
            children: [
              const Icon(Icons.location_disabled, color: Colors.white),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                    Text(message, style: const TextStyle(color: Colors.white, fontSize: 13)),
                  ],
                ),
              ),
              if (action != null)
                TextButton(
                  onPressed: busy || onAction == null ? null : onAction,
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: Colors.white.withValues(alpha: 0.16),
                    minimumSize: const Size(48, 44),
                    shape: const StadiumBorder(),
                  ),
                  child: busy
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Text(action!, style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
