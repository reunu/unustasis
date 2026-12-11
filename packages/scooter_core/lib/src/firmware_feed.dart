import 'update_planner.dart';

/// Pins from `/releases/v2/bridge.json` that split the firmware indexes.
///
/// The legacy per-channel index stops at that channel's bridge release. An
/// updater running the bridge or anything newer reads `/releases/v2/` instead,
/// and only a release at or after the channel's capability anchor can decode
/// zstd payloads. Mirrors update-service's releaseFeedBase and
/// runtimeCapabilities.
class FirmwareFeedPins {
  final Map<String, String> bridges;
  final Map<String, String> capabilityAnchors;

  const FirmwareFeedPins({this.bridges = const {}, this.capabilityAnchors = const {}});

  static FirmwareFeedPins fromJson(Map<String, dynamic> json) => FirmwareFeedPins(
        bridges: _tags(json['bridges']),
        capabilityAnchors: _tags(json['capability_anchors']),
      );

  static Map<String, String> _tags(Object? value) => {
        if (value is Map)
          for (final entry in value.entries)
            if (entry.value is Map && (entry.value as Map)['tag_name'] is String)
              entry.key as String: ((entry.value as Map)['tag_name'] as String).toLowerCase(),
      };

  /// Whether the MDB's updater has moved to the versioned feed: it runs its
  /// channel's bridge or a later release.
  bool usesVersionedFeed(String? mdbVersion) => _atOrAfter(mdbVersion, bridges);

  /// OTA capabilities of a board running [installedVersion]. Only `.delta`
  /// (xdelta3) is ever planned, so hdiffpatch is not claimed.
  Set<String> capabilities(String? installedVersion) => {
        'artifact.mender-v3',
        'payload.gzip',
        'delta.xdelta3-v1',
        if (_atOrAfter(installedVersion, capabilityAnchors)) 'payload.zstd',
      };

  bool _atOrAfter(String? version, Map<String, String> pins) {
    final channel = UpdatePlanner.inferChannel(version);
    final pin = channel == null ? null : pins[channel];
    if (pin == null) return false;
    return UpdatePlanner.compareTags(UpdatePlanner.normalizeVersion(version!, channel!), pin, channel) >= 0;
  }

  /// Drops versioned-feed assets the target board cannot install: those
  /// without OTA metadata and those requiring a capability it lacks.
  static List<FirmwareRelease> eligible(List<FirmwareRelease> releases,
      {required Set<String> mdbCapabilities, required Set<String> dbcCapabilities}) {
    bool installable(FirmwareAsset asset) {
      final requires = asset.requires;
      if (requires == null) return false;
      final caps = asset.name.contains(UpdatePlanner.variantDbc) ? dbcCapabilities : mdbCapabilities;
      return requires.every(caps.contains);
    }

    return [
      for (final r in releases)
        FirmwareRelease(
          tagName: r.tagName,
          prerelease: r.prerelease,
          assets: [for (final a in r.assets) if (installable(a)) a],
        )
    ];
  }
}
