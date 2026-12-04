class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch, this.buildNumber);

  final int major;
  final int minor;
  final int patch;
  final int buildNumber;

  static final _format = RegExp(r'^[vV]?(\d+)\.(\d+)\.(\d+)$');

  static AppVersion? parse(Object? version, Object? build) {
    final match = _format.firstMatch(version?.toString().trim() ?? '');
    if (match == null) return null;
    final major = int.tryParse(match[1]!);
    final minor = int.tryParse(match[2]!);
    final patch = int.tryParse(match[3]!);
    final number = int.tryParse(build?.toString() ?? '');
    if (major == null ||
        minor == null ||
        patch == null ||
        number == null ||
        number < 0) return null;
    return AppVersion(major, minor, patch, number);
  }

  String get name => '$major.$minor.$patch';

  @override
  int compareTo(AppVersion other) {
    final majorOrder = major.compareTo(other.major);
    if (majorOrder != 0) return majorOrder;
    final minorOrder = minor.compareTo(other.minor);
    if (minorOrder != 0) return minorOrder;
    final patchOrder = patch.compareTo(other.patch);
    if (patchOrder != 0) return patchOrder;
    return buildNumber.compareTo(other.buildNumber);
  }
}

class AppUpdateManifest {
  const AppUpdateManifest._(this.version, this.apkUrl, this.sha256, this.notes);

  final AppVersion version;
  final String apkUrl;
  final String sha256;
  final String notes;

  static AppUpdateManifest? parse(Object? value) {
    if (value is! Map) return null;
    final version = AppVersion.parse(value['version'], value['buildNumber']);
    if (version == null || version.buildNumber == 0) return null;
    final url =
        'https://github.com/xiaoze-hub/hermes-mobile/releases/download/v${version.name}/hermes-mobile.apk';
    final hash = value['sha256']?.toString().toLowerCase() ?? '';
    if (value['apkUrl'] != url || !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
      return null;
    }
    return AppUpdateManifest._(
        version, url, hash, value['notes']?.toString() ?? '');
  }

  static AppUpdateManifest? newest(Iterable<AppUpdateManifest> candidates) {
    AppUpdateManifest? selected;
    for (final candidate in candidates) {
      if (selected == null ||
          candidate.version.compareTo(selected.version) > 0) {
        selected = candidate;
      }
    }
    return selected;
  }
}
