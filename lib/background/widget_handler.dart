import '../fonts.dart';

// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:home_widget/home_widget.dart';
import 'package:latlong2/latlong.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../background/background_i18n.dart';
import '../background/tasker_bridge.dart';
import '../background/translate_static.dart';
import '../domain/scooter_state.dart';
import '../domain/widget_range.dart';

// value cache
bool _connected = false;
bool _widgetIsScanning = false;
DateTime? _lastPing;
String? _lastPingDifference;
String? _iOSlastPingText;
ScooterState? _scooterState;
String? _stateName;
int? _primarySOC;
int? _secondarySOC;
String? _scooterName;
int? _scooterColor;
String? _scooterPaint;
LatLng? _lastLocation;
bool? _seatClosed;
bool? _scooterLocked = true;
String _lockStateName = "";

Future<void> _updateRangeAndroidWidget() async {
  if (!Platform.isAndroid) return;
  await HomeWidget.updateWidget(
    qualifiedAndroidName: 'de.freal.unustasis.RangeWidgetReceiver',
  );
}

/// Pre-populates in-memory caches from existing HomeWidget data.
/// Prevents passToWidget() from overwriting good widget data with
/// null/default values from a freshly initialized ScooterService.
Future<void> seedCachesFromWidget() async {
  _connected = await HomeWidget.getWidgetData<bool>('connected') ?? false;
  _primarySOC = await HomeWidget.getWidgetData<int?>('soc1');
  _secondarySOC = await HomeWidget.getWidgetData<int?>('soc2');
  _scooterName = await HomeWidget.getWidgetData<String?>('scooterName');
  _scooterColor = await HomeWidget.getWidgetData<int?>('scooterColor');
  _scooterPaint = await HomeWidget.getWidgetData<String?>('scooterPaint');
  _stateName = await HomeWidget.getWidgetData<String?>('stateName');
  _lockStateName = await HomeWidget.getWidgetData<String?>('lockStateName') ?? '';
  _seatClosed = await HomeWidget.getWidgetData<bool?>('seatClosed');
  _scooterLocked = await HomeWidget.getWidgetData<bool?>('scooterLocked');
  _widgetIsScanning = await HomeWidget.getWidgetData<bool>('scanning') ?? false;
  _lastConnectedScooterId = await HomeWidget.getWidgetData<String?>('lastConnectedScooterId');
  int? lastPingInt = await HomeWidget.getWidgetData<int?>('lastPing');
  if (lastPingInt != null) {
    _lastPing = DateTime.fromMillisecondsSinceEpoch(lastPingInt);
    _lastPingDifference = _lastPing?.calculateTimeDifferenceInShort();
    _iOSlastPingText = getLocalizedTimeDiff(_lastPing);
  }
}

void setupWidget() {
  HomeWidget.setAppGroupId('group.de.freal.unustasis');
  HomeWidget.registerInteractivityCallback(backgroundCallback);
  setupWidgetTasks();
}

String widgetTaskID = "de.freal.unustasis.widget_refresh";

Future<void> setupWidgetTasks() async {
  Workmanager().initialize(workmanagerCallback);

  await Workmanager().registerPeriodicTask(
    widgetTaskID,
    widgetTaskID,
    existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    frequency: Duration(minutes: 20),
    initialDelay: Duration(minutes: 1),
  );
}

Future<void> updateWidgetPing() async {
  setWidgetScanning(false);
  setWidgetUnlocking(false);
  HomeWidget.setAppGroupId('group.de.freal.unustasis');
  if (_lastPing != null) {
    // just use the cached ping
    _lastPingDifference = _lastPing?.calculateTimeDifferenceInShort();
    _iOSlastPingText = getLocalizedTimeDiff(_lastPing);
  } else {
    // get the last ping from widget data
    int? lastPingInt = await HomeWidget.getWidgetData<int?>("lastPing");
    if (lastPingInt != null) {
      _lastPing = DateTime.fromMillisecondsSinceEpoch(lastPingInt);
      _lastPingDifference = _lastPing?.calculateTimeDifferenceInShort();
      _iOSlastPingText = getLocalizedTimeDiff(_lastPing);
    }
  }
  await HomeWidget.saveWidgetData<String?>(
    "lastPingDifference",
    _lastPingDifference,
  );
  await HomeWidget.saveWidgetData<String>(
    "iOSlastPingText",
    _iOSlastPingText,
  );
  await HomeWidget.updateWidget(
    qualifiedAndroidName: 'de.freal.unustasis.HomeWidgetReceiver',
    iOSName: "ScooterWidget",
  );
  await _updateRangeAndroidWidget();
  return;
}

// Cache for scooter ID
String? _lastConnectedScooterId;

void passToWidget({
  bool connected = false,
  DateTime? lastPing,
  ScooterState? scooterState,
  int? primarySOC,
  int? secondarySOC,
  String? scooterName,
  int? scooterColor,
  String? scooterPaint,
  LatLng? lastLocation,
  bool? seatClosed,
  bool? scooterLocked,
  String? scooterId,
}) async {
  // Don't overwrite widget state while it's showing the scanning/connecting spinner.
  // backgroundCallback sets scanning=true in its own isolate; the service isolate
  // picks this up via seedCachesFromWidget. Without this guard the scooterService
  // listener would immediately overwrite stateName with "Disconnected".
  if (_widgetIsScanning) return;

  // Set app group ID first on iOS (required before any saveWidgetData calls)
  if (Platform.isIOS) {
    await HomeWidget.setAppGroupId('group.de.freal.unustasis');
  }

  bool updateiOS = primarySOC != _primarySOC ||
      secondarySOC != _secondarySOC ||
      lastPing != _lastPing ||
      scooterName != _scooterName;

  bool updateAndroid = connected != _connected ||
      (scooterState?.isOn) != (_scooterState?.isOn) ||
      (scooterState?.isReadyForSeatOpen) != (_scooterState?.isReadyForSeatOpen) ||
      lastPing?.calculateTimeDifferenceInShort() != _lastPingDifference ||
      getStateNameForWidget(scooterState) != _stateName || //_scooterState || // th is state is ignored in the widget
      primarySOC != _primarySOC ||
      secondarySOC != _secondarySOC ||
      scooterName != _scooterName ||
      scooterColor != _scooterColor ||
      scooterPaint != _scooterPaint ||
      lastLocation != _lastLocation ||
      seatClosed != _seatClosed ||
      scooterLocked != _scooterLocked;

  // update cached values
  _connected = connected;
  _lastPing = lastPing ?? _lastPing;
  _lastPingDifference = lastPing?.calculateTimeDifferenceInShort() ?? _lastPingDifference;
  _iOSlastPingText = getLocalizedTimeDiff(lastPing) ?? _iOSlastPingText;
  _scooterState = scooterState ?? _scooterState;
  _stateName = getStateNameForWidget(scooterState) ?? _stateName;
  _primarySOC = primarySOC ?? _primarySOC;
  _secondarySOC = secondarySOC ?? _secondarySOC;
  _scooterName = scooterName ?? _scooterName;
  if (scooterColor != null) {
    _scooterColor = scooterColor;
    _scooterPaint = scooterPaint;
  }
  _lastLocation = lastLocation ?? _lastLocation;
  _seatClosed = seatClosed ?? _seatClosed;
  _scooterLocked = scooterLocked ?? _scooterLocked;
  _lockStateName = getLocalizedLockStateName(scooterLocked ?? true);

  // update widget data storage
  await HomeWidget.saveWidgetData<bool>("connected", _connected);
  if (_scooterState != null) {
    await HomeWidget.saveWidgetData<bool>("locked", !_scooterState!.isOn);
    await HomeWidget.saveWidgetData<bool>("seatOpenable", _scooterState!.isReadyForSeatOpen);
  }
  await HomeWidget.saveWidgetData<String>("stateName", _stateName);
  await HomeWidget.saveWidgetData<int?>("lastPing", _lastPing?.millisecondsSinceEpoch);
  await HomeWidget.saveWidgetData<String?>("lastPingDifference", _lastPingDifference);
  await HomeWidget.saveWidgetData<String>("iOSlastPingText", _iOSlastPingText);
  await HomeWidget.saveWidgetData<int>("soc1", _primarySOC);
  await HomeWidget.saveWidgetData<int?>("soc2", _secondarySOC);
  await HomeWidget.saveWidgetData<int?>(
    "estimatedRangeKm",
    estimatedWidgetRangeKm(_primarySOC, _secondarySOC),
  );
  await HomeWidget.saveWidgetData<String>("scooterName", _scooterName);
  await HomeWidget.saveWidgetData<int>("scooterColor", _scooterColor);
  await HomeWidget.saveWidgetData<String>("scooterPaint", _scooterPaint);
  await HomeWidget.saveWidgetData<bool>("seatClosed", _seatClosed);
  await HomeWidget.saveWidgetData<bool>("scooterLocked", _scooterLocked ?? true);
  await HomeWidget.saveWidgetData<String>("lockStateName", _lockStateName);
  await HomeWidget.saveWidgetData<String>("lastLat", _lastLocation?.latitude.toString() ?? "0.0");
  await HomeWidget.saveWidgetData<String>("lastLon", _lastLocation?.longitude.toString() ?? "0.0");

  // Save scooter ID for iOS native Bluetooth access (widget lock/unlock)
  if (scooterId != null) {
    _lastConnectedScooterId = scooterId;
  }
  if (_lastConnectedScooterId != null) {
    await HomeWidget.saveWidgetData<String>("lastConnectedScooterId", _lastConnectedScooterId);
  }

  // finally, update if necessary
  if (Platform.isAndroid && updateAndroid) {
    // once everything is set, rebuild the widget
    await HomeWidget.updateWidget(
      qualifiedAndroidName: 'de.freal.unustasis.HomeWidgetReceiver',
    );
    await _updateRangeAndroidWidget();
  } else if (Platform.isIOS && updateiOS) {
    await HomeWidget.setAppGroupId('group.de.freal.unustasis');
    await HomeWidget.updateWidget(
      iOSName: "ScooterWidget",
    );
  } else {
    // no relevant changes, no need to update
  }
}

String? getStateNameForWidget(ScooterState? state) {
  if (state == ScooterState.linking) {
    return ScooterState.disconnected.getNameStatic();
  } else {
    return state.getNameStatic();
  }
}

Future<void> setWidgetUnlocking(bool unlocking) async {
  await HomeWidget.saveWidgetData<bool>("scanning", unlocking);
  await HomeWidget.updateWidget(
    qualifiedAndroidName: 'de.freal.unustasis.HomeWidgetReceiver',
    iOSName: "ScooterWidget",
  );
  await _updateRangeAndroidWidget();
}

Future<void> setWidgetScanning(bool scanning) async {
  _widgetIsScanning = scanning;
  await HomeWidget.saveWidgetData<bool>("scanning", scanning);
  if (scanning) {
    // Show "Connecting…" while scanning.
    final stateName = ScooterState.linking.getNameStatic();
    await HomeWidget.saveWidgetData<String>("stateName", stateName);
    _stateName = stateName;
  }
  // When turning scanning OFF, don't touch stateName.
  // The next passToWidget() call from the scooterService listener
  // will write the correct state. This avoids a brief flash of
  // "Disconnected" between the scan ending and the real state arriving.
  await HomeWidget.updateWidget(
    qualifiedAndroidName: 'de.freal.unustasis.HomeWidgetReceiver',
    iOSName: "ScooterWidget",
  );
  await _updateRangeAndroidWidget();
}

@pragma("vm:entry-point")
FutureOr<void> backgroundCallback(Uri? data) async {
  configureBundledFonts();
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  await BackgroundI18n.instance.init();
  await HomeWidget.setAppGroupId('group.de.freal.unustasis');

  // Determine the action to perform
  String? action;
  // Read from SharedPreferences since this callback runs in a separate isolate
  // where the module-level backgroundScanEnabled variable is not shared.
  final bgScanEnabled = await SharedPreferencesAsync().getBool("backgroundScan") ?? false;

  switch (data?.host) {
    case "scan":
      action = bgScanEnabled ? null : "connect";
    case "lock":
      action = "lock";
    case "unlock":
      action = "unlock";
    case "openseat":
      action = "openseat";
    default:
      print("Unknown command: ${data?.host}");
  }

  final requestId = data?.queryParameters['requestId'];
  if (requestId != null) {
    if (!RegExp(r'^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$').hasMatch(requestId)) {
      return;
    }
    if (action != 'lock' && action != 'unlock' && action != 'openseat') {
      await publishActionResult(requestId, taskerResultUnsupportedAction);
      return;
    }
    final queued = PendingAction(action!, requestId: requestId);
    try {
      await queuePendingAction(queued);
      final service = FlutterBackgroundService();
      if (await service.isRunning()) {
        service.invoke('tasker');
      } else if (!await service.startService()) {
        throw StateError('Background service could not start');
      }
    } catch (e) {
      await dropPendingAction(queued);
      await publishActionResult(requestId, '$taskerResultFailedPrefix$e');
    }
    return;
  }

  // Show scanning feedback immediately so the user sees a spinner
  // while the service spins up and connects.
  if (action != null) {
    setWidgetScanning(true);
  }

  try {
    // Always persist the action so the service can pick it up as a
    // fallback.  When Android suspends the service's Dart isolate,
    // invoke() may silently fail; SharedPreferences ensures the action
    // is not lost.
    if (action != null) {
      final prefs = await SharedPreferences.getInstance();
      // Publish the payload before arming the cross-isolate request.
      await prefs.setString("pendingWidgetActionName", action);
      await prefs.setBool("pendingWidgetAction", true);
    }

    final running = await FlutterBackgroundService().isRunning();
    if (!running) {
      final service = FlutterBackgroundService();
      await service.startService();
      // The action will be picked up and executed by onStart() itself.
    } else {
      // Fast path: invoke directly.  _executeAction() will clear the
      // persisted pending action so it won't run twice.
      if (action != null) {
        FlutterBackgroundService().invoke(action);
      }
    }
  } catch (e) {
    print("Error starting background service: $e");
  }
  await HomeWidget.updateWidget(
    qualifiedAndroidName: 'de.freal.unustasis.HomeWidgetReceiver',
    iOSName: "ScooterWidget",
  );
  await _updateRangeAndroidWidget();
}

@pragma('vm:entry-point')
void workmanagerCallback() {
  configureBundledFonts();
  Workmanager().executeTask((task, inputData) async {
    print("Workmanager task executing: $task");
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    await BackgroundI18n.instance.init();
    if (task == widgetTaskID) {
      await updateWidgetPing();
    } else {
      print("Unknown task: $task");
    }
    // Return true to indicate success to Workmanager.
    return Future.value(true);
  });
}

extension DateTimeExtension on DateTime {
  String? calculateTimeDifferenceInShort() {
    final originalDate = DateTime.now();
    final difference = originalDate.difference(this);

    if (difference.inDays >= 1) {
      return '${difference.inDays}d';
    } else if (difference.inHours >= 1) {
      return '${difference.inHours}h';
    } else {
      return null;
    }
  }
}
