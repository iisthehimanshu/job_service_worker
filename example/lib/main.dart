import 'dart:async';

import 'package:data_repository/data_repository.dart';
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:job_service_worker/job_service_worker.dart';

// The servers, with the keys localization_engine uses for them. Tokens
// are per server: sign out and in again after switching.
// ignore: unused_element
const _dev = DataConfig(
  baseUrl: 'https://dev.iwayplus.in',
  apiKey: '7cc62870-d67e-11f0-91ed-2f0eb903e7db',
);
const _maps = DataConfig(
  baseUrl: 'https://maps.iwayplus.in',
  apiKey: '63a0a740-cc23-11f0-b58c-17043284b6b2',
);
const _config = _maps;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  // The worker service reads the same tokens, so DataRepository gets the
  // worker's shared store instead of the Hive default.
  await DataRepository.init(_config, auth: await JobServiceWorker.authStore());
  runApp(const WorkerApp());
}

class WorkerApp extends StatelessWidget {
  const WorkerApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Job Worker',
        theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal)),
        home: const WorkerPage(),
      );
}

class WorkerPage extends StatefulWidget {
  const WorkerPage({super.key});

  @override
  State<WorkerPage> createState() => _WorkerPageState();
}

class _WorkerPageState extends State<WorkerPage> with WidgetsBindingObserver {
  final _auth = DataRepository.instance.auth;
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _venue = TextEditingController(text: 'DEPwd');
  LocalizationMode _mode = LocalizationMode.bothGPSandBLE;

  bool _online = false;
  bool _busy = false;
  String? _message;
  Map<String, dynamic>? _lastAlert;
  Map<String, dynamic>? _activeJob;
  StreamSubscription<Map<String, dynamic>>? _alerts;
  StreamSubscription<Map<String, dynamic>?>? _activeJobs;

  @override
  void initState() {
    super.initState();
    // The service may still be online from before the app was closed.
    JobServiceWorker.isOnline.then((r) {
      if (mounted) setState(() => _online = r);
    });
    _alerts = JobServiceWorker.serviceAlerts.listen((a) => setState(() => _lastAlert = a));
    // Accepted from the notification, maybe while the app was closed.
    _activeJobs = JobServiceWorker.activeJobChanges.listen((j) => setState(() => _activeJob = j));
    WidgetsBinding.instance.addObserver(this);
    _readActiveJob();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _readActiveJob();
  }

  Future<void> _readActiveJob() async {
    final job = await JobServiceWorker.activeJob;
    if (mounted) setState(() => _activeJob = job);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _alerts?.cancel();
    _activeJobs?.cancel();
    _username.dispose();
    _password.dispose();
    _venue.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } catch (e) {
      _message = e.toString();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signIn() => _run(() async {
        final r = await _auth.signIn(username: _username.text.trim(), password: _password.text, appId: "com.iwayplus.navigation");
        _message = r.success ? null : (r.message ?? 'Sign-in failed');
        _password.clear();
      });

  Future<void> _signOut() => _run(() async {
        await JobServiceWorker.goOffline();
        await _auth.signOut();
        _online = false;
      });

  Future<void> _delivered() => _run(() async {
        final r = await JobServiceWorker.completeJob();
        if (r.success) {
          _activeJob = null;
        } else {
          _message = 'Could not complete the job: ${r.message ?? 'unknown error'}';
        }
      });

  Future<void> _setOnline(bool online) => _run(() async {
        if (!online) {
          await JobServiceWorker.goOffline();
          _online = false;
          return;
        }
        final p = await JobServiceWorker.goOnline(venueName: _venue.text, mode: _mode);
        _online = true;
        final missing = [
          if (!p.backgroundLocation) 'background location ("Allow all the time")',
          if (!p.notifications) 'notifications',
        ];
        if (missing.isNotEmpty) _message = 'Online, but not granted: ${missing.join(', ')}';
      });

  @override
  Widget build(BuildContext context) {
    final user = _auth.currentUser;
    return Scaffold(
      appBar: AppBar(title: const Text('Job Worker')),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (user == null) ..._signInForm() else ..._workerControls(user),
                if (_message != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_message!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ),
                if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
              ],
            ),
          ),
          if (user != null && _activeJob != null) _jobMap(),
        ],
      ),
    );
  }

  /// The accepted job's map, with the worker's live position, docked at the
  /// bottom of the screen.
  Widget _jobMap() {
    final venue = _activeJob!['venueName'] as String? ?? _venue.text;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: 220,
            // A new job, or a job in another venue, gets a new map.
            child: ActiveJobMap(key: ValueKey('${_activeJob!['_id']}/$venue'), venueName: venue),
          ),
        ),
      ),
    );
  }

  List<Widget> _signInForm() => [
        Text('Sign in as a worker', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        TextField(controller: _username, decoration: const InputDecoration(labelText: 'Username')),
        TextField(
          controller: _password,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Password'),
          onSubmitted: (_) => _signIn(),
        ),
        const SizedBox(height: 12),
        FilledButton(onPressed: _busy ? null : _signIn, child: const Text('Sign in')),
      ];

  List<Widget> _workerControls(SignedInUser user) => [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('User ${user.userId} on ${Uri.parse(_config.baseUrl).host}'),
          subtitle: Text('Roles: ${user.roles.join(', ')}'),
          trailing: TextButton(onPressed: _busy ? null : _signOut, child: const Text('Sign out')),
        ),
        TextField(
          controller: _venue,
          enabled: !_online,
          decoration: const InputDecoration(labelText: 'Venue (location-asked-<venue>)'),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<LocalizationMode>(
          initialValue: _mode,
          decoration: const InputDecoration(labelText: 'Localization'),
          items: const [
            DropdownMenuItem(value: LocalizationMode.bothGPSandBLE, child: Text('Bluetooth + GPS')),
            DropdownMenuItem(value: LocalizationMode.onlyBle, child: Text('Bluetooth only')),
            DropdownMenuItem(value: LocalizationMode.onlyGps, child: Text('GPS only')),
          ],
          onChanged: _online ? null : (m) => setState(() => _mode = m ?? _mode),
        ),
        const SizedBox(height: 16),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(_online ? 'Online' : 'Offline', style: Theme.of(context).textTheme.titleMedium),
          subtitle: Text(_online
              ? 'Sends your location when the server asks, and hears job offers'
              : 'Not connected; your location is not shared'),
          value: _online,
          onChanged: _busy ? null : _setOnline,
        ),
        if (_activeJob != null) ...[
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Accepted job: ${_activeJob!['jobType'] ?? ''}', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text('Job ${_activeJob!['_id']}'),
                  Text('Venue: ${_activeJob!['venueName'] ?? '-'}'),
                  Text('Source: ${_activeJob!['sourceId'] ?? '-'}'),
                  Text('Destination: ${_activeJob!['destinationId'] ?? '-'}'),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _busy ? null : _delivered, child: const Text('Delivered')),
                ],
              ),
            ),
          ),
        ],
        if (_lastAlert != null) ...[
          const SizedBox(height: 8),
          Text('Last job offer', style: Theme.of(context).textTheme.titleSmall),
          Text('${_lastAlert!['_id'] ?? ''} ${_lastAlert!['jobType'] ?? ''} ${_lastAlert!['status'] ?? ''}'.trim()),
        ],
      ];
}
