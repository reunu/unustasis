import 'package:scooter_core/update_planner.dart';
import 'package:test/test.dart';

Map<String, dynamic> asset(String name, List<String>? requires) => {
      'name': name,
      'url': 'https://example.invalid/$name',
      'size': 1,
      if (requires != null) 'ota': {'requires': requires},
    };

FirmwareRelease release(String tag, String compression) => FirmwareRelease.fromJson({
      'tag_name': tag,
      'prerelease': false,
      'assets': [
        for (final variant in ['unu-mdb', 'unu-dbc']) ...[
          asset('librescoot-$variant-$tag.mender', ['artifact.mender-v3', 'payload.$compression']),
          asset('librescoot-$variant-$tag.delta',
              ['artifact.mender-v3', 'delta.xdelta3-v1', 'payload.gzip', 'payload.$compression']),
          asset('librescoot-$variant-$tag.sdimg.gz', null),
        ],
      ],
    });

void main() {
  final pins = FirmwareFeedPins.fromJson({
    'version': 1,
    'bridges': {'stable': {'tag_name': 'v1.4.3'}},
    'capability_anchors': {'stable': {'tag_name': 'v1.4.4'}},
  });
  final feed = [release('v1.4.5', 'zstd'), release('v1.4.4', 'gzip'), release('v1.4.3', 'gzip')];

  test('the bridge and later releases read the versioned feed', () {
    expect(pins.usesVersionedFeed('v1.4.2'), isFalse);
    expect(pins.usesVersionedFeed('1.4.3'), isTrue);
    expect(pins.usesVersionedFeed('v1.4.5'), isTrue);
    expect(pins.usesVersionedFeed('testing-20261207T225052'), isFalse);
    expect(pins.usesVersionedFeed(null), isFalse);
  });

  test('zstd releases reach only boards at or after the capability anchor', () {
    final plan = UpdatePlanner.buildPlan(
      releases: FirmwareFeedPins.eligible(feed,
          mdbCapabilities: pins.capabilities('v1.4.4'), dbcCapabilities: pins.capabilities('v1.4.3')),
      channel: 'stable',
      mdbVersion: 'v1.4.4',
      dbcVersion: 'v1.4.3',
    );
    expect(plan.steps.map((s) => s.asset.name), [
      'librescoot-unu-dbc-v1.4.4.delta',
      'librescoot-unu-mdb-v1.4.5.delta',
    ]);
  });

  test('a bridge board without the anchor gets no zstd image', () {
    final releases = FirmwareFeedPins.eligible(feed,
        mdbCapabilities: pins.capabilities('v1.4.3'), dbcCapabilities: pins.capabilities('v1.4.3'));
    expect(UpdatePlanner.latestFull(releases, 'stable', 'unu-mdb')?.tagName, 'v1.4.4');
    expect(releases.expand((r) => r.assets).where((a) => a.name.endsWith('.sdimg.gz')), isEmpty);
  });
}
