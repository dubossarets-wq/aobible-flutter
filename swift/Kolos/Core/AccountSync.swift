import Foundation
import AuthenticationServices
import CryptoKit
import UIKit

/// Аккаунт Колоса: вход (логин с паролем, Apple, Google, Telegram, Яндекс, VK) и синхронизация «Моих данных» (закладки, заметки, любимые, выделения, подборки,
/// проповеди, планы, настройки) с сервером aobible.app/sync — одно и то же на iPhone, Android и в веб-версии.
///
/// Как сходится (так же, как во Flutter-версии): у каждого ключа «Моих данных» запоминаем отпечаток значения на момент
/// последней синхронизации. Изменилось с тех пор — поменяли на этом телефоне, уходит на сервер. Пришло новое с сервера,
/// а здесь не трогали — берём серверное. Поменяли и там, и здесь — объединяем: записи списков (закладки, проповеди,
/// планы) и словарей (заметки, выделения, настройки) складываются, совпадающие — с этого телефона.
/// Модули, место чтения и язык не переносятся.
@MainActor
final class AccountSync: ObservableObject {
    static let shared = AccountSync()
    static let base = "https://aobible.app/sync"

    private static let stateKey = "syncState"
    /// Не переносятся между устройствами: место чтения, язык, запрос поиска
    private static let localOnly: Set<String> = ["panes", "lang", "searchQuery", "syncState"]

    struct State: Codable {
        var token: String?
        var email: String?
        var name: String?
        /// Логин, если вошли по паролю (тогда можно сменить пароль)
        var login: String?
        var rev = 0
        var prints: [String: String] = [:]
        var lastSync: Double?
        var error: String?
    }

    @Published private(set) var state: State
    @Published private(set) var busy = false

    private weak var marks: MarksStore?
    private weak var plans: PlansStore?
    private weak var sermons: SermonStore?
    private var running: Task<Bool, Never>?
    private var lastAuto = Date.distantPast

    var signedIn: Bool { state.token != nil }

    init() {
        if let d = UserDefaults.standard.data(forKey: Self.stateKey), let s = try? JSONDecoder().decode(State.self, from: d) {
            state = s
        } else {
            state = State()
        }
    }

    private func save(_ s: State) {
        state = s
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: Self.stateKey) }
    }

    /// Запуск приложения: хранилища, в которые приходят данные, и первая синхронизация
    func attach(marks: MarksStore, plans: PlansStore, sermons: SermonStore) {
        self.marks = marks
        self.plans = plans
        self.sermons = sermons
    }

    /// Вернулись в приложение — свести данные (не чаще раза в минуту); ушли — отправить сделанное
    func onPhase(active: Bool) {
        guard signedIn else { return }
        if active {
            guard Date().timeIntervalSince(lastAuto) > 60 else { return }
            lastAuto = Date()
        }
        Task { await sync() }
    }

    // MARK: - Отпечаток и объединение

    /// FNV-1a: одинаков на всех запусках
    static func fp(_ s: String) -> String {
        var h: UInt32 = 0x811c9dc5
        for c in s.utf16 {
            h ^= UInt32(c)
            h = h &* 0x01000193
        }
        return "\(s.utf16.count):\(String(h, radix: 16))"
    }

    /// Одна и та же запись списка на разных устройствах: по id / key, по месту (книга, глава, стих), иначе целиком
    static func identity(_ x: Any) -> String {
        if let m = x as? [String: Any] {
            for k in ["id", "key", "uid"] {
                if let v = m[k], !(v is NSNull) { return "\(k):\(v)" }
            }
            if let b = m["book"] {
                return "ref:\(b).\(m["chapter"] ?? "").\(m["verse"] ?? "").\(m["from"] ?? "").\(m["to"] ?? "")"
            }
            if let r = m["ref"] as? [String: Any] {
                return "ref:\(r["book"] ?? "").\(r["chapter"] ?? "").\(r["verse"] ?? "")"
            }
        }
        if let d = try? JSONSerialization.data(withJSONObject: x, options: [.sortedKeys, .fragmentsAllowed]), let s = String(data: d, encoding: .utf8) {
            return s
        }
        return "\(x)"
    }

    static func merge(_ l: Any, _ r: Any) -> Any {
        if let lm = l as? [String: Any], let rm = r as? [String: Any] {
            var out = rm
            for (k, v) in lm { out[k] = out[k].map { merge(v, $0) } ?? v }
            return out
        }
        if let la = l as? [Any], let ra = r as? [Any] {
            var seen = Set<String>()
            var out: [Any] = []
            for x in la + ra where seen.insert(identity(x)).inserted { out.append(x) }
            return out
        }
        return l
    }

    /// Значение, изменённое и здесь, и на другом устройстве: записи складываются, совпадающие — с этого телефона
    static func mergeValues(_ local: String, _ remote: String) -> String {
        guard let l = try? JSONSerialization.jsonObject(with: Data(local.utf8), options: [.fragmentsAllowed]),
              let r = try? JSONSerialization.jsonObject(with: Data(remote.utf8), options: [.fragmentsAllowed]) else { return local }
        let m = merge(l, r)
        guard let d = try? JSONSerialization.data(withJSONObject: m, options: [.fragmentsAllowed]), let s = String(data: d, encoding: .utf8) else { return local }
        return s
    }

    // MARK: - Сервер

    enum SyncError: Error {
        case auth
        case server(String)
    }

    private func call(_ method: String, _ path: String, token: String?, body: Any? = nil) async throws -> [String: Any] {
        guard let url = URL(string: Self.base + path) else { throw SyncError.server("url") }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 60
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let j = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
        if code == 401 && token != nil { throw SyncError.auth }
        guard code == 200 else { throw SyncError.server((j["error"] as? String) ?? "\(code)") }
        return j
    }

    private static func errorCode(_ e: Error) -> String {
        if case SyncError.server(let s) = e { return s }
        if e is URLError { return "offline" }
        return "\(e.localizedDescription)"
    }

    // MARK: - Синхронизация

    /// Свести данные телефона и аккаунта. true — данные на телефоне поменялись (хранилища уже обновлены)
    @discardableResult
    func sync() async -> Bool {
        guard signedIn else { return false }
        if let r = running { return await r.value }
        let t = Task { await self.run() }
        running = t
        let v = await t.value
        running = nil
        return v
    }

    private func syncable(_ k: String) -> Bool { !Self.localOnly.contains(k) }

    private func collect() -> [String: String]? {
        guard let marks, let plans, let sermons else { return nil }
        return UserData.collect(marks: marks, plans: plans, sermons: sermons).filter { syncable($0.key) }
    }

    private func applyAll(_ local: [String: String]) {
        guard let marks, let plans, let sermons else { return }
        // полный набор: свои ключи, не переносимые между устройствами (панели, язык), остаются как были
        var full = UserData.collect(marks: marks, plans: plans, sermons: sermons)
        for k in full.keys where syncable(k) && local[k] == nil { full.removeValue(forKey: k) }
        for (k, v) in local { full[k] = v }
        UserData.apply(full, marks: marks, plans: plans, sermons: sermons)
    }

    private func run() async -> Bool {
        guard var local = collect() else { return false }
        busy = true
        var st = state
        let startToken = st.token
        var changed = false
        /// ключи, взятые с сервера как есть (после записи в хранилища их отпечаток — как их выгружает этот телефон)
        var taken = Set<String>()
        /// ключи, которые изменила синхронизация, и снимок на начало: правки пользователя, сделанные, пока шла сеть,
        /// не должны затираться устаревшим снимком
        var touched = Set<String>()
        var snap = local

        /// Запись с сервера (nil — удалена там)
        func applyRemote(_ key: String, _ remote: String?) {
            guard syncable(key) else { return }
            let mine = local[key]
            let last = st.prints[key]
            let localChanged = mine == nil ? last != nil : Self.fp(mine!) != last
            if !localChanged {
                // здесь не трогали — берём с сервера
                if let remote {
                    st.prints[key] = Self.fp(remote)
                    if mine != remote {
                        local[key] = remote
                        touched.insert(key)
                        taken.insert(key)
                        changed = true
                    }
                } else {
                    st.prints.removeValue(forKey: key)
                    if mine != nil {
                        local.removeValue(forKey: key)
                        touched.insert(key)
                        changed = true
                    }
                }
                return
            }
            guard let remote else {
                // там удалили, здесь изменили — изменённое важнее: уйдёт на сервер снова
                st.prints.removeValue(forKey: key)
                return
            }
            guard let mine else {
                // здесь удалили, там изменили — ничего не теряем: берём изменённое
                st.prints[key] = Self.fp(remote)
                local[key] = remote
                touched.insert(key)
                taken.insert(key)
                changed = true
                return
            }
            let merged = Self.mergeValues(mine, remote)
            // отпечаток — серверного значения: объединённое от него отличается и уйдёт на сервер
            st.prints[key] = Self.fp(remote)
            if merged != mine {
                local[key] = merged
                touched.insert(key)
                changed = true
            }
        }

        /// Записать пришедшее в хранилища; у взятых как есть отпечаток — как их теперь выгружает телефон
        func store() {
            guard changed else { return }
            // пишем то, что изменила синхронизация, поверх ТЕКУЩИХ данных, а не поверх снимка начала: закладка, поставленная
            // за время ожидания сети, остаётся; ключ, изменённый и там и здесь, объединяется
            var out = collect() ?? local
            for k in touched {
                guard let v = local[k] else { out.removeValue(forKey: k); continue }
                if let c = out[k], let s0 = snap[k], c != s0 { out[k] = Self.mergeValues(c, v) } else { out[k] = v }
            }
            applyAll(out)
            if let now = collect() {
                for k in taken { if let v = now[k] { st.prints[k] = Self.fp(v) } }
                local = now
            }
            snap = local
            touched.removeAll()
            taken.removeAll()
        }

        do {
            // 1. Забрать новое с сервера
            var since = st.rev
            while true {
                let r = try await call("GET", "/pull?since=\(since)", token: st.token)
                for it in (r["items"] as? [[String: Any]]) ?? [] {
                    guard let k = it["key"] as? String else { continue }
                    applyRemote(k, (it["deleted"] as? Bool) == true ? nil : it["value"] as? String)
                }
                let next = (r["rev"] as? NSNumber)?.intValue ?? since
                let more = (r["more"] as? Bool) == true && next != since // rev не растёт — не крутимся вечно
                since = next
                if !more { break }
            }
            st.rev = since
            store()

            // 2. Отправить изменённое здесь (что сервер не принял, потому что у него новее, — объединить и снова)
            for _ in 0..<3 {
                let now = Date().timeIntervalSince1970 * 1000
                var items: [[String: Any]] = []
                for (k, v) in local where st.prints[k] != Self.fp(v) { items.append(["key": k, "value": v, "updated": now]) }
                for k in st.prints.keys where local[k] == nil && syncable(k) { items.append(["key": k, "deleted": true, "updated": now]) }
                if items.isEmpty { break }
                var again = false
                var i = 0
                while i < items.count {
                    let part = Array(items[i..<min(i + 200, items.count)])
                    i += 200
                    let r = try await call("POST", "/push", token: st.token, body: ["items": part])
                    let applied = Set(((r["applied"] as? [Any]) ?? []).compactMap { $0 as? String })
                    for it in part {
                        guard let k = it["key"] as? String, applied.contains(k) else { continue }
                        if (it["deleted"] as? Bool) == true {
                            st.prints.removeValue(forKey: k)
                        } else if let v = it["value"] as? String {
                            st.prints[k] = Self.fp(v)
                        }
                    }
                    for it in (r["newer"] as? [[String: Any]]) ?? [] {
                        guard let k = it["key"] as? String else { continue }
                        applyRemote(k, (it["deleted"] as? Bool) == true ? nil : it["value"] as? String)
                        again = true
                    }
                }
                store()
                if !again { break }
            }
            st.lastSync = Date().timeIntervalSince1970 * 1000
            st.error = nil
        } catch SyncError.auth {
            // вход больше не действует (вышли на другом устройстве, аккаунт удалён) — данные телефона остаются
            st.token = nil
            st.error = "auth"
        } catch {
            st.error = Self.errorCode(error)
        }
        // пока шла синхронизация, вышли из аккаунта — старое состояние (с токеном) поверх не пишем: иначе вход «воскреснет»
        if startToken != nil, state.token == nil {
            busy = false
            return changed
        }
        save(st)
        busy = false
        return changed
    }

    // MARK: - Вход и выход

    /// Какие способы входа настроены на сервере
    struct Methods {
        var providers: [String] = []
        var mail = false
    }

    /// Ответ на вход: код ошибки или код восстановления, который надо показать
    struct Entry {
        var error: String?
        var recovery: String?
    }

    func methods() async -> Methods {
        guard let j = try? await call("GET", "/providers", token: nil) else { return Methods() }
        let list = (j["providers"] as? [String]) ?? []
        return Methods(providers: list.filter { $0 != "password" }, mail: (j["mail"] as? Bool) ?? false)
    }

    private func accept(_ r: [String: Any], login: String?) {
        // первое объединение с аккаунтом: прежде — копия данных телефона (её можно вернуть в «Моих данных»)
        if let marks, let plans, let sermons {
            UserData.snapshot("перед первой синхронизацией с аккаунтом", marks: marks, plans: plans, sermons: sermons)
        }
        let user = r["user"] as? [String: Any]
        save(State(token: r["token"] as? String, email: user?["email"] as? String, name: user?["name"] as? String, login: login))
    }

    private func enter(_ path: String, _ body: [String: String], login: String) async -> Entry {
        var b = body
        b["device"] = "iPhone"
        do {
            let r = try await call("POST", path, token: nil, body: b)
            accept(r, login: login.trimmingCharacters(in: .whitespaces))
            let code = r["recovery"] as? String
            // есть код восстановления — сначала его показать, данные сойдутся после
            if code == nil { await sync() }
            return Entry(recovery: code)
        } catch {
            return Entry(error: Self.errorCode(error))
        }
    }

    func register(login: String, password: String, email: String) async -> Entry {
        await enter("/register", ["login": login, "password": password, "email": email], login: login)
    }

    func signIn(login: String, password: String) async -> Entry {
        await enter("/password", ["login": login, "password": password], login: login)
    }

    func recover(login: String, recovery: String, password: String) async -> Entry {
        await enter("/recover", ["login": login, "recovery": recovery, "password": password], login: login)
    }

    func reset(login: String, code: String, password: String) async -> Entry {
        await enter("/reset", ["login": login, "code": code, "password": password], login: login)
    }

    /// Письмо с кодом на почту аккаунта. nil — отправлено (если такой аккаунт есть)
    func forgot(login: String) async -> String? {
        do {
            let lang = Locale.current.language.languageCode?.identifier ?? "ru"
            _ = try await call("POST", "/forgot", token: nil, body: ["login": login, "lang": lang])
            return nil
        } catch {
            return Self.errorCode(error)
        }
    }

    /// Новый пароль на телефоне, где уже вошли
    func changePassword(_ password: String) async -> Entry {
        guard let t = state.token else { return Entry(error: "auth") }
        do {
            let r = try await call("POST", "/newpassword", token: t, body: ["password": password, "device": "iPhone"])
            var st = state
            st.token = r["token"] as? String
            save(st)
            return Entry(recovery: r["recovery"] as? String)
        } catch {
            return Entry(error: Self.errorCode(error))
        }
    }

    /// Вход через Google, Telegram и другие: страница сервиса в системном окне
    func signIn(provider: String) async -> String? {
        do {
            let (code, verifier) = try await WebAuth().code(provider: provider)
            let r = try await call("POST", "/auth/exchange", token: nil, body: ["code": code, "verifier": verifier, "device": "iPhone"])
            accept(r, login: nil)
            await sync()
            return state.error
        } catch WebAuth.Failure.canceled {
            return "canceled"
        } catch WebAuth.Failure.provider {
            return "provider"
        } catch {
            return Self.errorCode(error)
        }
    }

    /// Системная кнопка «Вход с Apple» (приложение из App Store)
    func signInApple(identityToken: String, code: String, name: String) async -> String? {
        do {
            let r = try await call("POST", "/apple", token: nil, body: ["identityToken": identityToken, "code": code, "name": name, "device": "iPhone"])
            accept(r, login: nil)
            await sync()
            return state.error
        } catch {
            return Self.errorCode(error)
        }
    }

    // MARK: - Способы входа: привязать к аккаунту ещё один сервис, отвязать

    struct SignInMethod: Identifiable {
        var provider: String
        var email: String?
        var created: Double?
        var id: String { provider }
    }

    /// Привязанные сервисы, логин с паролем и какие сервисы можно привязать; error — не удалось узнать
    struct SignIns {
        var methods: [SignInMethod] = []
        var login: String?
        var available: [String] = []
        var error: String?
    }

    func signIns() async -> SignIns {
        guard let t = state.token else { return SignIns(error: "auth") }
        do {
            let j = try await call("GET", "/methods", token: t)
            let list = (j["methods"] as? [[String: Any]]) ?? []
            return SignIns(
                methods: list.map { SignInMethod(provider: ($0["provider"] as? String) ?? "", email: $0["email"] as? String, created: ($0["created"] as? NSNumber)?.doubleValue) },
                login: j["login"] as? String,
                available: (j["available"] as? [String]) ?? []
            )
        } catch {
            return SignIns(error: Self.errorCode(error))
        }
    }

    /// Привязать сервис к аккаунту, где уже вошли. nil — привязан; "link-taken" — у этого аккаунта сервиса свой аккаунт Колоса
    func link(provider: String) async -> String? {
        do {
            let r = try await call("POST", "/link", token: state.token, body: ["provider": provider, "ret": "kolos://auth"])
            guard let s = r["url"] as? String, let url = URL(string: s) else { return "provider" }
            let back = try await WebAuth().open(url)
            let items = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if items.contains(where: { $0.name == "linked" }) { return nil }
            let e = items.first(where: { $0.name == "linkerror" })?.value
            return e == "taken" ? "link-taken" : (e ?? "provider")
        } catch WebAuth.Failure.canceled {
            return "canceled"
        } catch WebAuth.Failure.provider {
            return "provider"
        } catch {
            return Self.errorCode(error)
        }
    }

    /// Отвязать сервис. Последний способ входа сервер не отвязывает ("last")
    func unlink(provider: String) async -> String? {
        do {
            _ = try await call("DELETE", "/methods/\(provider)", token: state.token)
            return nil
        } catch {
            return Self.errorCode(error)
        }
    }

    /// Выйти на этом телефоне: данные остаются и здесь, и в аккаунте
    func signOut() async {
        if let t = state.token { _ = try? await call("POST", "/logout", token: t) }
        UserDefaults.standard.removeObject(forKey: Self.stateKey)
        state = State()
    }

    /// Удалить аккаунт и все его данные на сервере (на телефоне данные остаются). nil — удалено
    func deleteAccount() async -> String? {
        guard let t = state.token else { return nil }
        do {
            _ = try await call("DELETE", "/account", token: t)
        } catch SyncError.auth {
            // уже удалён
        } catch {
            return Self.errorCode(error)
        }
        UserDefaults.standard.removeObject(forKey: Self.stateKey)
        state = State()
        return nil
    }
}

/// Вход через сервис: сервер Колоса ведёт на страницу сервиса и возвращает в приложение разовый код (kolos://auth)
@MainActor
final class WebAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    enum Failure: Error {
        case canceled
        case provider
    }

    private var session: ASWebAuthenticationSession?

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
        }
    }

    private static func b64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    func code(provider: String) async throws -> (String, String) {
        var bytes = [UInt8](repeating: 0, count: 48)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = Self.b64url(Data(bytes))
        var c = URLComponents(string: "\(AccountSync.base)/auth/\(provider)/start")
        c?.queryItems = [
            URLQueryItem(name: "ret", value: "kolos://auth"),
            URLQueryItem(name: "cc", value: Self.b64url(Data(SHA256.hash(data: Data(verifier.utf8))))),
        ]
        guard let start = c?.url else { throw Failure.provider }
        let callback = try await open(start)
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let code = items.first(where: { $0.name == "auth" })?.value { return (code, verifier) }
        throw items.first(where: { $0.name == "autherror" })?.value == "canceled" ? Failure.canceled : Failure.provider
    }

    /// Страница сервиса в системном окне → адрес возврата kolos://auth?…
    func open(_ start: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            let s = ASWebAuthenticationSession(url: start, callbackURLScheme: "kolos") { url, error in
                if let url {
                    cont.resume(returning: url)
                } else if let e = error as? ASWebAuthenticationSessionError, e.code == .canceledLogin {
                    cont.resume(throwing: Failure.canceled)
                } else {
                    cont.resume(throwing: Failure.provider)
                }
            }
            s.presentationContextProvider = self
            session = s
            if !s.start() { cont.resume(throwing: Failure.provider) } // окна-якоря нет — иначе вход завис бы навсегда
        }
    }
}
