import 'dart:async';

import 'package:data_repository/data_repository.dart';
import 'package:flutter/material.dart';
import 'package:localization_engine/localization_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../job_notifications.dart';
import '../job_place.dart';
import '../job_service_worker.dart';
import '../worker_readiness.dart';
import 'active_job_view.dart';
import 'job_delivered_view.dart';
import 'job_offer_view.dart';
import 'job_queue_view.dart';
import 'job_places.dart';
import 'worker_home_parts.dart';
import 'worker_sign_in_view.dart';
import 'worker_style.dart';

/// The whole worker app in one widget: sign-in, going online and offline
/// with the phone's ready checks, job offers, the accepted job on the map,
/// and the delivered screen. Put it anywhere under the app's
/// `MaterialApp`, e.g. as `home`, after `JobServiceWorker.init` in `main`:
///
/// ```dart
/// await JobServiceWorker.init(config);
/// runApp(const MaterialApp(home: JobWorkerScreen()));
/// ```
///
/// It brings its own look ([workerTheme]) whatever the app's theme is.
class JobWorkerScreen extends StatefulWidget {
  const JobWorkerScreen({
    super.key,
    this.defaultVenueName,
    this.appId = 'cms',
  });

  /// Prefills the venue field on home, until the worker has gone online
  /// somewhere: then their last venue is shown.
  final String? defaultVenueName;

  /// The `appId` the built-in sign-in sends.
  final String appId;

  @override
  State<JobWorkerScreen> createState() => _JobWorkerScreenState();
}

const _lastVenueKey = 'job_service_worker.lastVenue';
const _lastModeKey = 'job_service_worker.lastMode';

class _JobWorkerScreenState extends State<JobWorkerScreen> with WidgetsBindingObserver {
  late final _venue = TextEditingController(text: widget.defaultVenueName ?? '');
  LocalizationMode _mode = LocalizationMode.bothGPSandBLE;

  bool _online = false;
  bool _switching = false;
  String? _message;
  WorkerReadiness? _readiness;

  /// Offers waiting for an answer, oldest first; the first one is on screen.
  final _offers = <Map<String, dynamic>>[];

  /// The list of every waiting offer is open (see [JobQueueView]).
  bool _showQueue = false;
  Map<String, dynamic>? _activeJob;
  Map<String, dynamic>? _deliveredJob;
  StreamSubscription<Map<String, dynamic>>? _alerts;
  StreamSubscription<Map<String, dynamic>?>? _activeJobs;
  StreamSubscription<Map<String, dynamic>>? _cancellations;
  StreamSubscription<({String jobId, JobStatus status})>? _statusChanges;
  StreamSubscription<void>? _authExpired;

  String get _venueName => _venue.text.trim();

  @override
  void initState() {
    super.initState();
    _alerts = JobServiceWorker.serviceAlerts.listen(_onOffer);
    // Accepted from the notification, maybe while the app was closed.
    _activeJobs = JobServiceWorker.activeJobChanges.listen((j) {
      if (!mounted) return;
      setState(() {
        _activeJob = j;
        if (j != null) _clearOffers();
      });
    });
    _cancellations = JobServiceWorker.jobCancellations.listen(_onCanceled);
    _statusChanges = JobServiceWorker.jobStatusChanges.listen(_onStatusChange);
    _authExpired = DataRepository.instance.authExpired.listen((_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addObserver(this);
    _restore();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  /// The worker's last venue and mode, then [_refresh].
  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    final venue = prefs.getString(_lastVenueKey);
    final mode = LocalizationMode.values.asNameMap()[prefs.getString(_lastModeKey)];
    if (!mounted) return;
    setState(() {
      if (venue != null && venue.isNotEmpty) _venue.text = venue;
      if (mode != null) _mode = mode;
    });
    await _refresh();
  }

  /// Reads what may have changed while the app was away: online (the
  /// service may still run from before), the accepted job, the ready checks.
  Future<void> _refresh() async {
    final online = await JobServiceWorker.isOnline;
    final settings = await JobServiceWorker.onlineSettings;
    final job = await JobServiceWorker.activeJob;
    if (!mounted) return;
    setState(() {
      _online = online;
      if (online && settings != null) {
        _venue.text = settings.venueName;
        _mode = settings.mode;
      }
      _activeJob = job;
      if (job != null || !online) _clearOffers();
    });
    await _checkReadiness();
  }

  Future<void> _checkReadiness() async {
    final r = await WorkerReadiness.check(_mode);
    if (mounted) setState(() => _readiness = r);
  }

  /// Queues an offer behind the ones already waiting. One job at a time:
  /// none are kept while a job is accepted.
  void _onOffer(Map<String, dynamic> offer) {
    final id = jobId(offer);
    if (!mounted || !_online || _activeJob != null || id == null) return;
    if (_offers.any((o) => jobId(o) == id)) return; // sent again at a wider search step
    setState(() => _offers.add(offer));
  }

  /// Takes job [id] out of the queue; true when it was the one on screen.
  bool _dropOffer(String id) {
    final shown = _offers.isNotEmpty && jobId(_offers.first) == id;
    _offers.removeWhere((o) => jobId(o) == id);
    if (_offers.isEmpty) _showQueue = false;
    return shown;
  }

  /// Empties the queue and removes the offers' notifications, so none can be
  /// accepted from there. The held job's notification stays.
  void _clearOffers() {
    final held = _activeJob == null ? null : jobId(_activeJob!);
    for (final o in _offers) {
      final id = jobId(o);
      if (id != null && id != held) unawaited(JobServiceWorker.answerJob(id, JobAnswer.ignore));
    }
    _offers.clear();
    _showQueue = false;
  }

  /// An offered job was accepted by another worker or canceled: it leaves
  /// the queue, and the next offer shows if it was on screen.
  void _onStatusChange(({String jobId, JobStatus status}) change) {
    if (!mounted || change.status == JobStatus.requested) return;
    late final bool shown;
    setState(() => shown = _dropOffer(change.jobId));
    if (!shown) return;
    final message = switch (change.status) {
      JobStatus.assigned => 'Another porter accepted this job.',
      JobStatus.canceled => 'The requester canceled this job.',
      _ => 'This job is no longer available.',
    };
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
  }

  /// The requester canceled the job this worker holds: back to home, and
  /// say who canceled which trip.
  Future<void> _onCanceled(Map<String, dynamic> job) async {
    final id = jobId(job);
    if (!mounted || id == null) return;
    final wasActive = _activeJob != null && jobId(_activeJob!) == id;
    late final bool shown;
    setState(() {
      if (wasActive) _activeJob = null;
      shown = _dropOffer(id);
    });
    // A queued offer the worker never saw just goes.
    if (!wasActive && !shown) return;
    ({JobPlace? pickup, JobPlace? destination}) places = (pickup: null, destination: null);
    try {
      places = await resolveJobPlaces(jobVenue(job, _venueName), job).timeout(const Duration(seconds: 3));
    } catch (_) {}
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.cancel_outlined, color: WorkerColors.red, size: 36),
        title: const Text('Job canceled'),
        content: Text(
          '${jobCanceledMessage(job, pickup: places.pickup, destination: places.destination)}'
          '${_online ? ' You can take the next job.' : ''}',
          style: const TextStyle(fontSize: 16, height: 1.4),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK')),
        ],
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _alerts?.cancel();
    _activeJobs?.cancel();
    _cancellations?.cancel();
    _statusChanges?.cancel();
    _authExpired?.cancel();
    _venue.dispose();
    super.dispose();
  }

  Future<void> _goOnline() async {
    final venue = _venueName;
    if (venue.isEmpty) {
      setState(() => _message = 'Enter the venue you work in');
      return;
    }
    setState(() {
      _switching = true;
      _message = null;
    });
    try {
      await JobServiceWorker.goOnline(venueName: venue, mode: _mode);
      _online = true;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastVenueKey, venue);
      await prefs.setString(_lastModeKey, _mode.name);
    } on AdapterException catch (e) {
      _message = 'Not online: ${e.message}';
    } catch (e) {
      _message = 'Not online: $e';
    } finally {
      if (mounted) setState(() => _switching = false);
    }
    await _checkReadiness();
  }

  Future<void> _goOffline() async {
    setState(() {
      _switching = true;
      _message = null;
    });
    try {
      await JobServiceWorker.goOffline();
      _online = false;
      _clearOffers();
    } catch (e) {
      _message = 'Still online: $e';
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  Future<void> _signOut() async {
    await JobServiceWorker.goOffline();
    await DataRepository.instance.auth.signOut();
    if (!mounted) return;
    setState(() {
      _online = false;
      _clearOffers();
    });
  }

  @override
  Widget build(BuildContext context) => Theme(data: workerTheme(), child: Builder(builder: _screen));

  Widget _screen(BuildContext context) {
    final user = DataRepository.instance.auth.currentUser;
    if (user == null) {
      return WorkerSignInView(appId: widget.appId, onSignedIn: () => setState(() {}));
    }

    final delivered = _deliveredJob;
    if (delivered != null) {
      return JobDeliveredView(
        job: delivered,
        venueName: _venueName,
        online: _online,
        onDone: () => setState(() => _deliveredJob = null),
      );
    }

    final job = _activeJob;
    if (job != null) {
      return ActiveJobView(
        key: ValueKey(jobId(job)),
        job: job,
        venueName: _venueName,
        onGoOnline: _goOnline,
        onRemoved: () => setState(() => _activeJob = null),
        onCompleted: (j) => setState(() {
          _activeJob = null;
          _deliveredJob = j;
        }),
      );
    }

    if (_showQueue && _offers.isNotEmpty) {
      return JobQueueView(
        offers: List.of(_offers),
        venueName: _venueName,
        // The picked offer goes first and shows, with a fresh countdown.
        onPick: (o) => setState(() {
          _offers
            ..remove(o)
            ..insert(0, o);
          _showQueue = false;
        }),
        onClose: () => setState(() => _showQueue = false),
      );
    }

    final offer = _offers.firstOrNull;
    if (offer != null) {
      return JobOfferView(
        key: ValueKey(jobId(offer)),
        offer: offer,
        venueName: _venueName,
        queued: _offers.length - 1,
        onShowQueue: () => setState(() => _showQueue = true),
        onAnswered: (answer, result) async {
          // Ignore: the next queued offer shows at once.
          setState(() => _offers.remove(offer));
          if (answer == JobAnswer.accept) {
            setState(_clearOffers);
            // The service saved it; activeJobChanges may have said so already.
            final j = await JobServiceWorker.activeJob;
            if (mounted && j != null) setState(() => _activeJob = j);
          }
        },
      );
    }

    return _home(context, user);
  }

  Widget _home(BuildContext context, SignedInUser user) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            _header(context, user),
            const SizedBox(height: 20),
            WorkerStatusCard(online: _online, venueName: _venueName),
            const SizedBox(height: 24),
            Text('Ready to work', style: text.titleMedium),
            const SizedBox(height: 10),
            ReadyChecksList(
              readiness: _readiness,
              onFix: (c) async {
                await WorkerReadiness.fix(c);
                await _checkReadiness();
              },
            ),
            if (!_online) ...[
              const SizedBox(height: 24),
              Text('Where you work', style: text.titleMedium),
              const SizedBox(height: 10),
              TextField(
                controller: _venue,
                decoration: const InputDecoration(labelText: 'Venue'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<LocalizationMode>(
                initialValue: _mode,
                decoration: const InputDecoration(labelText: 'Find my position with'),
                items: const [
                  DropdownMenuItem(value: LocalizationMode.bothGPSandBLE, child: Text('Bluetooth and GPS')),
                  DropdownMenuItem(value: LocalizationMode.onlyBle, child: Text('Bluetooth only')),
                  DropdownMenuItem(value: LocalizationMode.onlyGps, child: Text('GPS only')),
                ],
                onChanged: (m) {
                  setState(() => _mode = m ?? _mode);
                  _checkReadiness();
                },
              ),
            ],
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(_message!, style: const TextStyle(color: WorkerColors.red, fontSize: 15)),
              ),
            const SizedBox(height: 24),
            if (_online)
              WorkerButton(label: 'Go offline', filled: false, busy: _switching, onPressed: _goOffline)
            else
              WorkerButton(label: 'Go online', color: WorkerColors.green, busy: _switching, onPressed: _goOnline),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, SignedInUser user) {
    final text = Theme.of(context).textTheme;
    final host = Uri.parse(DataRepository.instance.config.baseUrl).host;
    final theme = Theme.of(context);
    return Row(
      children: [
        const CircleAvatar(
          radius: 22,
          backgroundColor: WorkerColors.ink,
          child: Icon(Icons.person, color: Colors.white),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Worker', style: text.titleMedium),
              Text('${user.userId} · $host', style: text.bodySmall, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Menu',
          icon: const Icon(Icons.more_vert),
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            showDragHandle: true,
            builder: (sheet) => Theme(
              data: theme,
              child: SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      leading: const Icon(Icons.logout),
                      title: const Text('Sign out'),
                      subtitle: _online ? const Text('Also takes you offline') : null,
                      onTap: () {
                        Navigator.pop(sheet);
                        _signOut();
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
