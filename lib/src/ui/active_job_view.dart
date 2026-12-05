import 'dart:async';

import 'package:flutter/material.dart';
import 'package:localization_engine/localization_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../active_job_map.dart';
import '../job_place.dart';
import '../job_service_worker.dart';
import '../worker_location.dart';
import '../worker_readiness.dart';
import 'job_places.dart';
import '../job_person.dart';
import 'person_card.dart';
import 'slide_to_confirm.dart';
import 'worker_style.dart';

/// The accepted job, map first: the venue map fills the screen with the
/// worker's live position and the two places pinned; a sheet at the bottom
/// says where to go next. The worker heads for the pick-up first, taps
/// "Head to delivery", and slides to mark the job delivered
/// ([JobServiceWorker.completeJob]).
///
/// The server has no picked-up state, so which place the worker is heading
/// for is kept on this phone only.
///
/// A red banner says when the worker's position can't be shared: offline,
/// Bluetooth off, or no position for a while.
class ActiveJobView extends StatefulWidget {
  const ActiveJobView({
    super.key,
    required this.job,
    required this.venueName,
    required this.onCompleted,
    this.onGoOnline,
  });

  /// The accepted job ([JobServiceWorker.activeJob]).
  final Map<String, dynamic> job;

  /// The venue to show when the job doesn't name one.
  final String venueName;

  /// Called with the job after the server marked it delivered.
  final void Function(Map<String, dynamic> job) onCompleted;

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

  bool _completing = false;
  bool _goingOnline = false;

  final _sheetKey = GlobalKey();
  double _sheetHeight = 260;

  String get _venue => jobVenue(widget.job, widget.venueName);
  String get _targetKey => 'job_service_worker.target.${jobId(widget.job)}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _readTarget();
    resolveJobPlaces(_venue, widget.job).then((p) {
      if (!mounted) return;
      setState(() {
        _pickup = p.pickup;
        _destination = p.destination;
        _loadingPlaces = false;
      });
    });
    _locations = JobServiceWorker.locations.listen((_) {
      final wasLost = _lost;
      _lastFix = DateTime.now();
      if (wasLost && mounted) setState(() {});
    });
    _checkStatus();
    _ticker = Timer.periodic(const Duration(seconds: 5), (_) => _checkStatus());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkStatus();
  }

  Future<void> _readTarget() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_targetKey);
    if (saved == JobTarget.delivery.name && mounted) setState(() => _target = JobTarget.delivery);
  }

  Future<void> _setTarget(JobTarget target) async {
    setState(() => _target = target);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_targetKey, target.name);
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

  Future<void> _complete() async {
    setState(() => _completing = true);
    final result = await JobServiceWorker.completeJob();
    if (!mounted) return;
    setState(() => _completing = false);
    if (result.success) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_targetKey);
      widget.onCompleted(widget.job);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Not marked delivered: ${result.message ?? 'unknown error'}')),
      );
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
            trailing: TextButton(
              onPressed: () => _setTarget(delivery ? JobTarget.pickup : JobTarget.delivery),
              style: TextButton.styleFrom(
                foregroundColor: WorkerColors.greenText,
                minimumSize: const Size(48, 48),
                textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              child: const Text('Show on map'),
            ),
          ),
          if (JobPerson.requesterOf(job) case final requester?) ...[
            const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Divider(height: 1, color: WorkerColors.divider)),
            PersonCard(person: requester, caption: 'Requested by'),
          ],
          const SizedBox(height: 18),
          if (delivery)
            SlideToConfirm(label: 'Slide to mark delivered', busy: _completing, onConfirmed: _complete)
          else
            WorkerButton(
              label: 'Head to delivery',
              icon: const Icon(Icons.arrow_forward_rounded),
              onPressed: () => _setTarget(JobTarget.delivery),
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
