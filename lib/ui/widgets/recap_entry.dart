import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';

import '../../domain/recap/recap_constants.dart';
import '../../service/recap_service.dart';
import '../screens/recap/recap_screen.dart';

/// Card at the top of the Scooter screen that opens the year in review.
class RecapEntryCard extends StatelessWidget {
  const RecapEntryCard({super.key});

  @override
  Widget build(BuildContext context) {
    if (!RecapAvailability.isAvailable()) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    // Inverted like the app's primary buttons, so it reads as the one call to action.
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Material(
        color: cs.onSurface,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => RecapScreen.open(context),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    FlutterI18n.translate(context, 'recap_entry_title', translationParams: {'year': '$recapYear'}),
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: cs.surface,
                          fontWeight: FontWeight.w900,
                        ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    FlutterI18n.translate(context, 'recap_entry_subtitle'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.surface.withValues(alpha: 0.75)),
                  ),
                ]),
              ),
              const SizedBox(width: 12),
              Icon(Icons.play_circle_fill_rounded, color: cs.surface, size: 40),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Small dot next to the scooter name on the home screen until the recap
/// has been opened.
class RecapDot extends StatefulWidget {
  const RecapDot({super.key});

  @override
  State<RecapDot> createState() => _RecapDotState();
}

class _RecapDotState extends State<RecapDot> {
  @override
  void initState() {
    super.initState();
    RecapAvailability.load();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: RecapAvailability.unseen,
        builder: (context, unseen, _) => unseen
            ? Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Semantics(
                  label: FlutterI18n.translate(context, 'recap_entry_subtitle'),
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary, shape: BoxShape.circle),
                  ),
                ),
              )
            : const SizedBox.shrink(),
      );
}
