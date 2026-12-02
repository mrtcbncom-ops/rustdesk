import 'dart:math';

import 'package:dash_chat_2/dash_chat_2.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../common.dart';
import '../../models/model.dart';

/// MetDesk Zoom-style Multi-User Conference Modal.
/// Host creates a 6-digit Conference No; unlimited participants join with that number
/// for Voice, Video Camera, Screen Share, and Group Chat.
class ConferenceDialog extends StatefulWidget {
  final String peerId;
  final FFI? activeFfi;

  const ConferenceDialog({
    Key? key,
    required this.peerId,
    this.activeFfi,
  }) : super(key: key);

  static void show(BuildContext context,
      {required String peerId, FFI? activeFfi}) {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (_) => ConferenceDialog(peerId: peerId, activeFfi: activeFfi),
    );
  }

  @override
  State<ConferenceDialog> createState() => _ConferenceDialogState();
}

class _ConferenceDialogState extends State<ConferenceDialog> {
  int _tabIndex = 0; // 0 = Create Conference (Host), 1 = Join Conference
  late String _hostConfCode;
  final TextEditingController _joinCodeController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  bool _voiceOnly = false;
  bool _micMutedOnJoin = false;

  @override
  void initState() {
    super.initState();
    _hostConfCode = _generateConferenceCode();
    final defaultName = gFFI.serverModel.serverId.text.trim();
    _nameController.text =
        defaultName.isNotEmpty ? 'MetDesk-$defaultName' : 'MetDesk User';
  }

  @override
  void dispose() {
    _joinCodeController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  String _generateConferenceCode() {
    final rng = Random.secure();
    final num = 100000 + rng.nextInt(900000);
    return num.toString();
  }

  String _formatCode(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 6) {
      return '${digits.substring(0, 3)} ${digits.substring(3)}';
    }
    return digits;
  }

  Uri _buildRoomUri(String code) {
    final digits = code.replaceAll(RegExp(r'\D'), '');
    final displayName = Uri.encodeComponent(
        _nameController.text.trim().isEmpty
            ? 'MetDesk User'
            : _nameController.text.trim());
    final roomName = 'MetDeskRoom$digits';
    final fragment = [
      'config.prejoinPageEnabled=false',
      'config.startWithVideoMuted=${_voiceOnly ? "true" : "false"}',
      'config.startWithAudioMuted=${_micMutedOnJoin ? "true" : "false"}',
      'config.disableDeepLinking=true',
      'interfaceConfig.APP_NAME=%22MetDesk%20Conference%22',
      'userInfo.displayName=%22$displayName%22',
    ].join('&');
    return Uri.parse('https://meet.ffmuc.net/$roomName#$fragment');
  }

  void _copyHostCode() {
    final formatted = _formatCode(_hostConfCode);
    Clipboard.setData(ClipboardData(text: _hostConfCode));
    showToast('${translate("Copied")}: $formatted');
  }

  void _sendCodeToChat() {
    if (widget.activeFfi == null) return;
    final msg =
        'MetDesk Conference No: ${_formatCode(_hostConfCode)}\n(${translate("Join Conference")})';
    widget.activeFfi!.chatModel.send(
      ChatMessage(
        text: msg,
        user: widget.activeFfi!.chatModel.me,
        createdAt: DateTime.now(),
      ),
    );
    showToast(translate('Copied'));
  }

  Future<void> _launchConference(String code) async {
    final digits = code.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 4) {
      showToast(translate('Enter Conference No'));
      return;
    }
    final uri = _buildRoomUri(digits);
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('Failed to launch conference room: $e');
      Clipboard.setData(ClipboardData(text: uri.toString()));
      showToast(translate('Copied'));
    }
  }

  @override
  Widget build(BuildContext context) {
    const surfaceBg = Color(0xFF14090B);
    const cardBg = Color(0xFF1F0E11);
    const accentTeal = Color(0xFFDC2626);
    const borderCol = Color(0xFF4C1D24);

    Widget tabButton(int idx, IconData icon, String label) {
      final active = _tabIndex == idx;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => setState(() => _tabIndex = idx),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: active ? accentTeal.withOpacity(0.18) : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: active ? accentTeal : borderCol,
                width: active ? 1.3 : 1,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon,
                    size: 18, color: active ? accentTeal : Colors.white70),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: TextStyle(
                    color: active ? Colors.white : Colors.white70,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    fontSize: 13.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return AlertDialog(
      backgroundColor: surfaceBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: borderCol, width: 1.2),
      ),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: accentTeal.withOpacity(0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child:
                const Icon(Icons.groups_rounded, color: accentTeal, size: 22),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                translate('Conference Mode'),
                style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: Colors.white),
              ),
              Text(
                translate('Voice, Video & Screen Share'),
                style: const TextStyle(fontSize: 11.5, color: Colors.white60),
              ),
            ],
          ),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.close, size: 18, color: Colors.white70),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      content: SizedBox(
        width: 500,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                tabButton(0, Icons.add_circle_outline_rounded,
                    translate('Create Conference')),
                const SizedBox(width: 10),
                tabButton(
                    1, Icons.login_rounded, translate('Join Conference')),
              ],
            ),
            const SizedBox(height: 16),
            if (_tabIndex == 0) ...[
              Container(
                padding:
                    const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: accentTeal.withOpacity(0.4)),
                ),
                child: Column(
                  children: [
                    Text(
                      translate('Conference No'),
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.white60,
                        letterSpacing: 0.6,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SelectableText(
                          _formatCode(_hostConfCode),
                          style: const TextStyle(
                            fontSize: 32,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 3.0,
                            color: accentTeal,
                          ),
                        ),
                        const SizedBox(width: 10),
                        IconButton(
                          tooltip: translate('Copy'),
                          icon: const Icon(Icons.copy_rounded,
                              size: 20, color: Colors.white70),
                          onPressed: _copyHostCode,
                        ),
                        IconButton(
                          tooltip: translate('Refresh'),
                          icon: const Icon(Icons.refresh_rounded,
                              size: 20, color: Colors.white70),
                          onPressed: () => setState(() {
                            _hostConfCode = _generateConferenceCode();
                          }),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      translate('Share this number so multiple participants can join'),
                      textAlign: TextAlign.center,
                      style:
                          const TextStyle(fontSize: 12, color: Colors.white54),
                    ),
                    if (widget.activeFfi != null) ...[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.send_rounded, size: 15),
                        label: Text(translate('Send Conference No to Chat')),
                        onPressed: _sendCodeToChat,
                      ),
                    ],
                  ],
                ),
              ),
            ] else ...[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: borderCol),
                ),
                child: TextField(
                  controller: _joinCodeController,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(8),
                  ],
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 2.5,
                    color: Colors.white,
                  ),
                  decoration: InputDecoration(
                    labelText: translate('Conference No'),
                    hintText: '482915',
                    prefixIcon:
                        const Icon(Icons.dialpad_rounded, color: accentTeal),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _nameController,
              decoration: InputDecoration(
                labelText: translate('Display Name'),
                prefixIcon: const Icon(Icons.badge_outlined, size: 19),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: borderCol),
              ),
              child: Column(
                children: [
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    activeColor: accentTeal,
                    title: Text(translate('Voice Only Mode'),
                        style: const TextStyle(fontSize: 13.5)),
                    value: _voiceOnly,
                    onChanged: (v) => setState(() => _voiceOnly = v),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    activeColor: accentTeal,
                    title: Text(translate('Join Muted'),
                        style: const TextStyle(fontSize: 13.5)),
                    value: _micMutedOnJoin,
                    onChanged: (v) => setState(() => _micMutedOnJoin = v),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 44,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: accentTeal,
                  foregroundColor: const Color(0xFF06101C),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: Icon(
                  _tabIndex == 0
                      ? Icons.video_call_rounded
                      : Icons.meeting_room_rounded,
                  size: 20,
                ),
                label: Text(
                  _tabIndex == 0
                      ? translate('Start Conference')
                      : translate('Join Conference'),
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 14.5),
                ),
                onPressed: () {
                  final code = _tabIndex == 0
                      ? _hostConfCode
                      : _joinCodeController.text;
                  _launchConference(code);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
