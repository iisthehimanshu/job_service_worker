import 'dart:async';

import 'package:data_repository/data_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:localization_engine/localization_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../job_notifications.dart';
import '../job_service_worker.dart';
import '../worker_readiness.dart';
import 'active_job_view.dart';
import 'job_delivered_view.dart';
import 'job_offer_view.dart';
import 'job_places.dart';
import 'job_screens_preview.dart';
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
    this.venueName,
    this.defaultVenueName,
    this.mode,
    this.appId = 'cms',
    this.title = 'Worker',
    this.signedOutBuilder,
    this.onSignedOut,
    this.showPreview = kDebugMode,
  });

  /// The venue the worker works in. Set, the worker can't change it;
  /// null, home asks for it (prefilled with [defaultVenueName], then the
  /// worker's last one).
  final String? venueName;
  final String? defaultVenueName;

  /// How the worker's position is found. Set, the worker can't change it;
  /// null, home offers Bluetooth and GPS, Bluetooth only, or GPS only.
  final LocalizationMode? mode;

  /// The `appId` the built-in sign-in sends.
  final String appId;

  /// The name in the home screen's header.
  final String title;

  /// What to show while nobody is signed in, for an app with its own
  /// sign-in. Null shows [WorkerSignInView].
  final WidgetBuilder? signedOutBuilder;

  /// Called after the worker signs out from the home screen's menu (which
  /// also takes them offline).
  final VoidCallback? onSignedOut;

  /// Adds "Preview job screens" ([JobScreensPreview]) to the menu. On in
  /// debug builds.
  final bool showPreview;

  @override
  State<JobWorkerScreen> createState() => _JobWorkerScreenState();
}

const _lastVenueKey = 'job_service_worker.lastVenue';
const _lastModeKey = 'job_service_worker.lastMode';

class _JobWorkerScreenState extends State<JobWorkerScreen> with WidgetsBindingObserver {
  late final _venue = TextEditingController(text: widget.venueName ?? widget.defaultVenueName ?? '');
  late LocalizationMode _mode = widget.mode ?? LocalizationMode.bothGPSandBLE;

  bool _online = false;
  bool _switching = false;
  String? _message;
  WorkerReadiness? _readiness;

  Map<String, dynamic>? _offer;
  Map<String, dynamic>? _activeJob;
  Map<String, dynamic>? _deliveredJob;
  StreamSubscription<Map<String, dynamic>>? _alerts;
  StreamSubscription<Map<String, dynamic>?>? _activeJobs;
  StreamSubscription<void>? _authExpired;

  String get _venueName => widget.venueName ?? _venue.text.trim();

  @override
  void initState() {
    super.initState();
    _alerts = JobServiceWorker.serviceAlerts.listen(_onOffer);
    // Accepted from the notification, maybe while the app was closed.
    _activeJobs = JobServiceWorker.activeJobChanges.listen((j) {
      if (!mounted) return;
      setState(() {
        _activeJob = j;
        if (j != null) _offer = null;
      });
    });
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
      if (widget.venueName == null && venue != null && venue.isNotEmpty) _venue.text = venue;
      if (widget.mode == null && mode != null) _mode = mode;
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
        if (widget.venueName == null) _venue.text = settings.venueName;
        if (widget.mode == null) _mode = settings.mode;
      }
      _activeJob = job;
      if (job != null || !online) _offer = null;
    });
    await _checkReadiness();
  }

  Future<void> _checkReadiness() async {
    final r = await WorkerReadiness.check(_mode);
    if (mounted) setState(() => _readiness = r);
  }

  void _onOffer(Map<String, dynamic> offer) {
    // One job at a time: offers wait while one is accepted.
    if (!mounted || !_online || _activeJob != null) return;
    setState(() => _offer = offer);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _alerts?.cancel();
    _activeJobs?.cancel();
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
      _offer = null;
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
      _offer = null;
    });
    widget.onSignedOut?.call();
  }

  @override
  Widget build(BuildContext context) => Theme(data: workerTheme(), child: Builder(builder: _screen));

  Widget _screen(BuildContext context) {
    final user = DataRepository.instance.auth.currentUser;
    if (user == null) {
      return widget.signedOutBuilder?.call(context) ??
          WorkerSignInView(appId: widget.appId, onSignedIn: () => setState(() {}));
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
        onCompleted: (j) => setState(() {
          _activeJob = null;
          _deliveredJob = j;
        }),
      );
    }

    final offer = _offer;
    if (offer != null) {
      return JobOfferView(
        key: ValueKey(jobId(offer)),
        offer: offer,
        venueName: _venueName,
        onAnswered: (answer, result) async {
          setState(() => _offer = null);
          if (answer == JobAnswer.accept) {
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
    final askVenue = widget.venueName == null;
    final askMode = widget.mode == null;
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
            if (!_online && (askVenue || askMode)) ...[
              const SizedBox(height: 24),
              Text('Where you work', style: text.titleMedium),
              if (askVenue) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _venue,
                  decoration: const InputDecoration(labelText: 'Venue'),
                  onChanged: (_) => setState(() {}),
                ),
              ],
              if (askMode) ...[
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
              Text(widget.title, style: text.titleMedium),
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
                    if (widget.showPreview)
                      ListTile(
                        leading: const Icon(Icons.preview_outlined),
                        title: const Text('Preview job screens'),
                        subtitle: const Text('With a made-up job'),
                        onTap: () {
                          Navigator.pop(sheet);
                          Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => Theme(data: theme, child: JobScreensPreview(venueName: _venueName)),
                            ),
                          );
                        },
                      ),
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
