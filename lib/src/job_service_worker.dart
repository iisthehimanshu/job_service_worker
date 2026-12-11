import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:data_repository/data_repository.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:localization_engine/localization_engine.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'job_notifications.dart';
import 'job_place.dart';
import 'ui/job_places.dart' show jobCanceledMessage, jobId, jobVenue;
import 'shared_auth_store.dart';
import 'worker_configuration.dart';
import 'worker_location.dart';
import 'worker_session.dart';

const _configKey = 'job_service_worker.configuration';

/// The job this worker accepted and hasn't finished, as JSON. Written by the
/// service, read by the app.
const _activeJobKey = 'job_service_worker.activeJob';
const _notificationId = 7311;

// Messages between the app and the service isolate.
const _evStop = 'job_service_worker.stop';
const _evTokens = 'job_service_worker.tokens';

/// App → service: read the saved configuration again and start a new session
/// in place (the service is already running).
const _evRestart = 'job_service_worker.restart';

/// Service → app: a session is running with the configuration saved at
/// [_configKey]. The reply to a start or a restart.
const _evStarted = 'job_service_worker.started';

/// App → service, answered with [_evPong]: is the service's Dart side alive?
const _evPing = 'job_service_worker.ping';
const _evPong = 'job_service_worker.pong';

/// Service → app: a job offer (`service-alert-<userId>`), its raw payload.
const _evServiceAlert = 'job_service_worker.serviceAlert';

/// Service → app: the requester canceled a job this worker held;
/// `{job: {...}}`, sent before the active job is cleared.
const _evJobCanceled = 'job_service_worker.jobCanceled';

/// Service → app: an offered job was accepted by another worker or
/// canceled; `{jobId, status}` with the server's status (`ASSIGNED`, ...).
const _evJobStatusChange = 'job_service_worker.jobStatusChange';

/// Service → app: the accepted job changed; `{job: {...}}` or `{job: null}`.
const _evActiveJob = 'job_service_worker.activeJob';

/// App → service: the app completed `{jobId}`; stop tracking for it.
const _evJobDone = 'job_service_worker.jobDone';

/// Service → app: the worker's position, a [WorkerLocation] as JSON.
const _evLocation = 'job_service_worker.location';

/// App → service: answer a job offer, `{jobId, answer: accept|ignore}`.
/// Answered with [_evJobAnswered].
const _evAnswerJob = 'job_service_worker.answerJob';

/// Service → app: `{jobId, answer, success, message}`.
const _evJobAnswered = 'job_service_worker.jobAnswered';

/// App → service: `{jobId}`, remove an offer's notification without
/// answering it.
const _evDismissOffer = 'job_service_worker.dismissOffer';

/// How long the service gets to report [_evStarted]. Its boot (engine,
/// plugins, Hive, Data_Repository) takes about a second.
const _startTimeout = Duration(seconds: 15);

void _log(String message) => debugPrint('[JobServiceWorker] $message');

/// What [JobServiceWorker.requestPermissions] got.
class WorkerPermissions {
  const WorkerPermissions({required this.backgroundLocation, required this.notifications});

  /// "Allow all the time". Without it Android still lets the service locate
  /// (it is started from the foreground), but some OEMs stop it sooner.
  final bool backgroundLocation;

  /// Android 13+. Without it the service runs, but its notification is
  /// hidden (it only shows in the task manager).
  final bool notifications;
}

/// The Porter worker's online mode.
///
/// While online it keeps Data_Repository's Porter socket connected as the
/// signed-in worker, listening to `location-asked-<venue>` and
/// `service-alert-<userId>`, and computes the worker's position with
/// LocalizationEngine. When `location-asked-<venue>` carries
/// `{"message": "Send location"}`, the latest position is posted to
/// `update-locations-bulk`; job offers come out of [serviceAlerts]. All of
/// it runs in an Android foreground service with a notification, so it
/// continues with the app in the background or swiped away. Android only.
///
/// ```dart
/// await Hive.initFlutter();
/// await DataRepository.init(config, auth: await JobServiceWorker.authStore());
/// await DataRepository.instance.auth.signIn(username: u, password: p);
/// await JobServiceWorker.goOnline(venueName: 'DEPwd');
/// await JobServiceWorker.goOffline();
/// ```
///
/// Only one flutter_background_service configuration exists per app, so
/// don't run localization_engine's LocalizationBackgroundService alongside.
class JobServiceWorker {
  JobServiceWorker._();

  static SharedAuthStore? _authStore;
  static StreamSubscription<Map<String, dynamic>?>? _tokensSub;

  /// Sets the app up for the worker: Hive, and DataRepository on [config]'s
  /// server with the token store the service shares ([authStore]). Call
  /// once in `main`, before `runApp`. When the app already set DataRepository
  /// up itself, it's left as it is: it must have been given [authStore].
  static Future<void> init(DataConfig config) async {
    WidgetsFlutterBinding.ensureInitialized();
    await Hive.initFlutter();
    if (DataRepository.isReady) {
      if (_authStore == null) {
        _log('DataRepository was set up without JobServiceWorker.authStore(); the service will not see the sign-in');
      }
      return;
    }
    await DataRepository.init(config, auth: await authStore());
  }

  /// The token store to give `DataRepository.init` in the app. The service
  /// shares it (see [SharedAuthStore]); with another store the service can't
  /// see the user's sign-in.
  static Future<SharedAuthStore> authStore() async {
    final store = _authStore ??= await SharedAuthStore.open();
    store.onSaved = (access, refresh) =>
        FlutterBackgroundService().invoke(_evTokens, {'access': access, 'refresh': refresh});
    // A refresh in the service hands the new pair over.
    _tokensSub ??= FlutterBackgroundService().on(_evTokens).listen((data) {
      store.adopt(data?['access'] as String?, data?['refresh'] as String?);
    });
    return store;
  }

  /// Whether the service is running, also when it was started before the
  /// app was last opened.
  static Future<bool> get isOnline => FlutterBackgroundService().isRunning();

  /// Job offers heard by the service (`service-alert-<userId>`), as the
  /// server sent them. Only while the app's isolate is alive; the service
  /// hears them either way.
  static Stream<Map<String, dynamic>> get serviceAlerts => FlutterBackgroundService()
      .on(_evServiceAlert)
      .where((data) => data != null)
      .map((data) => Map<String, dynamic>.from(data!));

  /// Jobs this worker held that the requester canceled (`job-canceled`), as
  /// the server sent them, merged over the saved [activeJob]. Only while the
  /// app's isolate is alive; the service also shows a notification.
  static Stream<Map<String, dynamic>> get jobCancellations => FlutterBackgroundService()
      .on(_evJobCanceled)
      .where((data) => data?['job'] is Map)
      .map((data) => Map<String, dynamic>.from(data!['job'] as Map));

  /// Offered jobs another worker accepted ([JobStatus.assigned]) or the
  /// requester canceled ([JobStatus.canceled]) (`job-status-change`), so
  /// their offer can be dismissed. Only while the app's isolate is alive;
  /// the service also removes the offer's notification.
  static Stream<({String jobId, JobStatus status})> get jobStatusChanges => FlutterBackgroundService()
      .on(_evJobStatusChange)
      .where((data) => data?['jobId'] is String)
      .map((data) => (jobId: data!['jobId'] as String, status: JobStatus.fromWire(data['status'])));

  /// The job this worker accepted (from the job-offer notification) and
  /// hasn't completed, as the server sent it (`_id`, `sourceId`,
  /// `destinationId`, `venueName`, `jobType`, ...). Null when there is none.
  /// Kept while offline too: the job stays assigned on the server.
  static Future<Map<String, dynamic>?> get activeJob async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final encoded = prefs.getString(_activeJobKey);
    return encoded == null ? null : Map<String, dynamic>.from(jsonDecode(encoded) as Map);
  }

  /// The worker's positions while the service is scanning: continuously
  /// while a job is accepted, otherwise only while answering a "Send
  /// location". About one a second; only while the app's isolate is alive.
  static Stream<WorkerLocation> get locations => FlutterBackgroundService()
      .on(_evLocation)
      .where((data) => data != null)
      .map((data) => WorkerLocation.fromJson(Map<String, dynamic>.from(data!)));

  /// The venue and localization mode the worker last went online with, while
  /// online; null while offline.
  static Future<({String venueName, LocalizationMode mode})?> get onlineSettings async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final encoded = prefs.getString(_configKey);
    if (encoded == null) return null;
    final config = WorkerConfiguration.fromJson(Map<String, dynamic>.from(jsonDecode(encoded) as Map));
    return (venueName: config.venueName, mode: config.mode);
  }

  /// Accepts or ignores the offered job [jobId] from the app, the same as
  /// the Accept / Ignore buttons on its notification. The service accepts
  /// over its Porter socket, so the worker must be online. On a successful
  /// accept the service starts sharing the worker's location and
  /// [activeJobChanges] reports the job.
  ///
  /// [JobAnswer.ignore] returns at once and always succeeds: the service
  /// removes the offer's notification and tells the server in the
  /// background (a refusal is only logged).
  static Future<PorterJobResult> answerJob(String jobId, JobAnswer answer) async {
    final service = FlutterBackgroundService();
    final running = await service.isRunning();
    if (answer == JobAnswer.ignore) {
      if (running) service.invoke(_evAnswerJob, {'jobId': jobId, 'answer': answer.name});
      return const PorterJobResult(success: true, message: 'Ignored');
    }
    if (!running) return const PorterJobResult.failure('You are offline');
    final reply = service
        .on(_evJobAnswered)
        .where((data) => data?['jobId'] == jobId && data?['answer'] == answer.name)
        .first
        .timeout(const Duration(seconds: 20));
    service.invoke(_evAnswerJob, {'jobId': jobId, 'answer': answer.name});
    try {
      final data = await reply;
      return data?['success'] == true
          ? PorterJobResult(success: true, message: data?['message'] as String?)
          : PorterJobResult.failure(data?['message'] as String? ?? 'Could not ${answer.name} the job');
    } on TimeoutException {
      return PorterJobResult.failure('No answer from the location service; try again');
    }
  }

  /// Removes the offer [jobId]'s notification without answering it, e.g.
  /// for the other queued offers once one is accepted.
  static Future<void> dismissOffer(String jobId) async {
    final service = FlutterBackgroundService();
    if (await service.isRunning()) service.invoke(_evDismissOffer, {'jobId': jobId});
  }

  /// Changes to [activeJob] made by the service while the app's isolate is
  /// alive: the job after an accept, null after a cancel.
  static Stream<Map<String, dynamic>?> get activeJobChanges => FlutterBackgroundService()
      .on(_evActiveJob)
      .map((data) => data?['job'] is Map ? Map<String, dynamic>.from(data!['job'] as Map) : null);

  /// Marks [activeJob] delivered with Data_Repository's
  /// `porter.worker.completeJob`, over REST from the app, so it works online
  /// or offline. The server only completes a job [pickUpJob] marked
  /// `PICKED`. On success the service stops sending `send-tracking` and
  /// [activeJob] is cleared.
  static Future<PorterJobResult> completeJob() async {
    final job = await activeJob;
    final id = job == null ? null : jobId(job);
    if (id == null) return const PorterJobResult.failure('No accepted job');
    final result = await DataRepository.instance.porter.worker.completeJob(id, via: PorterChannel.http);
    _log('complete job $id: ${result.success ? 'ok' : 'failed: ${result.message}'}');
    if (result.success) {
      await _saveActiveJob(null);
      FlutterBackgroundService().invoke(_evJobDone, {'jobId': id});
    }
    return result;
  }

  /// Marks [activeJob] picked up with Data_Repository's
  /// `porter.worker.pickJob`, over REST from the app: the job becomes
  /// `PICKED` and the requester hears `job-picked-up`. Needed before
  /// [completeJob].
  static Future<PorterJobResult> pickUpJob() async {
    final job = await activeJob;
    final id = job == null ? null : jobId(job);
    if (job == null || id == null) return const PorterJobResult.failure('No accepted job');
    final result = await DataRepository.instance.porter.worker.pickJob(id, via: PorterChannel.http);
    _log('pick up job $id: ${result.success ? 'ok' : 'failed: ${result.message}'}');
    if (result.success) await _saveActiveJob({...job, ...?result.job?.raw, 'status': JobStatus.picked.wire});
    return result;
  }

  /// Forgets [activeJob] without telling the server, and stops sharing the
  /// worker's location for it. For a job the server no longer lets this
  /// worker act on, e.g. one canceled while the worker was offline (the
  /// `job-canceled` push is not sent again).
  static Future<void> dropActiveJob() async {
    final job = await activeJob;
    final id = job == null ? null : jobId(job);
    await _saveActiveJob(null);
    if (id != null) FlutterBackgroundService().invoke(_evJobDone, {'jobId': id});
    _log('dropped job $id on this phone');
  }

  /// Asks for everything the service needs, from the app's foreground: the
  /// adapters for [mode] (location, Bluetooth, GPS and Bluetooth switched
  /// on; throws `AdapterException` if any is refused), then background
  /// location and notifications, which are optional.
  static Future<WorkerPermissions> requestPermissions({
    LocalizationMode mode = LocalizationMode.bothGPSandBLE,
  }) async {
    await prepareLocalizationAdapters(mode);

    // Android 11+ only grants this on the settings page ("Allow all the
    // time"); permission_handler opens it.
    final background = await Permission.locationAlways.isGranted ||
        await Permission.locationAlways.request().isGranted;

    // Android 13+; earlier versions report it granted.
    final notifications = await Permission.notification.isGranted ||
        await Permission.notification.request().isGranted;
    return WorkerPermissions(backgroundLocation: background, notifications: notifications);
  }

  /// Goes online for [venueName], replacing a session already running.
  ///
  /// Needs a ready DataRepository with a signed-in user, set up with
  /// [authStore]. Asks for permissions first (see [requestPermissions]);
  /// call from the foreground.
  static Future<WorkerPermissions> goOnline({
    required String venueName,
    LocalizationMode mode = LocalizationMode.bothGPSandBLE,
  }) async {
    if (!Platform.isAndroid) throw UnsupportedError('JobServiceWorker runs on Android only');
    final venue = venueName.trim();
    if (venue.isEmpty) throw ArgumentError.value(venueName, 'venueName', 'Must not be empty');
    if (!DataRepository.isReady) {
      throw StateError('DataRepository.init has not completed');
    }
    final repo = DataRepository.instance;
    if (!repo.auth.isSignedIn) throw StateError('Sign in before going online');
    if (_authStore == null) {
      // The service reads its tokens from that store and would find none.
      debugPrint('[JobServiceWorker] DataRepository was not given JobServiceWorker.authStore()');
    }

    final permissions = await requestPermissions(mode: mode);

    final config = WorkerConfiguration(
      dataConfig: repo.config,
      venueName: venue,
      mode: mode,
      beacons: mode == LocalizationMode.onlyGps ? null : await _beacons(repo, venue),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_configKey, jsonEncode(config.toJson()));

    try {
      await _startOrRestart(config);
    } catch (_) {
      // A service whose isolate wakes up later must not go online while the
      // app has reported failure: with nothing saved, it stops itself.
      await prefs.remove(_configKey);
      rethrow;
    }
    return permissions;
  }

  static Future<void> _startOrRestart(WorkerConfiguration config) async {
    final venue = config.venueName;
    final service = FlutterBackgroundService();
    if (await service.isRunning()) {
      // Restart the session inside the running service. Stopping it and
      // starting a new one races: Android may hand back the old service,
      // which never runs the start code again.
      if (!await _isAlive(service)) throw _stuck();
      _log('service running; restarting its session for $venue');
      await _awaitStarted(service, () => service.invoke(_evRestart));
      return;
    }

    final configured = await service.configure(
      androidConfiguration: AndroidConfiguration(
        onStart: jobServiceWorkerOnStart,
        autoStart: false,
        autoStartOnBoot: false,
        isForegroundMode: true,
        initialNotificationTitle: 'You are online',
        initialNotificationContent: 'Waiting for job requests; location is shared only when asked or on a job',
        foregroundServiceNotificationId: _notificationId,
        foregroundServiceTypes: const [
          AndroidForegroundType.location,
          AndroidForegroundType.connectedDevice,
        ],
      ),
      // Required by the plugin's API; never used, the package is Android only.
      iosConfiguration: IosConfiguration(autoStart: false),
    );
    if (!configured) throw StateError('Could not configure the worker service');
    _log('starting service for $venue');
    await _awaitStarted(service, () async {
      if (!await service.startService()) throw StateError('Could not start the worker service');
    });
  }

  /// Goes offline: stops the service and waits until Android has removed it.
  ///
  /// Throws if the service is still there after 10 s: its Dart side isn't
  /// running, so it can't act on the request (see [goOnline]).
  static Future<void> goOffline() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_configKey);
    final service = FlutterBackgroundService();
    if (!await service.isRunning()) return;
    _log('stopping service');
    service.invoke(_evStop);
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (await service.isRunning()) {
      if (DateTime.now().isAfter(deadline)) throw _stuck();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    _log('service stopped');
  }

  /// Runs [trigger] and waits for the service to report a running session.
  static Future<void> _awaitStarted(FlutterBackgroundService service, FutureOr<void> Function() trigger) async {
    // Subscribed before the trigger, so a fast reply isn't missed.
    final started = service.on(_evStarted).first.timeout(_startTimeout, onTimeout: () => throw _stuck());
    await trigger();
    await started;
    _log('service reports its session running');
  }

  /// Whether the service's Dart side answers.
  static Future<bool> _isAlive(FlutterBackgroundService service) async {
    final pong = service.on(_evPong).first;
    service.invoke(_evPing);
    try {
      await pong.timeout(const Duration(seconds: 3));
      return true;
    } on TimeoutException {
      return false;
    }
  }

  /// The service exists but its Dart side never ran: seen when the app was
  /// started from a debugger, whose isolate pause can hold the service's
  /// isolate. Only killing the process clears it.
  static StateError _stuck() => StateError(
      'The location service started but is not running. Close the app '
      '(swipe it away or force-stop it) and go online again.');

  /// The venue's beacons, cache-first, as the backend sent them.
  static Future<List<Map<String, dynamic>>> _beacons(DataRepository repo, String venue) async {
    final cached = repo.venue.cached(VenueData.venueBeacons, venue);
    final list = cached is List && cached.isNotEmpty
        ? cached
        : await repo.venue.fetch(VenueData.venueBeacons, venue);
    if (list is! List || list.isEmpty) {
      throw StateError('No beacons for $venue; use LocalizationMode.onlyGps or check the venue name');
    }
    return [for (final b in list) Map<String, dynamic>.from(b as Map)];
  }
}

// ---------------------------------------------------------------------------
// The service isolate (Android).

WorkerSession? _session;
JobNotifications? _notifications;
ServiceInstance? _service;

Future<void> _saveActiveJob(Map<String, dynamic>? job) async {
  final prefs = await SharedPreferences.getInstance();
  if (job == null) {
    await prefs.remove(_activeJobKey);
  } else {
    await prefs.setString(_activeJobKey, jsonEncode(job));
  }
}

/// Saves the accepted job (or clears it) and tells the app.
Future<void> _setActiveJob(Map<String, dynamic>? job) async {
  await _saveActiveJob(job);
  _service?.invoke(_evActiveJob, {'job': job});
}

@pragma('vm:entry-point')
Future<void> jobServiceWorkerOnStart(ServiceInstance service) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  _log('service isolate started');
  _service = service;

  // Answer pings and stop requests before anything slow, so the app can
  // always tell this isolate is alive.
  service.on(_evPing).listen((_) => service.invoke(_evPong));
  service.on(_evStop).listen((_) async {
    _log('stop requested');
    await _session?.stop();
    _session = null;
    await _notifications?.close();
    _notifications = null;
    await service.stopSelf();
  });

  // Hive in a directory of its own: the app's isolate has the default one's
  // boxes open, and a box must not be open in two isolates.
  final dir = await getApplicationSupportDirectory();
  Hive.init('${dir.path}/job_service_worker');

  final config = await _readConfig();
  if (config == null) {
    // Stopped, or restarted by Android after a stop.
    _log('no configuration saved; stopping');
    await service.stopSelf();
    return;
  }

  final store = await SharedAuthStore.open();
  store.onSaved = (access, refresh) => service.invoke(_evTokens, {'access': access, 'refresh': refresh});
  service.on(_evTokens).listen((data) => store.adopt(data?['access'] as String?, data?['refresh'] as String?));

  await DataRepository.init(config.dataConfig, auth: store);
  try {
    _notifications = await JobNotifications.open(_answerJob);
  } catch (e) {
    _log('job notifications unavailable: $e');
  }
  _log('data repository ready (${config.dataConfig.baseUrl}), signed in: ${DataRepository.instance.auth.isSignedIn}');

  service.on(_evJobDone).listen((data) {
    final jobId = data?['jobId'];
    if (jobId is! String) return;
    _session?.endJob(jobId);
    unawaited(_notifications?.showResult(jobId, 'Job delivered', 'Job $jobId is complete.'));
  });

  service.on(_evAnswerJob).listen((data) async {
    final jobId = data?['jobId'];
    final answer = JobAnswer.values.where((a) => a.name == data?['answer']).firstOrNull;
    if (jobId is! String || answer == null) return;
    final result = await _answerJob(jobId, answer);
    service.invoke(_evJobAnswered, {
      'jobId': jobId,
      'answer': answer.name,
      'success': result.success,
      'message': result.message,
    });
  });

  service.on(_evDismissOffer).listen((data) {
    final jobId = data?['jobId'];
    if (jobId is String) unawaited(_notifications?.dismiss(jobId));
  });

  service.on(_evRestart).listen((_) async {
    final next = await _readConfig();
    if (next == null) return;
    // The server or key can change with the configuration.
    DataRepository.instance.configure(next.dataConfig);
    await _startSession(service, next);
  });

  await _startSession(service, config);
}

Future<WorkerConfiguration?> _readConfig() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  final encoded = prefs.getString(_configKey);
  if (encoded == null) return null;
  return WorkerConfiguration.fromJson(Map<String, dynamic>.from(jsonDecode(encoded) as Map));
}

/// Shows the offer's notification with the places' names.
Future<void> _showOffer(Map<String, dynamic> alert, String fallbackVenue) async {
  final places = await _offerPlaces(alert, fallbackVenue);
  await _notifications?.showOffer(alert, pickup: places.pickup, destination: places.destination);
}

/// Replaces the job's notification with who canceled it and the trip.
Future<void> _showCanceled(String jobId, Map<String, dynamic> job, String fallbackVenue) async {
  final places = await _offerPlaces(job, fallbackVenue);
  await _notifications?.showResult(
    jobId,
    'Job canceled',
    jobCanceledMessage(job, pickup: places.pickup, destination: places.destination),
  );
}

/// A job's places, looked up in the venue's map data (the cached copy, else
/// the network without storing: the app isolate owns the cache). Nulls,
/// and the ids show, when that takes over 5 s or fails.
Future<({JobPlace? pickup, JobPlace? destination})> _offerPlaces(
  Map<String, dynamic> job,
  String fallbackVenue,
) async {
  try {
    final venueName = jobVenue(job, fallbackVenue);
    final venue = DataRepository.instance.venue;
    final data = venue.cached(VenueData.venueGeoJson, venueName) ??
        await venue.fetch(VenueData.venueGeoJson, venueName, store: false).timeout(const Duration(seconds: 5));
    if (data is Map) {
      final response = Map<String, dynamic>.from(data);
      return (
        pickup: JobPlace.fromGeoJson(response, '${job['sourceId']}'),
        destination: JobPlace.fromGeoJson(response, '${job['destinationId']}'),
      );
    }
  } catch (e) {
    _log('place names not found: $e');
  }
  return (pickup: null, destination: null);
}

/// Replaces the running session with one for [config] and tells the app.
Future<void> _startSession(ServiceInstance service, WorkerConfiguration config) async {
  await _session?.stop();
  final session = _session = WorkerSession(
    config,
    onServiceAlert: (alert) {
      service.invoke(_evServiceAlert, alert);
      unawaited(_showOffer(alert, config.venueName));
    },
    onJobStatusChange: (id, status) {
      service.invoke(_evJobStatusChange, {'jobId': id, 'status': status.wire});
      unawaited(_notifications?.dismiss(id));
    },
    onLocation: (location) {
      final position = WorkerLocation.fromEngine(location);
      if (position != null) service.invoke(_evLocation, position.toJson());
    },
    onJobCanceled: (id, canceled) async {
      final active = await JobServiceWorker.activeJob;
      final held = active != null && jobId(active) == id;
      final job = {if (held) ...active, ...canceled};
      service.invoke(_evJobCanceled, {'job': job});
      unawaited(_showCanceled(id, job, config.venueName));
      if (held) await _setActiveJob(null);
    },
  );
  final active = await JobServiceWorker.activeJob;
  final activeId = active == null ? null : jobId(active);
  if (activeId != null) session.resumeJob(activeId);
  // Reported before the socket and engine finish starting: those wait on
  // the network and the radios, and the session retries on its own.
  service.invoke(_evStarted, {'venueName': config.venueName});
  _log('session starting for ${config.venueName} (${config.mode.name})');
  try {
    await session.start();
  } catch (e, st) {
    _log('session failed to start: $e\n$st');
  }
}

/// A tap on Accept / Ignore in a job-offer notification, or the same from
/// the app. Ignore shows nothing: the offer goes away and the server is
/// told.
Future<PorterJobResult> _answerJob(String jobId, JobAnswer answer) async {
  if (answer == JobAnswer.ignore) {
    await _notifications?.dismiss(jobId);
    final result = await DataRepository.instance.porter.worker.ignoreJob(jobId);
    _log('job $jobId ignored${result.success ? '' : '; server refused: ${result.message}'}');
    return result;
  }
  final session = _session;
  if (session == null) return const PorterJobResult.failure('You are offline');
  final result = await session.answerJob(jobId, answer);
  if (result.success) {
    await _setActiveJob({'_id': jobId, ...?result.job?.raw});
  }
  await _notifications?.showResult(
    jobId,
    result.success ? 'Job accepted' : 'Could not accept the job',
    result.success ? 'Sharing your live location with the requester.' : (result.message ?? 'Job $jobId'),
  );
  return result;
}
