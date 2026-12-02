import 'package:dash_chat_2/dash_chat_2.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/chat_model.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

import '../../mobile/pages/home_page.dart';
import './chat_extras.dart';

enum ChatPageType {
  mobileMain,
  desktopCM,
}

class ChatPage extends StatelessWidget implements PageShape {
  late final ChatModel chatModel;
  final ChatPageType? type;

  ChatPage({ChatModel? chatModel, this.type}) {
    this.chatModel = chatModel ?? gFFI.chatModel;
  }

  @override
  final title = translate("Chat");

  @override
  final icon = unreadTopRightBuilder(gFFI.chatModel.mobileUnreadSum);

  @override
  final appBarActions = [
    PopupMenuButton<MessageKey>(
        tooltip: "",
        icon: unreadTopRightBuilder(gFFI.chatModel.mobileUnreadSum,
            icon: Icon(Icons.group)),
        itemBuilder: (context) {
          // only mobile need [appBarActions], just bind gFFI.chatModel
          final chatModel = gFFI.chatModel;
          return chatModel.messages.entries.map((entry) {
            final key = entry.key;
            final user = entry.value.chatUser;
            final client = gFFI.serverModel.clients
                .firstWhereOrNull((e) => e.id == key.connId);
            final connected =
                gFFI.serverModel.clients.any((e) => e.id == key.connId);
            return PopupMenuItem<MessageKey>(
              child: Row(
                children: [
                  Icon(
                          key.isOut
                              ? Icons.call_made_rounded
                              : Icons.call_received_rounded,
                          color: MyTheme.accent)
                      .marginOnly(right: 6),
                  Text("${user.firstName}   ${user.id}"),
                  if (connected)
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color.fromARGB(255, 46, 205, 139)),
                    ).marginSymmetric(horizontal: 2),
                  if (client != null)
                    unreadMessageCountBuilder(client.unreadChatMessageCount)
                        .marginOnly(left: 4)
                ],
              ),
              value: key,
            );
          }).toList();
        },
        onSelected: (key) {
          gFFI.chatModel.changeCurrentKey(key);
        })
  ];

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: chatModel,
      child: _ChatPageBody(chatModel: chatModel, type: type),
    );
  }
}

class _ChatPageBody extends StatefulWidget {
  final ChatModel chatModel;
  final ChatPageType? type;

  const _ChatPageBody({required this.chatModel, this.type});

  @override
  State<_ChatPageBody> createState() => _ChatPageBodyState();
}

class _ChatPageBodyState extends State<_ChatPageBody> {
  final Map<String, String> _translations = {};
  final Set<String> _translating = {};
  bool _translatingInput = false;
  // Supported translation target languages for both sides: Turkish, English, Spanish
  String _targetLang = 'tr';

  static const List<(String, String)> _langChoices = [
    ('tr', 'TR'),
    ('en', 'EN'),
    ('es', 'ES'),
  ];

  String _msgKey(ChatMessage msg) =>
      '${msg.createdAt.microsecondsSinceEpoch}::${msg.text}';

  Future<void> _translateMessage(ChatMessage msg) async {
    final key = _msgKey(msg);
    if (_translating.contains(key)) return;
    setState(() {
      _translating.add(key);
    });
    final translated =
        await ChatTranslator.translateText(msg.text, targetLang: _targetLang);
    if (!mounted) return;
    setState(() {
      _translating.remove(key);
      _translations[key] = translated;
    });
  }

  Future<void> _translateInput(ChatModel chatModel) async {
    final text = chatModel.textController.text.trim();
    if (text.isEmpty || _translatingInput) return;
    setState(() {
      _translatingInput = true;
    });
    final translated =
        await ChatTranslator.translateText(text, targetLang: _targetLang);
    if (!mounted) return;
    setState(() {
      _translatingInput = false;
      chatModel.textController.text = translated;
      chatModel.textController.selection = TextSelection.fromPosition(
        TextPosition(offset: translated.length),
      );
    });
  }

  Widget _buildTranslateLangBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        border: Border(
          bottom: BorderSide(color: Theme.of(context).dividerColor, width: 1),
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.translate_rounded, size: 15, color: MyTheme.accent),
          const SizedBox(width: 6),
          Text(
            translate('Translate'),
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          const Spacer(),
          ..._langChoices.map((pair) {
            final code = pair.$1;
            final label = pair.$2;
            final selected = _targetLang == code;
            return Padding(
              padding: const EdgeInsets.only(left: 4),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => setState(() => _targetLang = code),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: selected
                        ? MyTheme.accent
                        : Theme.of(context).scaffoldBackgroundColor,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: selected
                          ? MyTheme.accent
                          : Theme.of(context).dividerColor,
                    ),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: selected ? Colors.white : Colors.white70,
                    ),
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Column(
        children: [
          _buildTranslateLangBar(),
          Expanded(
            child: Consumer<ChatModel>(
        builder: (context, chatModel, child) {
          final readOnly = widget.type == ChatPageType.mobileMain &&
                  (chatModel.currentKey.connId == ChatModel.clientModeID ||
                      gFFI.serverModel.clients.every((e) =>
                          e.id != chatModel.currentKey.connId ||
                          chatModel.currentUser == null)) ||
              widget.type == ChatPageType.desktopCM &&
                  gFFI.serverModel.clients
                          .firstWhereOrNull(
                              (e) => e.id == chatModel.currentKey.connId)
                          ?.disconnected ==
                      true;
          return Stack(
            children: [
              LayoutBuilder(builder: (context, constraints) {
                final chat = DashChat(
                  onSend: chatModel.send,
                  currentUser: chatModel.me,
                  messages: chatModel
                          .messages[chatModel.currentKey]?.chatMessages ??
                      [],
                  readOnly: readOnly,
                  inputOptions: InputOptions(
                    focusNode: chatModel.inputNode,
                    textController: chatModel.textController,
                    leading: [
                      PopupMenuButton<String>(
                        tooltip: translate('Quick Messages'),
                        icon: const Icon(Icons.quickreply_outlined,
                            size: 20, color: MyTheme.accent),
                        padding: EdgeInsets.zero,
                        itemBuilder: (_) {
                          final items = QuickMessagesStore.load();
                          return items
                              .map((m) => PopupMenuItem<String>(
                                    value: m,
                                    child: ConstrainedBox(
                                      constraints:
                                          const BoxConstraints(maxWidth: 320),
                                      child: Text(
                                        m,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 13),
                                      ),
                                    ),
                                  ))
                              .toList();
                        },
                        onSelected: (text) {
                          if (readOnly) return;
                          chatModel.textController.text = text;
                          chatModel.textController.selection =
                              TextSelection.fromPosition(
                            TextPosition(offset: text.length),
                          );
                        },
                      ),
                      IconButton(
                        tooltip: translate('Translate'),
                        icon: _translatingInput
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.translate_rounded,
                                size: 20, color: MyTheme.accent),
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        constraints: const BoxConstraints(),
                        onPressed:
                            readOnly ? null : () => _translateInput(chatModel),
                      ),
                    ],
                    inputTextStyle: TextStyle(
                        fontSize: 14,
                        color: Theme.of(context).textTheme.titleLarge?.color),
                    inputDecoration: InputDecoration(
                      isDense: true,
                      hintText: translate('Write a message'),
                      filled: true,
                      fillColor: Theme.of(context).colorScheme.background,
                      contentPadding: EdgeInsets.all(10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10.0),
                        borderSide: const BorderSide(
                          width: 1,
                          style: BorderStyle.solid,
                        ),
                      ),
                    ),
                    sendButtonBuilder: (send) => defaultSendButton(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 0),
                      color: MyTheme.accent,
                      icon: Icons.send_rounded,
                    )(chatModel.isConnManager
                        ? () => chatModel.checkSend(send)
                        : send),
                  ),
                  messageOptions: MessageOptions(
                    showOtherUsersAvatar: false,
                    showOtherUsersName: false,
                    textColor: Colors.white,
                    maxWidth: constraints.maxWidth * 0.7,
                    messageTextBuilder: (message, _, __) {
                      final isOwnMessage = message.user.id.isBlank!;
                      final key = _msgKey(message);
                      final translated = _translations[key];
                      final isTranslating = _translating.contains(key);
                      return Column(
                        crossAxisAlignment: isOwnMessage
                            ? CrossAxisAlignment.end
                            : CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(message.text,
                              style: const TextStyle(color: Colors.white)),
                          if (translated != null) ...[
                            const Divider(
                                height: 8,
                                thickness: 0.5,
                                color: Colors.white38),
                            Text(
                              translated,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12.5,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          ],
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                "${message.createdAt.hour}:${message.createdAt.minute.toString().padLeft(2, '0')}",
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 9,
                                ),
                              ),
                              const SizedBox(width: 6),
                              InkWell(
                                onTap: () => _translateMessage(message),
                                child: isTranslating
                                    ? const SizedBox(
                                        width: 10,
                                        height: 10,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 1.5,
                                          color: Colors.white70,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.translate_rounded,
                                        size: 12,
                                        color: Colors.white70,
                                      ),
                              ),
                            ],
                          ).marginOnly(top: 3),
                        ],
                      );
                    },
                    messageDecorationBuilder:
                        (message, previousMessage, nextMessage) {
                      final isOwnMessage = message.user.id.isBlank!;
                      return defaultMessageDecoration(
                        color: isOwnMessage ? MyTheme.accent : Colors.blueGrey,
                        borderTopLeft: 8,
                        borderTopRight: 8,
                        borderBottomRight: isOwnMessage ? 2 : 8,
                        borderBottomLeft: isOwnMessage ? 8 : 2,
                      );
                    },
                  ),
                ).workaroundFreezeLinuxMint();
                return SelectionArea(child: chat);
              }),
            ],
          ).paddingOnly(bottom: 8);
        },
      ),
          ),
        ],
      ),
    );
  }
}
