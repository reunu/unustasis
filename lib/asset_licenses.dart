import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Credits for bundled third-party artwork, shown on the app's license page.
void configureAssetLicenses() {
  LicenseRegistry.addLicense(() async* {
    yield const LicenseEntryWithLineBreaks(
      ['Librescoot dashboard visuals'],
      'Boot logo from https://librescoot.org/, boot animation rendered from https://github.com/librescoot/meta-librescoot\n'
      '© Librescoot contributors. Licensed under Creative Commons '
      'Attribution-NonCommercial-ShareAlike 4.0 International (CC BY-NC-SA 4.0).\n'
      'https://librescoot.org/license/\n'
      'https://creativecommons.org/licenses/by-nc-sa/4.0/',
    );
    yield LicenseEntryWithLineBreaks(
      ['three.js'],
      await rootBundle.loadString('assets/scooter_3d/THREE_LICENSE'),
    );
  });
}
