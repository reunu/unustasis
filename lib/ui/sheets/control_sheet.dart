import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:provider/provider.dart';

import 'package:unustasis/domain/scooter_state.dart';
import 'package:unustasis/ui/widgets/header.dart';
import 'package:unustasis/ui/sheets/hibernate_sheet.dart';
import 'package:unustasis/scooter_service.dart';
import 'package:unustasis/ui/widgets/split_button.dart';

enum BlinkerMode { left, right, hazard, off }

class ControlSheet extends StatefulWidget {
  const ControlSheet({super.key});

  @override
  State<ControlSheet> createState() => _ControlSheetState();
}

class _ControlSheetState extends State<ControlSheet> with TickerProviderStateMixin {
  BlinkerMode _blinkerMode = BlinkerMode.off;
  bool _disconnectedHandled = false;

  Future<bool> _confirmHardReboot(BuildContext context) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(FlutterI18n.translate(context, "controls_hard_reboot_confirm_title")),
            content: Text(FlutterI18n.translate(context, "controls_hard_reboot_confirm_message")),
            actions: [
              TextButton(
                child: Text(FlutterI18n.translate(context, "cancel")),
                onPressed: () => Navigator.of(context).pop(false),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.onSurface,
                  foregroundColor: Theme.of(context).colorScheme.surface,
                ),
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(FlutterI18n.translate(context, "controls_hard_reboot_confirm_button")),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _hibernate(BuildContext context, {required bool withWakeTimer}) async {
    final service = context.read<ScooterService>();
    if (!withWakeTimer) {
      try {
        service.hibernate();
        Navigator.of(context).pop();
      } catch (e) {
        Fluttertoast.showToast(msg: e.toString());
      }
      return;
    }
    final done = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => const HibernateSheet(),
    );
    if (!context.mounted) return;
    // also close if the scooter disconnected while the sheet
    // was open: the disconnect listener above will have
    // popped the sheet instead of this control sheet
    if (done == true || !service.connected) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // listen to connection state and close if disconnected
          Selector<ScooterService, bool>(
            selector: (context, s) => s.connected,
            shouldRebuild: (prev, next) => !_disconnectedHandled && prev != next,
            builder: (context, connected, _) {
              if (!connected && !_disconnectedHandled) {
                _disconnectedHandled = true;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  setState(() {
                    _blinkerMode = BlinkerMode.off;
                  });
                  Navigator.of(context).pop();
                });
              }
              return const SizedBox.shrink();
            },
          ),
          Center(
              child: Header(
            FlutterI18n.translate(context, "controls_blinkers_title"),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          )),
          SegmentedButton<BlinkerMode?>(
            emptySelectionAllowed: true,
            showSelectedIcon: false,
            style: ButtonStyle(
              padding: WidgetStatePropertyAll<EdgeInsets>(
                const EdgeInsets.symmetric(vertical: 16),
              ),
            ),
            segments: const [
              ButtonSegment<BlinkerMode?>(
                value: BlinkerMode.left,
                icon: Icon(Icons.chevron_left_rounded, size: 24),
              ),
              ButtonSegment<BlinkerMode?>(
                value: BlinkerMode.hazard,
                icon: Icon(Icons.warning_amber_rounded, size: 24),
              ),
              ButtonSegment<BlinkerMode?>(
                value: BlinkerMode.right,
                icon: Icon(Icons.chevron_right_rounded, size: 24),
              ),
            ],
            selected: {_blinkerMode},
            onSelectionChanged: (value) {
              if (value.isNotEmpty) {
                try {
                  context.read<ScooterService>().blink(
                        left: value.first == BlinkerMode.left || value.first == BlinkerMode.hazard,
                        right: value.first == BlinkerMode.right || value.first == BlinkerMode.hazard,
                      );
                  setState(() {
                    _blinkerMode = value.first!;
                  });
                } catch (e) {
                  Fluttertoast.showToast(msg: e.toString());
                }
              } else {
                try {
                  context.read<ScooterService>().blink(left: false, right: false);
                  setState(() {
                    _blinkerMode = BlinkerMode.off;
                  });
                } catch (e) {
                  Fluttertoast.showToast(msg: e.toString());
                }
              }
            },
          ),
          Center(child: Header(FlutterI18n.translate(context, "controls_state_title"))),
          SplitButton(
            actions: [
              SplitButtonAction(
                icon: Icons.lock_open_outlined,
                label: FlutterI18n.translate(context, "controls_unlock"),
                onPressed: () {
                  try {
                    context.read<ScooterService>().unlock();
                  } catch (e) {
                    Fluttertoast.showToast(msg: e.toString());
                  }
                },
              ),
              SplitButtonAction(
                icon: Icons.lock_outline_rounded,
                label: FlutterI18n.translate(context, "controls_lock"),
                onPressed: () {
                  try {
                    context.read<ScooterService>().lock();
                  } catch (e) {
                    Fluttertoast.showToast(msg: e.toString());
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 16),
          Selector<ScooterService, bool?>(
            selector: (context, s) => s.identity.supportsHibernateFor,
            builder: (context, supportsHibernateFor, _) {
              // capability not probed yet: block the button so an
              // instant hibernate can't slip through before we know
              // whether a wake timer can be scheduled
              final probing = supportsHibernateFor == null;
              return SplitButton(
                actions: [
                  SplitButtonAction(
                    icon: Icons.power_settings_new_rounded,
                    label: FlutterI18n.translate(context, "controls_wake_up"),
                    onPressed: () {
                      try {
                        context.read<ScooterService>().wakeUp();
                        Navigator.of(context).pop();
                      } catch (e) {
                        Fluttertoast.showToast(msg: e.toString());
                      }
                    },
                  ),
                  SplitButtonAction(
                    icon: Icons.nightlight_outlined,
                    label: FlutterI18n.translate(context, "controls_hibernate"),
                    busy: probing,
                    onPressed: probing ? null : () => _hibernate(context, withWakeTimer: supportsHibernateFor),
                  ),
                ],
              );
            },
          ),
          Selector<ScooterService, ({bool isLibrescoot, bool permitsHardReboot})>(
            selector: (context, s) => (
              isLibrescoot: s.identity.isLibrescoot == true,
              permitsHardReboot: s.state?.permitsHardReboot == true,
            ),
            builder: (context, scooter, _) {
              if (!scooter.isLibrescoot) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 16),
                child: SplitButton(
                  actions: [
                    SplitButtonAction(
                      icon: Icons.restart_alt_rounded,
                      label: FlutterI18n.translate(context, "controls_reboot"),
                      onPressed: () async {
                        try {
                          await context.read<ScooterService>().reboot();
                          if (!context.mounted) return;
                          Navigator.of(context).pop();
                        } catch (e) {
                          Fluttertoast.showToast(msg: e.toString());
                        }
                      },
                    ),
                    if (scooter.permitsHardReboot)
                      SplitButtonAction(
                        icon: Icons.warning_amber_rounded,
                        label: FlutterI18n.translate(context, "controls_hard_reboot"),
                        onPressed: () async {
                          final confirmed = await _confirmHardReboot(context);
                          if (!confirmed || !context.mounted) return;
                          try {
                            await context.read<ScooterService>().hardReboot();
                            if (!context.mounted) return;
                            Navigator.of(context).pop();
                          } catch (e) {
                            Fluttertoast.showToast(msg: e.toString());
                          }
                        },
                      ),
                  ],
                ),
              );
            },
          ),
          SizedBox(height: 64),
        ],
      ),
    );
  }
}
