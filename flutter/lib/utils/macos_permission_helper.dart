import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/platform_channel.dart';
import 'package:url_launcher/url_launcher.dart';

/// Helper for repairing stale macOS TCC permissions (especially Screen Recording
/// after updates or ad-hoc code signing changes) and cleanly restarting MetDesk.
class MacOSPermissionHelper {
  static const String bundleId = 'com.metsim.metdesk';
  static bool _autoRepairedThisSession = false;

  /// Resolves the enclosing `.app` bundle path (fallback `/Applications/MetDesk.app`).
  static String resolveAppBundlePath() {
    try {
      var dir = File(Platform.resolvedExecutable).parent;
      for (var i = 0; i < 6; i++) {
        if (dir.path.endsWith('.app')) {
          return dir.path;
        }
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    } catch (_) {}
    return '/Applications/MetDesk.app';
  }

  /// Resets stale TCC entry for ScreenCapture (or All permissions), re-registers
  /// the current binary with macOS TCC, and opens System Settings.
  static Future<bool> repairPermissions({
    bool resetAll = false,
    bool openSettings = true,
  }) async {
    if (!isMacOS) return false;
    try {
      // Clear any leftover macOS quarantine attribute so TCC always binds to
      // the real /Applications/MetDesk.app bundle rather than a translocated path.
      final appPath = resolveAppBundlePath();
      await Process.run('/usr/bin/xattr', ['-dr', 'com.apple.quarantine', appPath]);

      final service = resetAll ? 'All' : 'ScreenCapture';
      await Process.run('/usr/bin/tccutil', ['reset', service, bundleId]);
      await bind.mainSetLocalOption(key: 'permissions-setup-done', value: 'N');

      // Re-register the current executable's fresh code signature in macOS TCC.
      bind.mainIsCanScreenRecording(prompt: true);
      if (resetAll) {
        bind.mainIsProcessTrusted(prompt: true);
        bind.mainIsCanInputMonitoring(prompt: true);
      }

      if (openSettings) {
        await launchUrl(Uri.parse(
            'x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture'));
      }
      return true;
    } catch (e) {
      debugPrint('MacOSPermissionHelper.repairPermissions error: $e');
      return false;
    }
  }

  /// Runs at most once per app launch when Screen Recording is reported missing
  /// (for example after an update invalidates the previous TCC signature).
  static Future<bool> autoRepairScreenRecordingIfNeeded() async {
    if (!isMacOS || _autoRepairedThisSession) return false;
    if (bind.isOutgoingOnly()) return false;
    if (bind.mainIsCanScreenRecording(prompt: false)) return false;

    _autoRepairedThisSession = true;
    return repairPermissions(resetAll: false, openSettings: true);
  }

  /// Stops all running MetDesk processes (including background `--server`) and
  /// relaunches the app bundle so newly granted macOS TCC permissions take effect.
  static Future<void> restartMetDesk() async {
    if (!isMacOS) return;
    final appPath = resolveAppBundlePath();
    try {
      await Process.start(
        '/bin/sh',
        [
          '-c',
          'sleep 0.8; killall MetDesk 2>/dev/null || true; sleep 0.6; /usr/bin/open -n "\$1"',
          '_',
          appPath,
        ],
        mode: ProcessStartMode.detached,
      );
    } catch (e) {
      debugPrint('MacOSPermissionHelper.restartMetDesk error: $e');
    }
    RdPlatformChannel.instance.terminate();
  }
}
