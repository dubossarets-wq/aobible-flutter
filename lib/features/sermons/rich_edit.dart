// Поле с оформлением (как RichTextEditor в iPhone-версии): в поле — обычный текст, оформление видно сразу,
// а в проповедь уходит прежний текст с метками (**жирный**, *курсив*, __подчёркнутый__, ==маркер==).
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'sermon_store.dart';

const kBold = 1, kItalic = 2, kUnderline = 4, kMark = 8;

TextStyle? fmtStyle(int bits) => bits == 0
    ? null
    : TextStyle(
        fontWeight: bits & kBold != 0 ? FontWeight.w700 : null,
        fontStyle: bits & kItalic != 0 ? FontStyle.italic : null,
        decoration: bits & kUnderline != 0 ? TextDecoration.underline : null,
        backgroundColor: bits & kMark != 0 ? const Color(0x66FFD60A) : null,
      );

final _listPrefix = RegExp(r'^(• |\d{1,3}\. )', multiLine: true);

class RichController extends TextEditingController {
  RichController(String marked) {
    load(marked);
  }

  // оформление каждого знака (по кодовым единицам UTF-16, как и выделение)
  List<int> _st = [];
  int? _pending; // включили без выделения — для следующих букв

  /// Взять текст с метками (при открытии и после «Отменить»)
  void load(String marked) {
    final text = StringBuffer();
    final st = <int>[];
    for (final p in fmtParts(marked)) {
      final bits = (p.b ? kBold : 0) | (p.i ? kItalic : 0) | (p.u ? kUnderline : 0) | (p.m ? kMark : 0);
      text.write(p.t);
      st.addAll(List.filled(p.t.length, bits));
    }
    final s = '$text';
    _st = _clean(s, st);
    _pending = null;
    super.value = TextEditingValue(text: s, selection: TextSelection.collapsed(offset: s.length));
  }

  // переводы строк и метки списков всегда без оформления: иначе «• » перестанет узнаваться
  static List<int> _clean(String text, List<int> st) {
    for (var i = 0; i < text.length; i++) {
      if (text[i] == '\n') st[i] = 0;
    }
    for (final m in _listPrefix.allMatches(text)) {
      st.fillRange(m.start, m.end, 0);
    }
    return st;
  }

  @override
  set value(TextEditingValue neu) {
    final old = super.value;
    if (neu.text != old.text) {
      final a = old.text, b = neu.text;
      // что осталось в конце и в начале; курсор не даёт спутать, какая из одинаковых букв новая
      final cur = neu.selection.isValid ? neu.selection.end : b.length;
      final maxSuf = math.min(math.min(a.length, b.length), b.length - cur);
      var suf = 0;
      while (suf < maxSuf && a[a.length - 1 - suf] == b[b.length - 1 - suf]) {
        suf++;
      }
      var pre = 0;
      while (pre < math.min(a.length, b.length) - suf && a[pre] == b[pre]) {
        pre++;
      }
      // новые буквы — как включено кнопкой, как заменённые или как буква перед курсором
      final bits = _pending ?? (a.length - suf > pre ? _st[pre] : (pre > 0 ? _st[pre - 1] : 0));
      _st = _clean(b, [..._st.sublist(0, pre), ...List.filled(b.length - suf - pre, bits), ..._st.sublist(a.length - suf)]);
      _pending = null;
    } else if (neu.selection != old.selection) {
      _pending = null;
    }
    super.value = neu;
  }

  /// Горит ли кнопка: по выделению (везде) или по месту курсора
  bool isOn(int bit) {
    final s = selection;
    if (!s.isValid || s.isCollapsed) {
      final c = s.isValid ? s.start : text.length;
      return (_pending ?? (c > 0 ? _st[c - 1] : 0)) & bit != 0;
    }
    for (var i = s.start; i < s.end; i++) {
      if (text[i] != '\n' && _st[i] & bit == 0) return false;
    }
    return true;
  }

  /// Выделение оформляется целиком (если уже всё оформлено — снимается); без выделения — для следующих букв
  void toggle(int bit) {
    final s = selection;
    if (!s.isValid || s.isCollapsed) {
      final c = s.isValid ? s.start : text.length;
      _pending = (_pending ?? (c > 0 ? _st[c - 1] : 0)) ^ bit;
    } else {
      final on = !isOn(bit);
      for (var i = s.start; i < s.end; i++) {
        _st[i] = on ? _st[i] | bit : _st[i] & ~bit;
      }
      _st = _clean(text, _st);
    }
    notifyListeners();
  }

  /// Список: строки выделения получают «• » или номера; если уже все такие — метки снимаются
  void toggleList(bool bullet) {
    final t = text;
    final sel = selection.isValid ? selection : TextSelection.collapsed(offset: t.length);
    final start = sel.start <= 0 ? 0 : t.lastIndexOf('\n', sel.start - 1) + 1;
    var end = t.indexOf('\n', sel.end);
    if (end < 0) end = t.length;
    final lines = t.substring(start, end).split('\n');
    final kind = bullet ? RegExp(r'^• ') : RegExp(r'^\d{1,3}\. ');
    final all = lines.every(kind.hasMatch);
    final out = StringBuffer();
    final st = <int>[];
    var at = start;
    for (final (i, line) in lines.indexed) {
      if (i > 0) {
        out.write('\n');
        st.add(0);
      }
      final old = _listPrefix.firstMatch(line)?.end ?? 0;
      final mark = all ? '' : (bullet ? '• ' : '${i + 1}. ');
      out.write('$mark${line.substring(old)}');
      st.addAll(List.filled(mark.length, 0));
      st.addAll(_st.sublist(at + old, at + line.length));
      at += line.length + 1;
    }
    final text2 = t.replaceRange(start, end, '$out');
    _st = [..._st.sublist(0, start), ...st, ..._st.sublist(end)];
    _pending = null;
    super.value = TextEditingValue(text: text2, selection: TextSelection.collapsed(offset: start + out.length));
  }

  /// Текст с метками. Метки ставятся там, где оформление меняется, и закрываются в конце каждой строки —
  /// тот же порядок, что у iPhone (RichMarkup.serialize)
  String get marked {
    final out = StringBuffer();
    var cur = 0;
    void to(int st) {
      final ci = cur & kItalic != 0, si = st & kItalic != 0;
      if (ci && !si) out.write('*');
      if ((cur ^ st) & kBold != 0) out.write('**');
      if ((cur ^ st) & kUnderline != 0) out.write('__');
      if ((cur ^ st) & kMark != 0) out.write('==');
      if (!ci && si) out.write('*');
      cur = st;
    }

    final t = text;
    for (var i = 0; i < t.length; i++) {
      final st = t[i] == '\n' ? 0 : _st[i];
      if (st != cur) to(st);
      out.write(t[i]);
    }
    to(0);
    return '$out';
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final t = text;
    final comp = withComposing && value.isComposingRangeValid ? value.composing : TextRange.empty;
    final spans = <TextSpan>[];
    var from = 0;
    bool composing(int i) => comp.isValid && i >= comp.start && i < comp.end;
    for (var i = 1; i <= t.length; i++) {
      if (i < t.length && _st[i] == _st[from] && composing(i) == composing(from)) continue;
      var s = fmtStyle(_st[from]);
      if (composing(from)) s = (s ?? const TextStyle()).copyWith(decoration: TextDecoration.underline);
      spans.add(TextSpan(text: t.substring(from, i), style: s));
      from = i;
    }
    return TextSpan(style: style, children: spans);
  }
}
