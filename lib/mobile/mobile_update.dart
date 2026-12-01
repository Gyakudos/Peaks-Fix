import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/app_update.dart';

const _releasesList =
    'https://api.github.com/repos/Gyakudos/Peaks-Fix/releases?per_page=20';

class PhoneRelease {
  const PhoneRelease({
    required this.version,
    required this.pageUrl,
    this.apkUrl,
    this.aabUrl,
    this.prerelease = false,
  });

  final String version;
  final String pageUrl;
  final String? apkUrl;
  final String? aabUrl;
  final bool prerelease;
}

/// Newest release (pre-releases included) that carries an .apk or .aab.
Future<PhoneRelease?> fetchLatestPhoneRelease() async {
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await http.getUrl(Uri.parse(_releasesList));
    request.headers
      ..set('Accept', 'application/vnd.github+json')
      ..set('User-Agent', 'PeaksFix');
    final response = await request.close().timeout(
          const Duration(seconds: 15),
        );
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode != 200) {
      throw HttpException('GitHub answered ${response.statusCode}');
    }
    PhoneRelease? best;
    for (final r in jsonDecode(body) as List<dynamic>) {
      final json = r as Map<String, dynamic>;
      if (json['draft'] == true) continue;
      String? apk;
      String? aab;
      for (final a in (json['assets'] as List<dynamic>? ?? const [])) {
        final name = (a['name'] as String? ?? '').toLowerCase();
        final url = a['browser_download_url'] as String?;
        if (name.endsWith('.apk')) apk = url;
        if (name.endsWith('.aab')) aab = url;
      }
      if (apk == null && aab == null) continue;
      final version = (json['tag_name'] as String).replaceFirst(
        RegExp(r'^[vV]'),
        '',
      );
      if (best == null || isNewerVersion(best.version, version)) {
        best = PhoneRelease(
          version: version,
          pageUrl: json['html_url'] as String,
          apkUrl: apk,
          aabUrl: aab,
          prerelease: json['prerelease'] == true,
        );
      }
    }
    return best;
  } finally {
    http.close(force: true);
  }
}

Future<void> checkForPhoneUpdate(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(
    const SnackBar(content: Text('Checking for updates…')),
  );
  PhoneRelease? latest;
  try {
    latest = await fetchLatestPhoneRelease();
  } catch (_) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Could not reach GitHub. Try again.')),
      );
    return;
  }
  messenger.hideCurrentSnackBar();
  if (!context.mounted) return;
  if (latest == null || !isNewerVersion(appBuildVersion, latest.version)) {
    messenger.showSnackBar(
      SnackBar(content: Text('Up to date ($appBuildVersion).')),
    );
    return;
  }
  final release = latest;
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Update available'),
      content: Text(
        'Installed: $appBuildVersion\n'
        'Latest: ${release.version}'
        '${release.prerelease ? ' (pre-release)' : ''}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Later'),
        ),
        if (release.aabUrl != null)
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              launchUrl(
                Uri.parse(release.aabUrl!),
                mode: LaunchMode.externalApplication,
              );
            },
            child: const Text('Get AAB'),
          ),
        if (release.apkUrl != null)
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              launchUrl(
                Uri.parse(release.apkUrl!),
                mode: LaunchMode.externalApplication,
              );
            },
            child: const Text('Download APK'),
          )
        else
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              launchUrl(
                Uri.parse(release.pageUrl),
                mode: LaunchMode.externalApplication,
              );
            },
            child: const Text('Open release'),
          ),
      ],
    ),
  );
}
