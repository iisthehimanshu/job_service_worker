import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:data_repository/data_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:localization_engine/localization_engine.dart';

import 'job_notifications.dart';
import 'worker_configuration.dart';

/// One online worker: the Porter socket from Data_Repository, and a
/// LocalizationEngine that runs only while a position is needed.
///
/// While online the session listens to:
/// * `location-asked-<venue>`: on `{"message": "Send location"}` it starts
///   BLE + GPS scanning, waits for one position (see [askedFixWait]), posts
///   it to `update-locations-bulk` and stops scanning again.
/// * `service-alert-<userId>`: job offers, handed to [onServiceAlert].
///
/// After [answerJob] accepts a job, scanning runs continuously and every
/// position goes out on `send-tracking`, until the job is completed
/// ([endJob]), the requester cancels it (`job-canceled-<userId>`), or the
/// worker goes offline. Then scanning stops.
///
/// Runs in the foreground-service isolate (see `jobServiceWorkerOnStart`).
/// `DataRepository.init` must have completed there, with a signed-in user.
class WorkerSession {
  WorkerSession(this.config, {this.onServiceAlert, this.onJobCanceled, this.onJobStatusChange, this.onLocation});

  final WorkerConfiguration config;

  /// Called with each job offer's raw payload.
  final void Function(Map<String, dynamic> alert)? onServiceAlert;

  /// The requester canceled a job this worker held: its id, and the job as
  /// the server sent it (`requestedBy` filled in).
  final void Function(String jobId, Map<String, dynamic> job)? onJobCanceled;

  /// A job offered to this one was accepted by another worker or canceled
  /// by the requester (`job-status-change-<userId>`): its id and new status.
  final void Function(String jobId, JobStatus status)? onJobStatusChange;

  /// Called with every engine location that has a beacon or GPS fix, while
  /// scanning runs (for a job or a "Send location").
  final void Function(Map<String, dynamic> location)? onLocation;

  /// The message `location-asked-<venue>` carries when a position is wanted.
  static const sendLocationMessage = 'Send location';

  /// How long to wait before reconnecting after the server refused the
  /// handshake. socket.io retries dropped connections on its own, but not a
  /// refusal.
  static const retryDelay = Duration(seconds: 15);

  /// For "Send location": how long a GPS-only fix waits for a beacon fix
  /// before it is posted (BLE needs a few scan cycles; indoors the beacon
  /// position is the one that matters), and how long to wait for any fix
  /// before giving up.
  static const askedFixWait = (beacon: Duration(seconds: 10), any: Duration(seconds: 30));

  final _subs = <StreamSubscription<dynamic>>[];
  LocalizationEngine? _engine;
  StreamSubscription<dynamic>? _engineSub;
  Timer? _retry;
  Timer? _networkDebounce;
  List<ConnectivityResult>? _network;
  bool _stopped = false;
  bool _signedOut = false;

  /// The latest point from the running engine; null while it is stopped.
  Map<String, dynamic>? _latest;

  /// A "Send location" is waiting for its one position.
  bool _asking = false;
  Timer? _askBeaconTimer;
  Timer? _askGiveUpTimer;

  /// The accepted job; while set, scanning runs and positions stream on
  /// `send-tracking`.
  String? _activeJobId;

  // Counters for the log.
  int _locations = 0;
  int _asked = 0;
  int _posted = 0;
  int _tracked = 0;

  static void _log(String message) => debugPrint('[JobServiceWorker] $message');

  static String _kind(Map<String, dynamic> payload) =>
      (payload['pts'] as Map).containsKey('nb') ? 'beacon' : 'GPS';

  PorterRepository get _porter => DataRepository.instance.porter;

  Future<void> start() async {
    final porter = _porter;
    final repo = DataRepository.instance;

    _subs
      ..add(porter.socket.states.listen(_onSocketState))
      ..add(Connectivity().onConnectivityChanged.listen(_onNetwork, onError: (Object e) => _log('network watch failed: $e')))
      ..add(porter.socket.events(PorterEvents.locationAsked(config.venueName)).listen(_onLocationAsked))
      ..add(porter.worker.serviceAlerts.listen(_onServiceAlert))
      ..add(porter.worker.jobCanceled.listen(_onJobCanceled))
      ..add(porter.worker.jobStatusChanges.listen((c) {
        _log('offered job ${c.jobId} is now ${c.status.wire}');
        onJobStatusChange?.call(c.jobId, c.status);
      }))
      ..add(repo.authExpired.listen((_) {
        // A refused refresh can be the app having refreshed first; then the
        // store kept the app's new tokens and this worker is still signed in.
        if (repo.auth.isSignedIn) return;
        _signedOut = true;
        _retry?.cancel();
        _log('signed out (refresh token rejected); sign in again in the app');
      }));

    await _connect();
    // A job accepted in an earlier session (see resumeJob) needs scanning.
    if (!_stopped && _activeJobId != null) _startEngine();
  }

  Future<void> _connect() async {
    if (_stopped || _signedOut) return;
    _retry?.cancel();
    if (await _porter.socket.connect()) {
      _log('online: socket connected as ${_porter.socket.userId}, listening to '
          'location-asked-${config.venueName} and service-alert-${_porter.socket.userId}; '
          'not scanning until asked');
    } else {
      _log('socket not connected: ${_porter.socket.state.message}; retrying in ${retryDelay.inSeconds}s');
      _scheduleRetry();
    }
  }

  void _scheduleRetry() {
    if (_stopped || _signedOut) return;
    _retry?.cancel();
    _retry = Timer(retryDelay, () => unawaited(_connect()));
  }

  void _onSocketState(PorterConnectionState s) {
    if (s.status != PorterConnectionStatus.connecting) _log('socket ${s.status.name}${s.message == null ? '' : ': ${s.message}'}');
    if (s.status == PorterConnectionStatus.error) _scheduleRetry();
  }

  /// A new network (back online, or Wi-Fi <-> mobile) leaves the old
  /// connection dead, but neither side notices for ~45 s of missed pings.
  /// The server stops resending once it drops the old socket, so a message
  /// sent meanwhile (`job-canceled`) is lost unless a new socket has joined
  /// the user's room by then: reconnect now instead.
  void _onNetwork(List<ConnectivityResult> now) {
    final before = _network;
    _network = now;
    // Android reports a switch as a burst of changes; only the last counts.
    _networkDebounce?.cancel();
    if (!shouldReconnectOnNetworkChange(before, now)) return;
    _networkDebounce = Timer(const Duration(seconds: 1), () {
      _log('network changed (${now.map((r) => r.name).join('+')}); reconnecting');
      unawaited(_connect());
    });
  }

  // --- Scanning -------------------------------------------------------------

  void _startEngine() {
    if (_engine != null || _stopped) return;
    final beacons = config.beacons;
    final engine = _engine = LocalizationEngine(
      config.venueName,
      baseURL: config.dataConfig.baseUrl,
      beacons: beacons == null ? null : [for (final b in beacons) Beacon.fromJson(b)],
      localizationMode: config.mode,
      // Permissions and adapters were settled in the app before going
      // online; a background isolate can't show their dialogs.
      skipAdapterSetup: true,
      // Positions go out from here, under the worker's user id; the engine's
      // own tracker would send each again under the device id.
      reportTracking: false,
    );
    _locations = 0;
    _engineSub = engine.userLocation.listen(_onLocation, onError: (Object e) {
      _log('localization error: $e');
    });
    _log('scanning started (${config.mode.name}, ${beacons?.length ?? 0} beacons)');
  }

  /// Stops scanning unless a job or a pending "Send location" still needs it.
  Future<void> _stopEngineIfIdle() async {
    if (_activeJobId != null || _asking) return;
    final engine = _engine;
    if (engine == null) return;
    _engine = null;
    _latest = null;
    await _engineSub?.cancel();
    _engineSub = null;
    await engine.dispose();
    _log('scanning stopped');
  }

  void _onLocation(Map<String, dynamic> location) {
    _locations++;
    final userId = _porter.socket.userId;
    if (userId == null) {
      if (_locations % 30 == 1) _log('location ready but no user id yet (socket never connected)');
      return;
    }
    final payload = buildTrackingPayload(
      userId: userId,
      venueName: config.venueName,
      location: location,
    );
    if (payload == null) {
      if (_locations % 30 == 1) _log('no beacon or GPS fix yet ($_locations engine updates)');
      return;
    }
    if (_latest == null) _log('first fix (${_kind(payload)})');
    _latest = payload;
    onLocation?.call(location);
    if (_activeJobId != null) _track(payload);
    if (_asking) _offerAskedFix(payload);
  }

  // --- "Send location" --------------------------------------------------------

  void _onLocationAsked(Object? data) {
    final message = data is Map ? data['message'] : null;
    if (message != sendLocationMessage) {
      _log('location-asked-${config.venueName} heard without "$sendLocationMessage": $data');
      return;
    }
    _asked++;
    // Scanning for a job: the latest position is current.
    if (_activeJobId != null && _latest != null) {
      _log('"$sendLocationMessage" #$_asked: tracking a job, posting the latest position');
      unawaited(_post(_latest!));
      return;
    }
    if (_asking) {
      _log('"$sendLocationMessage" #$_asked: already locating');
      return;
    }
    _log('"$sendLocationMessage" #$_asked: locating once');
    _asking = true;
    _askGiveUpTimer = Timer(askedFixWait.any, () {
      _log('"$sendLocationMessage": no position in ${askedFixWait.any.inSeconds}s; nothing posted');
      unawaited(_finishAsk());
    });
    _startEngine();
  }

  /// Posts a beacon fix at once; a GPS-only fix waits up to
  /// [askedFixWait].beacon for a beacon fix, then goes out as it is.
  void _offerAskedFix(Map<String, dynamic> payload) {
    if (_kind(payload) == 'beacon' || config.mode == LocalizationMode.onlyGps) {
      unawaited(_finishAsk(payload));
      return;
    }
    _askBeaconTimer ??= Timer(askedFixWait.beacon, () {
      final latest = _latest;
      _log('"$sendLocationMessage": no beacon fix in ${askedFixWait.beacon.inSeconds}s; '
          '${latest == null ? 'nothing' : 'GPS'} posted');
      unawaited(_finishAsk(latest));
    });
  }

  Future<void> _finishAsk([Map<String, dynamic>? payload]) async {
    if (!_asking) return;
    _asking = false;
    _askBeaconTimer?.cancel();
    _askBeaconTimer = null;
    _askGiveUpTimer?.cancel();
    _askGiveUpTimer = null;
    if (payload != null) await _post(payload);
    await _stopEngineIfIdle();
  }

  /// Posts one position to `update-locations-bulk`.
  Future<void> _post(Map<String, dynamic> payload) async {
    final ok = await _porter.worker.uploadLocations([payload]);
    if (ok) {
      _posted++;
      _log('update-locations-bulk #$_posted ok (${_kind(payload)})');
    } else {
      _log('update-locations-bulk failed (${_kind(payload)})');
    }
  }

  // --- Jobs -------------------------------------------------------------------

  void _onServiceAlert(ServiceAlert alert) {
    _log('service alert: job ${alert.job.id} (step ${alert.searchStep})');
    onServiceAlert?.call(alert.job.raw);
  }

  void _onJobCanceled(JobUpdate update) {
    final id = update.job.id;
    if (id == _activeJobId) {
      _log('job $id canceled by the requester; send-tracking stopped after $_tracked');
      _activeJobId = null;
      unawaited(_stopEngineIfIdle());
    } else {
      _log('job $id canceled by the requester');
    }
    onJobCanceled?.call(id, update.job.raw);
  }

  /// Accepts [jobId]; [JobAnswer.ignore] only logs (the service tells the
  /// server, see `_answerJob`). On a successful accept,
  /// scanning starts (or keeps running) and every position goes out on
  /// `send-tracking`.
  Future<PorterJobResult> answerJob(String jobId, JobAnswer answer) async {
    if (answer == JobAnswer.ignore) {
      _log('ignored job $jobId');
      return const PorterJobResult(success: true, message: 'Ignored');
    }
    final result = await _porter.worker.acceptJob(jobId);
    _log('accept job $jobId: ${result.success ? 'ok' : 'failed: ${result.message}'}');
    if (result.success) {
      _activeJobId = jobId;
      _tracked = 0;
      _startEngine();
      final latest = _latest;
      if (latest != null) _track({...latest, 't': DateTime.now().millisecondsSinceEpoch});
    }
    return result;
  }

  /// Continues `send-tracking` for [jobId], accepted in an earlier session
  /// and not finished. Call before [start].
  void resumeJob(String jobId) {
    _activeJobId = jobId;
    _log('resuming send-tracking for accepted job $jobId');
  }

  /// [jobId] is done (completed from the app): stop `send-tracking` and
  /// scanning.
  void endJob(String jobId) {
    if (jobId != _activeJobId) return;
    _activeJobId = null;
    _log('job $jobId done; send-tracking stopped after $_tracked');
    unawaited(_stopEngineIfIdle());
  }

  void _track(Map<String, dynamic> payload) {
    if (!_porter.worker.sendTracking(payload)) return;
    _tracked++;
    if (_tracked == 1 || _tracked % 60 == 0) {
      _log('send-tracking #$_tracked for job $_activeJobId (${_kind(payload)})');
    }
  }

  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _retry?.cancel();
    _askBeaconTimer?.cancel();
    _askGiveUpTimer?.cancel();
    _networkDebounce?.cancel();
    _asking = false;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await _engineSub?.cancel();
    await _engine?.dispose();
    _engine = null;
    _porter.socket.disconnect();
    _log('offline: session stopped ($_asked asked, $_posted posted, $_tracked tracked)');
  }
}

/// Whether a change of network from [before] to [now] needs a fresh socket:
/// any change while online. The first report ([before] null) is the network
/// the session started on.
@visibleForTesting
bool shouldReconnectOnNetworkChange(List<ConnectivityResult>? before, List<ConnectivityResult> now) =>
    before != null && !now.contains(ConnectivityResult.none) && !listEquals(before, now);

/// The tracking payload for one engine location, in the shape
/// localization_engine's own tracker sends and the backend's
/// `update-locations-bulk` (and `send-tracking`) handler reads: `{id, t, buildingId, pts: {nb, gp}}`, each
/// point `[x, y, lat, lon, floor, source]` with the coordinates written as
/// digits without the dot (the server puts it back).
///
/// `id` is the worker's user id: the job service looks workers up by it, and
/// requesters follow `device-tracking-<workerId>`.
///
/// Null when the location has neither a beacon nor a GPS fix.
@visibleForTesting
Map<String, dynamic>? buildTrackingPayload({
  required String userId,
  required String venueName,
  required Map<String, dynamic> location,
}) {
  final beacon = location['beaconLocation'] as Map?;
  final gps = location['gpsLocation'] as Map?;
  if (beacon == null && gps == null) return null;

  // The server puts the dot back after the first two digits, so 8.5 goes as
  // "085": as a number the leading zero would be lost and it would read 85.
  Object? digits(Object? v) {
    if (v is! num) return null;
    final d = v.toString().replaceAll('.', '');
    return v >= 0 && v < 10 ? '0$d' : int.tryParse(d);
  }
  final floor = beacon?['floor'] as int?;

  final pts = <String, dynamic>{
    if (beacon != null)
      'nb': [
        (beacon['x'] as num?)?.round(),
        (beacon['y'] as num?)?.round(),
        digits(beacon['latitude']),
        digits(beacon['longitude']),
        floor,
        1,
      ],
    if (gps != null)
      'gp': [null, null, digits(gps['latitude']), digits(gps['longitude']), floor ?? 0, 2],
  };
  return {
    'id': userId,
    't': DateTime.now().millisecondsSinceEpoch,
    'buildingId': venueName,
    'pts': pts,
  };
}
