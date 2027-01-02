import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/custom_password.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:flutter_hbb/utils/macos_permission_helper.dart';
import 'package:flutter_hbb/utils/metdesk_policy.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';
import 'package:flutter_hbb/utils/platform_channel.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';
import 'package:window_size/window_size.dart' as window_size;

// MetsimWeb (metsimpro.com) Brand Primary Color
const borderColor = Color(0xFF0066CC);
const _cOnline = Color(0xFF22C55E);

class _ConsolePalette {
  final bool isDark;
  final Color canvasBg;
  final Color panel;
  final Color recess;
  final Color bezel;
  final Color bezelLight;
  final Color rowHover;
  final Color brandBlue;
  final Color accent;
  final Color accentLight;
  final Color textPrimary;
  final Color textSecondary;
  final Color steel;
  final Color hint;
  final Color gridLine;
  final double gridOpacity;
  final double topGlowOpacity;

  const _ConsolePalette({
    required this.isDark,
    required this.canvasBg,
    required this.panel,
    required this.recess,
    required this.bezel,
    required this.bezelLight,
    required this.rowHover,
    required this.brandBlue,
    required this.accent,
    required this.accentLight,
    required this.textPrimary,
    required this.textSecondary,
    required this.steel,
    required this.hint,
    required this.gridLine,
    required this.gridOpacity,
    required this.topGlowOpacity,
  });

  static const dark = _ConsolePalette(
    isDark: true,
    canvasBg: Color(0xFF0B1121),
    panel: Color(0xFF0F172A),
    recess: Color(0xFF080D1A),
    bezel: Color(0xFF1E293B),
    bezelLight: Color(0xFF2B3B56),
    rowHover: Color(0xFF0C1529),
    brandBlue: Color(0xFF0066CC),
    accent: Color(0xFF3B82F6),
    accentLight: Color(0xFF60A5FA),
    textPrimary: Colors.white,
    textSecondary: Color(0xFFE2E8F0),
    steel: Color(0xFF94A3B8),
    hint: Color(0xFF475569),
    gridLine: Color(0xFF1E293B),
    gridOpacity: 0.30,
    topGlowOpacity: 0.20,
  );

  static const light = _ConsolePalette(
    isDark: false,
    canvasBg: Color(0xFFF1F5F9),
    panel: Color(0xFFFFFFFF),
    recess: Color(0xFFF8FAFC),
    bezel: Color(0xFFE2E8F0),
    bezelLight: Color(0xFFCBD5E1),
    rowHover: Color(0xFFEFF6FF),
    brandBlue: Color(0xFF0066CC),
    accent: Color(0xFF0066CC),
    accentLight: Color(0xFF2563EB),
    textPrimary: Color(0xFF0F172A),
    textSecondary: Color(0xFF334155),
    steel: Color(0xFF64748B),
    hint: Color(0xFF94A3B8),
    gridLine: Color(0xFFCBD5E1),
    gridOpacity: 0.42,
    topGlowOpacity: 0.10,
  );

  static _ConsolePalette of(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }
}

class DesktopHomePage extends StatefulWidget {
  const DesktopHomePage({Key? key}) : super(key: key);

  @override
  State<DesktopHomePage> createState() => _DesktopHomePageState();
}

class _DesktopHomePageState extends State<DesktopHomePage>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver, WindowListener {
  @override
  bool get wantKeepAlive => true;

  var systemError = '';
  StreamSubscription? _uniLinksSubscription;
  var svcStopped = false.obs;
  var watchIsCanScreenRecording = false;
  var watchIsProcessTrust = false;
  var watchIsInputMonitoring = false;
  var watchIsCanRecordAudio = false;
  Timer? _updateTimer;
  Timer? _onlineQueryTimer;

  final RxBool _block = false.obs;
  final GlobalKey _childKey = GlobalKey();

  // Console UI state
  bool _isConferenceView = false;
  bool _setupChecked = false;
  bool _serviceRunning = true;
  bool _screenAutoRepaired = false;
  bool _setupActionBusy = false;
  bool _connectFileTransfer = false;
  String _stationFilter = 'all'; // 'all' | 'favorites' | 'recent' | 'lan'
  bool _copiedIdRecently = false;
  bool _permanentPasswordSet = false;
  bool _isWindowMinimized = false;

  // Remote ID input + live autocomplete query
  final IDTextEditingController _remoteIdController = IDTextEditingController();
  final FocusNode _remoteIdFocus = FocusNode();
  bool _remoteIdFocused = false;
  String _remoteIdQuery = '';

  // Conference inline state
  late String _confRoomCode; // 6 digits
  final TextEditingController _joinConfController = TextEditingController();
  bool _confMicOn = true;
  bool _confCamOn = false;

  // Favorites cache
  Set<String> _favIds = {};

  String _generateConfDigits() {
    final rng = Random.secure();
    return (100000 + rng.nextInt(900000)).toString();
  }

  String _formatMtsRoom(String digits) {
    final clean = digits.replaceAll(RegExp(r'\D'), '');
    if (clean.length >= 6) {
      return 'MTS-${clean.substring(0, 3)}-${clean.substring(3, 6)}';
    }
    return 'MTS-$clean';
  }

  Uri _buildConferenceUri(String rawCode) {
    final digits = rawCode.replaceAll(RegExp(r'\D'), '');
    final localId = gFFI.serverModel.serverId.text.trim();
    final displayName = Uri.encodeComponent(
        localId.isNotEmpty ? 'MetDesk-$localId' : 'MetDesk User');
    final roomName = 'MetDeskRoom$digits';
    final fragment = [
      'config.prejoinPageEnabled=false',
      'config.startWithVideoMuted=${_confCamOn ? "false" : "true"}',
      'config.startWithAudioMuted=${_confMicOn ? "false" : "true"}',
      'config.disableDeepLinking=true',
      'interfaceConfig.APP_NAME=%22MetDesk%20Conference%22',
      'userInfo.displayName=%22$displayName%22',
    ].join('&');
    return Uri.parse('https://meet.ffmuc.net/$roomName#$fragment');
  }

  Future<void> _launchConferenceRoom(String rawCode) async {
    if (!MetDeskPolicyService.instance.isCurrentDeviceAdmin) {
      showToast(translate('Admin permission required'));
      return;
    }
    final digits = rawCode.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 4) {
      showToast(translate('Enter Conference No'));
      return;
    }
    final uri = _buildConferenceUri(digits);
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      showToast(translate('Failed'));
    }
  }

  void _onPeersUpdated() {
    if (!mounted) return;
    _refreshFavIds();
    setState(() {});
  }

  Future<void> _refreshFavIds() async {
    try {
      final favs = await bind.mainGetFav();
      if (!mounted) return;
      setState(() {
        _favIds = favs.toSet();
      });
    } catch (_) {}
  }

  Future<void> _queryAllPeerOnlines() async {
    final ids = <String>{};
    for (final p in gFFI.recentPeersModel.peers) {
      if (p.id.isNotEmpty) ids.add(p.id);
    }
    for (final p in gFFI.favoritePeersModel.peers) {
      if (p.id.isNotEmpty) ids.add(p.id);
    }
    for (final p in gFFI.lanPeersModel.peers) {
      if (p.id.isNotEmpty) ids.add(p.id);
    }
    if (ids.isNotEmpty) {
      try {
        await bind.queryOnlines(ids: ids.toList());
      } catch (_) {}
    }
  }

  Future<void> _toggleFavorite(Peer peer) async {
    final favs = (await bind.mainGetFav()).toList();
    final added = !favs.contains(peer.id);
    if (added) {
      favs.add(peer.id);
    } else {
      favs.remove(peer.id);
    }
    await bind.mainStoreFav(favs: favs);
    bind.mainLoadFavPeers();
    if (mounted) {
      setState(() {
        _favIds = favs.toSet();
      });
    }
    showToast(added
        ? translate('Added to Favorites')
        : translate('Removed from Favorites'));
  }

  Future<void> _deletePeer(Peer peer) async {
    if (_stationFilter == 'lan') {
      await bind.mainRemoveDiscovered(id: peer.id);
      bind.mainLoadLanPeers();
    } else {
      await bind.mainRemovePeer(id: peer.id);
      if (_favIds.contains(peer.id)) {
        final favs = (await bind.mainGetFav()).toList()..remove(peer.id);
        await bind.mainStoreFav(favs: favs);
        _favIds = favs.toSet();
      }
      if (_stationFilter == 'all') {
        await bind.mainRemoveDiscovered(id: peer.id);
        bind.mainLoadLanPeers();
      }
      bind.mainLoadRecentPeers();
      bind.mainLoadFavPeers();
    }
    if (mounted) setState(() {});
    showToast(translate('Remove'));
  }

  /// Rename / set custom alias for any saved or discovered station
  Future<void> _showRenamePeerDialog(Peer peer) async {
    final pal = _ConsolePalette.of(context);
    final controller = TextEditingController(text: peer.alias);
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          backgroundColor: pal.panel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: pal.bezelLight),
          ),
          title: Row(
            children: [
              Icon(Icons.edit_rounded, color: pal.accent, size: 20),
              const SizedBox(width: 10),
              Text(
                translate('Rename'),
                style: TextStyle(color: pal.textPrimary, fontSize: 16),
              ),
            ],
          ),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${translate("DEVICE ID")}: ${formatID(peer.id)}',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    color: pal.steel,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  autofocus: true,
                  style: TextStyle(color: pal.textPrimary),
                  decoration: InputDecoration(
                    hintText: translate('Enter custom name...'),
                    hintStyle: TextStyle(color: pal.hint),
                  ),
                  onSubmitted: (_) => Navigator.of(dialogCtx).pop(true),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: Text(translate('Cancel')),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: Text(translate('OK')),
            ),
          ],
        );
      },
    );
    if (saved == true) {
      final newAlias = controller.text.trim();
      await bind.mainSetPeerAlias(id: peer.id, alias: newAlias);
      bind.mainLoadRecentPeers();
      bind.mainLoadFavPeers();
      bind.mainLoadLanPeers();
      if (mounted) setState(() {});
      showToast(translate('Saved'));
    }
    controller.dispose();
  }

  /// All unique known peers across Favorites, Recent, and Local Network (LAN)
  List<Peer> _getAllMergedPeers() {
    final byId = <String, Peer>{};
    for (final p in gFFI.favoritePeersModel.peers) {
      if (p.id.isNotEmpty) byId[p.id] = p;
    }
    for (final p in gFFI.recentPeersModel.peers) {
      if (p.id.isNotEmpty) {
        if (byId.containsKey(p.id)) {
          if (p.online) byId[p.id]!.online = true;
          if (byId[p.id]!.alias.isEmpty && p.alias.isNotEmpty) {
            byId[p.id]!.alias = p.alias;
          }
        } else {
          byId[p.id] = p;
        }
      }
    }
    for (final p in gFFI.lanPeersModel.peers) {
      if (p.id.isNotEmpty) {
        if (byId.containsKey(p.id)) {
          byId[p.id]!.online = true;
          if (byId[p.id]!.alias.isEmpty && p.alias.isNotEmpty) {
            byId[p.id]!.alias = p.alias;
          }
        } else {
          final copy = Peer.copy(p);
          copy.online = true;
          byId[p.id] = copy;
        }
      }
    }
    return byId.values.toList();
  }

  List<Peer> _getFilteredStations() {
    if (_stationFilter == 'lan') {
      final myId = MetDeskPolicyService.cleanId(gFFI.serverModel.serverId.text);
      return gFFI.lanPeersModel.peers.where((p) {
        if (p.id.isEmpty) return false;
        return MetDeskPolicyService.cleanId(p.id) != myId;
      }).map((p) {
        final c = Peer.copy(p);
        c.online = true;
        return c;
      }).toList();
    }
    if (_stationFilter == 'recent') {
      return gFFI.recentPeersModel.peers
          .where((p) => p.id.isNotEmpty)
          .toList();
    }
    final all = _getAllMergedPeers();
    all.sort((a, b) {
      final aFav = _favIds.contains(a.id) ? 0 : 1;
      final bFav = _favIds.contains(b.id) ? 0 : 1;
      if (aFav != bFav) return aFav.compareTo(bFav);
      final aOn = a.online ? 0 : 1;
      final bOn = b.online ? 0 : 1;
      return aOn.compareTo(bOn);
    });
    if (_stationFilter == 'favorites') {
      return all.where((p) => _favIds.contains(p.id)).toList();
    }
    return all;
  }

  /// Live autocomplete matches as the user types even 1 character into the ID input
  List<Peer> _getAutocompleteMatches() {
    final qRaw = _remoteIdQuery.trim();
    if (qRaw.isEmpty) return const [];
    final qDigits = qRaw.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    final qLower = qRaw.toLowerCase();
    final all = _getAllMergedPeers();
    final exactMatches = <Peer>[];
    final prefixMatches = <Peer>[];
    final containsMatches = <Peer>[];
    for (final p in all) {
      final pid = p.id.replaceAll(RegExp(r'\s+'), '').toLowerCase();
      final alias = p.alias.toLowerCase();
      final host = p.hostname.toLowerCase();
      final user = p.username.toLowerCase();
      if (pid == qDigits) {
        exactMatches.add(p);
      } else if (pid.startsWith(qDigits) ||
          alias.startsWith(qLower) ||
          host.startsWith(qLower)) {
        prefixMatches.add(p);
      } else if (pid.contains(qDigits) ||
          alias.contains(qLower) ||
          host.contains(qLower) ||
          user.contains(qLower)) {
        containsMatches.add(p);
      }
    }
    final res = [...exactMatches, ...prefixMatches, ...containsMatches];
    // Hide dropdown if user already typed the exact complete ID alone and unfocused
    if (!_remoteIdFocused && res.length == 1 &&
        res.first.id.replaceAll(RegExp(r'\s+'), '') == qDigits) {
      return const [];
    }
    return res.take(5).toList();
  }

  void _connectToId(String rawId) {
    if (MetDeskPolicyService.instance.isForceUpdateRequired) {
      showToast(translate('Update required'));
      return;
    }
    if (_isMandatorySetupRequired) {
      showToast(translate('Complete required setup first'));
      return;
    }
    final cleaned = rawId.replaceAll(RegExp(r'\s+'), '').trim();
    if (cleaned.isEmpty) {
      showToast(translate('Please enter remote ID'));
      return;
    }
    _remoteIdFocus.unfocus();
    connect(context, cleaned, isFileTransfer: _connectFileTransfer);
  }

  Future<void> _pasteRemoteId() async {
    final data = await Clipboard.getData('text/plain');
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    final clean = text.replaceAll(RegExp(r'\s+'), '');
    setState(() {
      _remoteIdController.id = clean;
      _remoteIdQuery = _remoteIdController.text;
    });
  }

  Future<void> _refreshConnectStatus() async {
    try {
      final status =
          jsonDecode(await bind.mainGetConnectStatus()) as Map<String, dynamic>;
      final statusNum = status['status_num'] as int;
      if (statusNum == 0) {
        stateGlobal.svcStatus.value = SvcStatus.connecting;
      } else if (statusNum == 1) {
        stateGlobal.svcStatus.value = SvcStatus.ready;
      } else {
        stateGlobal.svcStatus.value = SvcStatus.notReady;
      }
      try {
        stateGlobal.videoConnCount.value = status['video_conn_count'] as int;
      } catch (_) {}
    } catch (_) {}
  }

  Future<void> _refreshPermanentPasswordFlag() async {
    try {
      final isSet =
          (await bind.mainGetCommon(key: "permanent-password-set")) == "true";
      if (mounted && isSet != _permanentPasswordSet) {
        setState(() => _permanentPasswordSet = isSet);
      }
    } catch (_) {}
  }

  bool _optionalUpdatePrompted = false;
  Worker? _policyUpdateWorker;

  void _maybeShowOptionalUpdatePopup() {
    if (!mounted || _optionalUpdatePrompted) return;
    final policy = MetDeskPolicyService.instance;
    if (!policy.loaded.value ||
        policy.isForceUpdateRequired ||
        !policy.hasOptionalUpdate) {
      return;
    }
    _optionalUpdatePrompted = true;
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.system_update_alt_rounded,
                color: Theme.of(ctx).colorScheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '${translate("Update")} v${policy.latestVersion.value}',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        content: Text(
          'Yeni bir MetDesk sürümü mevcut (v${MetDeskPolicyService.currentVersion} → v${policy.latestVersion.value}).\nGüncelleme zorunlu değil, ancak en yeni özellikler ve düzeltmeler için güncellemeniz önerilir.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(translate('Later')),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              policy.downloadAndInstallUpdate();
            },
            child: Text(translate('Update')),
          ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    MetDeskPolicyService.instance.ensureStarted();
    _policyUpdateWorker = ever(MetDeskPolicyService.instance.loaded, (_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _maybeShowOptionalUpdatePopup();
      });
    });
    _confRoomCode = _generateConfDigits();
    _remoteIdFocus.addListener(() {
      if (mounted) {
        setState(() => _remoteIdFocused = _remoteIdFocus.hasFocus);
      }
    });
    _remoteIdController.addListener(() {
      if (mounted && _remoteIdQuery != _remoteIdController.text) {
        setState(() => _remoteIdQuery = _remoteIdController.text);
      }
    });

    if (!Get.isRegistered<IDTextEditingController>()) {
      Get.put<IDTextEditingController>(_remoteIdController);
    }

    gFFI.recentPeersModel.addListener(_onPeersUpdated);
    gFFI.favoritePeersModel.addListener(_onPeersUpdated);
    gFFI.lanPeersModel.addListener(_onPeersUpdated);
    windowManager.addListener(this);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _maybeShowOptionalUpdatePopup();
      bind.mainLoadRecentPeers();
      bind.mainLoadFavPeers();
      bind.mainLoadLanPeers();
      bind.mainDiscover();
      await _refreshFavIds();
      await _refreshPermanentPasswordFlag();
      final lastRemoteId = await bind.mainGetLastRemoteId();
      if (mounted && lastRemoteId.isNotEmpty && _remoteIdController.id.isEmpty) {
        setState(() {
          _remoteIdController.id = lastRemoteId;
          _remoteIdQuery = _remoteIdController.text;
        });
      }
      Future.delayed(const Duration(milliseconds: 600), _queryAllPeerOnlines);
    });

    _onlineQueryTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) {
        _queryAllPeerOnlines();
        if (_stationFilter == 'lan') {
          bind.mainDiscover();
          bind.mainLoadLanPeers();
        }
      }
    });

    _updateTimer = periodic_immediate(const Duration(seconds: 1), () async {
      await gFFI.serverModel.fetchID();
      final curId = MetDeskPolicyService.cleanId(gFFI.serverModel.serverId.text);
      if (curId.isNotEmpty &&
          MetDeskPolicyService.instance.localDeviceId.value != curId) {
        MetDeskPolicyService.instance.localDeviceId.value = curId;
      }
      await _refreshConnectStatus();
      await _refreshPermanentPasswordFlag();
      final error = await bind.mainGetError();
      if (systemError != error && mounted) {
        systemError = error;
        setState(() {});
      }
      final v = await mainGetBoolOption(kOptionStopService);
      if (v != svcStopped.value && mounted) {
        svcStopped.value = v;
        setState(() {});
      }
      await _refreshMandatorySetupStatus();
      if (watchIsCanScreenRecording) {
        if (bind.mainIsCanScreenRecording(prompt: false)) {
          watchIsCanScreenRecording = false;
          if (mounted) setState(() {});
        }
      }
      if (watchIsProcessTrust) {
        if (bind.mainIsProcessTrusted(prompt: false)) {
          watchIsProcessTrust = false;
          if (mounted) setState(() {});
        }
      }
      if (watchIsInputMonitoring) {
        if (bind.mainIsCanInputMonitoring(prompt: false)) {
          watchIsInputMonitoring = false;
          if (mounted) setState(() {});
        }
      }
      if (watchIsCanRecordAudio) {
        if (isMacOS) {
          Future.microtask(() async {
            if ((await osxCanRecordAudio() ==
                PermissionAuthorizeType.authorized)) {
              watchIsCanRecordAudio = false;
              if (mounted) setState(() {});
            }
          });
        } else {
          watchIsCanRecordAudio = false;
          if (mounted) setState(() {});
        }
      }
    });

    Get.put<RxBool>(svcStopped, tag: 'stop-service');
    rustDeskWinManager.registerActiveWindowListener(onActiveWindowChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshMandatorySetupStatus();
    });
    if (isMacOS) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        Future.delayed(const Duration(milliseconds: 700), () async {
          if (!mounted) return;
          final isOutgoingOnly = bind.isOutgoingOnly();
          final screenOk =
              isOutgoingOnly || bind.mainIsCanScreenRecording(prompt: false);
          final accOk =
              isOutgoingOnly || bind.mainIsProcessTrusted(prompt: false);
          final inputOk = bind.mainIsCanInputMonitoring(prompt: false);
          final allOk = screenOk && accOk && inputOk;
          final setupDone =
              bind.mainGetLocalOption(key: 'permissions-setup-done') == 'Y';
          if (allOk) {
            bind.mainSetLocalOption(key: 'permissions-setup-done', value: 'Y');
          } else if (setupDone && !screenOk) {
            // Permissions were previously configured, so a missing Screen Recording
            // grant indicates a stale TCC entry (e.g. after an update). Auto-repair it.
            final repaired =
                await MacOSPermissionHelper.autoRepairScreenRecordingIfNeeded();
            if (mounted) {
              watchIsCanScreenRecording = true;
              setState(() {
                _screenAutoRepaired = repaired;
              });
            }
          }
        });
      });
    }

    screenToMap(window_size.Screen screen) => {
          'frame': {
            'l': screen.frame.left,
            't': screen.frame.top,
            'r': screen.frame.right,
            'b': screen.frame.bottom,
          },
          'visibleFrame': {
            'l': screen.visibleFrame.left,
            't': screen.visibleFrame.top,
            'r': screen.visibleFrame.right,
            'b': screen.visibleFrame.bottom,
          },
          'scaleFactor': screen.scaleFactor,
        };

    bool isChattyMethod(String methodName) {
      switch (methodName) {
        case kWindowBumpMouse:
          return true;
      }
      return false;
    }

    rustDeskWinManager.setMethodHandler((call, fromWindowId) async {
      if (!isChattyMethod(call.method)) {
        debugPrint(
            "[Main] call ${call.method} with args ${call.arguments} from window $fromWindowId");
      }
      if (call.method == kWindowMainWindowOnTop) {
        windowOnTop(null);
      } else if (call.method == kWindowRefreshCurrentUser) {
        gFFI.userModel.refreshCurrentUser();
      } else if (call.method == kWindowGetScreenList) {
        return jsonEncode(
            (await window_size.getScreenList()).map(screenToMap).toList());
      } else if (call.method == kWindowActionRebuild) {
        reloadCurrentWindow();
      } else if (call.method == kWindowEventShow) {
        await rustDeskWinManager.registerActiveWindow(call.arguments["id"]);
      } else if (call.method == kWindowEventHide) {
        await rustDeskWinManager.unregisterActiveWindow(call.arguments['id']);
      } else if (call.method == kWindowConnect) {
        await connectMainDesktop(
          call.arguments['id'],
          isFileTransfer: call.arguments['isFileTransfer'],
          isViewCamera: call.arguments['isViewCamera'],
          isTerminal: call.arguments['isTerminal'],
          isTcpTunneling: call.arguments['isTcpTunneling'],
          isRDP: call.arguments['isRDP'],
          password: call.arguments['password'],
          forceRelay: call.arguments['forceRelay'],
          connToken: call.arguments['connToken'],
          loginMethod: call.arguments['loginMethod'] ?? '',
        );
      } else if (call.method == kWindowBumpMouse) {
        return RdPlatformChannel.instance.bumpMouse(
            dx: call.arguments['dx'], dy: call.arguments['dy']);
      } else if (call.method == kWindowEventMoveTabToNewWindow) {
        final args = call.arguments.split(',');
        int? windowId;
        try {
          windowId = int.parse(args[0]);
        } catch (e) {
          debugPrint("Failed to parse window id '${call.arguments}': $e");
        }
        WindowType? windowType;
        try {
          windowType = WindowType.values.byName(args[3]);
        } catch (e) {
          debugPrint("Failed to parse window type '${call.arguments}': $e");
        }
        if (windowId != null && windowType != null) {
          await rustDeskWinManager.moveTabToNewWindow(
              windowId, args[1], args[2], windowType);
        }
      } else if (call.method == kWindowEventOpenMonitorSession) {
        final args = jsonDecode(call.arguments);
        final windowId = args['window_id'] as int;
        final peerId = args['peer_id'] as String;
        final display = args['display'] as int;
        final displayCount = args['display_count'] as int;
        final windowType = args['window_type'] as int;
        final screenRect = parseParamScreenRect(args);
        await rustDeskWinManager.openMonitorSession(
            windowId, peerId, display, displayCount, screenRect, windowType);
      } else if (call.method == kWindowEventRemoteWindowCoords) {
        final windowId = int.tryParse(call.arguments);
        if (windowId != null) {
          return jsonEncode(
              await rustDeskWinManager.getOtherRemoteWindowCoords(windowId));
        }
      }
    });

    _uniLinksSubscription = listenUniLinks();
    if (bind.isIncomingOnly()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _updateWindowSize();
      });
    }
    WidgetsBinding.instance.addObserver(this);
  }

  _updateWindowSize() {
    RenderObject? renderObject = _childKey.currentContext?.findRenderObject();
    if (renderObject == null) return;
    if (renderObject is RenderBox) {
      final size = renderObject.size;
      if (size != imcomingOnlyHomeSize) {
        imcomingOnlyHomeSize = size;
        windowManager.setSize(getIncomingOnlyHomeSize());
      }
    }
  }

  @override
  void onWindowEvent(String eventName) {
    super.onWindowEvent(eventName);
    if (eventName == 'minimize') {
      _isWindowMinimized = true;
    } else if (eventName == 'maximize' || eventName == 'restore') {
      if (_isWindowMinimized && isWindows) {
        Get.forceAppUpdate();
      }
      _isWindowMinimized = false;
    }
  }

  @override
  void onWindowEnterFullScreen() {
    stateGlobal.resizeEdgeSize.value = 0;
  }

  @override
  void onWindowLeaveFullScreen() {
    stateGlobal.resizeEdgeSize.value = stateGlobal.isMaximized.isTrue
        ? kMaximizeEdgeSize
        : windowResizeEdgeSize;
  }

  @override
  void onWindowClose() {
    super.onWindowClose();
    if (!isWindows) {
      bind.mainOnMainWindowClose();
    }
  }

  @override
  void dispose() {
    _policyUpdateWorker?.dispose();
    _uniLinksSubscription?.cancel();
    _updateTimer?.cancel();
    _onlineQueryTimer?.cancel();
    gFFI.recentPeersModel.removeListener(_onPeersUpdated);
    gFFI.favoritePeersModel.removeListener(_onPeersUpdated);
    gFFI.lanPeersModel.removeListener(_onPeersUpdated);
    windowManager.removeListener(this);
    _remoteIdFocus.dispose();
    _remoteIdController.dispose();
    _joinConfController.dispose();
    if (Get.isRegistered<IDTextEditingController>()) {
      Get.delete<IDTextEditingController>();
    }
    Get.delete<RxBool>(tag: 'stop-service');
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      shouldBeBlocked(_block, canBeBlocked);
      bind.mainLoadRecentPeers();
      bind.mainLoadFavPeers();
      bind.mainLoadLanPeers();
      bind.mainDiscover();
      _refreshFavIds();
      _refreshPermanentPasswordFlag();
      MetDeskPolicyService.instance.refreshNow();
    }
  }

  Widget _buildBlock({required Widget child}) {
    return buildRemoteBlock(
        block: _block, mask: true, use: canBeBlocked, child: child);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final isIncomingOnly = bind.isIncomingOnly();
    final pal = _ConsolePalette.of(context);
    final policy = MetDeskPolicyService.instance;

    return _buildBlock(
      child: ChangeNotifierProvider.value(
        value: gFFI.serverModel,
        child: Container(
          key: _childKey,
          color: pal.canvasBg,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _MetsimCircuitGridPainter(pal),
                ),
              ),
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 6, 24, 16),
                  child: Column(
                    children: [
                      _buildConsoleHeader(context, pal),
                      const SizedBox(height: 16),
                      Expanded(
                        child: Obx(() {
                          final isAdmin = policy.isCurrentDeviceAdmin;
                          final showConf =
                              _isConferenceView && !isIncomingOnly && isAdmin;
                          return AnimatedSwitcher(
                            duration: const Duration(milliseconds: 200),
                            child: showConf
                                ? _buildConferenceView(context, pal)
                                : _buildRemoteAccessView(
                                    context, pal, isIncomingOnly),
                          );
                        }),
                      ),
                      const SizedBox(height: 14),
                      _buildTelemetryFooter(pal),
                    ],
                  ),
                ),
              ),
              // Non-dismissible Mandatory First-Run / Missing-Permission Setup Gate
              Positioned.fill(
                child: Obx(() {
                  // Touch svcStopped so Obx rebuilds whenever service stop state changes.
                  final _ = svcStopped.value;
                  if (policy.isForceUpdateRequired || !_isMandatorySetupRequired) {
                    return const IgnorePointer(child: SizedBox.shrink());
                  }
                  return _buildMandatorySetupOverlay(pal);
                }),
              ),
              // Non-dismissible Force Update Overlay when current version < min_version
              Positioned.fill(
                child: Obx(() {
                  if (!policy.isForceUpdateRequired) {
                    return const IgnorePointer(child: SizedBox.shrink());
                  }
                  return _buildForceUpdateOverlay(pal, policy);
                }),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _refreshMandatorySetupStatus() async {
    if (isWeb || bind.isOutgoingOnly()) {
      if (!_setupChecked && mounted) {
        setState(() => _setupChecked = true);
      }
      return;
    }
    try {
      final running =
          (await bind.mainGetCommon(key: 'is-service-running')) == 'true';
      final stopped = await mainGetBoolOption(kOptionStopService);
      if (isMacOS &&
          bind.mainIsCanScreenRecording(prompt: false) &&
          bind.mainIsProcessTrusted(prompt: false)) {
        bind.mainSetLocalOption(key: 'permissions-setup-done', value: 'Y');
      }
      final changed = !_setupChecked ||
          _serviceRunning != running ||
          svcStopped.value != stopped ||
          _isMandatorySetupRequired;
      _setupChecked = true;
      _serviceRunning = running;
      svcStopped.value = stopped;
      if (changed && mounted) {
        setState(() {});
      }
    } catch (_) {
      if (!_setupChecked && mounted) {
        setState(() => _setupChecked = true);
      }
    }
  }

  bool get _isMandatorySetupRequired {
    if (isWeb || bind.isOutgoingOnly() || !_setupChecked) return false;
    if (isWindows) {
      if (bind.isDisableInstallation()) return false;
      final installed = bind.mainIsInstalled();
      final daemonOk = installed &&
          bind.mainIsInstalledDaemon(prompt: false) &&
          !svcStopped.value &&
          _serviceRunning;
      return !installed || !daemonOk;
    }
    if (isMacOS) {
      final installed = bind.mainIsInstalled();
      final daemonOk = installed &&
          bind.mainIsInstalledDaemon(prompt: false) &&
          !svcStopped.value &&
          _serviceRunning;
      final screenOk = bind.mainIsCanScreenRecording(prompt: false);
      final accOk = bind.mainIsProcessTrusted(prompt: false);
      // Do not permanently deadlock on IOHIDCheckAccess (Input Monitoring),
      // which macOS caches per-process and frequently reports false for ad-hoc
      // signed apps even when enabled in System Settings.
      return !(installed && daemonOk && screenOk && accOk);
    }
    return false;
  }

  Future<void> _triggerEnsureService() async {
    if (_setupActionBusy) return;
    setState(() => _setupActionBusy = true);
    try {
      await bind.mainSetCommon(key: 'ensure-service-running', value: '');
      await Future.delayed(const Duration(seconds: 2));
      await _refreshMandatorySetupStatus();
    } finally {
      if (mounted) {
        setState(() => _setupActionBusy = false);
      }
    }
  }

  Widget _buildMandatorySetupRow({
    required _ConsolePalette pal,
    required String title,
    required String subtitle,
    required bool granted,
    String? actionLabel,
    VoidCallback? onAction,
    String? secondaryLabel,
    VoidCallback? onSecondary,
  }) {
    final statusColor =
        granted ? const Color(0xFF22C55E) : const Color(0xFFF59E0B);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: pal.recess,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: granted
              ? const Color(0xFF22C55E).withOpacity(0.35)
              : const Color(0xFFF59E0B).withOpacity(0.45),
        ),
      ),
      child: Row(
        children: [
          Icon(
            granted ? Icons.check_circle_rounded : Icons.lock_outline_rounded,
            color: statusColor,
            size: 20,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: pal.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: pal.steel,
                  ),
                ),
              ],
            ),
          ),
          if (granted)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF22C55E).withOpacity(0.14),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                translate('Granted'),
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF22C55E),
                ),
              ),
            )
          else ...[
            if (secondaryLabel != null && onSecondary != null) ...[
              TextButton(
                onPressed: _setupActionBusy ? null : onSecondary,
                child: Text(
                  secondaryLabel,
                  style: TextStyle(fontSize: 11.5, color: pal.steel),
                ),
              ),
              const SizedBox(width: 4),
            ],
            if (actionLabel != null && onAction != null)
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: pal.accent,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  minimumSize: const Size(0, 32),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                onPressed: _setupActionBusy ? null : onAction,
                child: Text(
                  actionLabel,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  String get _currentSetupLang {
    final v = bind.mainGetLocalOption(key: kCommConfKeyLang);
    if (v == 'tr' || v == 'en') return v;
    final sys = WidgetsBinding.instance.platformDispatcher.locale.languageCode
        .toLowerCase();
    return sys == 'tr' ? 'tr' : 'en';
  }

  Future<void> _switchSetupLanguage(String lang) async {
    await bind.mainSetLocalOption(key: kCommConfKeyLang, value: lang);
    if (!isWeb) {
      bind.mainChangeLanguage(lang: lang);
      await reloadAllWindows();
    }
    if (mounted) {
      setState(() {});
    }
  }

  Widget _buildSetupLangChip(
      _ConsolePalette pal, String code, String label, bool selected) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: () => _switchSetupLanguage(code),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? pal.accent : pal.recess,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? pal.accent : pal.steel.withOpacity(0.35),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : pal.textPrimary,
          ),
        ),
      ),
    );
  }

  Widget _buildMandatorySetupOverlay(_ConsolePalette pal) {
    final installed = bind.mainIsInstalled();
    final daemonOk = installed &&
        bind.mainIsInstalledDaemon(prompt: false) &&
        !svcStopped.value &&
        _serviceRunning;

    final List<Widget> rows = [];
    if (isWindows) {
      rows.add(
        _buildMandatorySetupRow(
          pal: pal,
          title: translate('MetDesk Installation'),
          subtitle: translate(
              'Install MetDesk to Program Files with administrator privileges.'),
          granted: installed,
          actionLabel: translate('Install as Admin'),
          onAction: () async {
            await rustDeskWinManager.closeAllSubWindows();
            bind.mainGotoInstall();
          },
        ),
      );
      rows.add(
        _buildMandatorySetupRow(
          pal: pal,
          title: translate('Administrator System Service'),
          subtitle: translate(
              'Required for uninterrupted background access and controlling admin windows.'),
          granted: daemonOk,
          actionLabel: installed ? translate('Grant Admin & Start') : null,
          onAction: installed ? _triggerEnsureService : null,
        ),
      );
    } else if (isMacOS) {
      final screenOk = bind.mainIsCanScreenRecording(prompt: false);
      final accOk = bind.mainIsProcessTrusted(prompt: false);
      final inputOk = bind.mainIsCanInputMonitoring(prompt: false);

      if (!installed) {
        rows.add(
          _buildMandatorySetupRow(
            pal: pal,
            title: translate('Move to Applications'),
            subtitle: translate(
                'Move MetDesk.app into /Applications and open it from there.'),
            granted: false,
            actionLabel: translate('Open Applications'),
            onAction: () => launchUrl(Uri.file('/Applications')),
          ),
        );
      }
      rows.add(
        _buildMandatorySetupRow(
          pal: pal,
          title: translate('Administrator System Service'),
          subtitle: translate(
              'Required for background connection and automatic startup.'),
          granted: daemonOk,
          actionLabel: installed ? translate('Grant Admin & Start') : null,
          onAction: installed ? _triggerEnsureService : null,
        ),
      );
      rows.add(
        _buildMandatorySetupRow(
          pal: pal,
          title: translate('Screen Recording'),
          subtitle: _screenAutoRepaired
              ? translate(
                  'Screen Recording permission was refreshed. Enable MetDesk in System Settings, then click Restart MetDesk.')
              : translate('Required to share your screen during remote sessions.'),
          granted: screenOk,
          secondaryLabel: translate('Fix Screen Permission'),
          onSecondary: () async {
            final ok = await MacOSPermissionHelper.repairPermissions(
              resetAll: false,
              openSettings: true,
            );
            if (ok && mounted) {
              setState(() => _screenAutoRepaired = true);
              watchIsCanScreenRecording = true;
              showToast(translate('Permissions reset'));
            }
          },
          actionLabel: translate('Grant Permission'),
          onAction: () {
            watchIsCanScreenRecording = true;
            bind.mainIsCanScreenRecording(prompt: true);
            launchUrl(Uri.parse(
                'x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture'));
          },
        ),
      );
      rows.add(
        _buildMandatorySetupRow(
          pal: pal,
          title: translate('Accessibility'),
          subtitle:
              translate('Required to control mouse and keyboard remotely.'),
          granted: accOk,
          actionLabel: translate('Grant Permission'),
          onAction: () {
            watchIsProcessTrust = true;
            bind.mainIsProcessTrusted(prompt: true);
            launchUrl(Uri.parse(
                'x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility'));
          },
        ),
      );
      rows.add(
        _buildMandatorySetupRow(
          pal: pal,
          title: translate('Input Monitoring'),
          subtitle: translate(
              'Required for reliable keyboard shortcuts and modifier keys.'),
          granted: inputOk,
          actionLabel: translate('Grant Permission'),
          onAction: () {
            watchIsInputMonitoring = true;
            bind.mainIsCanInputMonitoring(prompt: true);
            launchUrl(Uri.parse(
                'x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent'));
          },
        ),
      );
    }

    return Container(
      color: pal.canvasBg.withOpacity(0.96),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Container(
            width: 540,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: pal.panel,
              borderRadius: BorderRadius.circular(26),
              border: Border.all(color: pal.accent.withOpacity(0.5), width: 1.4),
              boxShadow: [
                BoxShadow(
                  color: pal.brandBlue.withOpacity(0.24),
                  blurRadius: 32,
                ),
              ],
            ),
                child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Icon(Icons.language_rounded, size: 16, color: pal.steel),
                    const SizedBox(width: 6),
                    _buildSetupLangChip(
                        pal, 'tr', 'Türkçe', _currentSetupLang == 'tr'),
                    const SizedBox(width: 6),
                    _buildSetupLangChip(
                        pal, 'en', 'English', _currentSetupLang == 'en'),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: pal.brandBlue.withOpacity(0.16),
                    border: Border.all(color: pal.accent, width: 1.4),
                  ),
                  child: Icon(Icons.verified_user_rounded,
                      size: 28, color: pal.accentLight),
                ),
                const SizedBox(height: 14),
                Text(
                  translate('Required Permissions & Admin Setup'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: pal.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  translate(
                      'All required permissions and administrator service access must be enabled before MetDesk can be used.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: pal.steel,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 18),
                ...rows,
                if (isMacOS) ...[
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 9),
                    decoration: BoxDecoration(
                      color: pal.brandBlue.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: pal.accent.withOpacity(0.35)),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.info_outline_rounded,
                            size: 16, color: pal.accentLight),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            translate(
                                'After enabling permissions in System Settings, click Restart MetDesk below for macOS to apply them.'),
                            style: TextStyle(
                              fontSize: 11.5,
                              color: pal.textPrimary,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: pal.accent,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        onPressed: () => MacOSPermissionHelper.restartMetDesk(),
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: Text(translate('Restart MetDesk')),
                      ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        onPressed: () async {
                          final ok =
                              await MacOSPermissionHelper.repairPermissions(
                            resetAll: true,
                            openSettings: true,
                          );
                          if (ok && mounted) {
                            setState(() => _screenAutoRepaired = true);
                            watchIsCanScreenRecording = true;
                            watchIsProcessTrust = true;
                            watchIsInputMonitoring = true;
                            showToast(translate('Permissions reset'));
                          }
                        },
                        icon: const Icon(Icons.restart_alt_rounded, size: 16),
                        label: Text(translate('Reset All Permissions')),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildForceUpdateOverlay(
      _ConsolePalette pal, MetDeskPolicyService policy) {
    return Container(
      color: pal.canvasBg.withOpacity(0.96),
      child: Center(
        child: Container(
          width: 460,
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: pal.panel,
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: pal.accent.withOpacity(0.55), width: 1.4),
            boxShadow: [
              BoxShadow(
                color: pal.brandBlue.withOpacity(0.28),
                blurRadius: 36,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: pal.brandBlue.withOpacity(0.16),
                  border: Border.all(color: pal.accent, width: 1.5),
                ),
                child: Icon(Icons.system_update_alt_rounded,
                    size: 32, color: pal.accentLight),
              ),
              const SizedBox(height: 18),
              Text(
                translate('Mandatory Update Required'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: pal.textPrimary,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '${translate("This version of MetDesk is outdated and disabled. Please update to the latest version to continue.")}\n(v${MetDeskPolicyService.currentVersion} → v${policy.latestVersion.value})',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: pal.steel,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 22),
              Obx(() {
                final busy = policy.updateDownloading.value;
                final prog = policy.updateProgress.value;
                if (busy) {
                  return Column(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: prog > 0 ? prog : null,
                          minHeight: 8,
                          backgroundColor: pal.recess,
                          color: pal.accent,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        prog > 0
                            ? '${policy.updateStatusText.value} ${(prog * 100).toStringAsFixed(0)}%'
                            : policy.updateStatusText.value,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          color: pal.accentLight,
                        ),
                      ),
                    ],
                  );
                }
                return InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => policy.downloadAndInstallUpdate(),
                  child: Container(
                    width: double.infinity,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    decoration: BoxDecoration(
                      color: pal.brandBlue,
                      borderRadius: BorderRadius.circular(999),
                      boxShadow: [
                        BoxShadow(
                          color: pal.brandBlue.withOpacity(0.45),
                          blurRadius: 18,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.download_rounded,
                            size: 18, color: Colors.white),
                        const SizedBox(width: 8),
                        Text(
                          translate('Download & Install Now'),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConsoleHeader(BuildContext context, _ConsolePalette pal) {
    final isIncomingOnly = bind.isIncomingOnly();
    final actionPill = _buildSubtleHeaderActionPill(pal);
    final policy = MetDeskPolicyService.instance;

    return Container(
      padding: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: pal.bezel, width: 1)),
      ),
      child: Row(
        children: [
          // Left: Metsim Emblem + METDESK PRO (+ MASTER badge) + live status
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: pal.recess,
                  border: Border.all(
                      color: pal.accent.withOpacity(0.55), width: 1.3),
                  boxShadow: [
                    BoxShadow(
                      color: pal.brandBlue.withOpacity(pal.isDark ? 0.25 : 0.14),
                      blurRadius: 12,
                    ),
                  ],
                ),
                padding: const EdgeInsets.all(6),
                child: Image.asset(
                  'assets/icon.png',
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => Icon(
                    Icons.radar_rounded,
                    color: pal.accent,
                    size: 22,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Text(
                        'MET',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.1,
                          color: pal.textPrimary,
                        ),
                      ),
                      Text(
                        'DESK',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.1,
                          color: pal.accent,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: pal.bezel,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: pal.bezelLight),
                        ),
                        child: Text(
                          'PRO',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w700,
                            color: pal.accentLight,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                      Obx(() {
                        if (!policy.isCurrentDeviceMaster) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Tooltip(
                            message: translate('Open MetDesk Admin Panel'),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () => launchUrl(
                                Uri.parse(MetDeskPolicyService.adminPanelUrl),
                                mode: LaunchMode.externalApplication,
                              ),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: pal.brandBlue.withOpacity(0.22),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: pal.accent),
                                ),
                                child: Text(
                                  'MASTER',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w800,
                                    color: pal.accentLight,
                                    letterSpacing: 0.8,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Obx(() {
                    final ready = !svcStopped.value &&
                        stateGlobal.svcStatus.value == SvcStatus.ready;
                    final connecting = !svcStopped.value &&
                        stateGlobal.svcStatus.value == SvcStatus.connecting;
                    final dotColor = ready
                        ? _cOnline
                        : (connecting
                            ? const Color(0xFFF59E0B)
                            : const Color(0xFFEF4444));
                    final label = svcStopped.value
                        ? translate('Service is not running').toUpperCase()
                        : (ready
                            ? translate('NETWORK READY • SERVER ACTIVE')
                            : (connecting
                                ? translate('CONNECTING TO SERVER...')
                                : translate('SERVER OFFLINE')));
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6.5,
                          height: 6.5,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: dotColor,
                            boxShadow: [
                              BoxShadow(
                                color: dotColor.withOpacity(0.55),
                                blurRadius: 6,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 9.5,
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w600,
                            letterSpacing: 1.0,
                            color: pal.steel,
                          ),
                        ),
                      ],
                    );
                  }),
                ],
              ),
            ],
          ),

          const Spacer(),

          // Center: Segmented Mode Switch (Conference ONLY shown to Admin-authorized devices!)
          if (!isIncomingOnly)
            Obx(() {
              final isAdmin = policy.isCurrentDeviceAdmin;
              if (!isAdmin) return const SizedBox.shrink();
              return Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: pal.recess,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: pal.bezel),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildModeSegmentButton(
                      pal: pal,
                      active: !_isConferenceView,
                      icon: Icons.desktop_windows_rounded,
                      label: translate('Remote Access'),
                      onTap: () => setState(() => _isConferenceView = false),
                    ),
                    const SizedBox(width: 4),
                    _buildModeSegmentButton(
                      pal: pal,
                      active: _isConferenceView,
                      icon: Icons.videocam_rounded,
                      label: translate('Create Conference'),
                      onTap: () => setState(() => _isConferenceView = true),
                    ),
                  ],
                ),
              );
            }),

          const Spacer(),

          // Right: Auto-Update pill + Auto-start/Permissions pill + Dark/Light + Settings
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Obx(() {
                if (!policy.hasOptionalUpdate || policy.isForceUpdateRequired) {
                  return const SizedBox.shrink();
                }
                final busy = policy.updateDownloading.value;
                final pct = (policy.updateProgress.value * 100).toInt();
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _compactActionPill(
                    pal: pal,
                    icon: Icons.system_update_alt_rounded,
                    label: busy
                        ? '${translate("Downloading update...")} $pct%'
                        : '${translate("Update")} v${policy.latestVersion.value}',
                    onTap: () => policy.downloadAndInstallUpdate(),
                  ),
                );
              }),
              if (actionPill != null) ...[
                actionPill,
                const SizedBox(width: 8),
              ],
              Tooltip(
                message: pal.isDark
                    ? translate('Light Mode')
                    : translate('Dark Mode'),
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () async {
                    await MyTheme.changeDarkMode(
                        pal.isDark ? ThemeMode.light : ThemeMode.dark);
                    if (mounted) setState(() {});
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 11, vertical: 8),
                    decoration: BoxDecoration(
                      color: pal.panel,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: pal.bezelLight),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          pal.isDark
                              ? Icons.light_mode_rounded
                              : Icons.dark_mode_rounded,
                          size: 15,
                          color: pal.isDark
                              ? const Color(0xFFFBBF24)
                              : pal.accent,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          pal.isDark
                              ? translate('Light Mode')
                              : translate('Dark Mode'),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: pal.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (!bind.isDisableSettings()) ...[
                const SizedBox(width: 8),
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () {
                    if (DesktopSettingPage.tabKeys.isNotEmpty) {
                      DesktopSettingPage.switch2page(
                          DesktopSettingPage.tabKeys[0]);
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: pal.panel,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: pal.bezelLight),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.settings_rounded,
                            size: 16, color: pal.accent),
                        const SizedBox(width: 7),
                        Text(
                          translate('Settings'),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: pal.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildModeSegmentButton({
    required _ConsolePalette pal,
    required bool active,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: active ? pal.brandBlue : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          boxShadow: active
              ? [
                  BoxShadow(
                    color: pal.brandBlue.withOpacity(0.38),
                    blurRadius: 14,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? Colors.white : pal.steel),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
                color: active ? Colors.white : pal.steel,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Discreet header pill for Windows upgrade or macOS permissions.
  Widget? _buildSubtleHeaderActionPill(_ConsolePalette pal) {
    if (isWindows && !bind.isDisableInstallation()) {
      if (bind.mainIsInstalledLowerVersion()) {
        return _compactActionPill(
          pal: pal,
          icon: Icons.system_update_alt_rounded,
          label: translate('Upgrade'),
          onTap: () async {
            await rustDeskWinManager.closeAllSubWindows();
            bind.mainUpdateMe();
          },
        );
      }
    } else if (isMacOS) {
      final isOutgoingOnly = bind.isOutgoingOnly();
      final missingScreen =
          !(isOutgoingOnly || bind.mainIsCanScreenRecording(prompt: false));
      final missingAcc =
          !isOutgoingOnly && !bind.mainIsProcessTrusted(prompt: false);
      final missingInput = !bind.mainIsCanInputMonitoring(prompt: false);
      if (missingScreen || missingAcc || missingInput) {
        return _compactActionPill(
          pal: pal,
          icon: Icons.verified_user_rounded,
          label: translate('Permissions'),
          onTap: _showUnifiedPermissionsDialog,
        );
      }
    }
    return null;
  }

  Widget _compactActionPill({
    required _ConsolePalette pal,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: pal.brandBlue.withOpacity(pal.isDark ? 0.18 : 0.10),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: pal.accent.withOpacity(0.5)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: pal.accentLight),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: pal.accentLight,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // VIEW 1: REMOTE ACCESS (5-col Left Cards + 7-col Right Stations Directory)
  // =========================================================================
  Widget _buildRemoteAccessView(
      BuildContext context, _ConsolePalette pal, bool isIncomingOnly) {
    final isOutgoingOnly = bind.isOutgoingOnly();

    final leftColumn = Column(
      children: [
        if (!isOutgoingOnly) _buildLocalIdCard(context, pal),
        if (!isOutgoingOnly && !isIncomingOnly) const SizedBox(height: 16),
        if (!isIncomingOnly)
          Expanded(child: _buildRemoteConnectCard(context, pal)),
      ],
    );

    if (isIncomingOnly) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: leftColumn,
        ),
      );
    }

    return Row(
      key: const ValueKey('view-remote'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(flex: 5, child: leftColumn),
        const SizedBox(width: 18),
        Expanded(flex: 7, child: _buildStationsCard(context, pal)),
      ],
    );
  }

  /// Card 1: Local Device ID (NO one-time password!)
  Widget _buildLocalIdCard(BuildContext context, _ConsolePalette pal) {
    return Consumer<ServerModel>(
      builder: (context, model, _) {
        final rawId = model.serverId.text.trim();
        final displayId = rawId.isEmpty ? '...' : rawId;
        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: pal.panel,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: pal.bezel),
            boxShadow: pal.isDark
                ? null
                : [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.04),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    translate('Your Connection ID').toUpperCase(),
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                      color: pal.steel,
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(
                      color: pal.accent.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: pal.accent.withOpacity(0.35)),
                    ),
                    child: Text(
                      translate('OPEN FOR ACCESS'),
                      style: TextStyle(
                        fontSize: 9.5,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w700,
                        color: pal.accentLight,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: pal.recess,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: pal.bezel),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            translate('DEVICE ID'),
                            style: TextStyle(
                              fontSize: 9.5,
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w600,
                              color: pal.steel,
                              letterSpacing: 0.8,
                            ),
                          ),
                          const SizedBox(height: 3),
                          GestureDetector(
                            onDoubleTap: () => _copyLocalId(rawId),
                            child: SelectableText(
                              displayId,
                              style: TextStyle(
                                fontSize: 25,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.8,
                                color: pal.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => _copyLocalId(rawId),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: _copiedIdRecently ? pal.brandBlue : pal.bezel,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: _copiedIdRecently
                                ? pal.accent
                                : pal.bezelLight,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _copiedIdRecently
                                  ? Icons.check_rounded
                                  : Icons.copy_rounded,
                              size: 14,
                              color: _copiedIdRecently
                                  ? Colors.white
                                  : pal.textPrimary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _copiedIdRecently
                                  ? translate('Copied')
                                  : translate('Copy'),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: _copiedIdRecently
                                    ? Colors.white
                                    : pal.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    _permanentPasswordSet
                        ? Icons.lock_rounded
                        : Icons.verified_user_rounded,
                    size: 14,
                    color: pal.accent,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      _permanentPasswordSet
                          ? translate('Permanent password access active')
                          : translate('Approval-based access active'),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: pal.steel,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (!bind.isDisableSettings())
                    Tooltip(
                      message: translate('Set permanent password'),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () => setPasswordDialog(
                          notEmptyCallback: _refreshPermanentPasswordFlag,
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: pal.recess,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: pal.bezel),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.key_rounded,
                                  size: 12.5, color: pal.accentLight),
                              const SizedBox(width: 4),
                              Text(
                                translate('Password'),
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: pal.accentLight,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  void _copyLocalId(String rawId) {
    if (rawId.isEmpty) return;
    Clipboard.setData(ClipboardData(text: rawId));
    showToast(translate('Copied'));
    setState(() => _copiedIdRecently = true);
    Future.delayed(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _copiedIdRecently = false);
    });
  }

  /// Card 2: Connect to Remote Device + Live Instant ID Autocomplete Suggestions
  Widget _buildRemoteConnectCard(BuildContext context, _ConsolePalette pal) {
    final suggestions = _getAutocompleteMatches();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: pal.panel,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: pal.bezel),
        boxShadow: pal.isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withOpacity(0.04),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                translate('Connect to Remote Device').toUpperCase(),
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                  color: pal.steel,
                ),
              ),
              Text(
                'TLS 1.3 TÜNEL',
                style: TextStyle(
                  fontSize: 9.5,
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w600,
                  color: pal.steel,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
            decoration: BoxDecoration(
              color: pal.recess,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: _remoteIdFocused ? pal.accent : pal.bezel,
                width: _remoteIdFocused ? 1.4 : 1.0,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _remoteIdController,
                    focusNode: _remoteIdFocus,
                    inputFormatters: [IDTextInputFormatter()],
                    onSubmitted: (_) => _connectToId(_remoteIdController.id),
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.5,
                      color: pal.textPrimary,
                    ),
                    decoration: InputDecoration(
                      hintText: '000 000 000',
                      hintStyle: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 17,
                        color: pal.hint,
                        letterSpacing: 1.5,
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: _pasteRemoteId,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: pal.panel,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: pal.bezel),
                    ),
                    child: Text(
                      translate('Paste'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: pal.steel,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Live Instant ID/Name Autocomplete Matches directly below input
          Expanded(
            child: suggestions.isEmpty
                ? const SizedBox.shrink()
                : Container(
                    margin: const EdgeInsets.only(top: 10),
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: pal.recess,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: pal.accent.withOpacity(0.35)),
                    ),
                    child: ListView.separated(
                      itemCount: suggestions.length,
                      separatorBuilder: (_, __) => Divider(
                        height: 1,
                        color: pal.bezel.withOpacity(0.7),
                      ),
                      itemBuilder: (_, i) {
                        final peer = suggestions[i];
                        final name = peer.alias.trim().isNotEmpty
                            ? peer.alias.trim()
                            : (peer.hostname.trim().isNotEmpty
                                ? peer.hostname.trim()
                                : formatID(peer.id));
                        return InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            setState(() {
                              _remoteIdController.id = peer.id;
                              _remoteIdQuery = _remoteIdController.text;
                            });
                            _connectToId(peer.id);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 7),
                            child: Row(
                              children: [
                                Container(
                                  width: 7.5,
                                  height: 7.5,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: peer.online
                                        ? _cOnline
                                        : pal.hint,
                                  ),
                                ),
                                const SizedBox(width: 9),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        name,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: pal.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        formatID(peer.id),
                                        style: TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 11,
                                          color: pal.accentLight,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(Icons.arrow_forward_rounded,
                                    size: 15, color: pal.accent),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),

          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: pal.recess,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: pal.bezel),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _miniTogglePill(
                      pal: pal,
                      active: !_connectFileTransfer,
                      label: translate('Full Control'),
                      onTap: () =>
                          setState(() => _connectFileTransfer = false),
                    ),
                    _miniTogglePill(
                      pal: pal,
                      active: _connectFileTransfer,
                      label: translate('File Transfer'),
                      onTap: () =>
                          setState(() => _connectFileTransfer = true),
                    ),
                  ],
                ),
              ),
              InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () => _connectToId(_remoteIdController.id),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 22, vertical: 11),
                  decoration: BoxDecoration(
                    color: pal.brandBlue,
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: [
                      BoxShadow(
                        color: pal.brandBlue.withOpacity(0.42),
                        blurRadius: 18,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        translate('Connect'),
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          letterSpacing: 0.3,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(Icons.arrow_forward_rounded,
                          size: 16, color: Colors.white),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniTogglePill({
    required _ConsolePalette pal,
    required bool active,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: active ? pal.bezelLight : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: active ? pal.textPrimary : pal.steel,
          ),
        ),
      ),
    );
  }

  /// Right Column: Stations Directory (All | Favorites | Recent | Local Network / LAN)
  Widget _buildStationsCard(BuildContext context, _ConsolePalette pal) {
    final stations = _getFilteredStations();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: pal.panel,
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: pal.bezel),
        boxShadow: pal.isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withOpacity(0.04),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: pal.bezel)),
            ),
            child: Row(
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: pal.recess,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: pal.bezel),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _stationTabBtn(
                            pal: pal,
                            id: 'all',
                            label: translate('All'),
                          ),
                          _stationTabBtn(
                            pal: pal,
                            id: 'favorites',
                            label: translate('Favorites'),
                            icon: Icons.star_rounded,
                          ),
                          _stationTabBtn(
                            pal: pal,
                            id: 'recent',
                            label: translate('Recent Sessions'),
                          ),
                          _stationTabBtn(
                            pal: pal,
                            id: 'lan',
                            label: translate('Local Network'),
                            icon: Icons.wifi_rounded,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${stations.length} ${translate('STATIONS')}',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w600,
                    color: pal.steel,
                  ),
                ),
                const SizedBox(width: 6),
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () {
                    bind.mainLoadRecentPeers();
                    bind.mainLoadFavPeers();
                    bind.mainLoadLanPeers();
                    bind.mainDiscover();
                    _refreshFavIds();
                    _queryAllPeerOnlines();
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(Icons.refresh_rounded,
                        size: 16, color: pal.steel),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: stations.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _stationFilter == 'favorites'
                              ? Icons.star_outline_rounded
                              : (_stationFilter == 'lan'
                                  ? Icons.wifi_find_rounded
                                  : Icons.devices_other_rounded),
                          size: 36,
                          color: pal.bezelLight,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          _stationFilter == 'favorites'
                              ? translate('empty_favorite_tip')
                              : (_stationFilter == 'lan'
                                  ? translate('empty_lan_tip')
                                  : translate('empty_recent_tip')),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: pal.steel,
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    itemCount: stations.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final peer = stations[idx];
                      return _StationRowTile(
                        pal: pal,
                        peer: peer,
                        isFavorite: _favIds.contains(peer.id),
                        onRename: () => _showRenamePeerDialog(peer),
                        onDelete: () => _deletePeer(peer),
                        onToggleFav: () => _toggleFavorite(peer),
                        onConnect: () => _connectToId(peer.id),
                      );
                    },
                  ),
          ),
          Container(
            padding: const EdgeInsets.only(top: 12),
            margin: const EdgeInsets.only(top: 10),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: pal.bezel)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  translate('Pin frequently used stations with the star icon'),
                  style: TextStyle(fontSize: 11, color: pal.steel),
                ),
                Text(
                  translate('HARDWARE ACCEL: ACTIVE'),
                  style: TextStyle(
                    fontSize: 10,
                    fontFamily: 'monospace',
                    color: pal.steel.withOpacity(0.8),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stationTabBtn({
    required _ConsolePalette pal,
    required String id,
    required String label,
    IconData? icon,
  }) {
    final active = _stationFilter == id;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: () {
        setState(() => _stationFilter = id);
        if (id == 'lan') {
          bind.mainLoadLanPeers();
          bind.mainDiscover();
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? pal.bezelLight : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 13.5, color: pal.accent),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: active ? pal.textPrimary : pal.steel,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // VIEW 2: INLINE CONFERENCE VIEW (Admin-Authorized Devices Only)
  // =========================================================================
  Widget _buildConferenceView(BuildContext context, _ConsolePalette pal) {
    final formattedRoom = _formatMtsRoom(_confRoomCode);
    final inviteUrl = 'https://meet.ffmuc.net/MetDeskRoom$_confRoomCode';

    return Row(
      key: const ValueKey('view-conference'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 7,
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: pal.panel,
              borderRadius: BorderRadius.circular(30),
              border: Border.all(color: pal.bezel),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 11, vertical: 5),
                      decoration: BoxDecoration(
                        color: pal.recess,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: pal.bezel),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: pal.accent,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            translate(
                                'MULTI-SCREEN SHARING & TECH SUPPORT ROOM'),
                            style: TextStyle(
                              fontSize: 10,
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w700,
                              color: pal.accentLight,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      translate('Start Live Engineering & Support Session'),
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        color: pal.textPrimary,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      translate(
                          'Start low-latency screen sharing, voice and video collaboration with technicians or customers using a single room code.'),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: pal.steel,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: pal.recess,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: pal.bezel),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              translate('SESSION ROOM ID'),
                              style: TextStyle(
                                fontSize: 9.5,
                                fontFamily: 'monospace',
                                color: pal.steel,
                                letterSpacing: 0.8,
                              ),
                            ),
                            const SizedBox(height: 3),
                            SelectableText(
                              formattedRoom,
                              style: TextStyle(
                                fontSize: 22,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w800,
                                color: pal.textPrimary,
                                letterSpacing: 1.6,
                              ),
                            ),
                          ],
                        ),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () {
                          setState(
                              () => _confRoomCode = _generateConfDigits());
                          showToast(translate('New room code generated'));
                        },
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: pal.panel,
                            shape: BoxShape.circle,
                            border: Border.all(color: pal.bezel),
                          ),
                          child: Icon(Icons.refresh_rounded,
                              size: 17, color: pal.steel),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: inviteUrl));
                          showToast(translate('Invite link copied'));
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: pal.bezel,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: pal.bezelLight),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.link_rounded,
                                  size: 15, color: pal.accentLight),
                              const SizedBox(width: 6),
                              Text(
                                translate('Copy Invite Link'),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: pal.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Row(
                  children: [
                    _preCheckButton(
                      pal: pal,
                      active: _confMicOn,
                      icon: _confMicOn
                          ? Icons.mic_rounded
                          : Icons.mic_off_rounded,
                      label: _confMicOn
                          ? translate('Mic On')
                          : translate('Mic Off'),
                      onTap: () => setState(() => _confMicOn = !_confMicOn),
                    ),
                    const SizedBox(width: 8),
                    _preCheckButton(
                      pal: pal,
                      active: _confCamOn,
                      icon: _confCamOn
                          ? Icons.videocam_rounded
                          : Icons.videocam_off_rounded,
                      label: _confCamOn
                          ? translate('Camera On')
                          : translate('Camera Off'),
                      onTap: () => setState(() => _confCamOn = !_confCamOn),
                    ),
                    const Spacer(),
                    InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => _launchConferenceRoom(_confRoomCode),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 24, vertical: 12),
                        decoration: BoxDecoration(
                          color: pal.brandBlue,
                          borderRadius: BorderRadius.circular(999),
                          boxShadow: [
                            BoxShadow(
                              color: pal.brandBlue.withOpacity(0.42),
                              blurRadius: 18,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              translate('Start Room'),
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 7),
                            const Icon(Icons.arrow_forward_rounded,
                                size: 17, color: Colors.white),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 18),
        Expanded(
          flex: 5,
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: pal.panel,
              borderRadius: BorderRadius.circular(30),
              border: Border.all(color: pal.bezel),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      translate('JOIN EXISTING SESSION').toUpperCase(),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                        color: pal.steel,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      translate('Connect with Room Code'),
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: pal.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      translate(
                          'Enter the MTS-XXX-XXX room code shared with you to join an active collaboration session.'),
                      style: TextStyle(
                        fontSize: 12,
                        color: pal.steel,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 4),
                      decoration: BoxDecoration(
                        color: pal.recess,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: pal.bezel),
                      ),
                      child: TextField(
                        controller: _joinConfController,
                        onSubmitted: (_) =>
                            _launchConferenceRoom(_joinConfController.text),
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: pal.textPrimary,
                          letterSpacing: 1.2,
                        ),
                        decoration: InputDecoration(
                          hintText: 'MTS-418-902',
                          hintStyle: TextStyle(
                            fontFamily: 'monospace',
                            color: pal.hint,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () =>
                          _launchConferenceRoom(_joinConfController.text),
                      child: Container(
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        decoration: BoxDecoration(
                          color: pal.bezel,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: pal.bezelLight),
                        ),
                        child: Text(
                          translate('Join Conference'),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: pal.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: pal.recess,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: pal.bezel),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            translate('AUDIO CODEC'),
                            style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10.5,
                                color: pal.steel),
                          ),
                          Text(
                            'OPUS 48kHz',
                            style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: pal.textSecondary),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            translate('SCREEN STREAM'),
                            style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10.5,
                                color: pal.steel),
                          ),
                          Text(
                            '60 FPS / H.265',
                            style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: pal.accentLight),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _preCheckButton({
    required _ConsolePalette pal,
    required bool active,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        decoration: BoxDecoration(
          color: pal.recess,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: active ? pal.accent : pal.bezel),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? pal.accentLight : pal.steel),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: active ? pal.accentLight : pal.steel,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTelemetryFooter(_ConsolePalette pal) {
    return Container(
      padding: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: pal.bezel)),
      ),
      child: Row(
        children: [
          Obx(() {
            final ready = !svcStopped.value &&
                stateGlobal.svcStatus.value == SvcStatus.ready;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6.5,
                  height: 6.5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: ready ? _cOnline : const Color(0xFFF59E0B),
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  ready
                      ? 'METDESK CLOUD • ${translate('Ready').toUpperCase()}'
                      : 'METDESK CLOUD • ${translate('Connecting...').toUpperCase()}',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: pal.textSecondary,
                  ),
                ),
              ],
            );
          }),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text('|', style: TextStyle(color: pal.bezelLight)),
          ),
          Text(
            '${translate('ENCRYPTION')}: AES-256-GCM',
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 10.5,
              color: pal.steel,
            ),
          ),
          const Spacer(),
          Text(
            'METDESK ENGINE v${MetDeskPolicyService.currentVersion}',
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: pal.accentLight,
            ),
          ),
        ],
      ),
    );
  }

  void _showUnifiedPermissionsDialog({bool autoRepaired = false}) {
    if (!isMacOS || !mounted) return;
    final isOutgoingOnly = bind.isOutgoingOnly();
    final pal = _ConsolePalette.of(context);
    bool micGranted = false;
    bool didRepair = autoRepaired;
    osxCanRecordAudio().then((s) {
      micGranted = s == PermissionAuthorizeType.authorized;
    });

    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final screenOk = isOutgoingOnly ||
                bind.mainIsCanScreenRecording(prompt: false);
            final accOk =
                isOutgoingOnly || bind.mainIsProcessTrusted(prompt: false);
            final inputOk = bind.mainIsCanInputMonitoring(prompt: false);
            final allOk = screenOk && accOk && inputOk;
            if (allOk) {
              bind.mainSetLocalOption(
                  key: 'permissions-setup-done', value: 'Y');
            }

            Widget permRow(String title, bool granted, VoidCallback onOpen) {
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: pal.recess,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: pal.bezel),
                ),
                child: Row(
                  children: [
                    Icon(
                      granted
                          ? Icons.check_circle_rounded
                          : Icons.warning_amber_rounded,
                      color: granted ? _cOnline : const Color(0xFFF59E0B),
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        translate(title),
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: pal.textPrimary),
                      ),
                    ),
                    if (!granted)
                      TextButton(
                        onPressed: onOpen,
                        child: Text(translate('Configure')),
                      ),
                  ],
                ),
              );
            }

            return AlertDialog(
              backgroundColor: pal.panel,
              title: Row(
                children: [
                  Icon(Icons.verified_user_rounded, color: pal.accent),
                  const SizedBox(width: 10),
                  Text(translate('Permissions')),
                ],
              ),
              content: SizedBox(
                width: 460,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      didRepair
                          ? translate(
                              'Screen Recording permission was refreshed. Enable MetDesk in System Settings, then click Restart MetDesk.')
                          : translate(
                              'Grant all permissions once to prevent connection resets and enable remote control.'),
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 14),
                    permRow('Screen Recording', screenOk, () {
                      bind.mainIsCanScreenRecording(prompt: true);
                      launchUrl(Uri.parse(
                          'x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture'));
                      watchIsCanScreenRecording = true;
                    }),
                    permRow('Accessibility', accOk, () {
                      bind.mainIsProcessTrusted(prompt: true);
                      launchUrl(Uri.parse(
                          'x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility'));
                      watchIsProcessTrust = true;
                    }),
                    permRow('Input Monitoring', inputOk, () {
                      bind.mainIsCanInputMonitoring(prompt: true);
                      launchUrl(Uri.parse(
                          'x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent'));
                      watchIsInputMonitoring = true;
                    }),
                    permRow('Microphone', micGranted, () async {
                      await osxRequestAudio();
                      final s = await osxCanRecordAudio();
                      micGranted = s == PermissionAuthorizeType.authorized;
                      if (!micGranted) {
                        launchUrl(Uri.parse(
                            'x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone'));
                      }
                      setDialogState(() {});
                    }),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () async {
                    final ok = await MacOSPermissionHelper.repairPermissions(
                      resetAll: false,
                      openSettings: true,
                    );
                    if (ok) {
                      didRepair = true;
                      watchIsCanScreenRecording = true;
                      showToast(translate('Permissions reset'));
                    }
                    setDialogState(() {});
                  },
                  child: Text(translate('Fix Screen Permission')),
                ),
                TextButton(
                  onPressed: () => MacOSPermissionHelper.restartMetDesk(),
                  child: Text(translate('Restart MetDesk')),
                ),
                TextButton(
                  onPressed: () async {
                    final s = await osxCanRecordAudio();
                    micGranted = s == PermissionAuthorizeType.authorized;
                    setDialogState(() {});
                    if (mounted) setState(() {});
                  },
                  child: Text(translate('Refresh')),
                ),
                if (!allOk)
                  ElevatedButton.icon(
                    onPressed: () {
                      if (!screenOk) {
                        bind.mainIsCanScreenRecording(prompt: true);
                        watchIsCanScreenRecording = true;
                      }
                      if (!accOk) {
                        bind.mainIsProcessTrusted(prompt: true);
                        watchIsProcessTrust = true;
                      }
                      if (!inputOk) {
                        bind.mainIsCanInputMonitoring(prompt: true);
                        watchIsInputMonitoring = true;
                      }
                      osxRequestAudio();
                      launchUrl(Uri.parse(
                          'x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture'));
                      setDialogState(() {});
                    },
                    icon: const Icon(Icons.security_rounded, size: 18),
                    label: Text(translate('Grant All Permissions')),
                  ),
                ElevatedButton(
                  onPressed: () {
                    bind.mainSetLocalOption(
                        key: 'permissions-setup-done', value: 'Y');
                    Navigator.of(dialogCtx).pop();
                    if (mounted) setState(() {});
                  },
                  child: Text(translate('OK')),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _StationRowTile extends StatefulWidget {
  final _ConsolePalette pal;
  final Peer peer;
  final bool isFavorite;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final VoidCallback onToggleFav;
  final VoidCallback onConnect;

  const _StationRowTile({
    required this.pal,
    required this.peer,
    required this.isFavorite,
    required this.onRename,
    required this.onDelete,
    required this.onToggleFav,
    required this.onConnect,
  });

  @override
  State<_StationRowTile> createState() => _StationRowTileState();
}

class _StationRowTileState extends State<_StationRowTile> {
  bool _hovered = false;

  IconData _platformIcon(String platform) {
    final p = platform.toLowerCase();
    if (p.contains('mac') || p.contains('darwin') || p.contains('apple')) {
      return Icons.laptop_mac_rounded;
    }
    if (p.contains('win')) {
      return Icons.desktop_windows_rounded;
    }
    if (p.contains('android') || p.contains('ios')) {
      return Icons.phone_iphone_rounded;
    }
    return Icons.computer_rounded;
  }

  String _platformBadge(String platform) {
    final p = platform.toLowerCase();
    if (p.contains('mac') || p.contains('darwin')) return 'MACOS';
    if (p.contains('win')) return 'WIN';
    if (p.contains('linux')) return 'LINUX';
    if (p.contains('android')) return 'ANDROID';
    if (p.contains('ios')) return 'IOS';
    return 'STATION';
  }

  String _displayTitle(Peer peer) {
    if (peer.alias.trim().isNotEmpty) return peer.alias.trim();
    if (peer.hostname.trim().isNotEmpty && peer.username.trim().isNotEmpty) {
      return '${peer.username.trim()}@${peer.hostname.trim()}';
    }
    if (peer.hostname.trim().isNotEmpty) return peer.hostname.trim();
    return formatID(peer.id);
  }

  @override
  Widget build(BuildContext context) {
    final peer = widget.peer;
    final pal = widget.pal;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onDoubleTap: widget.onConnect,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: _hovered ? pal.rowHover : pal.recess,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: _hovered ? pal.accent.withOpacity(0.55) : pal.bezel,
            ),
          ),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: pal.panel,
                      border: Border.all(color: pal.bezel),
                    ),
                    child: Icon(
                      _platformIcon(peer.platform),
                      size: 18,
                      color: _hovered ? pal.accentLight : pal.steel,
                    ),
                  ),
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Container(
                      width: 11,
                      height: 11,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: peer.online
                            ? _cOnline
                            : const Color(0xFF94A3B8),
                        border: Border.all(color: pal.recess, width: 2),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            _displayTitle(peer),
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: pal.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: pal.panel,
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: pal.bezel),
                          ),
                          child: Text(
                            _platformBadge(peer.platform),
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 9,
                              fontWeight: FontWeight.w600,
                              color: pal.steel,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Text(
                          formatID(peer.id),
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11.5,
                            color: pal.textSecondary,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Text('•', style: TextStyle(color: pal.steel)),
                        ),
                        Text(
                          peer.online
                              ? translate('Online')
                              : translate('Offline'),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: peer.online ? _cOnline : pal.steel,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              // Rename / Custom Alias Button
              Tooltip(
                message: translate('Rename'),
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: widget.onRename,
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: pal.panel,
                      border: Border.all(color: pal.bezel),
                    ),
                    child: Icon(
                      Icons.edit_rounded,
                      size: 14,
                      color: pal.steel,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              // Delete Peer Button
              Tooltip(
                message: translate('Delete'),
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: widget.onDelete,
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: pal.panel,
                      border: Border.all(color: pal.bezel),
                    ),
                    child: Icon(
                      Icons.delete_outline_rounded,
                      size: 15,
                      color: pal.steel,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              // Favorite Star Toggle
              InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: widget.onToggleFav,
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: pal.panel,
                    border: Border.all(
                      color: widget.isFavorite
                          ? pal.accent.withOpacity(0.5)
                          : pal.bezel,
                    ),
                  ),
                  child: Icon(
                    widget.isFavorite
                        ? Icons.star_rounded
                        : Icons.star_outline_rounded,
                    size: 15,
                    color: widget.isFavorite ? pal.accent : pal.steel,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Connect Pill Button
              InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: widget.onConnect,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 7),
                  decoration: BoxDecoration(
                    color: _hovered ? pal.brandBlue : pal.panel,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: _hovered ? pal.accent : pal.bezelLight,
                    ),
                  ),
                  child: Text(
                    translate('Connect'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _hovered ? Colors.white : pal.textSecondary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetsimCircuitGridPainter extends CustomPainter {
  final _ConsolePalette pal;

  const _MetsimCircuitGridPainter(this.pal);

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = pal.gridLine.withOpacity(pal.gridOpacity)
      ..strokeWidth = 1.0;

    const step = 32.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final glowRect = Rect.fromLTWH(0, 0, size.width, size.height);
    final glowPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.0, -0.95),
        radius: 0.95,
        colors: [
          pal.brandBlue.withOpacity(pal.topGlowOpacity),
          Colors.transparent,
        ],
      ).createShader(glowRect);
    canvas.drawRect(glowRect, glowPaint);
  }

  @override
  bool shouldRepaint(covariant _MetsimCircuitGridPainter oldDelegate) =>
      oldDelegate.pal.isDark != pal.isDark;
}

void setPasswordDialog({VoidCallback? notEmptyCallback}) async {
  final p0 = TextEditingController(text: "");
  final p1 = TextEditingController(text: "");
  var errMsg0 = "";
  var errMsg1 = "";
  final localPasswordSet =
      (await bind.mainGetCommon(key: "local-permanent-password-set")) == "true";
  final permanentPasswordSet =
      (await bind.mainGetCommon(key: "permanent-password-set")) == "true";
  final presetPassword = permanentPasswordSet && !localPasswordSet;
  var canSubmit = false;
  final RxString rxPass = "".obs;
  final rules = [
    MinCharactersValidationRule(4),
  ];
  final maxLength = bind.mainMaxEncryptLen();
  final statusTip = localPasswordSet
      ? translate('password-hidden-tip')
      : (presetPassword ? translate('preset-password-in-use-tip') : '');
  final showStatusTipOnMobile =
      statusTip.isNotEmpty && !isDesktop && !isWebDesktop;

  gFFI.dialogManager.show((setState, close, context) {
    updateCanSubmit() {
      canSubmit = p0.text.trim().isNotEmpty || p1.text.trim().isNotEmpty;
    }

    submit() async {
      if (!canSubmit) {
        return;
      }
      setState(() {
        errMsg0 = "";
        errMsg1 = "";
      });
      final pass = p0.text.trim();
      if (pass.isNotEmpty) {
        final Iterable violations = rules.where((r) => !r.validate(pass));
        if (violations.isNotEmpty) {
          setState(() {
            errMsg0 =
                '${translate('Prompt')}: ${violations.map((r) => r.name).join(', ')}';
          });
          return;
        }
      }
      if (p1.text.trim() != pass) {
        setState(() {
          errMsg1 =
              '${translate('Prompt')}: ${translate("The confirmation is not identical.")}';
        });
        return;
      }
      final ok = await bind.mainSetPermanentPasswordWithResult(password: pass);
      if (!ok) {
        setState(() {
          errMsg0 = '${translate('Prompt')}: ${translate("Failed")}';
        });
        return;
      }
      if (pass.isNotEmpty) {
        // Ensure permanent password works immediately without requiring click-approval first.
        final approveMode = await bind.mainGetOption(key: kOptionApproveMode);
        if (approveMode == 'click') {
          await bind.mainSetOption(key: kOptionApproveMode, value: '');
        }
        final verifyMethod =
            await bind.mainGetOption(key: kOptionVerificationMethod);
        if (verifyMethod == 'use-temporary-password') {
          await bind.mainSetOption(
              key: kOptionVerificationMethod, value: 'use-permanent-password');
        }
        notEmptyCallback?.call();
      }
      close();
    }

    return CustomAlertDialog(
      title: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.key, color: MyTheme.accent),
          Text(translate("Set Password")).paddingOnly(left: 10),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 500),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: showStatusTipOnMobile ? 0.0 : 6.0,
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    obscureText: true,
                    decoration: InputDecoration(
                        labelText: translate('Password'),
                        errorText: errMsg0.isNotEmpty ? errMsg0 : null),
                    controller: p0,
                    autofocus: true,
                    onChanged: (value) {
                      rxPass.value = value.trim();
                      setState(() {
                        errMsg0 = '';
                        updateCanSubmit();
                      });
                    },
                    maxLength: maxLength,
                  ).workaroundFreezeLinuxMint(),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(child: PasswordStrengthIndicator(password: rxPass)),
              ],
            ).marginOnly(top: 2, bottom: showStatusTipOnMobile ? 2 : 8),
            SizedBox(
              height: showStatusTipOnMobile ? 0.0 : 8.0,
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    obscureText: true,
                    decoration: InputDecoration(
                        labelText: translate('Confirmation'),
                        errorText: errMsg1.isNotEmpty ? errMsg1 : null),
                    controller: p1,
                    onChanged: (value) {
                      setState(() {
                        errMsg1 = '';
                        updateCanSubmit();
                      });
                    },
                    maxLength: maxLength,
                  ).workaroundFreezeLinuxMint(),
                ),
              ],
            ),
            if (statusTip.isNotEmpty)
              Row(
                children: [
                  const Icon(Icons.info, color: Colors.amber, size: 18)
                      .marginOnly(right: 6),
                  Expanded(
                      child: Text(
                    statusTip,
                    style: const TextStyle(fontSize: 13, height: 1.1),
                  ))
                ],
              ).marginOnly(top: 6, bottom: 2),
            SizedBox(
              height: showStatusTipOnMobile ? 0.0 : 8.0,
            ),
            Obx(() => Wrap(
                  runSpacing: showStatusTipOnMobile ? 2.0 : 8.0,
                  spacing: 4,
                  children: rules.map((e) {
                    var checked = e.validate(rxPass.value.trim());
                    return Chip(
                        label: Text(
                          e.name,
                          style: TextStyle(
                              color: checked
                                  ? const Color(0xFF0A9471)
                                  : const Color.fromARGB(255, 198, 86, 157)),
                        ),
                        backgroundColor: checked
                            ? const Color(0xFFD0F7ED)
                            : const Color.fromARGB(255, 247, 205, 232));
                  }).toList(),
                ))
          ],
        ),
      ),
      actions: (() {
        final cancelButton = dialogButton(
          "Cancel",
          icon: const Icon(Icons.close_rounded),
          onPressed: close,
          isOutline: true,
        );
        final removeButton = dialogButton(
          "Remove",
          icon: const Icon(Icons.delete_outline_rounded),
          onPressed: () async {
            setState(() {
              errMsg0 = "";
              errMsg1 = "";
            });
            final ok =
                await bind.mainSetPermanentPasswordWithResult(password: "");
            if (!ok) {
              setState(() {
                errMsg0 = '${translate('Prompt')}: ${translate("Failed")}';
              });
              return;
            }
            notEmptyCallback?.call();
            close();
          },
          buttonStyle: const ButtonStyle(
              backgroundColor: MaterialStatePropertyAll(Colors.red)),
        );
        final okButton = dialogButton(
          "OK",
          icon: const Icon(Icons.done_rounded),
          onPressed: canSubmit ? submit : null,
        );
        if (!isDesktop && !isWebDesktop && localPasswordSet) {
          return [
            Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    cancelButton,
                    const SizedBox(width: 4),
                    removeButton,
                    const SizedBox(width: 4),
                    okButton,
                  ],
                ),
              ),
            ),
          ];
        }
        return [
          cancelButton,
          if (localPasswordSet) removeButton,
          okButton,
        ];
      })(),
      onSubmit: canSubmit ? submit : null,
      onCancel: close,
    );
  });
}
