import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/models/app_update_manifest.dart';

Map<String, Object> manifest(String version, int build) => {
      'version': version,
      'buildNumber': build,
      'apkUrl':
          'https://github.com/xiaoze-hub/hermes-mobile/releases/download/v$version/hermes-mobile.apk',
      'sha256': 'a' * 64,
    };

void main() {
  test(
      'selects the newest valid version and compares same-version build numbers',
      () {
    final valid = [
      AppUpdateManifest.parse(manifest('1.7.1', 21))!,
      AppUpdateManifest.parse(manifest('1.8.0', 22))!,
      AppUpdateManifest.parse(manifest('1.8.0', 23))!,
    ];
    final selected = AppUpdateManifest.newest(valid)!;
    expect(selected.version.name, '1.8.0');
    expect(selected.version.buildNumber, 23);
    expect(selected.version.compareTo(valid[1].version), greaterThan(0));
  });

  test('rejects a higher advertised version with malformed or unrelated assets',
      () {
    expect(
        AppUpdateManifest.parse(
            {...manifest('9.0.0', 99), 'sha256': 'missing'}),
        isNull);
    expect(
        AppUpdateManifest.parse({
          ...manifest('9.0.0', 99),
          'apkUrl': 'https://example.test/app.apk'
        }),
        isNull);
    expect(AppUpdateManifest.parse(manifest('9.0.0-dev', 99)), isNull);
    expect(AppUpdateManifest.parse(manifest('9.0.0', -1)), isNull);
  });
}
