import SwiftUI
import AuthenticationServices

/// Аккаунт Колоса: вход (логин с паролем, Apple, Google и другие), регистрация, восстановление пароля, синхронизация,
/// выход и удаление. Открывается из «Ещё» (самый верх)
struct AccountView: View {
    private enum Mode {
        case signIn, signUp, forgot, code, recovery
    }

    @ObservedObject private var account = AccountSync.shared
    @Environment(\.colorScheme) private var scheme
    @State private var mode = Mode.signIn
    @State private var methods = AccountSync.Methods()
    @State private var login = ""
    @State private var password = ""
    @State private var email = ""
    @State private var code = ""
    @State private var working = false
    @State private var accountError: String?
    @State private var confirmDelete = false
    /// Код восстановления, который надо показать (один раз)
    @State private var shownRecovery: String?
    @State private var changing = false
    @State private var copied = false
    /// Способы входа вошедшего (привязанные сервисы)
    @State private var signIns: AccountSync.SignIns?
    @State private var linking: String?
    @State private var unlinkAsk: String?
    @State private var linkedNote: String?

    private func errorText(_ e: String) -> String {
        switch e {
        case "not-configured": return String(localized: "Этот способ входа пока не подключён.")
        case "offline": return String(localized: "Нет связи с интернетом — данные сойдутся, когда она появится.")
        case "auth": return String(localized: "Вход больше не действует — войдите снова.")
        case "quota": return String(localized: "В аккаунте закончилось место.")
        case "provider": return String(localized: "Не удалось войти. Попробуйте ещё раз.")
        case "login": return String(localized: "Логин: от 3 до 64 знаков — буквы, цифры и . _ - @ +")
        case "password": return String(localized: "Пароль должен быть не короче 8 знаков.")
        case "email": return String(localized: "Проверьте адрес почты.")
        case "taken": return String(localized: "Такой логин уже занят.")
        case "email-taken": return String(localized: "Эта почта уже привязана к другому аккаунту.")
        case "wrong": return String(localized: "Неверный логин или пароль.")
        case "recovery": return String(localized: "Код восстановления не подходит.")
        case "code": return String(localized: "Код из письма не подходит или устарел.")
        case "too-often": return String(localized: "Слишком много попыток. Подождите немного.")
        case "link-taken": return String(localized: "Этот аккаунт сервиса уже связан с другим аккаунтом Колоса. Войдите через него, удалите тот аккаунт и привяжите снова.")
        case "last": return String(localized: "Это единственный способ входа — сначала привяжите другой.")
        default: return String(localized: "Не удалось: \(e)")
        }
    }

    private func go(_ m: Mode) {
        accountError = nil
        password = ""
        code = ""
        mode = m
    }

    private func show(_ e: String?) {
        accountError = e == nil || e == "canceled" ? nil : errorText(e!)
    }

    private func run(_ action: @escaping () async -> AccountSync.Entry) {
        accountError = nil
        working = true
        Task {
            let r = await action()
            working = false
            show(r.error)
            if let c = r.recovery {
                copied = false
                shownRecovery = c
            }
            if r.error == nil {
                password = ""
                changing = false
            }
        }
    }

    private func submit() {
        switch mode {
        case .signIn: run { await account.signIn(login: login, password: password) }
        case .signUp: run { await account.register(login: login, password: password, email: email) }
        case .recovery: run { await account.recover(login: login, recovery: code, password: password) }
        case .code: run { await account.reset(login: login, code: code, password: password) }
        case .forgot:
            working = true
            Task {
                let e = await account.forgot(login: login)
                working = false
                if let e { show(e) } else { go(.code) }
            }
        }
    }

    private var actionTitle: LocalizedStringKey {
        switch mode {
        case .signIn: return "Войти"
        case .signUp: return "Зарегистрироваться"
        case .forgot: return "Прислать код на почту"
        case .code, .recovery: return "Сохранить пароль"
        }
    }

    private var errorRow: some View {
        Group {
            if let e = accountError {
                Text(e).font(.footnote).foregroundStyle(.red)
            }
        }
    }

    /// Код восстановления: показывается один раз
    private func recoverySection(_ value: String) -> some View {
        Section {
            Text(value)
                .font(.system(.title3, design: .monospaced).weight(.bold))
                .frame(maxWidth: .infinity)
                .textSelection(.enabled)
            Button {
                UIPasteboard.general.string = value
                copied = true
            } label: {
                Label(copied ? "Скопировано" : "Копировать", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            Button {
                shownRecovery = nil
                Task { await account.sync() }
            } label: {
                Label("Я сохранил код", systemImage: "checkmark.circle")
            }
        } header: {
            Text("Код восстановления")
        } footer: {
            Text("Запишите этот код и храните отдельно. Он понадобится, если вы забудете пароль. Показывается только один раз.")
        }
    }

    @ViewBuilder private var signInSections: some View {
        Section {
            if account.state.error == "auth" && mode == .signIn {
                Text(errorText("auth")).font(.footnote).foregroundStyle(.red)
            }
            if !(mode == .forgot && !methods.mail) {
                TextField(mode == .signUp ? "Логин" : "Логин или почта", text: $login)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            if mode == .code {
                TextField("Код из письма", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
            }
            if mode == .recovery {
                TextField("Код восстановления", text: $code)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
            }
            if mode != .forgot {
                SecureField(mode == .code || mode == .recovery ? "Новый пароль" : "Пароль", text: $password)
                    .textContentType(mode == .signIn ? .password : .newPassword)
            }
            if mode == .signUp {
                TextField("Почта для сброса пароля (необязательно)", text: $email)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            errorRow
            if !(mode == .forgot && !methods.mail) {
                Button(actionTitle) { submit() }
                    .disabled(working || account.busy)
            }
        } header: {
            Text("Аккаунт")
        } footer: {
            switch mode {
            case .code: Text("Если такой аккаунт есть и у него указана почта, мы отправили на неё код из 6 цифр.")
            case .forgot where !methods.mail: Text("Введите код восстановления, который вы получили при регистрации.")
            default: Text("Войдите, и закладки, заметки, выделения, проповеди, планы, история и настройки сохранятся в аккаунте и появятся на других ваших устройствах.")
            }
        }

        Section {
            if mode == .signIn {
                Button("Регистрация") { go(.signUp) }
                Button("Забыли пароль?") { go(methods.mail ? .forgot : .recovery) }
            }
            if mode == .forgot {
                Button("У меня есть код восстановления") { go(.recovery) }
            }
            if mode != .signIn {
                Button("Назад ко входу") { go(.signIn) }
            }
        }

        if mode == .signIn || mode == .signUp {
            providerSection
        }
    }

    private var providers: [String] {
        #if APPSTORE
        // в приложении из App Store у Apple своя системная кнопка
        return methods.providers.filter { $0 != "apple" }
        #else
        return methods.providers
        #endif
    }

    private static let names = ["google": "Google", "apple": "Apple", "telegram": "Telegram", "yandex": "Яндекс", "vk": "VK"]

    @ViewBuilder private var providerSection: some View {
        #if APPSTORE
        Section {
            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = [.fullName, .email]
            } onCompletion: { result in
                guard case .success(let auth) = result, let cred = auth.credential as? ASAuthorizationAppleIDCredential,
                      let token = cred.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else { return }
                let code = cred.authorizationCode.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                let name = [cred.fullName?.givenName, cred.fullName?.familyName].compactMap { $0 }.joined(separator: " ")
                Task { show(await account.signInApple(identityToken: token, code: code, name: name)) }
            }
            .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
            .frame(height: 44)
            .listRowInsets(EdgeInsets())
        }
        #endif
        if !providers.isEmpty {
            Section("или войдите через") {
                ForEach(providers, id: \.self) { p in
                    Button {
                        accountError = nil
                        Task { show(await account.signIn(provider: p)) }
                    } label: {
                        Label(Self.names[p] ?? p, systemImage: "person.crop.circle.badge.checkmark")
                    }
                    .disabled(account.busy)
                }
            }
        }
    }

    /// Вошли: кто, когда сошлись данные, пароль, выход, удаление
    private var signedSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(account.state.login ?? account.state.email ?? account.state.name ?? "").font(.body.weight(.semibold))
                if account.busy {
                    Text("Синхронизация…").font(.footnote).foregroundStyle(.secondary)
                } else if let e = account.state.error {
                    Text(errorText(e)).font(.footnote).foregroundStyle(.red)
                } else if let t = account.state.lastSync {
                    Text("Синхронизировано: \(day(t))").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Button {
                Task { await account.sync() }
            } label: {
                Label("Синхронизировать", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(account.busy)
            if account.state.login != nil {
                if changing {
                    SecureField("Новый пароль", text: $password)
                        .textContentType(.newPassword)
                    Button("Сохранить пароль") { run { await account.changePassword(password) } }
                        .disabled(working)
                } else {
                    Button {
                        password = ""
                        accountError = nil
                        changing = true
                    } label: {
                        Label("Сменить пароль", systemImage: "key")
                    }
                }
            }
            Button {
                Task {
                    await account.signOut()
                    go(.signIn)
                }
            } label: {
                Label("Выйти", systemImage: "rectangle.portrait.and.arrow.right")
            }
            .disabled(account.busy)
            Button(role: .destructive) { confirmDelete = true } label: {
                Label("Удалить аккаунт и данные на сервере", systemImage: "trash")
            }
            .confirmationDialog("Удалить аккаунт и все данные на сервере?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    Task {
                        let e = await account.deleteAccount()
                        accountError = e.map { errorText($0) }
                    }
                }
                Button("Отмена", role: .cancel) {}
            }
            errorRow
        } header: {
            Text("Аккаунт")
        } footer: {
            Text("Изменения сходятся при открытии приложения и когда вы из него выходите. При удалении аккаунта данные на этом телефоне останутся.")
        }
    }

    // MARK: - Способы входа

    /// Круглый значок сервиса: Telegram и Яндекс — свои круги, остальные — значок на светлом круге
    @ViewBuilder private func logo(_ p: String) -> some View {
        switch p {
        case "telegram": Image("LogoTelegram").resizable().frame(width: 30, height: 30)
        case "yandex": Image("LogoYandex").resizable().frame(width: 30, height: 30)
        default:
            ZStack {
                Circle().fill(Color.secondary.opacity(0.14))
                if p == "google" {
                    Image("LogoGoogle").resizable().frame(width: 16, height: 16)
                } else {
                    Image(systemName: p == "password" ? "key.fill" : p == "apple" ? "applelogo" : "person.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 30, height: 30)
        }
    }

    private func methodRow(_ p: String, _ title: String, _ sub: String?) -> some View {
        HStack(spacing: 12) {
            logo(p)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.semibold))
                if let sub { Text(sub).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .padding(.vertical, 2)
    }

    private func linkedSince(_ ms: Double?) -> String? {
        guard let ms else { return nil }
        let d = Date(timeIntervalSince1970: ms / 1000)
        if Calendar.current.isDateInToday(d) { return String(localized: "Привязан сегодня") }
        let f = DateFormatter()
        f.locale = Locale.current
        f.setLocalizedDateFormatFromTemplate("d MMMM")
        return String(localized: "Привязан \(f.string(from: d))")
    }

    private func reloadSignIns() async { signIns = await account.signIns() }

    /// Привязанные сервисы, «Привязать …», «Отвязать» (последний способ входа не отвязывается)
    @ViewBuilder private var signInsSection: some View {
        if let m = signIns, m.error != "path" {
            let total = m.methods.count + (m.login == nil ? 0 : 1)
            let free = m.available.filter { p in p != "apple" && !m.methods.contains { $0.provider == p } }
            Section {
                if let e = m.error {
                    Text(errorText(e)).font(.footnote).foregroundStyle(.secondary)
                } else {
                    if let login = m.login { methodRow("password", String(localized: "Логин и пароль"), login) }
                    ForEach(m.methods) { x in
                        HStack {
                            methodRow(x.provider, Self.names[x.provider] ?? x.provider, x.email ?? linkedSince(x.created))
                            Spacer()
                            if total > 1 {
                                Button(unlinkAsk == x.provider ? String(localized: "Точно отвязать?") : String(localized: "Отвязать")) {
                                    if unlinkAsk == x.provider {
                                        unlinkAsk = nil
                                        Task {
                                            show(await account.unlink(provider: x.provider))
                                            await reloadSignIns()
                                        }
                                    } else {
                                        unlinkAsk = x.provider
                                    }
                                }
                                .font(.subheadline)
                                .foregroundStyle(unlinkAsk == x.provider ? Color.red : Color.secondary)
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                    ForEach(free, id: \.self) { p in
                        Button {
                            accountError = nil
                            linkedNote = nil
                            linking = p
                            Task {
                                let e = await account.link(provider: p)
                                linking = nil
                                if e == nil { linkedNote = String(localized: "\(Self.names[p] ?? p) привязан — теперь можно входить и через него.") } else { show(e) }
                                await reloadSignIns()
                            }
                        } label: {
                            HStack(spacing: 12) {
                                logo(p)
                                Text(linking == p ? String(localized: "Переход…") : String(localized: "Привязать \(Self.names[p] ?? p)"))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Image(systemName: "plus").foregroundStyle(.secondary)
                            }
                        }
                        .disabled(linking != nil)
                    }
                }
            } header: {
                Text("Способы входа")
            } footer: {
                if let linkedNote { Text(linkedNote) }
            }
        }
    }

    private func day(_ ms: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale.current
        f.dateFormat = "d MMMM, HH:mm"
        return f.string(from: Date(timeIntervalSince1970: ms / 1000))
    }

    var body: some View {
        Form {
            if let value = shownRecovery {
                recoverySection(value)
            } else if account.signedIn {
                signedSection
                signInsSection
            } else {
                signInSections
            }
        }
        .navigationTitle("Аккаунт")
        .navigationBarTitleDisplayMode(.inline)
        .task { methods = await account.methods() }
        .task(id: account.state.token) { if account.signedIn { await reloadSignIns() } else { signIns = nil } }
    }
}

/// Строка «Аккаунт» в самом верху «Ещё»: кто вошёл и когда сошлись данные (или приглашение войти)
struct AccountRow: View {
    @ObservedObject private var account = AccountSync.shared

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: account.signedIn ? "person.crop.circle.fill" : "person.crop.circle.badge.plus")
                .font(.system(size: 34))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.signedIn ? (account.state.login ?? account.state.email ?? account.state.name ?? String(localized: "Аккаунт")) : String(localized: "Войти в аккаунт"))
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                Text(account.signedIn
                     ? (account.busy ? String(localized: "Синхронизация…") : String(localized: "Закладки, заметки и настройки — на всех устройствах"))
                     : String(localized: "Сохраняйте закладки, заметки и настройки в аккаунте"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }
}
