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

/// Pill in the home screen's top row that opens the year in review. Once
/// the recap has been opened it shrinks to a muted play icon.
class RecapPill extends StatefulWidget {
  const RecapPill({super.key});

  @override
  State<RecapPill> createState() => _RecapPillState();
}

class _RecapPillState extends State<RecapPill> {
  @override
  void initState() {
    super.initState();
    RecapAvailability.load();
  }

  @override
  Widget build(BuildContext context) {
    if (!RecapAvailability.isAvailable()) return const SizedBox.shrink();
    final color = Theme.of(context).colorScheme.onSurface;
    return ValueListenableBuilder<bool>(
      valueListenable: RecapAvailability.unseen,
      builder: (context, unseen, _) => Semantics(
        button: true,
        label: FlutterI18n.translate(context, 'recap_entry_title', translationParams: {'year': '$recapYear'}),
        excludeSemantics: true,
        child: unseen
            ? Material(
                color: Colors.transparent,
                shape: StadiumBorder(side: BorderSide(color: color, width: 1.25)),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => RecapScreen.open(context),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 3, 12, 3),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.play_arrow_rounded, size: 16, color: color),
                      const SizedBox(width: 4),
                      Text(
                        '$recapYear',
                        style: Theme.of(context)
                            .textTheme
                            .labelMedium
                            ?.copyWith(color: color, fontWeight: FontWeight.w800),
                      ),
                    ]),
                  ),
                ),
              )
            : IconButton(
                icon: Icon(Icons.play_circle_outline_rounded, color: color.withValues(alpha: 0.45)),
                onPressed: () => RecapScreen.open(context),
              ),
      ),
    );
  }
}
