import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unustasis/domain/scooter_colors.dart';
import 'package:unustasis/domain/scooter_state.dart';
import 'package:unustasis/ui/widgets/scooter_3d/scooter_3d_view.dart';
import 'package:unustasis/ui/widgets/scooter_3d/scooter_3d_visual.dart';

void main() {
  test('reads hex colours', () {
    expect(ScooterPaint.fromHex('#FF8800').color, const Color(0xFFFF8800));
    expect(ScooterPaint.fromHex('0057ff', glossy: true).hex, '#0057ff');
    expect(const ScooterPaint(Color(0x8000000A)).hex, '#00000a');
    for (final bad in ['', '#fff', '#ff880000', 'orange']) {
      expect(() => ScooterPaint.fromHex(bad), throwsFormatException, reason: bad);
    }
  });

  /// What the 3D view is asked to show. No web view runs in tests, so the
  /// scene is read in the first frame, before the flat fallback takes over.
  Future<Map<String, Object?>> scene(WidgetTester tester, {ScooterPaint? paint, bool aprilFools = false}) async {
    await tester.pumpWidget(MaterialApp(
      home: Scooter3DVisual(
        key: UniqueKey(),
        state: ScooterState.ready,
        scanning: false,
        blinkerLeft: false,
        blinkerRight: false,
        color: 5,
        paint: paint,
        aprilFools: aprilFools,
      ),
    ));
    final result = tester.widget<Scooter3DView>(find.byType(Scooter3DView)).scene;
    await tester.pumpWidget(const SizedBox());
    return result;
  }

  testWidgets('a custom paint replaces the preset colour', (tester) async {
    final preset = await scene(tester);
    expect(preset['paint'], 'red');
    expect(preset.containsKey('paintColor'), isFalse);

    final custom = await scene(tester, paint: ScooterPaint.fromHex('#ff8800', glossy: true));
    expect(custom, containsPair('paint', 'custom'));
    expect(custom, containsPair('paintColor', '#ff8800'));
    expect(custom, containsPair('glossy', true));

    final prank = await scene(tester, paint: ScooterPaint.fromHex('#ff8800'), aprilFools: true);
    expect(prank['paint'], 'hover');
  });
}
