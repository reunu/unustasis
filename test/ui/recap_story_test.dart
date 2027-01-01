import 'dart:async';

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unustasis/domain/recap/recap_mock_data.dart';
import 'package:unustasis/domain/recap/recap_stats.dart';
import 'package:unustasis/domain/scooter_colors.dart';
import 'package:unustasis/service/recap_service.dart';
import 'package:unustasis/ui/screens/recap/recap_pages.dart';
import 'package:unustasis/ui/screens/recap/recap_screen.dart';
import 'package:unustasis/ui/screens/recap/recap_widgets.dart';
import 'package:unustasis/ui/theme/app_theme.dart';
import 'package:unustasis/ui/widgets/clouds.dart';
import 'package:unustasis/ui/widgets/primary_button.dart';

import '../support/inline_asset_bundle.dart';

final _now = DateTime(2026, 12, 2, 12);

RecapData _data(
        {bool maps = false,
        bool librescoot = false,
        bool empty = false,
        List<int> colors = const [],
        List<RecapScooter> scooters = const []}) =>
    RecapData(
      scooters: scooters,
      stats: computeRecapStats(empty ? const [] : generateMockRecapLog(scooterId: 'MOCK', now: _now), now: _now),
      scooterName: 'Rosie',
      scooterLook: const ScooterColorSelection(3),
      isLibrescoot: librescoot,
      anyLibrescoot: librescoot,
      mapsAllowed: maps,
      mock: true,
      scooterLooks: [for (final color in colors) ScooterColorSelection(color)],
    );

Future<void> _pump(WidgetTester tester, RecapData data, {Size size = const Size(390, 844)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: unustasisLightTheme(),
    localizationsDelegates: [
      FlutterI18nDelegate(
          translationLoader: InlineFileTranslationLoader(basePath: 'assets/i18n', forcedLocale: const Locale('en'))),
    ],
    home: RecapStory(data: data),
  ));
  await tester.pump(const Duration(seconds: 1));
}

Future<void> _next(WidgetTester tester) async {
  await tester.tapAt(const Offset(300, 420));
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  test('pages follow the agreed flow and skip what has no data', () {
    expect(buildRecapPages(_data(maps: true)).map((p) => p.id), [
      'title', 'unlocks', 'days', 'home', 'places', 'farthest', 'hour', 'week', 'year', //
      'batteries', 'co2', 'sources', 'librescoot', 'buildup', 'profile', 'summary', 'outro',
    ]);
    final noMaps = buildRecapPages(_data(maps: false)).map((p) => p.id);
    expect(noMaps, isNot(contains('home')));
    expect(noMaps, contains('librescoot'), reason: 'shown for stock firmware too');
    expect(buildRecapPages(_data(empty: true)).map((p) => p.id), ['title', 'empty']);
  });

  testWidgets('several scooters are counted together and get their own page', (tester) async {
    final data = _data(scooters: const [
      RecapScooter(name: 'Rosie', look: ScooterColorSelection(3), unlocks: 300),
      RecapScooter(name: 'Blue', look: ScooterColorSelection(5), unlocks: 100),
    ]);
    final ids = buildRecapPages(data).map((p) => p.id).toList();
    expect(ids.sublist(1, 4), ['unlocks', 'scooters', 'days']);
    expect(buildRecapPages(_data()).map((p) => p.id), isNot(contains('scooters')));

    await _pump(tester, data);
    expect(find.text('Your 2 scooters'), findsOneWidget);
    await _next(tester);
    expect(find.text('You unlocked your scooters'), findsOneWidget);
    await _next(tester);
    expect(find.text('Split between your scooters'), findsOneWidget);
    expect(find.text('Rosie'), findsOneWidget);
    expect(find.text('Blue'), findsOneWidget);
    final percent = (300 / data.stats.totalUnlocks * 100).round();
    expect(find.text('$percent % of your unlocks'), findsOneWidget);

    final pages = buildRecapPages(data);
    for (var i = 3; i < pages.length; i++) {
      await _next(tester);
      expect(tester.takeException(), isNull, reason: pages[i].id);
    }
    expect(find.text('Thanks for riding.'), findsOneWidget);
  });

  testWidgets('plays every page on a phone screen without layout errors', (tester) async {
    final data = _data();
    final pages = buildRecapPages(data);
    await _pump(tester, data);
    expect(find.text('Your 2026'), findsOneWidget);
    for (var i = 1; i < pages.length; i++) {
      await _next(tester);
      expect(tester.takeException(), isNull, reason: pages[i].id);
    }
    expect(find.text('Thanks for riding.'), findsOneWidget);
    expect(find.text('Watch again'), findsOneWidget);
    // The last page waits for the rider; its segment shows as reached.
    expect(tester.widgetList<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).map((p) => p.value),
        everyElement(1.0));

    await tester.tap(find.text('Watch again'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Your 2026'), findsOneWidget);
  });

  for (final (name, size) in [('folded', Size(412, 915)), ('unfolded', Size(866, 900))]) {
    testWidgets('the scooter fills the title page on a $name foldable', (tester) async {
      final data = _data();
      final pages = buildRecapPages(data);
      await _pump(tester, data, size: size);
      final scooter = tester.getSize(find.byType(Image).first);
      // Like the home screen: as tall as fits, up to 55 % of the width, and
      // well past the old fixed 320 px.
      expect(scooter.width, lessThanOrEqualTo(size.width * 0.55 + 1));
      expect(scooter.height, greaterThan(400));
      for (var i = 1; i < pages.length; i++) {
        await _next(tester);
        expect(tester.takeException(), isNull, reason: pages[i].id);
      }
    });
  }

  testWidgets('pages advance on their own and stop at the summary', (tester) async {
    await _pump(tester, _data());
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('Share'), findsNothing);
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Thanks for riding.'), findsNothing);
  });

  testWidgets('tapping the left edge goes back', (tester) async {
    await _pump(tester, _data());
    await _next(tester);
    expect(find.text('You unlocked your scooter'), findsOneWidget);
    expect(tester.getTopLeft(find.text('You unlocked your scooter')).dx, 24, reason: 'page uses the full width');
    await tester.tapAt(const Offset(40, 420));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Your 2026'), findsOneWidget);
  });

  testWidgets('screen readers page through the tap zones and pause with a long press', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, _data());
    final next = find.semantics.byLabel('Next page');
    final previous = find.semantics.byLabel('Previous page');

    tester.semantics.tap(next);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('You unlocked your scooter'), findsOneWidget);
    tester.semantics.tap(previous);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Your 2026'), findsOneWidget);

    // Paused until the next long press, not just while held.
    tester.semantics.longPress(next);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('Your 2026'), findsOneWidget);
    tester.semantics.longPress(next);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('You unlocked your scooter'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('no upgrade pitch when another saved scooter already runs Librescoot', (tester) async {
    final base = _data();
    final data = RecapData(
      stats: base.stats,
      scooterName: base.scooterName,
      scooterLook: base.scooterLook,
      isLibrescoot: false,
      anyLibrescoot: true,
      mapsAllowed: false,
      mock: true,
    );
    final pages = buildRecapPages(data);
    await _pump(tester, data);
    for (var i = 0; i < pages.indexWhere((p) => p.id == 'librescoot'); i++) {
      await _next(tester);
    }
    expect(find.text('Make the switch'), findsNothing);
  });

  testWidgets('stock firmware gets the upgrade pitch', (tester) async {
    final data = _data(librescoot: false);
    final pages = buildRecapPages(data);
    await _pump(tester, data);
    for (var i = 0; i < pages.indexWhere((p) => p.id == 'librescoot'); i++) {
      await _next(tester);
    }
    expect(find.text('New year, new you?'), findsOneWidget);
    expect(find.text('Make the switch'), findsOneWidget);
  });

  test('entry points show in the recap window only in release builds', () {
    expect(RecapAvailability.isAvailable(now: DateTime(2026, 11, 30), debug: false), isFalse);
    expect(RecapAvailability.isAvailable(now: DateTime(2026, 12, 1), debug: false), isTrue);
    expect(RecapAvailability.isAvailable(now: DateTime(2027, 1, 15, 23, 59), debug: false), isTrue);
    expect(RecapAvailability.isAvailable(now: DateTime(2027, 1, 16), debug: false), isFalse);
    expect(RecapAvailability.isAvailable(now: DateTime(2026, 6, 1), debug: true), isTrue);
  });

  test('battery icons always fit, however many', () {
    const space = Size(342, 400);
    for (final count in [1, 12, 67, 300, 2000]) {
      final fit = BatteryGrid.layout(count, space);
      final gap = fit.size * 0.3;
      final rows = (count / fit.columns).ceil();
      expect(fit.columns * fit.size + (fit.columns - 1) * gap, lessThanOrEqualTo(space.width), reason: '$count');
      expect(rows * (fit.size + gap) - gap, lessThanOrEqualTo(space.height), reason: '$count');
    }
    expect(BatteryGrid.layout(1, space).size, 48);
    expect(BatteryGrid.layout(67, space).size, greaterThan(BatteryGrid.layout(300, space).size));
  });

  double contrast(Color a, Color b) {
    final la = a.computeLuminance(), lb = b.computeLuminance();
    return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
  }

  test('every page tone keeps text readable (4.5:1)', () {
    final tones = [
      RecapTone.base,
      RecapTone.inverse,
      RecapTone.scooterInverse,
      RecapTone.brand,
      for (final c in scooterColors.values) RecapTone.color(c.displayColor)
    ];
    for (final tone in tones) {
      for (final base in Brightness.values) {
        final cs = tone.theme(base).colorScheme;
        expect(contrast(cs.onSurface, cs.surface), greaterThanOrEqualTo(4.5), reason: '${cs.surface}');
        expect(contrast(recapMutedFor(cs), cs.surface), greaterThanOrEqualTo(4.5), reason: 'muted on ${cs.surface}');
      }
    }
    expect(recapBrandGreen, const Color(0xFF077953));
    expect(contrast(Colors.white, recapBrandGreen), greaterThanOrEqualTo(4.5));
  });

  test('sections use the scooter colors, never behind the scooter itself', () {
    Color bg(List<RecapPageSpec> pages, String id) =>
        pages.firstWhere((p) => p.id == id).tone.theme(Brightness.light).colorScheme.surface;
    final blue = scooterColors[6]!.displayColor;
    final orange = scooterColors[4]!.displayColor;
    final pages = buildRecapPages(_data(maps: true, colors: [6, 4]));
    expect(bg(pages, 'hour'), blue);
    expect(bg(pages, 'year'), blue);
    expect(bg(pages, 'home'), Colors.white);
    expect(bg(pages, 'profile'), blue);
    expect(bg(pages, 'sources'), orange);
    expect(bg(pages, 'librescoot'), orange);
    expect(bg(pages, 'unlocks'), recapBrandGreen);
    for (final id in ['title', 'librescoot', 'outro']) {
      expect(bg(pages, id), isNot(blue), reason: id);
    }
    // Dark gray, not near-black, behind the scooter artwork.
    expect(bg(pages, 'title'), recapScooterDarkGray);
    expect(bg(pages, 'outro'), recapScooterDarkGray);
    // White and black scooters add no tone of their own.
    final plain = buildRecapPages(_data(maps: true, colors: [1, 0]));
    expect(bg(plain, 'hour'), recapTheme(dark: true).colorScheme.surface);
    expect(bg(plain, 'profile'), recapBrandGreen);
  });

  testWidgets('share card: stasis for unu bottom right, librescoot bottom left', (tester) async {
    final base = _data();
    final data = RecapData(
      stats: base.stats,
      scooterName: 'Rosie',
      scooterLook: const ScooterColorSelection(3),
      isLibrescoot: false, // main scooter is stock…
      anyLibrescoot: true, // …but another saved scooter runs Librescoot
      mapsAllowed: false,
      mock: true,
    );
    final pages = buildRecapPages(data);
    await _pump(tester, data);
    for (var i = 0; i < pages.indexWhere((p) => p.id == 'summary'); i++) {
      await _next(tester);
    }
    final stasis = tester.getTopRight(find.text('stasis for unu'));
    final libre = tester.getTopLeft(find.text('librescoot'));
    expect(libre.dx, lessThan(stasis.dx - 100));
    expect(libre.dy, closeTo(stasis.dy, 2));
  });

  test('the Librescoot page lasts long enough to reach the screenshots', () {
    final page = buildRecapPages(_data()).firstWhere((p) => p.id == 'librescoot');
    expect(page.duration, const Duration(seconds: 16));
  });

  testWidgets('a short burst of unlock buttons, over well before the page ends', (tester) async {
    Future<void> pumpRain({required bool still}) => tester.pumpWidget(MaterialApp(
          theme: unustasisLightTheme(),
          home: MediaQuery(
            data: MediaQueryData(size: const Size(390, 844), disableAnimations: still),
            child: const SizedBox(width: 390, height: 844, child: PowerButtonRain()),
          ),
        ));
    List<Offset> tops() =>
        [for (final e in find.byType(PowerButtonFace).evaluate()) tester.getTopLeft(find.byWidget(e.widget))];

    await pumpRain(still: false);
    await tester.pump(const Duration(milliseconds: 1500));
    final early = tops();
    expect(early.length, greaterThan(15), reason: 'falling during the burst');
    await tester.pump(const Duration(milliseconds: 200));
    expect(tops().first.dy, isNot(early.first.dy), reason: 'moving');

    await tester.pump(PowerButtonRain.burstLength);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(PowerButtonFace), findsNothing, reason: 'all gone after the burst');
    final unlocks = buildRecapPages(_data()).firstWhere((p) => p.id == 'unlocks');
    expect(PowerButtonRain.burstLength, lessThan(unlocks.duration! - const Duration(seconds: 2)));

    await pumpRain(still: true);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.byType(PowerButtonFace), findsNothing, reason: 'reduced motion');
  });

  testWidgets('the summary offers to save the card', (tester) async {
    final data = _data();
    final pages = buildRecapPages(data);
    await _pump(tester, data);
    for (var i = 0; i < pages.indexWhere((p) => p.id == 'summary'); i++) {
      await _next(tester);
    }
    expect(find.text('Save image'), findsOneWidget);
  });

  testWidgets('the CO2 page drifts the home screen clouds', (tester) async {
    final data = _data();
    final pages = buildRecapPages(data);
    await _pump(tester, data);
    for (var i = 0; i < pages.indexWhere((p) => p.id == 'co2'); i++) {
      await _next(tester);
    }
    expect(find.byType(Clouds), findsOneWidget);
    expect(find.byIcon(Icons.cloud_outlined), findsNothing);
  });

  testWidgets('recap clouds drift at double speed, and hold still with reduced motion', (tester) async {
    Future<double> drift({required double speed, required bool animate}) async {
      await tester.pumpWidget(MaterialApp(
        home: SizedBox(width: 390, height: 844, child: Clouds(key: UniqueKey(), speed: speed, animate: animate)),
      ));
      final cloud = find.byType(Image).first;
      final start = tester.getTopLeft(cloud).dx;
      await tester.pump(const Duration(seconds: 2));
      return tester.getTopLeft(cloud).dx - start;
    }

    final normal = await drift(speed: 1, animate: true);
    final doubled = await drift(speed: 2, animate: true);
    expect(normal, greaterThan(0));
    expect(doubled, closeTo(normal * 2, 1));
    expect(await drift(speed: 2, animate: false), 0);
  });

  testWidgets('clouds fade in at the start of the CO2 page and out before it ends', (tester) async {
    final data = _data();
    final pages = buildRecapPages(data);
    await _pump(tester, data);
    for (var i = 0; i < pages.indexWhere((p) => p.id == 'co2'); i++) {
      await _next(tester);
    }
    double fade() =>
        tester.widget<Opacity>(find.ancestor(of: find.byType(Clouds), matching: find.byType(Opacity)).first).opacity;
    // _next leaves us 2.0 s into the 7 s page (the page clock starts on the frame after the tap).
    expect(fade(), 1, reason: 'fully visible mid-page');
    for (var i = 0; i < 45; i++) {
      await tester.pump(const Duration(milliseconds: 100)); // to 6.5 s
    }
    expect(fade(), closeTo(0.5, 0.05), reason: 'fading out in the last second');
  });

  test('half-speed button burst still ends well before the unlocks page', () {
    final unlocks = buildRecapPages(_data()).firstWhere((p) => p.id == 'unlocks');
    expect(PowerButtonRain.fastestFall, 2.2);
    expect(PowerButtonRain.slowestFall, 5.4);
    expect(unlocks.duration! - PowerButtonRain.burstLength, greaterThanOrEqualTo(const Duration(seconds: 2)));
  });

  testWidgets('the outro switches the scooter lights on: DRL first, then the high beam', (tester) async {
    final data = _data();
    final pages = buildRecapPages(data);
    await _pump(tester, data);
    for (var i = 1; i < pages.length - 1; i++) {
      await _next(tester);
    }
    double opacity(String light) => tester
        .widget<Opacity>(find
            .ancestor(of: find.image(AssetImage('images/scooter/$light.webp')), matching: find.byType(Opacity))
            .first)
        .opacity;
    expect(find.image(const AssetImage('images/scooter/light_ring.webp')), findsNothing,
        reason: 'only the last page has lights');

    await tester.tapAt(const Offset(300, 420));
    await tester.pump();
    expect(find.text('Thanks for riding.'), findsOneWidget);
    expect(opacity('light_ring'), 0);
    expect(opacity('light_beam'), 0);

    Duration? drlOn, beamStarted;
    for (var ms = 0; ms <= 3000; ms += 50) {
      final drl = opacity('light_ring'), beam = opacity('light_beam');
      if (beam > 0) {
        beamStarted ??= Duration(milliseconds: ms);
        expect(drl, 1, reason: 'the high beam waits for the DRL');
      }
      if (drl == 1) drlOn ??= Duration(milliseconds: ms);
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(drlOn, isNotNull);
    expect(beamStarted, greaterThan(drlOn!));
    expect(opacity('light_ring'), 1);
    expect(opacity('light_beam'), 1);
  });

  testWidgets('with reduced motion the outro shows the lights on right away', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures.allOn;
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final data = _data();
    final pages = buildRecapPages(data);
    await _pump(tester, data);
    for (var i = 1; i < pages.length; i++) {
      await _next(tester);
    }
    for (final light in ['light_ring', 'light_beam']) {
      final fade = tester.widget<Opacity>(find
          .ancestor(of: find.image(AssetImage('images/scooter/$light.webp')), matching: find.byType(Opacity))
          .first);
      expect(fade.opacity, 1, reason: light);
    }
  });

  testWidgets('with reduced motion each page still gets its full time', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final data = _data();
    final title = buildRecapPages(data).first.duration!;
    await _pump(tester, data);
    await tester.pump(title * 0.5);
    expect(find.text('Your 2026'), findsOneWidget, reason: 'not cut to 5 % of its duration');
    await tester.pump(title * 0.6);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Your 2026'), findsNothing);
  });

  testWidgets('the recap can be closed while it is still loading', (tester) async {
    final never = Completer<RecapData>();
    await tester.pumpWidget(MaterialApp(
      theme: unustasisLightTheme(),
      localizationsDelegates: [
        FlutterI18nDelegate(
            translationLoader: InlineFileTranslationLoader(basePath: 'assets/i18n', forcedLocale: const Locale('en'))),
      ],
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => RecapScreen(load: (_) => never.future),
          )),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('open'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Counting your rides…'), findsOneWidget);
    await tester.tap(find.byType(CloseButton));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(RecapScreen), findsNothing);
  });

  testWidgets('the outro closes the recap', (tester) async {
    final data = _data();
    final pages = buildRecapPages(data);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: unustasisLightTheme(),
      localizationsDelegates: [
        FlutterI18nDelegate(
            translationLoader: InlineFileTranslationLoader(basePath: 'assets/i18n', forcedLocale: const Locale('en'))),
      ],
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RecapStory(data: data))),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('open'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100)); // let the route finish sliding in
    }
    for (var i = 1; i < pages.length; i++) {
      await _next(tester);
    }
    expect(find.text('See all activity'), findsNothing);
    await tester.tap(find.widgetWithText(PrimaryButton, 'Close'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100)); // let the route slide out
    }
    expect(find.byType(RecapStory), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });
}
