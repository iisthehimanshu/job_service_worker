import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../job_person.dart';
import '../job_place.dart';
import 'job_places.dart';
import 'worker_style.dart';

/// Every job offer waiting for an answer, oldest first; the first is the one
/// that was on screen. Tapping one shows it to accept or ignore; back closes
/// the list.
class JobQueueView extends StatelessWidget {
  const JobQueueView({
    super.key,
    required this.offers,
    required this.venueName,
    required this.onPick,
    required this.onClose,
  });

  final List<Map<String, dynamic>> offers;

  /// The venue to look the places up in when an offer doesn't name one.
  final String venueName;

  final void Function(Map<String, dynamic> offer) onPick;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) onClose();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: WorkerColors.night,
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 24, 4),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: onClose,
                        tooltip: 'Back to the offer',
                        icon: const Icon(Icons.arrow_back, color: Colors.white),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            '${offers.length} job offers',
                            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(24, 0, 24, 12),
                  child: Text(
                    'Tap one to see it and accept it.',
                    style: TextStyle(fontSize: 16, color: WorkerColors.nightMuted),
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
                    itemCount: offers.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, i) => _QueuedOfferCard(
                      key: ValueKey(jobId(offers[i])),
                      offer: offers[i],
                      venueName: venueName,
                      shown: i == 0,
                      onTap: () => onPick(offers[i]),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _QueuedOfferCard extends StatefulWidget {
  const _QueuedOfferCard({
    super.key,
    required this.offer,
    required this.venueName,
    required this.shown,
    required this.onTap,
  });

  final Map<String, dynamic> offer;
  final String venueName;

  /// The offer that was on screen.
  final bool shown;
  final VoidCallback onTap;

  @override
  State<_QueuedOfferCard> createState() => _QueuedOfferCardState();
}

class _QueuedOfferCardState extends State<_QueuedOfferCard> {
  JobPlace? _pickup;
  JobPlace? _destination;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    resolveJobPlaces(jobVenue(widget.offer, widget.venueName), widget.offer).then((places) {
      if (!mounted) return;
      setState(() {
        _pickup = places.pickup;
        _destination = places.destination;
        _loading = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final requester = JobPerson.requesterOf(widget.offer)?.displayName;
    return Material(
      color: WorkerColors.nightCard,
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                          decoration:
                              BoxDecoration(color: WorkerColors.amber, borderRadius: BorderRadius.circular(20)),
                          child: Text(
                            jobTypeLabel(widget.offer),
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: WorkerColors.ink),
                          ),
                        ),
                        if (widget.shown)
                          const Text(
                            'On screen',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: WorkerColors.nightMuted),
                          ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: WorkerColors.nightMuted),
                ],
              ),
              const SizedBox(height: 14),
              PlaceLine(
                delivery: false,
                dark: true,
                place: _pickup,
                fallbackId: widget.offer['sourceId']?.toString(),
                loading: _loading,
              ),
              const SizedBox(height: 10),
              PlaceLine(
                delivery: true,
                dark: true,
                place: _destination,
                fallbackId: widget.offer['destinationId']?.toString(),
                loading: _loading,
              ),
              if (requester != null) ...[
                const SizedBox(height: 12),
                Text(
                  'Requested by $requester',
                  style: const TextStyle(fontSize: 14, color: WorkerColors.nightMuted),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
