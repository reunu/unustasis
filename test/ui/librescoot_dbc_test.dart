import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unustasis/ui/screens/recap/librescoot_dbc.dart';

Future<void> _pumpFor(WidgetTester tester, Duration total) async {
  for (var t = Duration.zero; t < total; t += const Duration(milliseconds: 100)) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

double _opacity(WidgetTester tester, Finder finder) =>
    tester.widget<Opacity>(find.ancestor(of: finder, matching: find.byType(Opacity)).first).opacity;

void main() {
  testWidgets('boots like librescoot.org: power dot, logo, then the animation', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Center(child: SizedBox(width: 348, child: LibrescootDbc()))));
    final logo = find.image(const AssetImage('images/librescoot/boot-logo.png'));
    final animation = find.byKey(LibrescootDbc.animationKey);

    await _pumpFor(tester, const Duration(milliseconds: 1000));
    expect(_opacity(tester, logo), 1, reason: 'boot logo after power-on');
    expect(tester.widget<Opacity>(animation).opacity, 0);

    await _pumpFor(tester, const Duration(milliseconds: 1000));
    expect(_opacity(tester, logo), 0);
    expect(tester.widget<Opacity>(animation).opacity, 1, reason: 'boot animation');

    // The flame keeps flickering for the rest of the page.
    await _pumpFor(tester, const Duration(seconds: 10));
    expect(tester.widget<Opacity>(animation).opacity, 1);
  });
}
