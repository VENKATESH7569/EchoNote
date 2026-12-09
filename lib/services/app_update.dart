import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

const _repo = 'VENKATESH7569/EchoNote';
const _iosChannel = String.fromEnvironment('ECHONOTE_IOS_UPDATE_URL');

Future<void> checkForAppUpdate(
  GlobalKey<NavigatorState> navigator,
  bool Function() busy,
) async {
  if (!Platform.isAndroid && !Platform.isMacOS && !Platform.isIOS) return;
  if (Platform.isIOS && _iosChannel.isEmpty) return;
  final client = http.Client();
  try {
    final res = await client
        .get(Uri.https('api.github.com', '/repos/$_repo/releases/latest'))
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) return;
    final release = jsonDecode(res.body) as Map;
    final build = int.tryParse(
      RegExp(r'<!-- echonote-build:(\d+) -->')
              .firstMatch(release['body'] ?? '')
              ?.group(1) ??
          '',
    );
    final version = await PackageInfo.fromPlatform();
    final tag = release['tag_name'] as String;
    if (build == null ||
        build <= (int.tryParse(version.buildNumber) ?? 0) ||
        !RegExp(r'^v\d+\.\d+\.\d+$').hasMatch(tag)) {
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
      return;
    }
    while (busy()) {
      await Future<void>.delayed(const Duration(seconds: 10));
    }
    final context = navigator.currentContext;
    if (context == null || !context.mounted) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('EchoNote update'),
        content: Text('Install $tag (build $build)?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Later'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Update'),
          ),
        ],
      ),
    );
    if (approved != true) return;
    if (Platform.isIOS) {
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
    final dir = await (await getTemporaryDirectory()).createTemp(
      'echonote-update-',
    );
    final file = File('${dir.path}/$name');
    final download = await client
        .send(http.Request('GET', uri))
        .timeout(const Duration(seconds: 20));
    if (download.statusCode != 200) {
      throw const HttpException('Download failed');
    }
    try {
      await download.stream
          .timeout(const Duration(seconds: 60))
          .pipe(file.openWrite());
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
        final staging = await current.parent.createTemp('.echonote-update-');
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
  rm -rf "$3/previous.app"
else
  if [ -d "$2" ]; then mv "$2" "$3/failed.app"; fi
  mv "$3/previous.app" "$2" && open "$2"
fi''',
          'echonote',
          pid.toString(),
          current.path,
          staging.path,
        ], mode: ProcessStartMode.detached);
        exit(0);
      }
    } catch (_) {
      if (await file.exists()) await file.delete();
      rethrow;
    }
  } on Object catch (error) {
    final ctx = navigator.currentContext;
    if (ctx != null &&
        ctx.mounted &&
        error is! SocketException &&
        error is! TimeoutException) {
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
