import 'package:flutter/material.dart';

import '../job_person.dart';
import '../job_place.dart';
import 'worker_style.dart';

/// A job's pick-up and delivery places, looked up in [venueName]'s map data
/// from the job's `sourceId` and `destinationId`. Either is null when the
/// map data doesn't have it.
Future<({JobPlace? pickup, JobPlace? destination})> resolveJobPlaces(
  String venueName,
  Map<String, dynamic> job,
) async {
  final results = await Future.wait([
    JobPlace.resolve(venueName, job['sourceId']?.toString()),
    JobPlace.resolve(venueName, job['destinationId']?.toString()),
  ]);
  return (pickup: results[0], destination: results[1]);
}

/// The venue a job is in: the job's own `venueName`, else [fallback].
String jobVenue(Map<String, dynamic> job, String fallback) {
  final v = job['venueName'];
  return v is String && v.isNotEmpty ? v : fallback;
}

/// "Asha Verma canceled the job from Admin Section to Cabin 5.": what the
/// worker is told when the requester cancels. Ids stand in for places that
/// weren't found; "The requester" for a requester without a name.
String jobCanceledMessage(Map<String, dynamic> job, {JobPlace? pickup, JobPlace? destination}) {
  final requester = JobPerson.requesterOf(job)?.displayName ?? 'The requester';
  final from = pickup?.name ?? job['sourceId']?.toString();
  final to = destination?.name ?? job['destinationId']?.toString();
  final trip = [if (from != null) 'from $from', if (to != null) 'to $to'].join(' ');
  return '$requester canceled the job${trip.isEmpty ? '' : ' $trip'}.';
}

/// A job's id as the server sent it.
String? jobId(Map<String, dynamic> job) => (job['_id'] ?? job['id'])?.toString();

/// "Wheelchair", "Delivery" ...: the job's type, readable.
String jobTypeLabel(Map<String, dynamic> job) {
  final t = job['jobType']?.toString().trim() ?? '';
  if (t.isEmpty) return 'Job';
  return t
      .replaceAll(RegExp(r'[_-]+'), ' ')
      .split(' ')
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
      .join(' ');
}

/// A pick-up or delivery line: badge, place name, floor. While [loading]
/// the name is a placeholder; when the place wasn't found, the raw id shows.
class PlaceLine extends StatelessWidget {
  const PlaceLine({
    super.key,
    required this.delivery,
    required this.place,
    required this.fallbackId,
    this.loading = false,
    this.dark = false,
    this.large = false,
    this.caption,
  });

  final bool delivery;
  final JobPlace? place;
  final String? fallbackId;
  final bool loading;
  final bool dark;
  final bool large;

  /// Small text above the name, e.g. "Pick up from".
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final strong = dark ? Colors.white : WorkerColors.ink;
    final soft = dark ? WorkerColors.nightMuted : WorkerColors.muted;
    final name = loading
        ? 'Finding the place…'
        : place?.name ?? (delivery ? 'Delivery point' : 'Pick-up point');
    final details = [
      if (place?.floorLabel != null) place!.floorLabel!,
      if (!loading && place == null && fallbackId != null) 'Not on the map ($fallbackId)',
    ].join(' · ');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        delivery ? PlaceBadge.delivery(size: large ? 36 : 28) : PlaceBadge.pickup(size: large ? 36 : 28),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (caption != null)
                Text(caption!, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: soft)),
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: large ? 22 : 17,
                  fontWeight: FontWeight.w700,
                  color: loading ? soft : strong,
                  height: 1.25,
                ),
              ),
              if (details.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(details, style: TextStyle(fontSize: 14, color: soft)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
