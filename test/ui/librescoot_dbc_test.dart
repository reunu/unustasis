import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:unustasis/ui/screens/recap/librescoot_dbc.dart';

/// How visible [child] is: the product of every opacity above it.
double _opacityOf(WidgetTester tester, Finder child) {
  final layers =
      find.ancestor(of: child, matching: find.byWidgetPredicate((w) => w is Opacity || w is AnimatedOpacity));
  return tester.widgetList(layers).fold(1.0, (v, w) => v * (w is Opacity ? w.opacity : (w as AnimatedOpacity).opacity));
}

Future<void> _pumpFor(WidgetTester tester, Duration total) async {
  for (var t = Duration.zero; t < total; t += const Duration(milliseconds: 100)) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('boots like librescoot.org: logo, animation, then screenshots', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Center(child: SizedBox(width: 348, child: LibrescootDbc()))));
    final logo = find.image(const AssetImage('images/librescoot/boot-logo.png'));
    final firstSlide = find.image(const AssetImage('images/librescoot/cluster-driving-en.png'));

    await _pumpFor(tester, const Duration(milliseconds: 1000));
    expect(_opacityOf(tester, logo), 1, reason: 'boot logo after power-on');
    expect(_opacityOf(tester, firstSlide), 0);

    // Let the Lottie file load, then play through the boot animation (4 s at double speed).
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await _pumpFor(tester, const Duration(milliseconds: 1000));
    expect(_opacityOf(tester, logo), 0);
    expect(_opacityOf(tester, find.byType(Lottie)), 1, reason: 'boot animation');

    // 4 s animation + 0.8 s hand-over: well before the 8 s it ran at full length.
    await _pumpFor(tester, const Duration(milliseconds: 5500));
    expect(_opacityOf(tester, find.byType(Lottie)), 0);
    expect(_opacityOf(tester, firstSlide), 1, reason: 'carousel after the animation');

    await _pumpFor(tester, LibrescootDbc.slideDuration);
    expect(_opacityOf(tester, firstSlide), 0, reason: 'next slide');
  });

  testWidgets('German builds show the German dashboard', (tester) async {
    await tester
        .pumpWidget(const MaterialApp(home: Center(child: SizedBox(width: 348, child: LibrescootDbc(german: true)))));
    expect(find.image(const AssetImage('images/librescoot/cluster-driving-de.png')), findsOneWidget);
    expect(find.image(const AssetImage('images/librescoot/cluster-driving-en.png')), findsNothing);
  });
}
