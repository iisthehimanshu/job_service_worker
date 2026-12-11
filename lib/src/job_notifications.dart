import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'job_place.dart';
import 'ui/job_places.dart' show jobId, jobTypeLabel;

/// What the worker tapped on a job offer. [ignore] dismisses the offer and
/// tells the server (`/worker/ignore-job-request`), which logs it in the
/// job's timeline; the job stays open for other workers.
enum JobAnswer { accept, ignore }

/// Heads-up notifications for job offers, with Accept / Ignore buttons, and
/// for the result of the answer.
///
/// Lives in the service isolate. The buttons don't open the app: Android
/// hands the tap to a separate isolate (see
/// [jobServiceWorkerNotificationAction]), which passes it here through
/// [IsolateNameServer]. Both run in the app's process.
class JobNotifications {
  JobNotifications._(this._plugin, this._port);

  static const _portName = 'job_service_worker.jobAnswers';
  static const _channelId = 'job_service_worker.jobs';
  static const _channelName = 'Job requests';
  static const _accept = 'accept';
  static const _ignore = 'ignore';

  final FlutterLocalNotificationsPlugin _plugin;
  final ReceivePort _port;

  static void _log(String message) => debugPrint('[JobServiceWorker] $message');

  /// Sets up the plugin and starts passing button taps to [onAnswer].
  static Future<JobNotifications> open(
    void Function(String jobId, JobAnswer answer) onAnswer,
  ) async {
    final port = ReceivePort();
    IsolateNameServer.removePortNameMapping(_portName);
    IsolateNameServer.registerPortWithName(port.sendPort, _portName);
    port.listen((message) {
      if (message is! Map) return;
      final jobId = message['jobId'];
      final answer = switch (message['actionId']) {
        _accept => JobAnswer.accept,
        _ignore => JobAnswer.ignore,
        _ => null,
      };
      if (jobId is String && answer != null) onAnswer(jobId, answer);
    });

    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
      onDidReceiveBackgroundNotificationResponse: jobServiceWorkerNotificationAction,
    );
    // Importance max is what makes Android show it as a pop-up over other
    // apps. A channel's importance is fixed once created.
    await plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(const AndroidNotificationChannel(
          _channelId,
          _channelName,
          description: 'New jobs offered to you, to accept or ignore',
          importance: Importance.max,
        ));
    return JobNotifications._(plugin, port);
  }

  static int _idFor(String jobId) => jobId.hashCode & 0x3fffffff;

  /// Shows [alert] (a `service-alert-<userId>` payload) with Accept and
  /// Ignore. [pickup] and [destination] name the places; without them the
  /// ids show.
  Future<void> showOffer(Map<String, dynamic> alert, {JobPlace? pickup, JobPlace? destination}) async {
    final id = jobId(alert);
    if (id == null || id.isEmpty) return;
    final jobType = jobTypeLabel(alert);
    String place(JobPlace? p, Object? id) =>
        p == null ? '${id ?? '-'}' : [p.name, ?p.floorLabel].join(' · ');
    final lines = [
      'Pick up: ${place(pickup, alert['sourceId'])}',
      'Deliver to: ${place(destination, alert['destinationId'])}',
      if (alert['venueName'] != null) 'Venue: ${alert['venueName']}',
    ];
    await _plugin.show(
      id: _idFor(id),
      title: 'New job request: $jobType',
      body: lines.join('\n'),
      payload: id,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          _channelName,
          importance: Importance.max,
          priority: Priority.max,
          category: AndroidNotificationCategory.call,
          styleInformation: BigTextStyleInformation(lines.join('\n')),
          ongoing: true,
          autoCancel: false,
          ticker: 'New job request',
          actions: const [
            AndroidNotificationAction(_accept, 'Accept', cancelNotification: true),
            AndroidNotificationAction(_ignore, 'Ignore', cancelNotification: true),
          ],
        ),
      ),
    );
    _log('job offer $id shown');
  }

  /// Replaces the offer for [jobId] with [title] / [body], without buttons.
  Future<void> showResult(String jobId, String title, String body) => _plugin.show(
        id: _idFor(jobId),
        title: title,
        body: body,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            _channelName,
            importance: Importance.max,
            priority: Priority.high,
          ),
        ),
      );

  /// Removes the offer for [jobId], e.g. after the worker ignored it in the
  /// app.
  Future<void> dismiss(String jobId) => _plugin.cancel(id: _idFor(jobId));

  Future<void> close() async {
    IsolateNameServer.removePortNameMapping(_portName);
    _port.close();
  }
}

/// Runs in the isolate Android starts for a notification button tap. Passes
/// the tap to the service isolate; if the service is gone, the offer is
/// stale and the tap is dropped.
@pragma('vm:entry-point')
void jobServiceWorkerNotificationAction(NotificationResponse response) {
  WidgetsFlutterBinding.ensureInitialized();
  final port = IsolateNameServer.lookupPortByName(JobNotifications._portName);
  debugPrint('[JobServiceWorker] notification ${response.actionId} for job '
      '${response.payload}${port == null ? ' dropped: service not running' : ''}');
  port?.send({'actionId': response.actionId, 'jobId': response.payload});
}
