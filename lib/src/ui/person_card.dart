import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../job_person.dart';
import 'worker_style.dart';

/// A small card for someone on the job: avatar with initials, [caption]
/// (e.g. "Requested by"), name, phone or email, and Call / Email buttons
/// for what they have. Shows nothing when [person] is null.
class PersonCard extends StatelessWidget {
  const PersonCard({
    super.key,
    required this.person,
    required this.caption,
    this.dark = false,
    this.compact = false,
  });

  final JobPerson? person;
  final String caption;

  /// For the dark job offer screen.
  final bool dark;

  /// One line, no buttons.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = person;
    if (p == null) return const SizedBox.shrink();
    final strong = dark ? Colors.white : WorkerColors.ink;
    final soft = dark ? WorkerColors.nightMuted : WorkerColors.muted;
    final contact = p.mobile ?? p.email;
    final name = p.displayName ?? 'Someone';
    return Semantics(
      container: true,
      label: '$caption $name',
      child: Row(
        children: [
          CircleAvatar(
            radius: compact ? 16 : 20,
            backgroundColor: dark ? WorkerColors.nightMuted.withValues(alpha: 0.25) : WorkerColors.greenTint,
            child: Text(
              p.initials,
              style: TextStyle(
                fontSize: compact ? 12 : 14,
                fontWeight: FontWeight.w700,
                color: dark ? Colors.white : WorkerColors.greenText,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: compact
                ? Text.rich(
                    TextSpan(children: [
                      TextSpan(text: '$caption ', style: TextStyle(color: soft)),
                      TextSpan(text: name, style: TextStyle(color: strong, fontWeight: FontWeight.w700)),
                    ]),
                    style: const TextStyle(fontSize: 15),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(caption, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: soft)),
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: strong),
                      ),
                      if (contact != null)
                        Text(
                          contact,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: soft),
                        ),
                    ],
                  ),
          ),
          if (!compact && p.mobile != null)
            _ContactButton(
              icon: Icons.call,
              tooltip: 'Call $name',
              uri: Uri(scheme: 'tel', path: p.mobile),
              dark: dark,
            ),
          if (!compact && p.email != null)
            _ContactButton(
              icon: Icons.mail_outline,
              tooltip: 'Email $name',
              uri: Uri(scheme: 'mailto', path: p.email),
              dark: dark,
            ),
        ],
      ),
    );
  }
}

class _ContactButton extends StatelessWidget {
  const _ContactButton({required this.icon, required this.tooltip, required this.uri, required this.dark});

  final IconData icon;
  final String tooltip;
  final Uri uri;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: IconButton.filledTonal(
        tooltip: tooltip,
        icon: Icon(icon),
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          backgroundColor: dark ? WorkerColors.nightCard : WorkerColors.greenTint,
          foregroundColor: dark ? Colors.white : WorkerColors.greenText,
        ),
        onPressed: () async {
          final opened = await launchUrl(uri).catchError((_) => false);
          if (!opened && context.mounted) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(content: Text('No app to open ${uri.path}')),
            );
          }
        },
      ),
    );
  }
}
