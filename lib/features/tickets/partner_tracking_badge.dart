import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../data/partner_tracking.dart';

/// Highlighted tracking number for a partner job, so it stands apart from
/// regular repairs. Shows nothing when the job has no tracking number.
class PartnerTrackingBadge extends StatelessWidget {
  const PartnerTrackingBadge({super.key, required this.ticketId});

  final int ticketId;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<Map<int, String>>(
      future: loadTrackingNumbers(AppDatabase.instance),
      builder: (context, snapshot) {
        final number = snapshot.data?[ticketId];
        if (number == null) return const SizedBox.shrink();
        return Container(
          key: Key('partner-tracking-$ticketId'),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: scheme.tertiaryContainer,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.local_shipping_outlined,
                size: 14,
                color: scheme.onTertiaryContainer,
              ),
              const SizedBox(width: 4),
              Text(
                number,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                  color: scheme.onTertiaryContainer,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
