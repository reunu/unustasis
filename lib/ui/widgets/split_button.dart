import 'package:flutter/material.dart';

class SplitButtonAction {
  const SplitButtonAction({required this.icon, required this.label, required this.onPressed, this.busy = false});

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool busy;
}

/// Related commands side by side in one pill. A single action fills the pill.
class SplitButton extends StatelessWidget {
  const SplitButton({required this.actions, super.key});

  final List<SplitButtonAction> actions;

  static const _outer = Radius.circular(28);
  static const _inner = Radius.circular(4);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (final (index, action) in actions.indexed) ...[
          if (index > 0) const SizedBox(width: 2),
          Expanded(
            child: TextButton.icon(
              style: TextButton.styleFrom(
                backgroundColor: colors.onSurface,
                foregroundColor: colors.surface,
                disabledBackgroundColor: colors.onSurface.withValues(alpha: 0.12),
                disabledForegroundColor: colors.onSurface.withValues(alpha: 0.38),
                padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.horizontal(
                    left: index == 0 ? _outer : _inner,
                    right: index == actions.length - 1 ? _outer : _inner,
                  ),
                ),
              ),
              onPressed: action.onPressed,
              icon: action.busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(action.icon),
              label: Text(action.label),
            ),
          ),
        ],
      ],
    );
  }
}
