import 'dart:convert';

import '../data/store.dart';

/// 기록하지 않을 알림: 제외 발신자, 제외 문구.
/// 이 폰에만 저장해요 (서버·가족과 나누지 않음).
class CaptureFilters {
  CaptureFilters({List<String>? senders, List<String>? phrases})
    : senders = senders ?? [],
      phrases = phrases ?? [...defaultPhrases];

  /// 처음 쓸 때 넣어 두는 제외 문구 (지울 수 있어요).
  /// 카드 대금이 통장에서 빠져나가는 알림은 이미 쓴 돈을 갚는 것이라 두 번 세지 않게.
  static const defaultPhrases = ['결제예정금액', '결제대금', '카드대금;납부', '안내서'];

  final List<String> senders;
  final List<String> phrases;

  static const _sendersKey = 'capture.blockSenders';
  static const _phrasesKey = 'capture.blockPhrases';

  static Future<CaptureFilters> load(LedgerStore store) async {
    List<String>? read(String? s) => s == null ? null : (jsonDecode(s) as List).cast<String>();
    return CaptureFilters(
      senders: read(await store.getSetting(_sendersKey)),
      phrases: read(await store.getSetting(_phrasesKey)),
    );
  }

  Future<void> save(LedgerStore store) async {
    await store.setSetting(_sendersKey, jsonEncode(senders));
    await store.setSetting(_phrasesKey, jsonEncode(phrases));
  }

  /// 걸리는 규칙 (안 걸리면 null).
  /// [title] 은 알림 제목 (문자면 보낸 번호나 이름), [app] 은 보낸 앱 이름.
  String? blockedBy(String text, {String title = '', String app = ''}) {
    for (final s in senders) {
      if (senderMatches(s, title: title, app: app)) return s;
    }
    final t = _squash(text);
    for (final p in phrases) {
      final parts = p.split(';').map(_squash).where((x) => x.isNotEmpty).toList();
      if (parts.isNotEmpty && parts.every(t.contains)) return p;
    }
    return null;
  }

  /// 숫자만 적은 발신자(예: 106)는 번호가 똑같을 때만, 글자는 이름에 들어 있으면.
  static bool senderMatches(String entry, {String title = '', String app = ''}) {
    final e = entry.trim();
    if (e.isEmpty) return false;
    final digits = e.replaceAll(RegExp(r'[\s\-#+()]'), '');
    if (RegExp(r'^\d+$').hasMatch(digits)) {
      final td = title.replaceAll(RegExp(r'[\s\-#+()]'), '');
      return RegExp(r'^\d+$').hasMatch(td) && td == digits;
    }
    final low = e.toLowerCase();
    return title.toLowerCase().contains(low) || app.toLowerCase().contains(low);
  }

  static String _squash(String s) => s.replaceAll(RegExp(r'\s+'), '').toLowerCase();
}
