import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../common.dart';
import '../../models/platform_model.dart';

const String kQuickMessagesOptionKey = 'quick-messages';

const List<String> kDefaultQuickMessages = [
  'Hello, connecting from MetDesk support.',
  'Please wait a moment while I check your system.',
  'The issue has been resolved. Please verify on your side.',
  'Merhaba, MetDesk destek ekibinden bağlanıyorum.',
  'Lütfen fare ve klavyeye dokunmayın, işlem yapıyorum.',
  'İşlem tamamlandı, kontrol edebilirsiniz.',
];

class QuickMessagesStore {
  static List<String> load() {
    try {
      final raw = bind.mainGetLocalOption(key: kQuickMessagesOptionKey);
      if (raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          return decoded.map((e) => e.toString()).toList();
        }
      }
    } catch (e) {
      debugPrint('Failed to load quick messages: $e');
    }
    return List<String>.from(kDefaultQuickMessages);
  }

  static Future<void> save(List<String> messages) async {
    await bind.mainSetLocalOption(
      key: kQuickMessagesOptionKey,
      value: jsonEncode(messages),
    );
  }
}

class ChatTranslator {
  static final Map<String, String> _cache = {};

  /// Heuristically picks the opposite target language between Turkish and English.
  static String detectTargetLang(String text) {
    final hasTurkishChars = RegExp(r'[çğıöşüÇĞİÖŞÜ]').hasMatch(text);
    if (hasTurkishChars) return 'en';
    final lower = text.toLowerCase();
    const trWords = [
      'merhaba',
      'lutfen',
      'tamam',
      'tesekkur',
      'bekleyin',
      'kontrol',
      'baglan',
      'ekran',
      'sifre',
      'yardim',
      'sorun',
      'evet',
      'hayir',
      'islem',
    ];
    for (final w in trWords) {
      if (lower.contains(w)) return 'en';
    }
    return 'tr';
  }

  static Future<String> translateText(String text, {String? targetLang}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return trimmed;
    final tl = targetLang ?? detectTargetLang(trimmed);
    final cacheKey = '$tl::$trimmed';
    if (_cache.containsKey(cacheKey)) {
      return _cache[cacheKey]!;
    }
    try {
      final uri = Uri.https('translate.googleapis.com', '/translate_a/single', {
        'client': 'gtx',
        'sl': 'auto',
        'tl': tl,
        'dt': 't',
        'q': trimmed,
      });
      final resp = await http.get(uri).timeout(const Duration(seconds: 6));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (data is List && data.isNotEmpty && data[0] is List) {
          final buf = StringBuffer();
          for (final seg in data[0]) {
            if (seg is List && seg.isNotEmpty && seg[0] != null) {
              buf.write(seg[0].toString());
            }
          }
          final result = buf.toString().trim();
          if (result.isNotEmpty) {
            _cache[cacheKey] = result;
            return result;
          }
        }
      }
    } catch (e) {
      debugPrint('Chat translate failed: $e');
    }
    return trimmed;
  }
}
