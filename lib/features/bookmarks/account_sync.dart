// Аккаунт Колоса: вход (логин с паролем, Apple, Google, Telegram, Яндекс, VK) и синхронизация «Моих данных» (закладки, заметки, любимые, выделения, подборки,
// проповеди, планы, история чтения, настройки) с сервером aobible.app/sync — одно и то же на всех устройствах человека.
//
// Как сходится: у каждого ключа «Моих данных» запоминаем отпечаток значения на момент последней синхронизации.
// Значение изменилось с тех пор — значит, его поменяли на этом телефоне, и оно уходит на сервер. Пришло с сервера
// новое, а здесь ключ не трогали — берём серверное. Поменяли и там, и здесь — объединяем: записи списков (закладки,
// проповеди, планы) и словарей (заметки, выделения, настройки) складываются, совпадающие — из этого телефона.
// Модули (переводы, словари, аудио), место чтения и язык не переносятся.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:http/http.dart' as http;

import '../../core/settings.dart';
import '../hub.dart';
import 'userdata.dart' show serviceKeys, snapshot;

/// Адрес сервера (в проверках — локальный)
String syncBase = 'https://aobible.app/sync';

const _stateKey = 'syncState';

/// Не переносятся между устройствами: место чтения, язык, запрос поиска, служебное этого телефона
const _localOnly = {'panes', 'lang', 'searchQuery', _stateKey, 'lateStarter', 'newsSeen', 'widgetDay'};

/// История чтения — служебный ключ для файла (большой), но в аккаунте она нужна
const _alsoSync = {'readingHistory'};

bool _syncable(String k) => !_localOnly.contains(k) && (!serviceKeys.contains(k) || _alsoSync.contains(k));

Iterable<String> _localKeys() => prefs.getKeys().where((k) => _syncable(k) && prefs.get(k) is String);

/// Отпечаток значения (FNV-1a): одинаков на всех запусках
String _fp(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return '${s.length}:${h.toRadixString(16)}';
}

// ---- объединение ----

/// Одна и та же запись списка на разных устройствах: по id / key, по месту (книга, глава, стих), иначе целиком
String _identity(Object? x) {
  if (x is Map) {
    for (final k in const ['id', 'key', 'uid']) {
      if (x[k] != null) return '$k:${x[k]}';
    }
    if (x['book'] != null) return 'ref:${x['book']}.${x['chapter']}.${x['verse']}.${x['from'] ?? ''}.${x['to'] ?? ''}';
    final r = x['ref'];
    if (r is Map) return 'ref:${r['book']}.${r['chapter']}.${r['verse']}';
  }
  return jsonEncode(x);
}

Object? _merge(Object? local, Object? remote) {
  if (local is Map && remote is Map) {
    final out = <String, Object?>{for (final e in remote.entries) '${e.key}': e.value};
    for (final e in local.entries) {
      final k = '${e.key}';
      out[k] = out.containsKey(k) ? _merge(e.value, out[k]) : e.value;
    }
    return out;
  }
  if (local is List && remote is List) {
    final seen = <String>{};
    return [
      for (final x in [...local, ...remote])
        if (seen.add(_identity(x))) x,
    ];
  }
  return local;
}

/// Значение ключа, изменённое и здесь, и на другом устройстве: записи складываются, совпадающие — из этого телефона
String mergeValues(String local, String remote) {
  try {
    final m = _merge(jsonDecode(local), jsonDecode(remote));
    return jsonEncode(m);
  } catch (_) {
    return local;
  }
}

// ---- состояние ----

class SyncState {
  SyncState({this.token, this.email, this.name, this.login, this.rev = 0, Map<String, String>? prints, this.lastSync, this.error}) : prints = prints ?? {};
  /// login — если вошли по паролю (тогда можно сменить пароль)
  String? token, email, name, login, error;
  int rev;
  int? lastSync;
  Map<String, String> prints;

  bool get signedIn => token != null;

  factory SyncState.load() {
    try {
      final j = jsonDecode(prefs.getString(_stateKey) ?? '{}') as Map;
      return SyncState(
        token: j['token'] as String?,
        email: j['email'] as String?,
        name: j['name'] as String?,
        login: j['login'] as String?,
        rev: (j['rev'] as num?)?.toInt() ?? 0,
        prints: {for (final e in ((j['prints'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'},
        lastSync: (j['lastSync'] as num?)?.toInt(),
        error: j['error'] as String?,
      );
    } catch (_) {
      return SyncState();
    }
  }

  void save() => prefs.setString(_stateKey, jsonEncode({'token': token, 'email': email, 'name': name, 'login': login, 'rev': rev, 'prints': prints, 'lastSync': lastSync, 'error': error}));
}

/// Для экрана: вошёл ли человек, когда последний раз сошлись данные, идёт ли сейчас синхронизация
final accountState = ValueNotifier<SyncState>(SyncState.load());
final syncBusy = ValueNotifier<bool>(false);

class SyncError implements Exception {
  SyncError(this.message);
  final String message;
  @override
  String toString() => message;
}

Map<String, String> _headers(String? token) => {'content-type': 'application/json', if (token != null) 'authorization': 'Bearer $token'};

Future<Map<String, dynamic>> _call(String method, String path, {String? token, Object? body}) async {
  final uri = Uri.parse('$syncBase$path');
  final http.Response r;
  switch (method) {
    case 'GET':
      r = await http.get(uri, headers: _headers(token)).timeout(const Duration(seconds: 30));
    case 'DELETE':
      r = await http.delete(uri, headers: _headers(token)).timeout(const Duration(seconds: 30));
    default:
      r = await http.post(uri, headers: _headers(token), body: body == null ? null : jsonEncode(body)).timeout(const Duration(seconds: 60));
  }
  Map<String, dynamic> j;
  try {
    j = (jsonDecode(r.body) as Map).cast<String, dynamic>();
  } catch (_) {
    j = {};
  }
  if (r.statusCode == 401 && token != null) throw SyncError('auth');
  if (r.statusCode != 200) throw SyncError('${j['error'] ?? r.statusCode}');
  return j;
}

// ---- синхронизация ----

Future<bool>? _running;

/// Свести данные телефона и аккаунта. true — данные на телефоне поменялись (приложению нужно перечитать их)
Future<bool> syncNow() {
  final st = accountState.value;
  if (!st.signedIn) return Future.value(false);
  return _running ??= _sync(st).whenComplete(() => _running = null);
}

Future<bool> _sync(SyncState st) async {
  syncBusy.value = true;
  var changed = false;
  try {
    // 1. Забрать новое с сервера
    var since = st.rev;
    for (;;) {
      final r = await _call('GET', '/pull?since=$since', token: st.token);
      for (final it in (r['items'] as List? ?? const []).cast<Map>()) {
        if (_applyRemote(st, '${it['key']}', it['deleted'] == true ? null : it['value'] as String?)) changed = true;
      }
      final next = (r['rev'] as num?)?.toInt() ?? since;
      final more = r['more'] == true && next != since; // rev не растёт — не крутимся вечно
      since = next;
      if (!more) break;
    }
    st.rev = since;

    // 2. Отправить изменённое здесь (что сервер не принял, потому что у него новее, — объединить и отправить снова)
    for (var round = 0; round < 3; round++) {
      final items = <Map<String, Object?>>[];
      final now = DateTime.now().millisecondsSinceEpoch;
      final local = {for (final k in _localKeys()) k: prefs.getString(k)!};
      local.forEach((k, v) {
        if (st.prints[k] != _fp(v)) items.add({'key': k, 'value': v, 'updated': now});
      });
      for (final k in st.prints.keys.toList()) {
        if (!local.containsKey(k) && _syncable(k)) items.add({'key': k, 'deleted': true, 'updated': now});
      }
      if (items.isEmpty) break;
      var again = false;
      for (var i = 0; i < items.length; i += 200) {
        final part = items.sublist(i, i + 200 > items.length ? items.length : i + 200);
        final r = await _call('POST', '/push', token: st.token, body: {'items': part});
        final applied = {for (final k in (r['applied'] as List? ?? const [])) '$k'};
        for (final it in part) {
          final k = it['key'] as String;
          if (!applied.contains(k)) continue;
          if (it['deleted'] == true) {
            st.prints.remove(k);
          } else {
            st.prints[k] = _fp(it['value'] as String);
          }
        }
        for (final it in (r['newer'] as List? ?? const []).cast<Map>()) {
          if (_applyRemote(st, '${it['key']}', it['deleted'] == true ? null : it['value'] as String?)) changed = true;
          again = true;
        }
      }
      if (!again) break;
    }
    st.lastSync = DateTime.now().millisecondsSinceEpoch;
    st.error = null;
  } on SyncError catch (e) {
    if (e.message == 'auth') {
      // вход больше не действует (вышли на другом устройстве, аккаунт удалён) — данные телефона остаются
      st
        ..token = null
        ..error = 'auth';
    } else {
      st.error = e.message;
    }
  } catch (e) {
    st.error = e is SocketException || e is TimeoutException ? 'offline' : '$e';
  } finally {
    // пока шла синхронизация, вышли из аккаунта — старое состояние (с токеном) поверх не пишем: вход «воскреснет»
    final signedOutMeanwhile = st.token != null && !accountState.value.signedIn;
    if (!signedOutMeanwhile) {
      st.save();
      accountState.value = SyncState.load();
    }
    syncBusy.value = false;
  }
  return changed;
}

/// Запись с сервера (null — удалена там). true — значение на телефоне поменялось
bool _applyRemote(SyncState st, String key, String? remote) {
  if (!_syncable(key)) return false;
  final local = prefs.getString(key);
  final last = st.prints[key];
  final localChanged = local == null ? last != null : _fp(local) != last;
  if (!localChanged) {
    // здесь не трогали — берём с сервера
    if (remote == null) {
      st.prints.remove(key);
      if (local == null) return false;
      prefs.remove(key);
      return true;
    }
    st.prints[key] = _fp(remote);
    if (local == remote) return false;
    prefs.setString(key, remote);
    return true;
  }
  // поменяли и здесь, и там
  if (remote == null) {
    // там удалили, здесь изменили — изменённое важнее: уйдёт на сервер снова
    st.prints.remove(key);
    return false;
  }
  if (local == null) {
    // здесь удалили, там изменили — ничего не теряем: берём изменённое
    st.prints[key] = _fp(remote);
    prefs.setString(key, remote);
    return true;
  }
  final merged = mergeValues(local, remote);
  // отпечаток — серверного значения: объединённое отличается от него и уйдёт на сервер
  st.prints[key] = _fp(remote);
  if (merged == local) return false;
  prefs.setString(key, merged);
  return true;
}

// ---- вход и выход ----

/// Ответ на вход: код ошибки или код восстановления, который надо показать
typedef Entry = ({String? error, String? recovery});

String get _device => Platform.isAndroid ? 'Android' : Platform.operatingSystem;

String _failed(Object e) => e is SyncError ? e.message : (e is SocketException || e is TimeoutException || e is http.ClientException ? 'offline' : '$e');

/// Какие способы входа настроены на сервере
Future<({List<String> providers, bool mail})> authMethods() async {
  try {
    final r = await _call('GET', '/providers');
    return (providers: [for (final p in (r['providers'] as List? ?? const [])) if (p != 'password') '$p'], mail: r['mail'] == true);
  } catch (_) {
    return (providers: <String>[], mail: false);
  }
}

void _accept(Map<String, dynamic> r, String? login) {
  // первое объединение с аккаунтом: прежде — копия данных телефона (её можно вернуть в «Моих данных»)
  snapshot('перед первой синхронизацией с аккаунтом');
  final u = r['user'] as Map?;
  final st = SyncState(token: r['token'] as String?, email: u?['email'] as String?, name: u?['name'] as String?, login: login);
  st.save();
  accountState.value = st;
}

/// Свести данные после входа; пришло новое — приложение перечитывает всё
Future<void> finishSignIn() async {
  if (await syncNow()) Hub.restartApp?.call();
}

Future<Entry> _enter(String path, Map<String, String> body, String login) async {
  try {
    final r = await _call('POST', path, body: {...body, 'device': _device});
    _accept(r, login.trim());
    final recovery = r['recovery'] as String?;
    // есть код восстановления — сначала его показать
    if (recovery == null) await finishSignIn();
    return (error: null, recovery: recovery);
  } catch (e) {
    return (error: _failed(e), recovery: null);
  }
}

Future<Entry> register(String login, String password, String email) => _enter('/register', {'login': login, 'password': password, 'email': email}, login);
Future<Entry> signInPassword(String login, String password) => _enter('/password', {'login': login, 'password': password}, login);
Future<Entry> recoverPassword(String login, String recovery, String password) => _enter('/recover', {'login': login, 'recovery': recovery, 'password': password}, login);
Future<Entry> resetPassword(String login, String code, String password) => _enter('/reset', {'login': login, 'code': code, 'password': password}, login);

/// Письмо с кодом на почту аккаунта. null — отправлено (если такой аккаунт есть)
Future<String?> forgotPassword(String login, String lang) async {
  try {
    await _call('POST', '/forgot', body: {'login': login, 'lang': lang});
    return null;
  } catch (e) {
    return _failed(e);
  }
}

/// Новый пароль на телефоне, где уже вошли
Future<Entry> changePassword(String password) async {
  final st = accountState.value;
  try {
    final r = await _call('POST', '/newpassword', token: st.token, body: {'password': password, 'device': _device});
    st.token = r['token'] as String?;
    st.save();
    return (error: null, recovery: r['recovery'] as String?);
  } catch (e) {
    return (error: _failed(e), recovery: null);
  }
}

/// Вход через Google, Apple и другие: сервер ведёт на страницу сервиса и возвращает разовый код (kolos://auth)
Future<String?> signInProvider(String name) async {
  final rnd = Random.secure();
  final verifier = base64Url.encode([for (var i = 0; i < 48; i++) rnd.nextInt(256)]).replaceAll('=', '');
  final cc = base64Url.encode(sha256.convert(utf8.encode(verifier)).bytes).replaceAll('=', '');
  try {
    final url = Uri.parse('$syncBase/auth/$name/start').replace(queryParameters: {'ret': 'kolos://auth', 'cc': cc});
    final back = Uri.parse(await FlutterWebAuth2.authenticate(url: url.toString(), callbackUrlScheme: 'kolos'));
    final code = back.queryParameters['auth'];
    if (code == null) return back.queryParameters['autherror'] == 'canceled' ? 'canceled' : 'provider';
    _accept(await _call('POST', '/auth/exchange', body: {'code': code, 'verifier': verifier, 'device': _device}), null);
    await finishSignIn();
    return accountState.value.error;
  } on PlatformException catch (e) {
    return e.code == 'CANCELED' ? 'canceled' : 'provider';
  } catch (e) {
    return _failed(e);
  }
}

// ---- способы входа: привязать к аккаунту ещё один сервис, отвязать ----

/// Привязанный сервис: provider, почта (если сервис её дал), когда привязан (мс)
typedef SignInMethod = ({String provider, String? email, int? created});

/// Способы входа в аккаунт с сервера; error — не удалось узнать ('path' — сервер ещё без привязки)
typedef AccountMethods = ({List<SignInMethod> methods, String? login, List<String> available, String? error});

Future<AccountMethods> accountMethods() async {
  final st = accountState.value;
  if (st.token == null) return (methods: <SignInMethod>[], login: null, available: <String>[], error: 'auth');
  try {
    final r = await _call('GET', '/methods', token: st.token);
    return (
      methods: [
        for (final m in (r['methods'] as List? ?? const []))
          if (m is Map) (provider: '${m['provider']}', email: m['email'] as String?, created: (m['created'] as num?)?.toInt()),
      ],
      login: r['login'] as String?,
      available: [for (final p in (r['available'] as List? ?? const [])) '$p'],
      error: null,
    );
  } catch (e) {
    return (methods: <SignInMethod>[], login: null, available: <String>[], error: _failed(e));
  }
}

/// Привязать сервис к аккаунту, где уже вошли: страница сервиса, затем возврат kolos://auth?linked=…
/// null — привязан; иначе код ошибки ('link-taken' — у этого аккаунта сервиса свой аккаунт Колоса)
Future<String?> linkProvider(String name) async {
  try {
    final r = await _call('POST', '/link', token: accountState.value.token, body: {'provider': name, 'ret': 'kolos://auth'});
    final back = Uri.parse(await FlutterWebAuth2.authenticate(url: '${r['url']}', callbackUrlScheme: 'kolos'));
    if (back.queryParameters['linked'] != null) return null;
    final e = back.queryParameters['linkerror'];
    return e == 'taken' ? 'link-taken' : (e ?? 'provider');
  } on PlatformException catch (e) {
    return e.code == 'CANCELED' ? 'canceled' : 'provider';
  } catch (e) {
    return _failed(e);
  }
}

/// Отвязать сервис. Последний способ входа сервер не отвязывает ('last')
Future<String?> unlinkProvider(String name) async {
  try {
    await _call('DELETE', '/methods/$name', token: accountState.value.token);
    return null;
  } catch (e) {
    return _failed(e);
  }
}

/// Выйти на этом телефоне: данные остаются и здесь, и в аккаунте
Future<void> signOut() async {
  final st = accountState.value;
  if (st.token != null) {
    try {
      await _call('POST', '/logout', token: st.token);
    } catch (_) {}
  }
  prefs.remove(_stateKey);
  accountState.value = SyncState();
}

/// Удалить аккаунт и все данные на сервере (на этом телефоне данные остаются). null — удалено, иначе ошибка
Future<String?> deleteAccount() async {
  final st = accountState.value;
  if (st.token == null) return null;
  try {
    await _call('DELETE', '/account', token: st.token);
  } on SyncError catch (e) {
    if (e.message != 'auth') return e.message;
  } catch (e) {
    return e is SocketException || e is TimeoutException ? 'offline' : '$e';
  }
  await signOut();
  return null;
}

// ---- когда сводить ----

bool _reloadOnResume = false;
int _lastAuto = 0;

class _Lifecycle with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!accountState.value.signedIn) return;
    if (state == AppLifecycleState.paused) {
      // ушли из приложения — отправить сделанное; пришедшее применится при возвращении
      syncNow().then((c) => _reloadOnResume = _reloadOnResume || c);
    } else if (state == AppLifecycleState.resumed) {
      if (_reloadOnResume) {
        _reloadOnResume = false;
        Hub.restartApp?.call();
        return;
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastAuto < 60000) return;
      _lastAuto = now;
      syncNow().then((c) {
        if (c) Hub.restartApp?.call();
      });
    }
  }
}

bool _watching = false;

/// Запуск приложения: свести данные; пришло новое — приложение перечитывает всё. Дальше — при уходе и возвращении
Future<void> syncOnStart() async {
  if (!_watching) {
    _watching = true;
    WidgetsBinding.instance.addObserver(_Lifecycle());
  }
  if (!accountState.value.signedIn) return;
  _lastAuto = DateTime.now().millisecondsSinceEpoch;
  if (await syncNow()) Hub.restartApp?.call();
}

/// Проверка с локальным сервером (wrangler dev --var ALLOW_TEST_LOGIN:1): вход без Google
@visibleForTesting
Future<void> debugSignInTest(String name) async {
  final r = await _call('POST', '/login', body: {'test': name, 'device': 'test'});
  final st = SyncState(token: r['token'] as String?, email: (r['user'] as Map?)?['email'] as String?);
  st.save();
  accountState.value = st;
}
