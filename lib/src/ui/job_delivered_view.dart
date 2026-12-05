import 'package:flutter/material.dart';

import '../job_place.dart';
import 'job_places.dart';
import '../job_person.dart';
import 'person_card.dart';
import 'worker_style.dart';

/// Shown after the worker marked a job delivered: a check, what was moved
/// from where to where, and the way back to waiting for jobs.
class JobDeliveredView extends StatefulWidget {
  const JobDeliveredView({
    super.key,
    required this.job,
    required this.venueName,
    required this.onDone,
    this.online = true,
  });

  final Map<String, dynamic> job;

  /// The venue to look the places up in when the job doesn't name one.
  final String venueName;

  /// Whether the worker is still online, which the button says.
  final bool online;
  final VoidCallback onDone;

  @override
  State<JobDeliveredView> createState() => _JobDeliveredViewState();
}

class _JobDeliveredViewState extends State<JobDeliveredView> {
  JobPlace? _pickup;
  JobPlace? _destination;
  bool _loading = true;
  late final DateTime _at = DateTime.now();

  @override
  void initState() {
    super.initState();
    resolveJobPlaces(jobVenue(widget.job, widget.venueName), widget.job).then((p) {
      if (!mounted) return;
      setState(() {
        _pickup = p.pickup;
        _destination = p.destination;
        _loading = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final time = TimeOfDay.fromDateTime(_at).format(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 48, 24, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 88,
                height: 88,
                decoration: const BoxDecoration(color: WorkerColors.green, shape: BoxShape.circle),
                child: const Icon(Icons.check_rounded, color: Colors.white, size: 52),
              ),
              const SizedBox(height: 28),
              Semantics(
                header: true,
                liveRegion: true,
                child: Text('Delivered', style: Theme.of(context).textTheme.headlineLarge),
              ),
              const SizedBox(height: 6),
              Text('${jobTypeLabel(widget.job)} job done at $time.', style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: WorkerColors.muted)),
              const SizedBox(height: 28),
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: WorkerColors.surface,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: WorkerColors.divider),
                ),
                child: Column(
                  children: [
                    PlaceLine(
                      delivery: false,
                      caption: 'Picked up from',
                      place: _pickup,
                      fallbackId: widget.job['sourceId']?.toString(),
                      loading: _loading,
                    ),
                    const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Divider(height: 1, color: WorkerColors.divider)),
                    PlaceLine(
                      delivery: true,
                      caption: 'Delivered to',
                      place: _destination,
                      fallbackId: widget.job['destinationId']?.toString(),
                      loading: _loading,
                    ),
                  ],
                ),
              ),
              if (JobPerson.requesterOf(widget.job) case final requester?) ...[
                const SizedBox(height: 20),
                PersonCard(person: requester, caption: 'Requested by', compact: true),
              ],
              const Spacer(),
              WorkerButton(
                label: widget.online ? 'Back to waiting for jobs' : 'Done',
                onPressed: widget.onDone,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
