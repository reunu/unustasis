import 'dart:async';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:local_auth/local_auth.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:scooter_core/actions.dart' as core show HandlebarWarning;

import 'package:unustasis/feature_flags.dart';
import 'package:unustasis/ui/dialogs/battery_feature_announcement.dart';
import 'package:unustasis/ui/dialogs/seat_warning.dart';
import 'package:unustasis/ui/widgets/leaves.dart';
import 'package:unustasis/ui/widgets/scooter_action_button.dart';
import 'package:unustasis/ui/dialogs/onboarding_popups.dart';
import 'package:unustasis/ui/dialogs/handlebar_warning.dart';
import 'package:unustasis/ui/icons/icomoon.dart';
import 'package:unustasis/ui/theme/theme_helper.dart';
import 'package:unustasis/ui/screens/onboarding_screen.dart';
import 'package:unustasis/scooter_service.dart';
import 'package:unustasis/domain/license_plate.dart';
import 'package:unustasis/domain/scooter_state.dart';
import 'package:unustasis/domain/scooter_vehicle_state.dart';
import 'package:unustasis/domain/scooter_power_state.dart';
import 'package:unustasis/ui/widgets/scooter_3d/scooter_3d_visual.dart';
import 'package:unustasis/ui/screens/stats/battery_screen.dart';
import 'package:unustasis/ui/screens/stats/scooter_screen.dart';
import 'package:unustasis/ui/screens/stats/settings_screen.dart';
import 'package:unustasis/ui/screens/stats/support_screen.dart';
import 'package:unustasis/ui/sheets/control_sheet.dart';
import 'package:unustasis/ui/theme/app_theme.dart';
import 'package:unustasis/ui/widgets/snowfall.dart';
import 'package:unustasis/ui/widgets/clouds.dart';
import 'package:unustasis/ui/widgets/grassscape.dart';
import 'package:unustasis/ui/widgets/wide_layout.dart';
import 'package:unustasis/service/recap_service.dart';
import 'package:unustasis/ui/widgets/recap_entry.dart';
import 'package:unustasis/ui/screens/navigation_screen.dart';

class HomeScreen extends StatefulWidget {
  final bool? forceOpen;
  final bool batteryTrackerEnabled;
  const HomeScreen({this.forceOpen, this.batteryTrackerEnabled = sunshineBatteryRegistrationEnabled, super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final log = Logger('HomeScreen');
  bool _authenticated = false;
  bool _checkingAuthentication = true;
  bool _authenticating = false;
  bool _authenticationFailed = false;
  bool _startupNoticesFinished = false;
  bool _batteryPromptScheduled = false;
  bool _batteryPromptShowing = false;
  bool _batteryPromptHandled = false;
  double _navigationDragDistance = 0;
  StreamSubscription<core.HandlebarWarning>? _warningSubscription;
  ScooterService? _warningService;

  // Seasonal
  bool _snowing = false;
  bool _forceHover = false;
  bool _spring = false;
  bool _fall = false;

  @override
  void initState() {
    super.initState();
    _authenticated = widget.forceOpen == true;
    _startupNoticesFinished = widget.forceOpen == true;
    if (widget.forceOpen != true) {
      log.fine("Redirecting or starting");
      redirectOrStart();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final service = context.read<ScooterService>();
    if (identical(service, _warningService)) return;
    _warningSubscription?.cancel();
    _warningService?.removeListener(_scheduleBatteryPrompt);
    _warningService = service;
    service.addListener(_scheduleBatteryPrompt);
    _scheduleBatteryPrompt();
    _warningSubscription = service.actionWarnings.listen((warning) {
      if (mounted) showHandlebarWarning(didNotUnlock: warning.didNotUnlock);
    });
  }

  @override
  void dispose() {
    _warningSubscription?.cancel();
    _warningService?.removeListener(_scheduleBatteryPrompt);
    super.dispose();
  }

  Future<void> _startSeasonal() async {
    SharedPreferencesAsync prefs = SharedPreferencesAsync();
    if (await prefs.getBool("seasonal") ?? true) {
      switch (DateTime.now().month) {
        case 12:
          // December, snow season!
          setState(() => _snowing = true);
        case 4:
          if (DateTime.now().day == 1) {
            // April fools calls for flying scooters!
            setState(() => _forceHover = true);
          } else {
            // Easter season, place some easter eggs!
            setState(() => _spring = true);
          }
        case 10:
          // October, it's fall by day and halloween by night
          setState(() => _fall = true);
        // who knows what else might be in the future?
      }
    }
  }

  Future<void> _showNotifications() async {
    // for future reference, this is how to do non-server notifications:
    // SharedPreferencesAsync prefs = SharedPreferencesAsync();
    // if (Platform.isAndroid && await prefs.getBool("widgetOnboarded") != true && mounted) {
    //   await showWidgetOnboarding(context);
    //   await prefs.setBool("widgetOnboarded", true);
    // }
    if (mounted) await showServerNotifications(context);
    _startupNoticesFinished = true;
    _scheduleBatteryPrompt();
  }

  bool get _canShowBatteryPrompt => mounted && _authenticated && _startupNoticesFinished &&
      _warningService?.connected == true && ModalRoute.of(context)?.isCurrent == true &&
      (WidgetsBinding.instance.lifecycleState == null ||
       WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);

  void _scheduleBatteryPrompt() {
    if (!mounted || !widget.batteryTrackerEnabled || _batteryPromptHandled ||
        _batteryPromptShowing || _batteryPromptScheduled) {
      return;
    }
    _batteryPromptScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _batteryPromptScheduled = false;
      if (!_canShowBatteryPrompt) return;
      _batteryPromptShowing = true;
      try {
        _batteryPromptHandled = await showBatteryFeatureAnnouncement(context,
          enabled: widget.batteryTrackerEnabled, canShow: () => _canShowBatteryPrompt);
      } finally {
        _batteryPromptShowing = false;
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    if (!_authenticated) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.lock_outline, size: 48),
                  const SizedBox(height: 16),
                  Text(FlutterI18n.translate(context, 'biometrics_message'), textAlign: TextAlign.center),
                  if (_authenticationFailed) ...[
                    const SizedBox(height: 16),
                    Text(FlutterI18n.translate(context, 'biometrics_failed'), textAlign: TextAlign.center),
                  ],
                  const SizedBox(height: 24),
                  if (_checkingAuthentication || _authenticating)
                    const CircularProgressIndicator()
                  else
                    FilledButton(
                      onPressed: _authenticate,
                      child: Text(FlutterI18n.translate(context, 'biometrics_retry')),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      extendBodyBehindAppBar: true,
      // Nothing is typed here. A keyboard left over from the launcher would
      // otherwise squeeze the screen for a moment while the app opens.
      resizeToAvoidBottomInset: false,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: context.isDarkMode
            ? const SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: Brightness.light,
                systemNavigationBarColor: Colors.transparent,
              )
            : const SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: Brightness.dark,
                systemNavigationBarColor: Colors.transparent,
              ),
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              StateCircle(
                connected: context.select(
                  (ScooterService service) => service.connected,
                ),
                scooterState: context.select(
                  (ScooterService service) => service.state,
                ),
                scanning: context.select(
                  (ScooterService service) => service.scanning,
                ),
                halloween: _fall && context.isDarkMode,
                fall: _fall && !context.isDarkMode,
              ),
              if (_fall && !context.isDarkMode)
                LeavesBackground(
                  backgroundColor: Colors.transparent,
                  leafColors: const [
                    Color(0xFF8B4000), // brown
                    Color(0xFFFF8C00), // dark orange
                    Color(0xFFFFC107), // amber
                    Color(0xFFB7410E), // russet
                  ],
                  leafCount: 15,
                ),
              if (_snowing)
                SnowfallBackground(
                  backgroundColor: Colors.transparent,
                  snowflakeColor:
                      context.isDarkMode ? Colors.white.withValues(alpha: 0.15) : Colors.black.withValues(alpha: 0.05),
                ),
              if (_fall && context.isDarkMode)
                AnimatedOpacity(
                  opacity: context.watch<ScooterService>().connected == true ? 1.0 : 0.5,
                  duration: Duration(milliseconds: 500),
                  child: Clouds(),
                ),
              if (_spring)
                AnimatedOpacity(
                  opacity: context.watch<ScooterService>().connected == true ? 1.0 : 0.0,
                  duration: Duration(milliseconds: 500),
                  child: GrassScape(),
                ),
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onVerticalDragStart: (_) => _navigationDragDistance = 0,
                onVerticalDragUpdate: (details) {
                  _navigationDragDistance = (_navigationDragDistance - details.delta.dy).clamp(0, double.infinity);
                },
                onVerticalDragEnd: (details) {
                  final velocity = details.primaryVelocity ?? 0;
                  if (_navigationDragDistance >= 96 || (_navigationDragDistance >= 48 && velocity < -500)) {
                    _openNavigationSheet();
                  }
                  _navigationDragDistance = 0;
                },
                onVerticalDragCancel: () => _navigationDragDistance = 0,
                child: SafeArea(
                  maintainBottomViewPadding: true,
                  child: Stack(
                    children: [
                      Positioned(
                        top: 0,
                        left: 8,
                        child: IconButton(
                          icon: const Icon(Icons.help_outline),
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => const SupportScreen(),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 0,
                        right: 8,
                        child: IconButton(
                          icon: const Icon(Icons.settings_outlined),
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => const SettingsScreen(),
                            ),
                          ),
                        ),
                      ),
                      const Positioned(
                        top: 0,
                        height: 48,
                        left: 64,
                        right: 64,
                        child: Center(child: RecapPill()),
                      ),
                      Padding(
                        // More room above the name while the recap pill is shown.
                        padding: EdgeInsets.only(top: RecapAvailability.isAvailable() ? 56 : 40, bottom: 8),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.max,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (context) => const ScooterScreen(),
                                    ),
                                  ),
                                  // // Hidden for stable release, but useful for various debugging
                                  // onLongPress: () {
                                  //   Navigator.push(
                                  //     context,
                                  //     MaterialPageRoute(
                                  //       builder: (context) => const LsKeycardScreen(),
                                  //     ),
                                  //   );
                                  // },
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SizedBox(
                                        width: context.select(
                                          (ScooterService service) => service.connected,
                                        )
                                            ? 32
                                            : 0,
                                      ),
                                      Flexible(
                                        child: Text(
                                          context.select<ScooterService, String?>(
                                                (service) => service.identity.name,
                                              ) ??
                                              FlutterI18n.translate(
                                                context,
                                                "stats_no_name",
                                              ),
                                          style: Theme.of(context).textTheme.headlineLarge?.copyWith(height: 1.1),
                                          textAlign: TextAlign.center,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      const Icon(
                                        Icons.arrow_forward_ios_rounded,
                                        size: 16,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const StatusText(),
                            if (context.select<ScooterService, String?>(
                                      (service) => service.identity.name,
                                    ) !=
                                    null &&
                                context.select<ScooterService, String?>(
                                      (service) => service.identity.name,
                                    ) !=
                                    FlutterI18n.translate(
                                      context,
                                      "stats_no_name",
                                    ) &&
                                (context.select<ScooterService, int?>(
                                          (service) => service.battery.primarySOC,
                                        ) !=
                                        null ||
                                    context.select<ScooterService, int?>(
                                          (service) => service.battery.secondarySOC,
                                        ) !=
                                        null))
                              Material(
                                borderRadius: BorderRadius.circular(8),
                                color: Colors.transparent,
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (context) => const BatteryScreen(),
                                    ),
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.all(16.0),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        const SizedBox(width: 16),
                                        BatteryBars(
                                          primarySOC: context.select<ScooterService, int?>(
                                            (service) => service.battery.primarySOC,
                                          ),
                                          secondarySOC: context.select<ScooterService, int?>(
                                            (service) => service.battery.secondarySOC,
                                          ),
                                          dataIsOld: context.select<ScooterService, DateTime?>(
                                                    (service) => service.identity.lastPing,
                                                  ) ==
                                                  null
                                              ? true
                                              : context
                                                      .select<ScooterService, DateTime?>(
                                                        (service) => service.identity.lastPing,
                                                      )!
                                                      .difference(
                                                        DateTime.now(),
                                                      )
                                                      .inMinutes
                                                      .abs() >
                                                  5,
                                        ),
                                        const SizedBox(width: 8),
                                        const Icon(
                                          Icons.arrow_forward_ios_rounded,
                                          size: 12,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            Expanded(
                              child: Scooter3DVisual(
                                color: context.select(
                                  (ScooterService service) =>
                                      service.savedScooters[service.selectedScooterId]?.color ?? service.identity.color,
                                ),
                                paint: context.select(
                                  (ScooterService service) => service.savedScooters[service.selectedScooterId]?.paint,
                                ),
                                state: context.select(
                                  (ScooterService service) => service.state,
                                ),
                                scanning: context.select(
                                  (ScooterService service) => service.scanning,
                                ),
                                blinkerLeft: context.select((ScooterService service) => service.blinkers.left),
                                blinkerRight: context.select((ScooterService service) => service.blinkers.right),
                                plate: context.select(
                                  (ScooterService service) => placeholderPlate(
                                    service.selectedScooterId ?? '',
                                    librescoot: service.identity.isLibrescoot == true,
                                  ),
                                ),
                                winter: _snowing,
                                aprilFools: _forceHover,
                                halloween: _fall && context.isDarkMode,
                                handlebarLocked: context.select(
                                  (ScooterService service) => service.vehicle.handlebarsLocked == true,
                                ),
                                seatOpen: context.select(
                                  (ScooterService service) => service.vehicle.seatClosed == false,
                                ),
                                // An empty slot reports no charge.
                                primaryBattery: context.select(
                                  (ScooterService service) => (service.battery.primarySOC ?? 0) > 0,
                                ),
                                secondaryBattery: context.select(
                                  (ScooterService service) => (service.battery.secondarySOC ?? 0) > 0,
                                ),
                                interactive: true,
                              ),
                            ),
                            WideContent(
                              maxWidth: 800,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                mainAxisSize: MainAxisSize.max,
                                children: [
                                  const SeatButton(),
                                  Selector<ScooterService, ScooterState?>(
                                    selector: (context, service) => service.state,
                                    builder: (context, state, _) {
                                      return Expanded(
                                        child: ScooterPowerButton(
                                          action: state != null && state.isReadyForLockChange
                                              ? (state.isOn
                                                  ? () async {
                                                      try {
                                                        if (!context.mounted ||
                                                            !await lockWithSeatConfirmation(
                                                                context, context.read<ScooterService>())) {
                                                          return;
                                                        }
                                                      } catch (e, stack) {
                                                        log.severe(
                                                          "Problem opening the seat",
                                                          e,
                                                          stack,
                                                        );
                                                        Fluttertoast.showToast(
                                                          msg: e.toString(),
                                                        );
                                                      }
                                                    }
                                                  : (state == ScooterState.standby
                                                      ? () async {
                                                          try {
                                                            await context.read<ScooterService>().unlock();
                                                          } catch (e, stack) {
                                                            log.warning('Could not unlock scooter', e, stack);
                                                            if (context.mounted) {
                                                              Fluttertoast.showToast(
                                                                msg: FlutterI18n.translate(context, 'home_unlock_failed'),
                                                              );
                                                            }
                                                          }
                                                        }
                                                      : () async {
                                                          try {
                                                            await context.read<ScooterService>().wakeUpAndUnlock();
                                                          } catch (e, stack) {
                                                            log.warning('Could not wake and unlock scooter', e, stack);
                                                            if (context.mounted) {
                                                              Fluttertoast.showToast(
                                                                msg: FlutterI18n.translate(context, 'home_unlock_failed'),
                                                              );
                                                            }
                                                          }
                                                        }))
                                              : null,
                                          icon: state != null && state.isOn ? Icons.lock_open : Icons.lock_outline,
                                          label: state != null && state.isOn
                                              ? FlutterI18n.translate(
                                                  context,
                                                  "home_lock_button",
                                                )
                                              : FlutterI18n.translate(
                                                  context,
                                                  "home_unlock_button",
                                                ),
                                        ),
                                      );
                                    },
                                  ),
                                  Selector<ScooterService, ({bool scanning, bool connected})>(
                                    selector: (context, service) => (
                                      scanning: service.scanning,
                                      connected: service.connected,
                                    ),
                                    builder: (context, state, _) {
                                      return Expanded(
                                        child: ScooterActionButton(
                                          onPressed: !state.scanning
                                              ? () {
                                                  if (!state.connected) {
                                                    log.info(
                                                      "Manually reconnecting...",
                                                    );
                                                    try {
                                                      context.read<ScooterService>().start();
                                                    } catch (e, stack) {
                                                      log.severe(
                                                        "Reconnect button failed",
                                                        e,
                                                        stack,
                                                      );
                                                    }
                                                  } else {
                                                    showModalBottomSheet<void>(
                                                      context: context,
                                                      showDragHandle: true,
                                                      isScrollControlled: true,
                                                      builder: (BuildContext context) {
                                                        return ControlSheet();
                                                      },
                                                    );
                                                  }
                                                }
                                              : null,
                                          icon: !state.connected ? Icons.refresh_rounded : Icons.more_vert_rounded,
                                          label: !state.connected
                                              ? FlutterI18n.translate(
                                                  context,
                                                  "home_reconnect_button",
                                                )
                                              : FlutterI18n.translate(
                                                  context,
                                                  "home_controls_button",
                                                ),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: _navigationCue(),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _navigationCue() {
    return Selector<ScooterService, ({bool visible, bool active, bool pending})>(
      selector: (context, service) => (
        visible: service.identity.isLibrescoot == true || kDebugMode,
        active: service.vehicle.navigationActive == true,
        pending: service.pendingNavigation != null,
      ),
      builder: (context, state, child) {
        if (!state.visible) return const SizedBox.shrink();
        return Semantics(
          button: true,
          label: FlutterI18n.translate(context, 'nav_title'),
          value: state.active
              ? FlutterI18n.translate(context, 'nav_status_active_title')
              : state.pending
                  ? FlutterI18n.translate(context, 'nav_status_pending_title')
                  : null,
          excludeSemantics: true,
          onTap: _openNavigationSheet,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _openNavigationSheet,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: double.infinity, minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Badge(
                      isLabelVisible: state.active || state.pending,
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      child: SizedBox(
                        height: 14,
                        width: 22,
                        child: OverflowBox(
                          maxHeight: 22,
                          child: Icon(
                            Icons.keyboard_arrow_up_rounded,
                            size: 22,
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    Text(
                      FlutterI18n.translate(context, 'home_navigation_hint'),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _openNavigationSheet() {
    if (context.read<ScooterService>().identity.isLibrescoot != true && !kDebugMode) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      clipBehavior: Clip.antiAlias,
      builder: (context) => SizedBox(
        // The native drag handle occupies the remaining 48 logical pixels.
        height: MediaQuery.sizeOf(context).height * 0.9 - kMinInteractiveDimension,
        child: const NavigationScreen(embedded: true),
      ),
    );
  }

  void showHandlebarWarning({required bool didNotUnlock}) {
    showDialog<bool>(
      context: context,
      barrierDismissible: false, // user must tap button!
      builder: (BuildContext context) {
        return HandlebarWarning(didNotUnlock: didNotUnlock);
      },
    ).then((dontShowAgain) async {
      if (dontShowAgain == true) {
        Logger("").info("Not showing unlocked handlebar warning again");
        await SharedPreferencesAsync().setBool(
          "unlockedHandlebarsWarning",
          false,
        );
      }
    });
  }

  void redirectOrStart() async {
    List<String> ids = await context.read<ScooterService>().getSavedScooterIds();
    log.info("Saved scooters: $ids");
    if (mounted && ids.isEmpty && !kDebugMode) {
      FlutterNativeSplash.remove();
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const OnboardingScreen()),
      );
    } else {
      // already onboarded, set up and proceed with home page
      _startSeasonal();
      _showNotifications();
      // start the scooter service if we're not coming from onboarding
      if (mounted && context.read<ScooterService>().currentScooterId == null) {
        context.read<ScooterService>().start();
      }
    }
    final requiresAuthentication = await SharedPreferencesAsync().getBool("biometrics") ?? false;
    if (!mounted) return;
    setState(() => _checkingAuthentication = false);
    if (requiresAuthentication) {
      await _authenticate();
    } else {
      context.read<ScooterService>().optionalAuth = true;
      setState(() => _authenticated = true);
      _scheduleBatteryPrompt();
    }
  }

  Future<void> _authenticate() async {
    if (_authenticating) return;
    final service = context.read<ScooterService>();
    service.optionalAuth = false;
    setState(() {
      _authenticating = true;
      _authenticationFailed = false;
    });
    var authenticated = false;
    try {
      authenticated = await LocalAuthentication().authenticate(
        localizedReason: FlutterI18n.translate(context, "biometrics_message"),
      );
      log.info("Startup authentication ${authenticated ? 'succeeded' : 'cancelled or rejected'}");
    } catch (e, stack) {
      log.info("Biometrics failed", e, stack);
    }
    if (!mounted) return;
    service.optionalAuth = authenticated;
    setState(() {
      _authenticated = authenticated;
      _authenticating = false;
      _authenticationFailed = !authenticated;
    });
    _scheduleBatteryPrompt();
  }
}

class SeatButton extends StatelessWidget {
  const SeatButton({super.key});

  @override
  Widget build(BuildContext context) {
    return Selector<ScooterService, ({bool? seatClosed, ScooterState? state})>(
      selector: (context, service) => (seatClosed: service.vehicle.seatClosed, state: service.state),
      builder: (context, data, _) {
        return Expanded(
          child: ScooterActionButton(
            onPressed: context.select((ScooterService service) => service.connected) &&
                    data.state != null &&
                    data.seatClosed == true &&
                    context.select(
                          (ScooterService service) => service.scanning,
                        ) ==
                        false &&
                    data.state!.isReadyForSeatOpen == true
                ? context.read<ScooterService>().openSeat
                : null,
            label: data.seatClosed == false
                ? FlutterI18n.translate(context, "home_seat_button_open")
                : FlutterI18n.translate(context, "home_seat_button_closed"),
            icon: data.seatClosed == false ? Icomoon.seat_open : Icomoon.seat_closed,
            iconColor: data.seatClosed == false ? Theme.of(context).colorScheme.error : null,
          ),
        );
      },
    );
  }
}

class BatteryBars extends StatelessWidget {
  const BatteryBars({
    required this.primarySOC,
    required this.secondarySOC,
    required this.dataIsOld,
    this.compact = false,
    this.alignment = WrapAlignment.center,
    super.key,
  });

  final int? primarySOC;
  final int? secondarySOC;
  final bool? dataIsOld;
  final bool compact;
  final WrapAlignment alignment;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: alignment,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (primarySOC != null) ...[
          SizedBox(
            width: compact ? 40 : MediaQuery.of(context).size.width / 6,
            child: LinearProgressIndicator(
              backgroundColor: Theme.of(context).colorScheme.batteryTrack,
              minHeight: compact ? 6 : 8,
              borderRadius: BorderRadius.circular(8),
              value: primarySOC! / 100.0,
              color: (dataIsOld ?? true) // if null or true, data is old
                  ? Theme.of(
                      context,
                    ).colorScheme.onSurface.withValues(alpha: 0.4)
                  : primarySOC! <= 15
                      ? Theme.of(context).colorScheme.error
                      : Theme.of(context).colorScheme.primary,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            "$primarySOC%",
            style: compact ? Theme.of(context).textTheme.bodySmall : null,
          ),
        ],
        if (primarySOC != null && secondarySOC != null && secondarySOC! > 0) const VerticalDivider(),
        if (secondarySOC != null && secondarySOC! > 0) ...[
          SizedBox(
            width: compact ? 40 : MediaQuery.of(context).size.width / 6,
            child: LinearProgressIndicator(
              backgroundColor: Theme.of(context).colorScheme.batteryTrack,
              minHeight: compact ? 6 : 8,
              borderRadius: BorderRadius.circular(8),
              value: secondarySOC! / 100.0,
              color: (dataIsOld ?? true) // if null or true, data is old
                  ? Theme.of(
                      context,
                    ).colorScheme.onSurface.withValues(alpha: 0.4)
                  : secondarySOC! <= 15
                      ? Theme.of(context).colorScheme.error
                      : Theme.of(context).colorScheme.primary,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            "$secondarySOC%",
            style: compact ? Theme.of(context).textTheme.bodySmall : null,
          ),
        ],
      ],
    );
  }
}

class StatusText extends StatelessWidget {
  const StatusText({super.key});

  @override
  Widget build(BuildContext context) {
    return Selector<
        ScooterService,
        ({
          bool connected,
          bool scanning,
          ScooterState? state,
          ScooterVehicleState? vehicleState,
          ScooterPowerState? powerState,
          bool isLibrescoot,
          bool? handlebarsLocked,
        })>(
      selector: (context, service) => (
        state: service.state,
        scanning: service.scanning,
        connected: service.connected,
        vehicleState: service.vehicleState,
        powerState: service.powerState,
        isLibrescoot: service.identity.isLibrescoot == true,
        handlebarsLocked: service.vehicle.handlebarsLocked,
      ),
      builder: (context, data, _) {
        String stateText;

        if (data.scanning && (data.state == null || data.state == ScooterState.disconnected)) {
          stateText = context.read<ScooterService>().savedScooters.isNotEmpty
              ? FlutterI18n.translate(context, "home_scanning_known")
              : FlutterI18n.translate(context, "home_scanning");
        } else if (data.connected && data.vehicleState != null && data.powerState != null) {
          // Show vehicle state and power state separately (if power state is not running)
          stateText = data.vehicleState!.name(context);
          if (data.powerState != ScooterPowerState.running && data.powerState != ScooterPowerState.unknown) {
            // don't show unknown power states
            stateText += " · ${data.powerState!.name(context)}";
          }
        } else {
          stateText =
              data.state != null ? data.state!.name(context) : FlutterI18n.translate(context, "home_loading_state");
        }

        final handlebarText =
            data.connected && data.handlebarsLocked == false ? FlutterI18n.translate(context, "home_unlocked") : null;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    stateText,
                    style: Theme.of(context).textTheme.titleMedium,
                    textAlign: TextAlign.center,
                  ),
                ),
                if (data.isLibrescoot) ...[
                  const SizedBox(width: 6),
                  const Icon(Icons.local_fire_department_outlined, size: 18),
                ],
              ],
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeInOut,
              alignment: Alignment.topCenter,
              child: handlebarText == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        handlebarText,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                        textAlign: TextAlign.center,
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}

class StateCircle extends StatelessWidget {
  const StateCircle({
    super.key,
    required bool scanning,
    required bool connected,
    bool halloween = false,
    bool fall = false,
    required ScooterState? scooterState,
  })  : _scanning = scanning,
        _connected = connected,
        _halloween = halloween,
        _fall = fall,
        _scooterState = scooterState;

  final bool _scanning;
  final bool _connected;
  final bool _halloween;
  final bool _fall;
  final ScooterState? _scooterState;

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      duration: const Duration(milliseconds: 800),
      curve: Curves.easeOutBack,
      scale: _connected
          ? _scooterState == ScooterState.parked
              ? 1.5
              : (_scooterState == ScooterState.ready)
                  ? 3
                  : 1.2
          : _scanning
              ? 1.5
              : 0,
      child: Container(
        width: MediaQuery.of(context).size.width,
        height: MediaQuery.of(context).size.width,
        decoration: BoxDecoration(
          boxShadow: _halloween && _scooterState?.isOn == true
              ? [
                  BoxShadow(
                    color: Color(0xFFFFCD6F).withAlpha(150),
                    blurRadius: 100,
                    spreadRadius: 10,
                  ),
                ]
              : null,
          image: _halloween
              ? DecorationImage(
                  image: AssetImage("images/decoration/moon.webp"), fit: BoxFit.cover, opacity: _connected ? 0.2 : 0.05)
              : null,
          shape: BoxShape.circle,
          color: _scooterState?.isOn == true
              ? context.isDarkMode
                  ? _halloween
                      ? Color(0xFFFFCD6F).withAlpha(50)
                      : HSLColor.fromColor(
                          Theme.of(context).colorScheme.primary,
                        ).withLightness(0.18).toColor()
                  : _fall
                      ? Color(0xFFFF8400).withAlpha(100)
                      : HSLColor.fromColor(
                          Theme.of(context).colorScheme.primary,
                        ).withAlpha(0.3).toColor()
              : Theme.of(context).colorScheme.surfaceContainer.withValues(
                    alpha: context.isDarkMode ? 0.5 : 0.7,
                  ),
        ),
      ),
    );
  }
}

class ScooterPowerButton extends StatefulWidget {
  const ScooterPowerButton({
    super.key,
    required Future<void> Function()? action,
    Widget? child,
    required IconData icon,
    required String label,
    bool? easterEgg,
  })  : _action = action,
        _icon = icon,
        _label = label,
        _easterEgg = easterEgg;

  final Future<void> Function()? _action;
  final String _label;
  final IconData _icon;
  final bool? _easterEgg;

  @override
  State<ScooterPowerButton> createState() => _ScooterPowerButtonState();
}

class _ScooterPowerButtonState extends State<ScooterPowerButton> with SingleTickerProviderStateMixin {
  bool loading = false;
  bool disabled = false;
  int? randomEgg = Random().nextInt(8);
  double scale = 1.0;

  @override
  Widget build(BuildContext context) {
    Color mainColor = widget._action == null
        ? Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.2)
        : Theme.of(context).colorScheme.primary;
    disabled = widget._action == null;

    return Column(
      children: [
        GestureDetector(
          onTapDown: (_) {
            if (disabled || loading) return;
            setState(() {
              scale = 0.8; // Shrink the button immediately on tapdown
            });
          },
          onLongPressCancel: () {
            if (disabled || loading) return;
            setState(() {
              scale = 1.0; // Return to full size on cancel
            });
          },
          //onTapUp: (_) {
          //  setState(() {
          //    scale = 1.0; // Return to full size after tapup
          //  });
          //},
          child: AnimatedScale(
            scale: scale,
            duration: const Duration(milliseconds: 400),
            curve: Curves.easeOutBack,
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(width: 2, color: mainColor),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Padding(
                padding: const EdgeInsets.all(8.0),
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    elevation: 0,
                    padding: EdgeInsets.zero,
                    backgroundColor: loading
                        ? Theme.of(context).colorScheme.surface
                        : (widget._easterEgg == true
                            ? disabled
                                ? Colors.white38
                                : Colors.white
                            : mainColor),
                  ),
                  onPressed: disabled
                      ? null
                      : () {
                          Fluttertoast.showToast(msg: widget._label);
                        },
                  onLongPress: disabled
                      ? null
                      : () async {
                          setState(() => loading = true);
                          try {
                            await widget._action!();
                          } finally {
                            if (mounted) {
                              setState(() {
                                loading = false;
                                scale = 1.0;
                              });
                            }
                          }
                        },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 24,
                    ),
                    decoration: widget._easterEgg == true
                        ? BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              width: 2,
                              color: !disabled && widget._easterEgg == true ? mainColor : Colors.transparent,
                            ),
                            image: DecorationImage(
                              image: AssetImage(
                                "images/decoration/egg_$randomEgg.webp",
                              ),
                              fit: BoxFit.cover,
                              opacity: disabled ? 0.3 : 1,
                            ),
                          )
                        : null,
                    child: loading
                        ? SizedBox(
                            height: 28,
                            width: 28,
                            child: CircularProgressIndicator(
                              color: mainColor,
                              strokeWidth: 2,
                            ),
                          )
                        : Icon(
                            widget._icon,
                            color: widget._easterEgg == true && !context.isDarkMode
                                ? (disabled ? Colors.black26 : Colors.black87)
                                : Theme.of(context).colorScheme.surface,
                            size: 28,
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          widget._label,
          style: Theme.of(
            context,
          ).textTheme.labelLarge?.copyWith(color: mainColor),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
