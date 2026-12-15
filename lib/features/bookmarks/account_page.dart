// Аккаунт Колоса: вход (логин с паролем, Google, Apple и другие), регистрация, восстановление пароля,
// синхронизация, выход и удаление. Открывается из самого верха «Ещё».
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/i18n.dart';
import '../../core/settings.dart' show Palette;
import '../../ui/ios_style.dart';
import '../../ui/kit.dart';
import '../hub.dart';
import 'account_sync.dart';
import 'ui.dart';

void openAccount(BuildContext context) {
  showAobSheet<void>(context, builder: (_) => const AccountPage());
}

/// Вторая строка пункта «Аккаунт» в «Ещё»: кто вошёл (или приглашение войти)
String accountMenuSub() {
  final st = accountState.value;
  return st.signedIn ? (st.login ?? st.email ?? st.name ?? '') : t('Закладки, заметки и настройки — на всех устройствах');
}

enum _Mode { signIn, signUp, forgot, code, recovery }

const _names = {'google': 'Google', 'apple': 'Apple', 'telegram': 'Telegram', 'yandex': 'Яндекс', 'vk': 'VK'};

class AccountPage extends ConsumerStatefulWidget {
  const AccountPage({super.key});
  @override
  ConsumerState<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends ConsumerState<AccountPage> {
  var _mode = _Mode.signIn;
  var _methods = (providers: <String>[], mail: false);
  final _login = TextEditingController();
  final _password = TextEditingController();
  final _email = TextEditingController();
  final _code = TextEditingController();
  String? _accError, _recovery;
  bool _working = false, _changing = false, _copied = false;

  @override
  void initState() {
    super.initState();
    authMethods().then((m) {
      if (mounted) setState(() => _methods = m);
    });
  }

  @override
  void dispose() {
    for (final c in [_login, _password, _email, _code]) {
      c.dispose();
    }
    super.dispose();
  }

  String _errorText(String e) => switch (e) {
        'not-configured' => t('Этот способ входа пока не подключён.'),
        'offline' => t('Нет связи с интернетом — данные сойдутся, когда она появится.'),
        'auth' => t('Вход больше не действует — войдите снова.'),
        'quota' => t('В аккаунте закончилось место.'),
        'provider' => t('Не удалось войти. Попробуйте ещё раз.'),
        'login' => t('Логин: от 3 до 64 знаков — буквы, цифры и . _ - @ +'),
        'password' => t('Пароль должен быть не короче 8 знаков.'),
        'email' => t('Проверьте адрес почты.'),
        'taken' => t('Такой логин уже занят.'),
        'email-taken' => t('Эта почта уже привязана к другому аккаунту.'),
        'wrong' => t('Неверный логин или пароль.'),
        'recovery' => t('Код восстановления не подходит.'),
        'code' => t('Код из письма не подходит или устарел.'),
        'too-often' => t('Слишком много попыток. Подождите немного.'),
        _ => t('Не удалось: {error}', {'error': e}),
      };

  void _go(_Mode m) => setState(() {
        _mode = m;
        _accError = null;
        _password.clear();
        _code.clear();
      });

  void _show(String? e) => setState(() => _accError = e == null || e == 'canceled' ? null : _errorText(e));

  Future<void> _run(Future<Entry> Function() action) async {
    setState(() {
      _working = true;
      _accError = null;
    });
    final r = await action();
    if (!mounted) return;
    setState(() {
      _working = false;
      _accError = r.error == null ? null : _errorText(r.error!);
      if (r.recovery != null) {
        _recovery = r.recovery;
        _copied = false;
      }
      if (r.error == null) {
        _password.clear();
        _changing = false;
      }
    });
  }

  Future<void> _submit() async {
    if (_working) return;
    final login = _login.text, password = _password.text;
    switch (_mode) {
      case _Mode.signIn:
        await _run(() => signInPassword(login, password));
      case _Mode.signUp:
        await _run(() => register(login, password, _email.text));
      case _Mode.recovery:
        await _run(() => recoverPassword(login, _code.text, password));
      case _Mode.code:
        await _run(() => resetPassword(login, _code.text, password));
      case _Mode.forgot:
        setState(() => _working = true);
        final e = await forgotPassword(login, Localizations.localeOf(context).languageCode);
        if (!mounted) return;
        setState(() => _working = false);
        e == null ? _go(_Mode.code) : _show(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = paletteOf(ref);
    return ScaffoldMessenger(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: AobSheet(
          title: t('Аккаунт'),
          child: ValueListenableBuilder<SyncState>(
            valueListenable: accountState,
            builder: (context, st, _) => ValueListenableBuilder<bool>(
              valueListenable: syncBusy,
              builder: (context, busy, _) => _recovery != null
                  ? _recoveryView(pal)
                  : st.signedIn
                      ? _signed(pal, st, busy)
                      : _signIn(pal, st, busy),
            ),
          ),
        ),
      ),
    );
  }

  TextStyle _note(Palette pal) => TextStyle(fontSize: 14.7, height: 1.5, color: pal.muted);
  static const _errorStyle = TextStyle(fontSize: 14.7, height: 1.4, color: Color(0xffb4412f));

  Widget _field(Palette pal, TextEditingController c, String label, {bool secret = false, TextInputType? type, Iterable<String>? hints}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          controller: c,
          obscureText: secret,
          keyboardType: type,
          autofillHints: hints,
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: (_) => _changing ? _run(() => changePassword(_password.text)) : _submit(),
          style: TextStyle(fontSize: 16, color: pal.text),
          decoration: InputDecoration(
            hintText: label,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
      );

  Widget _recoveryView(Palette pal) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(t('Код восстановления'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: pal.text)),
        const SizedBox(height: 6),
        Text(t('Запишите этот код и храните отдельно. Он понадобится, если вы забудете пароль. Показывается только один раз.'), style: _note(pal)),
        const SizedBox(height: 14),
        SelectableText(_recovery!, textAlign: TextAlign.center, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, letterSpacing: 1, fontFamily: 'monospace', color: pal.text)),
        const SizedBox(height: 14),
        AobButton(
          wide: true,
          icon: LucideIcons.copy,
          label: _copied ? t('Скопировано') : t('Копировать'),
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: _recovery!));
            if (mounted) setState(() => _copied = true);
          },
        ),
        const SizedBox(height: 8),
        AobButton(
          kind: BtnKind.primary,
          wide: true,
          label: t('Я сохранил код'),
          onTap: () {
            setState(() => _recovery = null);
            finishSignIn();
          },
        ),
      ]);

  Widget _link(Palette pal, String label, _Mode to) => TextButton(onPressed: () => _go(to), child: Text(label, style: TextStyle(fontSize: 14.7, color: pal.accent)));

  Widget _signIn(Palette pal, SyncState st, bool busy) {
    final noMail = _mode == _Mode.forgot && !_methods.mail;
    final action = switch (_mode) {
      _Mode.signIn => t('Войти'),
      _Mode.signUp => t('Зарегистрироваться'),
      _Mode.forgot => t('Прислать код на почту'),
      _ => t('Сохранить пароль'),
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
          switch (_mode) {
            _Mode.code => t('Если такой аккаунт есть и у него указана почта, мы отправили на неё код из 6 цифр.'),
            _Mode.forgot when !_methods.mail => t('Введите код восстановления, который вы получили при регистрации.'),
            _ => t('Войдите, и закладки, заметки, выделения, проповеди, планы, история и настройки сохранятся в аккаунте и появятся на других ваших устройствах.'),
          },
          style: _note(pal)),
      if (st.error == 'auth' && _mode == _Mode.signIn) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_errorText('auth'), style: _errorStyle)),
      const SizedBox(height: 12),
      if (!noMail) _field(pal, _login, _mode == _Mode.signUp ? t('Логин') : t('Логин или почта'), hints: const [AutofillHints.username]),
      if (_mode == _Mode.code) _field(pal, _code, t('Код из письма'), type: TextInputType.number, hints: const [AutofillHints.oneTimeCode]),
      if (_mode == _Mode.recovery) _field(pal, _code, t('Код восстановления')),
      if (_mode != _Mode.forgot)
        _field(pal, _password, _mode == _Mode.code || _mode == _Mode.recovery ? t('Новый пароль') : t('Пароль'),
            secret: true, hints: [_mode == _Mode.signIn ? AutofillHints.password : AutofillHints.newPassword]),
      if (_mode == _Mode.signUp) _field(pal, _email, t('Почта для сброса пароля (необязательно)'), type: TextInputType.emailAddress, hints: const [AutofillHints.email]),
      if (_accError != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_accError!, style: _errorStyle)),
      if (!noMail) AobButton(kind: BtnKind.primary, wide: true, label: action, onTap: _working || busy ? null : _submit),
      Wrap(alignment: WrapAlignment.spaceBetween, children: [
        if (_mode == _Mode.signIn) _link(pal, t('Регистрация'), _Mode.signUp),
        if (_mode == _Mode.signIn) _link(pal, t('Забыли пароль?'), _methods.mail ? _Mode.forgot : _Mode.recovery),
        if (_mode == _Mode.forgot) _link(pal, t('У меня есть код восстановления'), _Mode.recovery),
        if (_mode != _Mode.signIn) _link(pal, t('Назад ко входу'), _Mode.signIn),
      ]),
      if ((_mode == _Mode.signIn || _mode == _Mode.signUp) && _methods.providers.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(t('или войдите через'), textAlign: TextAlign.center, style: _note(pal)),
        const SizedBox(height: 8),
        for (final p in _methods.providers)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AobButton(
              wide: true,
              icon: LucideIcons.logIn,
              label: _names[p] ?? p,
              onTap: busy
                  ? null
                  : () async {
                      setState(() => _accError = null);
                      final e = await signInProvider(p);
                      if (mounted) _show(e);
                    },
            ),
          ),
      ],
    ]);
  }

  Widget _signed(Palette pal, SyncState st, bool busy) {
    final when = st.lastSync == null ? null : DateTime.fromMillisecondsSinceEpoch(st.lastSync!);
    final status = busy
        ? t('Синхронизация…')
        : st.error != null
            ? _errorText(st.error!)
            : when == null
                ? ''
                : t('Синхронизировано: {time}', {'time': '${fmtDate(st.lastSync!, year: false)} ${two(when.hour)}:${two(when.minute)}'});
    Widget btns(List<Widget> children) => LayoutBuilder(
          builder: (_, c) {
            final pair = !iosStyleOf(ref) && c.maxWidth >= 2 * 180 + 8;
            return Wrap(spacing: 8, runSpacing: 8, children: [for (final w in children) SizedBox(width: pair ? (c.maxWidth - 8) / 2 : c.maxWidth, child: w)]);
          },
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(st.login ?? st.email ?? st.name ?? '', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: pal.text)),
      const SizedBox(height: 4),
      if (status.isNotEmpty) Text(status, style: _note(pal)),
      const SizedBox(height: 10),
      btns([
        AobButton(wide: true, icon: LucideIcons.refreshCw, label: t('Синхронизировать'), onTap: busy
            ? null
            : () async {
                if (await syncNow()) Hub.restartApp?.call();
              }),
        AobButton(wide: true, icon: LucideIcons.logOut, label: t('Выйти'), onTap: busy
            ? null
            : () {
                signOut();
                _go(_Mode.signIn);
              }),
      ]),
      const SizedBox(height: 8),
      if (st.login != null && !_changing)
        AobButton(
          wide: true,
          icon: LucideIcons.keyRound,
          label: t('Сменить пароль'),
          onTap: () => setState(() {
            _password.clear();
            _accError = null;
            _changing = true;
          }),
        ),
      if (_changing) ...[
        _field(pal, _password, t('Новый пароль'), secret: true, hints: const [AutofillHints.newPassword]),
        AobButton(kind: BtnKind.primary, wide: true, label: t('Сохранить пароль'), onTap: _working ? null : () => _run(() => changePassword(_password.text))),
      ],
      const SizedBox(height: 8),
      ConfirmButton(
        small: true,
        icon: LucideIcons.trash2,
        label: t('Удалить аккаунт и данные на сервере'),
        confirmLabel: t('Удалить'),
        onConfirm: () async {
          final e = await deleteAccount();
          if (mounted) setState(() => _accError = e == null ? null : _errorText(e));
        },
      ),
      Padding(padding: const EdgeInsets.only(top: 6), child: Text(t('На этом телефоне данные останутся.'), style: TextStyle(fontSize: 13.1, height: 1.4, color: pal.muted))),
      if (_accError != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_accError!, style: _errorStyle)),
    ]);
  }
}
