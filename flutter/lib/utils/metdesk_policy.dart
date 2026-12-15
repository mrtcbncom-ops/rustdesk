import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

class MetDeskPolicyService {
  MetDeskPolicyService._();
  static final MetDeskPolicyService instance = MetDeskPolicyService._();

  static const String policyUrl = 'http://91.98.206.2:21120/api/policy';
  static const String fallbackPolicyUrl = 'https://metsimpro.com/metdesk/api/policy';
  static const String adminPanelUrl = 'http://91.98.206.2:21120/admin';
  static const String currentVersion = '1.6.3';

  final RxString localDeviceId = ''.obs;
  final RxString minVersion = '1.6.3'.obs;
  final RxString latestVersion = '1.6.3'.obs;
  final RxString downloadWindows = ''.obs;
  final RxString downloadMacos = ''.obs;
  final RxSet<String> featureAllowedIds = <String>{}.obs;
  final RxSet<String> masterIds = <String>{}.obs;
  final RxBool loaded = false.obs;

  // Auto-updater state
  final RxBool updateDownloading = false.obs;
  final RxDouble updateProgress = 0.0.obs;
  final RxString updateStatusText = ''.obs;

  Timer? _pollTimer;
  bool _started = false;

  static String cleanId(String id) => id.replaceAll(RegExp(r'\s+'), '').trim();

  static int compareVersions(String a, String b) {
    final pa = a.split('.').map((e) => int.tryParse(e.trim()) ?? 0).toList();
    final pb = b.split('.').map((e) => int.tryParse(e.trim()) ?? 0).toList();
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  bool get isForceUpdateRequired =>
      loaded.value &&
      minVersion.value.isNotEmpty &&
      compareVersions(currentVersion, minVersion.value) < 0;

  bool get hasOptionalUpdate =>
      loaded.value &&
      latestVersion.value.isNotEmpty &&
      compareVersions(currentVersion, latestVersion.value) < 0;

  bool get isCurrentDeviceMaster {
    final id = cleanId(localDeviceId.value);
    if (id.isEmpty) return false;
    return masterIds.contains(id);
  }

  /// True ONLY if this device ID is listed in Admin Panel's master_ids or feature_allowed_ids.
  /// Controls access to Privacy Mode, Voice Call, and Conference.
  bool get isCurrentDeviceAdmin {
    final id = cleanId(localDeviceId.value);
    if (id.isEmpty) return false;
    return masterIds.contains(id) || featureAllowedIds.contains(id);
  }

  void ensureStarted() {
    if (_started) return;
    _started = true;
    refreshNow();
    _pollTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      refreshNow();
    });
  }

  Future<void> refreshLocalId() async {
    try {
      final id = cleanId(await bind.mainGetMyId());
      if (id.isNotEmpty && id != localDeviceId.value) {
        localDeviceId.value = id;
      }
    } catch (_) {}
  }

  Future<void> refreshNow() async {
    await refreshLocalId();
    if (isWeb) return;
    for (final url in [policyUrl, fallbackPolicyUrl]) {
      HttpClient? client;
      try {
        client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
        final req = await client.getUrl(Uri.parse(url));
        req.headers.set('Accept', 'application/json');
        final res = await req.close().timeout(const Duration(seconds: 5));
        if (res.statusCode == 200) {
          final body = await res.transform(utf8.decoder).join();
          final data = jsonDecode(body) as Map<String, dynamic>;
          minVersion.value = (data['min_version'] ?? '1.6.3').toString().trim();
          latestVersion.value =
              (data['latest_version'] ?? currentVersion).toString().trim();
          downloadWindows.value =
              (data['download_windows'] ?? '').toString().trim();
          downloadMacos.value =
              (data['download_macos'] ?? '').toString().trim();

          final allowed = <String>{};
          if (data['feature_allowed_ids'] is List) {
            for (final item in data['feature_allowed_ids']) {
              final cid = cleanId(item.toString());
              if (cid.isNotEmpty) allowed.add(cid);
            }
          }
          featureAllowedIds.assignAll(allowed);

          final masters = <String>{};
          if (data['master_ids'] is List) {
            for (final item in data['master_ids']) {
              final cid = cleanId(item.toString());
              if (cid.isNotEmpty) masters.add(cid);
            }
          }
          masterIds.assignAll(masters);
          loaded.value = true;
          return;
        }
      } catch (e) {
        debugPrint('[MetDeskPolicy] fetch failed ($url): $e');
      } finally {
        client?.close();
      }
    }
  }

  String get platformDownloadUrl {
    if (isWindows) return downloadWindows.value;
    if (isMacOS) return downloadMacos.value;
    return '';
  }

  /// Automatically downloads the latest installer (.exe on Windows, .dmg on macOS)
  /// and executes installation + relaunch.
  Future<void> downloadAndInstallUpdate() async {
    if (updateDownloading.value) return;
    final urlStr = platformDownloadUrl;
    if (urlStr.isEmpty) {
      showToast(translate('Download link not configured'));
      return;
    }

    updateDownloading.value = true;
    updateProgress.value = 0.0;
    updateStatusText.value = translate('Downloading update...');

    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      final req = await client.getUrl(Uri.parse(urlStr));
      req.followRedirects = true;
      req.maxRedirects = 8;
      final res = await req.close();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('HTTP ${res.statusCode}');
      }

      final total = res.contentLength;
      final ext = isWindows ? 'exe' : 'dmg';
      final savePath =
          '${Directory.systemTemp.path}${Platform.pathSeparator}MetDesk-Update-${latestVersion.value}.$ext';
      final file = File(savePath);
      final sink = file.openWrite();
      int received = 0;

      await for (final chunk in res) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          updateProgress.value = (received / total).clamp(0.0, 1.0);
        }
      }
      await sink.flush();
      await sink.close();

      updateProgress.value = 1.0;
      updateStatusText.value = translate('Installing update...');

      if (isWindows) {
        await Process.start(
          savePath,
          ['--silent-install'],
          mode: ProcessStartMode.detached,
        );
        await Future.delayed(const Duration(milliseconds: 600));
        exit(0);
      } else if (isMacOS) {
        final scriptPath =
            '${Directory.systemTemp.path}/metdesk_install_update.sh';
        final safeDmg = savePath.replaceAll("'", "'\\''");
        final script = '''#!/bin/sh
sleep 1
MNT="/tmp/metdesk_upd_mnt_\$\$"
mkdir -p "\$MNT"
if hdiutil attach -nobrowse -quiet -mountpoint "\$MNT" '$safeDmg'; then
  if [ -d "\$MNT/MetDesk.app" ]; then
    if rm -rf "/Applications/MetDesk.app" && cp -R "\$MNT/MetDesk.app" "/Applications/MetDesk.app"; then
      xattr -dr com.apple.quarantine "/Applications/MetDesk.app" 2>/dev/null || true
      hdiutil detach -quiet "\$MNT" 2>/dev/null || true
      rmdir "\$MNT" 2>/dev/null || true
      killall MetDesk 2>/dev/null || true
      sleep 0.6
      UID_NUM="\$(id -u)"
      if [ -f "/Library/LaunchAgents/com.carriez.MetDesk_server.plist" ]; then
        launchctl bootout "gui/\$UID_NUM" "/Library/LaunchAgents/com.carriez.MetDesk_server.plist" 2>/dev/null || true
        launchctl bootstrap "gui/\$UID_NUM" "/Library/LaunchAgents/com.carriez.MetDesk_server.plist" 2>/dev/null || launchctl load -w "/Library/LaunchAgents/com.carriez.MetDesk_server.plist" 2>/dev/null || true
      fi
      open -n "/Applications/MetDesk.app"
      exit 0
    fi
  fi
  hdiutil detach -quiet "\$MNT" 2>/dev/null || true
fi
rmdir "\$MNT" 2>/dev/null || true
open '$safeDmg'
''';
        await File(scriptPath).writeAsString(script);
        await Process.run('chmod', ['+x', scriptPath]);
        await Process.start(
          '/bin/sh',
          [scriptPath],
          mode: ProcessStartMode.detached,
        );
        await Future.delayed(const Duration(milliseconds: 600));
        exit(0);
      } else {
        await launchUrl(Uri.parse(urlStr),
            mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      debugPrint('[MetDeskPolicy] Auto-update failed: $e');
      updateStatusText.value = '';
      showToast('${translate("Update failed")}: $e');
      try {
        await launchUrl(Uri.parse(urlStr),
            mode: LaunchMode.externalApplication);
      } catch (_) {}
    } finally {
      client?.close();
      updateDownloading.value = false;
    }
  }
}
