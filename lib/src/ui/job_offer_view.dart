import 'package:data_repository/data_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../job_notifications.dart';
import '../job_place.dart';
import '../job_service_worker.dart';
import 'job_places.dart';
import '../job_person.dart';
import 'person_card.dart';
import 'worker_style.dart';

/// A job offer, full screen: what it is, where to pick up and deliver, and
/// Accept / Decline. Answers through [JobServiceWorker.answerJob], so the
/// worker must be online.
class JobOfferView extends StatefulWidget {
  const JobOfferView({super.key, required this.offer, required this.venueName, required this.onAnswered});

  /// The offer as the server sent it (a [JobServiceWorker.serviceAlerts]
  /// event).
  final Map<String, dynamic> offer;

  /// The venue to look the places up in when the offer doesn't name one.
  final String venueName;

  /// Called after the server took the answer, and after a decline that
  /// failed (the offer is gone either way). A failed accept stays on screen
  /// with the reason.
  final void Function(JobAnswer answer, PorterJobResult result) onAnswered;

  @override
  State<JobOfferView> createState() => _JobOfferViewState();
}

class _JobOfferViewState extends State<JobOfferView> {
  JobPlace? _pickup;
  JobPlace? _destination;
  bool _loading = true;
  JobAnswer? _answering;
  String? _error;

  String get _venue => jobVenue(widget.offer, widget.venueName);

  @override
  void initState() {
    super.initState();
    resolveJobPlaces(_venue, widget.offer).then((places) {
      if (!mounted) return;
      setState(() {
        _pickup = places.pickup;
        _destination = places.destination;
        _loading = false;
      });
    });
  }

  Future<void> _answer(JobAnswer answer) async {
    final id = jobId(widget.offer);
    if (id == null) {
      setState(() => _error = 'This offer has no job id');
      return;
    }
    setState(() {
      _answering = answer;
      _error = null;
    });
    final result = await JobServiceWorker.answerJob(id, answer);
    if (!mounted) return;
    setState(() => _answering = null);
    if (result.success || answer == JobAnswer.reject) {
      widget.onAnswered(answer, result);
    } else {
      setState(() => _error = result.message ?? 'Could not accept the job');
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _answering != null;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: WorkerColors.night,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  decoration: BoxDecoration(color: WorkerColors.amber, borderRadius: BorderRadius.circular(20)),
                  child: Text(
                    jobTypeLabel(widget.offer),
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: WorkerColors.ink),
                  ),
                ),
                const SizedBox(height: 20),
                Semantics(
                  header: true,
                  liveRegion: true,
                  child: const Text(
                    'New job',
                    style: TextStyle(
                      fontSize: 40,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.8,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text('In $_venue', style: const TextStyle(fontSize: 17, color: WorkerColors.nightMuted)),
                const SizedBox(height: 28),
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(color: WorkerColors.nightCard, borderRadius: BorderRadius.circular(24)),
                  child: Column(
                    children: [
                      PlaceLine(
                        delivery: false,
                        dark: true,
                        caption: 'Pick up from',
                        place: _pickup,
                        fallbackId: widget.offer['sourceId']?.toString(),
                        loading: _loading,
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.only(left: 13, top: 6, bottom: 6),
                          width: 2,
                          height: 22,
                          color: WorkerColors.nightMuted.withValues(alpha: 0.4),
                        ),
                      ),
                      PlaceLine(
                        delivery: true,
                        dark: true,
                        caption: 'Deliver to',
                        place: _destination,
                        fallbackId: widget.offer['destinationId']?.toString(),
                        loading: _loading,
                      ),
                      if (JobPerson.requesterOf(widget.offer) case final requester?) ...[
                        const SizedBox(height: 18),
                        PersonCard(person: requester, caption: 'Requested by', dark: true, compact: true),
                      ],
                    ],
                  ),
                ),
                const Spacer(),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Text(
                      _error!,
                      style: const TextStyle(fontSize: 15, color: Color(0xFFFFB4AB), fontWeight: FontWeight.w600),
                    ),
                  ),
                WorkerButton(
                  label: 'Accept job',
                  height: 68,
                  color: WorkerColors.amber,
                  foreground: WorkerColors.ink,
                  busy: _answering == JobAnswer.accept,
                  onPressed: busy ? null : () => _answer(JobAnswer.accept),
                ),
                const SizedBox(height: 12),
                WorkerButton(
                  label: 'Decline',
                  filled: false,
                  color: WorkerColors.nightMuted,
                  foreground: Colors.white,
                  busy: _answering == JobAnswer.reject,
                  onPressed: busy ? null : () => _answer(JobAnswer.reject),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
