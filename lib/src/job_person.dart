/// Someone on a job: the requester (`requestedBy`) or the worker
/// (`assignedTo`), as the server sends them:
/// `{_id, name, email, mobile}`. Older servers sent a bare user id, which
/// reads as a person with only an [id].
class JobPerson {
  const JobPerson({required this.id, this.name, this.email, this.mobile});

  final String id;
  final String? name;
  final String? email;
  final String? mobile;

  static JobPerson? fromJson(Object? json) {
    if (json is String && json.isNotEmpty) return JobPerson(id: json);
    if (json is! Map) return null;
    final id = json['_id'] ?? json['id'];
    if (id == null) return null;
    String? text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
    return JobPerson(
      id: id.toString(),
      name: text(json['name']),
      email: text(json['email']),
      mobile: text(json['mobile']) ?? (json['mobile'] is num ? '${json['mobile']}' : null),
    );
  }

  /// The requester of a job map as the server sent it.
  static JobPerson? requesterOf(Map<String, dynamic> job) => fromJson(job['requestedBy']);

  /// The worker a job map is assigned to.
  static JobPerson? workerOf(Map<String, dynamic> job) => fromJson(job['assignedTo']);

  /// [name], else the part of [email] before the @, else null.
  String? get displayName => name ?? email?.split('@').first;

  /// Up to two letters for an avatar.
  String get initials {
    final words = (displayName ?? '').split(RegExp(r'[\s._-]+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '?';
    final letters = words.length == 1 ? words.first.substring(0, 1) : '${words.first[0]}${words.last[0]}';
    return letters.toUpperCase();
  }
}
