// Аккаунт Колоса: вход (логин с паролем, Google, Apple и другие), регистрация, восстановление пароля,
// синхронизация, выход и удаление. Открывается из самого верха «Ещё».
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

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
  AccountMethods? _signIns; // способы входа вошедшего (привязанные сервисы)
  String? _linking, _unlinkAsk; // идёт привязка этого сервиса; «Отвязать» нажато один раз

  @override
  void initState() {
    super.initState();
    authMethods().then((m) {
      if (mounted) setState(() => _methods = m);
    });
    accountState.addListener(_onAccount);
    _onAccount();
  }

  // вошли (или вышли) — заново узнать способы входа
  String? _forToken;
  void _onAccount() {
    final token = accountState.value.token;
    if (token == _forToken) return;
    _forToken = token;
    _signIns = null;
    if (token != null) _loadSignIns();
  }

  Future<void> _loadSignIns() async {
    final m = await accountMethods();
    if (mounted) setState(() => _signIns = m);
  }

  Future<void> _linkService(String p) async {
    setState(() {
      _linking = p;
      _accError = null;
    });
    final e = await linkProvider(p);
    if (!mounted) return;
    setState(() => _linking = null);
    if (e == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t('{name} привязан — теперь можно входить и через него.', {'name': _names[p] ?? p}))));
    } else {
      _show(e);
    }
    await _loadSignIns();
  }

  Future<void> _unlink(String p) async {
    setState(() {
      _unlinkAsk = null;
      _accError = null;
    });
    final e = await unlinkProvider(p);
    if (!mounted) return;
    if (e != null) _show(e);
    await _loadSignIns();
  }

  @override
  void dispose() {
    accountState.removeListener(_onAccount);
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
        'link-taken' => t('Этот аккаунт сервиса уже связан с другим аккаунтом Колоса. Войдите через него, удалите тот аккаунт и привяжите снова.'),
        'last' => t('Это единственный способ входа — сначала привяжите другой.'),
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

  // ---- способы входа: привязанные сервисы, «Привязать …», «Отвязать» ----

  static const _logos = {
    'google': '<svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><path fill="#4285F4" d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92c-.26 1.37-1.04 2.53-2.21 3.31v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.09z"/><path fill="#34A853" d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z"/><path fill="#FBBC05" d="M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z"/><path fill="#EA4335" d="M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z"/></svg>',
    'telegram': '<svg viewBox="0 0 240 240" xmlns="http://www.w3.org/2000/svg"><circle cx="120" cy="120" r="120" fill="#2AABEE"/><path fill="#fff" d="M54.3 118.8c35-15.2 58.3-25.3 70-30.2 33.3-13.9 40.3-16.3 44.8-16.4 1 0 3.2.2 4.7 1.4 1.2 1 1.5 2.3 1.7 3.3s.4 3.1.2 4.7c-1.8 19-9.6 65.1-13.6 86.3-1.7 9-5 12-8.2 12.3-7 .6-12.3-4.6-19-9-10.6-6.9-16.5-11.2-26.8-18-11.9-7.8-4.2-12.1 2.6-19.1 1.8-1.8 32.5-29.8 33.1-32.3.1-.3.1-1.5-.6-2.1-.7-.6-1.7-.4-2.5-.2-1.1.2-17.9 11.4-50.6 33.5-4.8 3.3-9.1 4.9-13 4.8-4.3-.1-12.5-2.4-18.7-4.4-7.5-2.4-13.5-3.7-13-7.9.3-2.2 3.3-4.4 8.9-6.7z"/></svg>',
    // Wikimedia Commons, File:Yandex_icon.svg
    'yandex': '<svg viewBox="2.04 2 20 20" xmlns="http://www.w3.org/2000/svg"><path fill="#FC3F1D" d="M2.04 12c0-5.523 4.476-10 10-10 5.522 0 10 4.477 10 10s-4.478 10-10 10c-5.524 0-10-4.477-10-10z"/><path fill="#fff" d="M13.32 7.666h-.924c-1.694 0-2.585.858-2.585 2.123 0 1.43.616 2.1 1.881 2.959l1.045.704-3.003 4.487H7.49l2.695-4.014c-1.55-1.111-2.42-2.19-2.42-4.015 0-2.288 1.595-3.85 4.62-3.85h3.003v11.868H13.32V7.666z"/></svg>',
  };

  // круглый значок сервиса: Telegram и Яндекс — свои круги, остальные — значок на светлом круге
  Widget _logo(Palette pal, String p) {
    const size = 32.0;
    final svg = _logos[p];
    if (p == 'telegram' || p == 'yandex') return SvgPicture.string(svg!, width: size, height: size);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(shape: BoxShape.circle, color: pal.line.withValues(alpha: .55)),
      child: svg != null
          ? SvgPicture.string(svg, width: 17, height: 17)
          : Icon(p == 'password' ? LucideIcons.keyRound : p == 'apple' ? LucideIcons.apple : LucideIcons.logIn, size: 16, color: pal.muted),
    );
  }

  Widget _signInRow(Palette pal, String p, String title, String? sub, {Widget? trailing, VoidCallback? onTap, bool add = false}) => InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(children: [
              _logo(pal, p),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(title, style: TextStyle(fontSize: 15.5, fontWeight: add ? FontWeight.w500 : FontWeight.w600, color: add ? pal.muted : pal.text)),
                  if (sub != null) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: pal.muted)),
                ]),
              ),
              ?trailing,
            ]),
          ),
        ),
      );

  Widget _signInsView(Palette pal) {
    final m = _signIns;
    if (m == null || m.error == 'path') return const SizedBox.shrink(); // ещё не узнали или сервер без привязки
    final total = m.methods.length + (m.login != null ? 1 : 0);
    final free = [for (final p in m.available) if (p != 'apple' && !m.methods.any((x) => x.provider == p)) p];
    String? since(int? ms) => ms == null
        ? null
        : DateUtils.isSameDay(DateTime.fromMillisecondsSinceEpoch(ms), DateTime.now())
            ? t('Привязан сегодня')
            : t('Привязан {date}', {'date': fmtDate(ms, year: false)});
    final rows = <Widget>[
      if (m.login != null) _signInRow(pal, 'password', t('Логин и пароль'), m.login),
      for (final x in m.methods)
        _signInRow(
          pal,
          x.provider,
          _names[x.provider] ?? x.provider,
          x.email ?? since(x.created),
          trailing: total > 1
              ? TextButton(
                  onPressed: () => _unlinkAsk == x.provider ? _unlink(x.provider) : setState(() => _unlinkAsk = x.provider),
                  child: Text(_unlinkAsk == x.provider ? t('Точно отвязать?') : t('Отвязать'),
                      style: TextStyle(fontSize: 14, color: _unlinkAsk == x.provider ? _errorStyle.color : pal.muted)),
                )
              : null,
        ),
      for (final p in free)
        _signInRow(
          pal,
          p,
          _linking == p ? t('Переход…') : t('Привязать {name}', {'name': _names[p] ?? p}),
          null,
          add: true,
          trailing: Icon(LucideIcons.plus, size: 18, color: pal.muted),
          onTap: _linking != null ? null : () => _linkService(p),
        ),
    ];
    if (m.error != null) {
      return Padding(padding: const EdgeInsets.only(top: 12), child: Text(_errorText(m.error!), style: _note(pal)));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Text(t('Способы входа').toUpperCase(), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, letterSpacing: .7, color: pal.muted)),
      ),
      Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(border: Border.all(color: pal.line), borderRadius: BorderRadius.circular(14)),
        child: Material(
          type: MaterialType.transparency,
          child: Column(children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) Divider(height: 1, thickness: 1, color: pal.line),
              rows[i],
            ],
          ]),
        ),
      ),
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
      _signInsView(pal),
      const SizedBox(height: 14),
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
