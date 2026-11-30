import 'package:dash_chat_2/dash_chat_2.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../common.dart';
import '../../models/chat_model.dart';
import '../../models/model.dart';
import '../../models/platform_model.dart';

/// MetDesk Zoom-style Conference Modal (Voice Call + Video Camera + Screen Share + Chat).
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
  late final TextEditingController _peerController;
  late bool _micMuted;
  bool _sharingScreen = false;
  bool _cameraActive = false;

  @override
  void initState() {
    super.initState();
    _peerController = TextEditingController(text: widget.peerId);
    _micMuted = bind.mainGetLocalOption(key: 'voice-call-muted') == 'Y';
  }

  @override
  void dispose() {
    _peerController.dispose();
    super.dispose();
  }

  String get _targetId => _peerController.text.replaceAll(' ', '').trim();

  void _toggleMic() {
    setState(() {
      _micMuted = !_micMuted;
    });
    bind.mainSetLocalOption(
        key: 'voice-call-muted', value: _micMuted ? 'Y' : 'N');
  }

  void _startVoiceCall() {
    if (widget.activeFfi != null) {
      final status = widget.activeFfi!.chatModel.voiceCallStatus.value;
      if (status == VoiceCallStatus.connected ||
          status == VoiceCallStatus.waitingForResponse) {
        bind.mainSetLocalOption(key: 'voice-call-muted', value: 'N');
        bind.sessionCloseVoiceCall(sessionId: widget.activeFfi!.sessionId);
      } else {
        bind.sessionRequestVoiceCall(sessionId: widget.activeFfi!.sessionId);
      }
      setState(() {});
      return;
    }
    if (_targetId.isEmpty) {
      showToast(translate('Enter Remote ID'));
      return;
    }
    Navigator.of(context).pop();
    connect(context, _targetId);
  }

  void _toggleCamera() {
    if (_targetId.isEmpty) {
      showToast(translate('Enter Remote ID'));
      return;
    }
    setState(() {
      _cameraActive = !_cameraActive;
    });
    connect(context, _targetId, isViewCamera: true);
  }

  void _toggleShareMyScreen() {
    final myId = gFFI.serverModel.serverId.text.trim();
    final myPass = gFFI.serverModel.serverPasswd.text.trim();
    final invite =
        'MetDesk Screen Share\nID: $myId\nPassword: $myPass';
    Clipboard.setData(ClipboardData(text: invite));
    setState(() {
      _sharingScreen = !_sharingScreen;
    });
    if (_sharingScreen && widget.activeFfi != null) {
      widget.activeFfi!.chatModel.send(
        ChatMessage(
          text: invite,
          user: widget.activeFfi!.chatModel.me,
          createdAt: DateTime.now(),
        ),
      );
    }
    showToast(translate('Copied'));
  }

  void _openRemoteScreen() {
    if (_targetId.isEmpty) {
      showToast(translate('Enter Remote ID'));
      return;
    }
    Navigator.of(context).pop();
    connect(context, _targetId);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final myId = gFFI.serverModel.serverId.text;
    final myPass = gFFI.serverModel.serverPasswd.text;
    final inCall = widget.activeFfi != null &&
        widget.activeFfi!.chatModel.voiceCallStatus.value ==
            VoiceCallStatus.connected;

    Widget controlButton({
      required IconData icon,
      required String label,
      required VoidCallback onTap,
      Color? bgColor,
    }) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 96,
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
          decoration: BoxDecoration(
            color: bgColor ?? theme.scaffoldBackgroundColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: bgColor != null ? Colors.transparent : theme.dividerColor,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 24),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return AlertDialog(
      backgroundColor: theme.cardColor,
      title: Row(
        children: [
          Icon(Icons.groups_rounded, color: MyTheme.accent, size: 26),
          const SizedBox(width: 10),
          Text(translate('Conference Mode')),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.activeFfi == null)
              TextField(
                controller: _peerController,
                decoration: InputDecoration(
                  labelText: translate('Remote ID'),
                  hintText: translate('Enter Remote ID'),
                  prefixIcon: const Icon(Icons.person_outline),
                ),
              ).marginOnly(bottom: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
              decoration: BoxDecoration(
                color: theme.scaffoldBackgroundColor,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: theme.dividerColor),
              ),
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 34,
                    backgroundColor: inCall
                        ? const Color(0xFF2EA043)
                        : MyTheme.accent.withOpacity(0.2),
                    child: Icon(
                      _micMuted ? Icons.mic_off_rounded : Icons.headset_mic_rounded,
                      color: Colors.white,
                      size: 32,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _targetId.isEmpty
                        ? translate('Ready for Conference')
                        : 'ID: $_targetId',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    inCall
                        ? (_micMuted
                            ? translate('Voice call connected (Muted)')
                            : translate('Voice call connected'))
                        : translate('Voice, Video & Screen Share'),
                    style: theme.textTheme.bodySmall,
                  ),
                  if (_sharingScreen) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: MyTheme.accent.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: MyTheme.accent),
                      ),
                      child: Text(
                        '${translate("Share My Screen")}: ID $myId  •  ${translate("Password")}: $myPass',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                controlButton(
                  icon: _micMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
                  label: _micMuted ? translate('Unmute') : translate('Mute'),
                  bgColor: _micMuted
                      ? const Color(0xFFDA3633)
                      : const Color(0xFF2EA043),
                  onTap: _toggleMic,
                ),
                controlButton(
                  icon: inCall ? Icons.call_end_rounded : Icons.call_rounded,
                  label: inCall
                      ? translate('End Call')
                      : translate('Voice call'),
                  bgColor:
                      inCall ? const Color(0xFFDA3633) : MyTheme.accent,
                  onTap: _startVoiceCall,
                ),
                controlButton(
                  icon: _cameraActive
                      ? Icons.videocam_rounded
                      : Icons.videocam_outlined,
                  label: translate('Video'),
                  bgColor: _cameraActive ? MyTheme.accent : null,
                  onTap: _toggleCamera,
                ),
                controlButton(
                  icon: Icons.screen_share_rounded,
                  label: translate('Share Screen'),
                  bgColor: _sharingScreen ? const Color(0xFF2EA043) : null,
                  onTap: _toggleShareMyScreen,
                ),
                if (widget.activeFfi == null)
                  controlButton(
                    icon: Icons.desktop_windows_rounded,
                    label: translate('Remote Screen'),
                    onTap: _openRemoteScreen,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
