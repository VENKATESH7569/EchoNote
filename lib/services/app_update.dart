import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

const _repo = 'VENKATESH7569/EchoNote';
const _iosChannel = String.fromEnvironment('ECHONOTE_IOS_UPDATE_URL');

Future<void> _clearInstalledApks(Directory cache, int installed) async {
  await for (final entry in cache.list(followLinks: false)) {
    // Earlier releases used a fresh directory for every installation attempt.
    if (entry is Directory &&
        entry.path
            .split(Platform.pathSeparator)
            .last
            .startsWith('echonote-update-')) {
      await for (final item in entry.list(followLinks: false)) {
        if (item is File &&
            RegExp(r'^EchoNote-v\d+\.\d+\.\d+-Android-universal\.apk$')
                .hasMatch(item.uri.pathSegments.last)) {
          await item.delete();
        }
      }
      if (await entry.list().isEmpty) await entry.delete();
    }
    final match = RegExp(r'^echonote-apk-(\d+)\.apk$')
        .firstMatch(entry.uri.pathSegments.last);
    if (entry is File && match != null && int.parse(match[1]!) <= installed) {
      await entry.delete();
    }
  }
}

Future<void> checkForAppUpdate(
  GlobalKey<NavigatorState> navigator,
  bool Function() busy, {
  bool manual = false,
}) async {
  if (!Platform.isAndroid && !Platform.isMacOS && !Platform.isIOS) return;

  final client = http.Client();
  try {
    final version = await PackageInfo.fromPlatform();
    final installed = int.tryParse(version.buildNumber) ?? 0;
    if (Platform.isAndroid) {
      await _clearInstalledApks(await getTemporaryDirectory(), installed);
    }
    final res = await client
        .get(Uri.https('api.github.com', '/repos/$_repo/releases/latest'))
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw HttpException('Update check failed (HTTP ${res.statusCode}).');
    }
    final release = jsonDecode(res.body) as Map;
    final build = int.tryParse(
      RegExp(r'<!-- echonote-build:(\d+) -->')
              .firstMatch(release['body'] ?? '')
              ?.group(1) ??
          '',
    );
    final tag = release['tag_name'] as String;
    if (build == null || !RegExp(r'^v\d+\.\d+\.\d+$').hasMatch(tag)) {
      throw const FormatException('Invalid update information');
    }
    Future<void> details(String message) async {
      final ctx = navigator.currentContext;
      if (ctx == null || !ctx.mounted) return;
      await showDialog<void>(
        context: ctx,
        builder: (c) => AlertDialog(
          title: const Text('App details'),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    }

    final info =
        'EchoNote for ${Platform.operatingSystem}\nInstalled: v${version.version} (build $installed)\nAvailable: $tag (build $build)';
    if (build <= installed) {
      if (manual) await details(info);
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    if (!manual && prefs.getInt('ignoredUpdateBuild') == build) return;
    if (manual && busy()) {
      await details(
        '$info\nFinish recording or generating notes before installing.',
      );
      return;
    }
    final suffix = Platform.isAndroid ? 'Android-universal.apk' : 'macOS.zip';
    final name = 'EchoNote-$tag-$suffix';
    final uri = Uri.https('github.com', '/$_repo/releases/download/$tag/$name');
    final asset = (release['assets'] as List)
        .where(
          (a) =>
              a['name'] == name && a['browser_download_url'] == uri.toString(),
        )
        .firstOrNull;
    if (!Platform.isIOS &&
        (asset == null ||
            !RegExp(r'^sha256:[0-9a-f]{64}$')
                .hasMatch(asset['digest'] ?? ''))) {
      throw const FormatException(
        'No verified package is available for this device.',
      );
    }
    while (busy()) {
      await Future<void>.delayed(const Duration(seconds: 10));
    }
    final context = navigator.currentContext;
    if (context == null || !context.mounted) return;
    final approved = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('EchoNote update'),
        content: Text('$info\nInstall this update?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, 'ignore'),
            child: const Text('Ignore'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, 'no'),
            child: const Text('No'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, 'yes'),
            child: const Text('Yes'),
          ),
        ],
      ),
    );
    if (approved == 'ignore') {
      await prefs.setInt('ignoredUpdateBuild', build);
      return;
    }
    if (approved != 'yes') {
      if (approved == 'no') {
        await details('$info\nYou can install from Settings at any time.');
      }
      return;
    }
    await prefs.remove('ignoredUpdateBuild');
    if (Platform.isIOS) {
      if (_iosChannel.isEmpty) {
        await details(
          '$info\nDownload the unsigned IPA and use your original signing and sideloading method to update this installation.',
        );
        if (!await launchUrl(
          Uri.https('github.com', '/$_repo/releases/tag/$tag'),
          mode: LaunchMode.externalApplication,
        )) {
          throw const FileSystemException('Could not open the release page');
        }
        return;
      }
      final channel = Uri.parse(_iosChannel);
      if (channel.scheme != 'https' ||
          !{'apps.apple.com', 'testflight.apple.com'}.contains(channel.host)) {
        throw const FormatException('Invalid Apple distribution link');
      }
      if (!await launchUrl(channel, mode: LaunchMode.externalApplication)) {
        throw const FileSystemException(
          'Could not open the Apple update channel',
        );
      }
      return;
    }
    if (Platform.isAndroid &&
        !await Permission.requestInstallPackages.request().isGranted) {
      throw const FileSystemException(
        'Allow EchoNote to install this update in Android Settings and reopen the app.',
      );
    }
    final cache = await getTemporaryDirectory();
    final file = File(
      Platform.isAndroid
          ? '${cache.path}/echonote-apk-$build.apk'
          : '${cache.path}/$name',
    );
    Directory? staging;
    try {
      final cached =
          await file.exists() &&
          'sha256:${await sha256.bind(file.openRead()).first}' ==
              asset['digest'];
      if (!cached) {
        final download = await client
            .send(http.Request('GET', uri))
            .timeout(const Duration(seconds: 20));
        if (download.statusCode != 200) {
          throw const HttpException('Download failed');
        }
        await download.stream
            .timeout(const Duration(seconds: 60))
            .pipe(file.openWrite());
      }
      if ('sha256:${await sha256.bind(file.openRead()).first}' !=
          asset['digest']) {
        throw const FormatException('Installer integrity check failed');
      }
      while (busy()) {
        await Future<void>.delayed(const Duration(seconds: 10));
      }
      if (Platform.isAndroid) {
        final result = await OpenFilex.open(
          file.path,
          type: 'application/vnd.android.package-archive',
        );
        if (result.type != ResultType.done) {
          throw FileSystemException(result.message);
        }
      } else {
        final current = File(Platform.resolvedExecutable).parent.parent.parent;
        if (!current.path.endsWith('.app')) {
          throw const FileSystemException(
            'Move EchoNote to Applications before updating',
          );
        }
        staging = await current.parent.createTemp('.echonote-update-');
        final unpack = await Process.run('/usr/bin/ditto', [
          '-x',
          '-k',
          file.path,
          staging.path,
        ]);
        final next = Directory('${staging.path}/EchoNote.app');
        final verify = await Process.run('/usr/bin/codesign', [
          '--verify',
          '--deep',
          '--strict',
          next.path,
        ]);
        if (unpack.exitCode != 0 || verify.exitCode != 0) {
          throw const FileSystemException('Could not verify the updated app');
        }
        final info = '${next.path}/Contents/Info.plist';
        final bundleId = await Process.run('/usr/libexec/PlistBuddy', [
          '-c',
          'Print CFBundleIdentifier',
          info,
        ]);
        final bundleVersion = await Process.run('/usr/libexec/PlistBuddy', [
          '-c',
          'Print CFBundleVersion',
          info,
        ]);
        if (bundleId.exitCode != 0 ||
            bundleVersion.exitCode != 0 ||
            bundleId.stdout.toString().trim() != version.packageName ||
            int.tryParse(bundleVersion.stdout.toString().trim()) != build) {
          throw const FormatException(
            'The update does not match the installed app and release build.',
          );
        }
        await file.delete();
        // Arguments are positional paths, including installations with spaces.
        await Process.start('/bin/sh', [
          '-c',
          r'''while kill -0 "$1" 2>/dev/null; do sleep 1; done
mv "$2" "$3/previous.app" || exit 1
if mv "$3/EchoNote.app" "$2" && open "$2"; then
  rm -rf "$3"
else
  if [ -d "$2" ]; then mv "$2" "$3/failed.app" || exit 1; fi
  if mv "$3/previous.app" "$2"; then rm -rf "$3"; open "$2"; fi
fi''',
          'echonote',
          pid.toString(),
          current.path,
          staging.path,
        ], mode: ProcessStartMode.detached);
        exit(0);
      }
    } catch (_) {
      if (staging != null && await staging.exists()) {
        await staging.delete(recursive: true);
      }
      if (await file.exists()) await file.delete();
      rethrow;
    }
  } on Object catch (error) {
    final ctx = navigator.currentContext;
    if (ctx != null &&
        ctx.mounted &&
        (manual || (error is! SocketException && error is! TimeoutException))) {
      await showDialog<void>(
        context: ctx,
        builder: (c) => AlertDialog(
          title: const Text('Update unavailable'),
          content: Text(error.toString()),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    }
  } finally {
    client.close();
  }
}
