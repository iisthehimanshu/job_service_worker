import 'package:flutter/material.dart';

import '../worker_readiness.dart';
import 'worker_style.dart';

/// The big "You're online" (green) / "You're offline" card.
class WorkerStatusCard extends StatelessWidget {
  const WorkerStatusCard({super.key, required this.online, required this.venueName});

  final bool online;
  final String venueName;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: online ? WorkerColors.green : WorkerColors.surface,
          borderRadius: BorderRadius.circular(28),
          border: online ? null : Border.all(color: WorkerColors.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: online ? Colors.white : WorkerColors.line,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  online ? "You're online" : "You're offline",
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    color: online ? Colors.white : WorkerColors.ink,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              online
                  ? 'Waiting for jobs in $venueName. New jobs show up here and as an alert.'
                  : 'You get no jobs, and your location is not shared.',
              style: TextStyle(fontSize: 16, height: 1.4, color: online ? Colors.white : WorkerColors.muted),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bluetooth, Location and Job alerts, each with its state; a failing one
/// is tapped to fix it ([WorkerReadiness.fix]). Shows "Checking…" while
/// [readiness] is null.
class ReadyChecksList extends StatelessWidget {
  const ReadyChecksList({super.key, required this.readiness, required this.onFix});

  final WorkerReadiness? readiness;
  final Future<void> Function(ReadinessCheck check) onFix;

  @override
  Widget build(BuildContext context) {
    final r = readiness;
    return Container(
      decoration: BoxDecoration(
        color: WorkerColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: WorkerColors.divider),
      ),
      child: Column(
        children: [
          for (final (i, c) in ReadinessCheck.values.indexed) ...[
            if (i > 0) const Divider(height: 1, indent: 60, color: WorkerColors.divider),
            ListTile(
              minTileHeight: 64,
              leading: Icon(_icon(c), color: WorkerColors.ink),
              title: Text(_title(c), style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(r == null ? 'Checking…' : r.describe(c)),
              trailing: r == null
                  ? null
                  : r.ok(c)
                      ? const Icon(Icons.check_circle, color: WorkerColors.green)
                      : const Text('Fix', style: TextStyle(color: WorkerColors.red, fontWeight: FontWeight.w700)),
              onTap: r == null || r.ok(c) ? null : () => onFix(c),
            ),
          ],
        ],
      ),
    );
  }

  static IconData _icon(ReadinessCheck c) => switch (c) {
        ReadinessCheck.bluetooth => Icons.bluetooth,
        ReadinessCheck.location => Icons.location_on_outlined,
        ReadinessCheck.alerts => Icons.notifications_outlined,
      };

  static String _title(ReadinessCheck c) => switch (c) {
        ReadinessCheck.bluetooth => 'Bluetooth',
        ReadinessCheck.location => 'Location',
        ReadinessCheck.alerts => 'Job alerts',
      };
}
