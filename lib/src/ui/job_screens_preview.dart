import 'package:flutter/material.dart';

import '../job_place.dart';
import 'active_job_view.dart';
import 'job_delivered_view.dart';
import 'job_offer_view.dart';
import 'worker_style.dart';

/// For trying the job screens without a real job: the offer, active job and
/// delivered screens with a made-up job between two rooms of [venueName].
/// Answering, and marking delivered, fail: the server has no such job.
class JobScreensPreview extends StatefulWidget {
  const JobScreensPreview({super.key, required this.venueName});

  final String venueName;

  @override
  State<JobScreensPreview> createState() => _JobScreensPreviewState();
}

class _JobScreensPreviewState extends State<JobScreensPreview> {
  Map<String, dynamic>? _job;
  String? _error;

  @override
  void initState() {
    super.initState();
    _pickJob();
  }

  /// Two named rooms, on different floors where the venue has them.
  Future<void> _pickJob() async {
    // Rooms only: skip building outlines and bare numbers.
    final places = (await JobPlace.all(widget.venueName))
        .where((p) => p.name.length > 3 && !p.name.toLowerCase().contains('boundary'))
        .toList();
    if (!mounted) return;
    if (places.length < 2) {
      setState(() => _error = 'No rooms found in ${widget.venueName}');
      return;
    }
    final from = places.first;
    final to = places.firstWhere(
      (p) => p.buildingId == from.buildingId && p.floor != from.floor,
      orElse: () => places.last,
    );
    setState(() => _job = {
          '_id': 'preview',
          'jobType': 'wheel_chair',
          'venueName': widget.venueName,
          'sourceId': from.id,
          'destinationId': to.id,
          'requestedBy': {'_id': 'preview-requester', 'name': 'Asha Verma', 'email': 'asha@example.com', 'mobile': null},
        });
  }

  void _open(Widget Function(Map<String, dynamic> job) screen) {
    final job = _job;
    if (job == null) return;
    final theme = Theme.of(context);
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => Theme(data: theme, child: screen(job))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final job = _job;
    void back() => Navigator.pop(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Preview job screens')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            _error ?? (job == null ? 'Finding two rooms…' : 'A made-up job; answering and delivering fail.'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          for (final (label, screen) in <(String, Widget Function(Map<String, dynamic>))>[
            ('Job offer', (j) => JobOfferView(offer: j, venueName: widget.venueName, onAnswered: (_, _) => back())),
            ('Active job', (j) => ActiveJobView(job: j, venueName: widget.venueName, onCompleted: (_) => back())),
            ('Delivered', (j) => JobDeliveredView(job: j, venueName: widget.venueName, onDone: back)),
          ]) ...[
            WorkerButton(label: label, filled: false, height: 56, onPressed: job == null ? null : () => _open(screen)),
            const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}
