import 'dart:convert';

import 'package:flutter/foundation.dart';

/// One downloadable installer in `latest.json` (see the update protocol).
class UpdateArtifact {
  final String url;
  /// Lowercase hex SHA-256 of the file.
  final String sha256;
  /// File size in bytes.
  final int size;

  const UpdateArtifact({
    required this.url,
    required this.sha256,
    required this.size,
  });

  factory UpdateArtifact.fromJson(Map<String, dynamic> m) {
    final url = m['url'];
    final sha = m['sha256'];
    final size = m['size'];
    if (url is! String || url.isEmpty) {
      throw const FormatException('artifact url missing');
    }
    if (sha is! String || sha.isEmpty) {
      throw const FormatException('artifact sha256 missing');
    }
    if (size is! num) throw const FormatException('artifact size missing');
    return UpdateArtifact(
      url: url,
      sha256: sha.toLowerCase(),
      size: size.toInt(),
    );
  }
}

/// Parsed `latest.json`. The raw bytes are signed; see UpdateService.
class UpdateManifest {
  /// Semver, e.g. `0.2.0`.
  final String version;
  /// Pubspec build number; newer when greater than the installed build.
  final int build;
  final String published;
  /// Markdown release notes (Chinese).
  final String notes;
  /// Installs below this build must update ([mandatory]).
  final int minSupportedBuild;
  final UpdateArtifact? android;
  final UpdateArtifact? windows;

  const UpdateManifest({
    required this.version,
    required this.build,
    this.published = '',
    this.notes = '',
    this.minSupportedBuild = 0,
    this.android,
    this.windows,
  });

  /// Parses the JSON text of `latest.json`. Throws [FormatException].
  factory UpdateManifest.parse(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('latest.json is not an object');
    }
    final version = decoded['version'];
    final build = decoded['build'];
    if (version is! String || version.isEmpty) {
      throw const FormatException('version missing');
    }
    if (build is! num) throw const FormatException('build missing');
    final android = decoded['android'];
    final windows = decoded['windows'];
    return UpdateManifest(
      version: version,
      build: build.toInt(),
      published: decoded['published'] as String? ?? '',
      notes: decoded['notes'] as String? ?? '',
      minSupportedBuild: (decoded['minSupportedBuild'] as num?)?.toInt() ?? 0,
      android: android is Map<String, dynamic>
          ? UpdateArtifact.fromJson(android)
          : null,
      windows: windows is Map<String, dynamic>
          ? UpdateArtifact.fromJson(windows)
          : null,
    );
  }

  /// The installer for [platform], or null when the manifest has none.
  UpdateArtifact? artifactFor(TargetPlatform platform) => switch (platform) {
    TargetPlatform.android => android,
    TargetPlatform.windows => windows,
    _ => null,
  };

  /// True when the installed [currentBuild] is below the minimum supported
  /// build, so the update cannot be postponed.
  bool isMandatory(int currentBuild) => minSupportedBuild > currentBuild;
}
