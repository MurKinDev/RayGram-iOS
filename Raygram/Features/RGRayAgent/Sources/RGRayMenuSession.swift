import Foundation
import UIKit
import AccountContext
import Display
import PromptUI
import SwiftSignalKit
import TelegramCore
import RGCore
import RGSettingsMenu
import RayContracts
import RayProviders
import RayStorage

/// The root and its child screens share a snapshot while they are on the navigation stack.
/// The registry holds neither the account context nor the screen after it goes away.
@MainActor
final class RGRayMenuSession {
    private typealias Editor = RGRayMenuEditor
    private static let sessions = NSMapTable<AnyObject, RGRayMenuSession>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .weakMemory)

    static func session(for menu: RGMenuContext) -> RGRayMenuSession {
        RGRayRuntime.shared.activate(context: menu.context)
        let key = menu.context as AnyObject
        if let existing = sessions.object(forKey: key) {
            return existing
        }
        let session = RGRayMenuSession(menu)
        sessions.setObject(session, forKey: key)
        session.load()
        return session
    }

    private let runtime = RGRayRuntime.shared
    private let account: RGAccountID
    private let basePath: String
    private var revision = 0
    private let changes = ValuePromise<Int>(0)
    private var profile: RayProfile?
    private var profiles: [RayProfile] = []
    private var maskedKey: String?
    private var saving = false
    private var storageError: String?
    private var request: Task<Void, Never>?
    private var requestID = 0
    private var fetchingModels = false
    private var checkStatus: String?
    private var modelsStatus: String?

    private init(_ menu: RGMenuContext) {
        self.account = menu.accountID
        self.basePath = menu.context.account.basePath
    }

    func rows(in group: RGRayMenu.Group) -> Signal<[RGMenuRow], NoError> {
        return self.changes.get()
            |> deliverOnMainQueue
            |> map { [self] _ in
                MainActor.assumeIsolated { self.makeRows(group) }
            }
    }

    private func refresh() {
        self.revision += 1
        self.changes.set(self.revision)
    }

    private func resetRequests() {
        self.request?.cancel()
        self.request = nil
        self.requestID += 1
        self.modelsStatus = nil
        self.checkStatus = nil
    }

    private func select(_ profile: RayProfile) {
        self.resetRequests()
        self.profile = profile
        self.maskedKey = self.runtime.secret(for: profile, accountID: self.account).flatMap { RayAPIURL.maskedSecret($0) }
        if RGRaySettings.activeProfile.value(for: self.account) != profile.id.rawValue {
            RGRaySettings.activeProfile.set(profile.id.rawValue, for: self.account)
            self.runtime.invalidateAccess(accountID: self.account)
        }
        if !self.saving { self.refresh() }
    }

    private func canEdit(_ profile: RayProfile) -> Bool {
        return !self.saving && self.profile == profile && self.runtime.generation(accountID: self.account) >= 0
            && RGRaySettings.activeProfile.value(for: self.account) == profile.id.rawValue
    }

    private func load(deleting old: RayProfile? = nil) {
        guard !self.saving, self.runtime.generation(accountID: self.account) >= 0 else { return }
        self.resetRequests()
        self.saving = true
        self.storageError = nil
        self.refresh()
        Task {
            defer { self.saving = false; self.refresh() }
            do {
                if let old {
                    self.runtime.invalidateAccess(accountID: self.account)
                    try await self.runtime.delete(profile: old, accountID: self.account, basePath: self.basePath)
                }
                guard self.runtime.generation(accountID: self.account) >= 0 else { return }
                let active = try await self.runtime.ensureDefaultProfile(accountID: self.account, basePath: self.basePath)
                let profiles = try await self.runtime.profiles(accountID: self.account, basePath: self.basePath)
                guard self.runtime.generation(accountID: self.account) >= 0 else { return }
                self.profiles = profiles
                self.select(active)
            } catch {
                self.profile = nil
                self.maskedKey = nil
                self.storageError = RGAppStrings.Ray.Error.storage
            }
        }
    }

    private func update(_ original: RayProfile, _ change: (inout RayProfile) -> Void) {
        var edited = original
        change(&edited)
        self.save(edited, replacing: original)
    }

    private func save(_ edited: RayProfile, replacing original: RayProfile) {
        guard self.canEdit(original), edited != original else { return }
        self.resetRequests()
        if original.id == edited.id && (original.baseURL != edited.baseURL || original.model != edited.model) {
            self.runtime.invalidateAccess(accountID: self.account)
        }
        self.saving = true
        self.refresh()
        Task {
            defer { self.saving = false; self.refresh() }
            do {
                if edited.id != original.id {
                    let storage = try await self.runtime.storage(accountID: self.account, basePath: self.basePath)
                    try await storage.revokeMemoryGrants()
                }
                try await self.runtime.save(profile: edited, accountID: self.account, basePath: self.basePath)
                guard self.runtime.generation(accountID: self.account) >= 0 else { return }
                if original.id == edited.id && original.baseURL != edited.baseURL {
                    self.runtime.deleteSecret(for: original, accountID: self.account)
                }
                if let index = self.profiles.firstIndex(where: { $0.id == edited.id }) {
                    self.profiles[index] = edited
                } else {
                    self.profiles.append(edited)
                }
                self.select(edited)
            } catch {
                self.profile = nil
                self.maskedKey = nil
                self.storageError = RGAppStrings.Ray.Error.storage
            }
        }
    }

    private func binding<Value: RGSettingValue>(_ name: String, value: Value, apply: @escaping (Value) -> Void) -> RGMenuBinding<Value>
    {
        return RGMenuBinding(
            key: "ray.profile." + name, read: { _ in value },
            write: { newValue, _ in
                apply(newValue)
            }, isDefaultValue: { _ in true }, resetValue: { _ in })
    }

    private func makeRows(_ group: RGRayMenu.Group) -> [RGMenuRow] {
        func action(
            _ id: String, _ order: Int, _ title: @escaping () -> String, detail: (() -> String)? = nil, icon: RGMenuIcon? = nil,
            label: (() -> String)? = nil, available: Bool = true, destructive: Bool = false, perform: @escaping (RGMenuContext) -> Void
        ) -> RGMenuRow {
            RGMenuRow(
                id: "ray.field." + id, section: group.id, order: order, title: title, subtitle: detail, icon: icon,
                kind: .action(perform), label: { _ in label?() }, isEnabled: { _ in available && !self.saving },
                isDestructive: destructive)
        }
        guard let p = self.profile, self.storageError == nil else {
            switch group {
            case .start, .profiles, .behavior, .transfer, .web:
                return [
                    action(
                        group.rawValue + ".load", 20,
                        { self.storageError == nil ? RGAppStrings.Ray.Settings.loading : RGAppStrings.Ray.Settings.retry },
                        detail: self.storageError.map { error in { error } }
                    ) { _ in self.load() }
                ]
            default:
                return []
            }
        }
        if group == .web {
            return self.webRows()
        }
        switch group {
        case .start:
            let ready = !p.model.isEmpty && self.maskedKey != nil && (try? RayAPIURL.normalizeBaseURL(p.baseURL).get()) != nil
            guard ready else { return [] }
            return [
                action("assistant", 20, { RGAppStrings.Ray.Settings.openChat }, detail: { p.model }, icon: .system("sparkles")) { menu in
                    guard self.canEdit(p) else { return }
                    guard RGRaySettings.isEnabled.value(for: self.account) else {
                        menu.presentToast(RGAppStrings.Ray.Chat.disabled)
                        return
                    }
                    RGRayPanelController.present(context: menu.context, scope: .global)
                },
                action(
                    "open", 25, { RGAppStrings.Ray.Entry.personal },
                    icon: .system("bubble.left.and.bubble.right")
                ) { [self] menu in
                    guard self.canEdit(p) else { return }
                    guard RGRaySettings.isEnabled.value(for: self.account) else {
                        menu.presentToast(RGAppStrings.Ray.Chat.disabled)
                        return
                    }
                    menu.push(
                        RGRayChatController(context: menu.context, profile: p) { [weak self] model in
                            guard let self, let active = self.profile, active.id == p.id, active.baseURL == p.baseURL else { return }
                            self.update(active) { $0.model = model }
                        })
                }
            ]
        case .profiles:
            var rows: [RGMenuRow] = []
            if self.profiles.count > 1 {
                rows.append(
                    action("active", 10, { RGAppStrings.Ray.Settings.active }, detail: { p.name }) { menu in
                        let options = self.profiles.map { item in
                            RGMenuChoiceOption(value: item.id.rawValue, title: { item.name })
                        }
                        let selection = self.binding("active", value: p.id.rawValue) { id in
                            guard self.canEdit(p), let item = self.profiles.first(where: { $0.id.rawValue == id }) else { return }
                            guard item.id != p.id else { return }
                            self.saving = true
                            self.refresh()
                            Task { @MainActor in
                                defer { self.saving = false; self.refresh() }
                                do {
                                    let storage = try await self.runtime.storage(accountID: self.account, basePath: self.basePath)
                                    try await storage.revokeMemoryGrants()
                                    guard self.runtime.generation(accountID: self.account) >= 0 else { return }
                                    self.select(item)
                                } catch {
                                    menu.presentToast(RGAppStrings.Ray.Error.storage)
                                }
                            }
                        }
                        menu.push(
                            rgMakeChoiceListController(
                                context: menu.context, title: RGAppStrings.Ray.Settings.connections, options: options,
                                binding: selection, menuContext: menu))
                    })
            }
            rows.append(
                action("name", 20, { RGAppStrings.Ray.Settings.profileName }, detail: { p.name }) { menu in
                    Editor.edit(
                        in: menu, title: RGAppStrings.Ray.Settings.profileName, hint: RGAppStrings.Ray.Settings.profileNameInfo,
                        value: p.name
                    ) { name in
                        guard !name.isEmpty else { menu.presentToast(RGAppStrings.Ray.Settings.invalidValue); return }
                        self.update(p) { $0.name = name }
                    }
                })
            rows.append(
                action("add", 30, { RGAppStrings.Ray.Settings.addProfile }, icon: .system("plus.circle")) { menu in
                    Editor.edit(
                        in: menu, title: RGAppStrings.Ray.Settings.addProfile, hint: RGAppStrings.Ray.Settings.profileNameInfo,
                        placeholder: RGAppStrings.Ray.Settings.profileName
                    ) { name in
                        guard !name.isEmpty else { menu.presentToast(RGAppStrings.Ray.Settings.invalidValue); return }
                        let new = RayProfile(
                            id: RayProfileID("profile-\(UUID().uuidString.lowercased())"), name: name, baseURL: "", model: "",
                            streaming: true, toolsMode: .auto, temperature: nil, maxOutputTokens: nil,
                            systemPrompt: RayProfile.defaultSystemPrompt, maxIterations: 20)
                        self.save(new, replacing: p)
                    }
                })
            return rows
        case .credentials:
            let mask = self.maskedKey
            let url = try? RayAPIURL.normalizeBaseURL(p.baseURL).get()
            return [
                action(
                    "url", 20, { RGAppStrings.Ray.Settings.baseUrl },
                    detail: { url?.absoluteString ?? RGAppStrings.Ray.Settings.enterUrl }
                ) { menu in
                    self.editURL(p, in: menu)
                },
                action(
                    "key", 30, { RGAppStrings.Ray.Settings.apiKey },
                    detail: {
                        mask.map { RGAppStrings.Ray.Settings.apiKeyStored(masked: $0) } ?? RGAppStrings.Ray.Settings.apiKeyMissing
                    }
                ) { menu in
                    self.editKey(p, in: menu)
                },
            ]
        case .model:
            return [
                action(
                    "model", 10, { RGAppStrings.Ray.Settings.model },
                    detail: { p.model.isEmpty ? RGAppStrings.Ray.Settings.enterModel : p.model }
                ) { menu in
                    Editor.edit(
                        in: menu, title: RGAppStrings.Ray.Settings.model, hint: RGAppStrings.Ray.Settings.modelInfo, value: p.model,
                        keyboard: .asciiCapable
                    ) { id in
                        self.update(p) { $0.model = id }
                    }
                },
                action(
                    "models", 20, { RGAppStrings.Ray.Settings.models },
                    detail: self.request != nil && self.fetchingModels
                        ? { RGAppStrings.Ray.Settings.modelsLoading } : self.modelsStatus.map { text in { text } },
                    icon: .system("list.bullet"), available: self.request == nil
                ) { menu in
                    self.query(p, in: menu, models: true)
                },
            ]
        case .check:
            return [
                action(
                    "check", 10, { RGAppStrings.Ray.Settings.check },
                    detail: self.request != nil && !self.fetchingModels
                        ? { RGAppStrings.Ray.Settings.checkRunning } : self.checkStatus.map { text in { text } },
                    icon: .system("antenna.radiowaves.left.and.right"), available: self.request == nil
                ) { menu in
                    self.query(p, in: menu, models: false)
                }
            ]
        case .delete:
            return [
                action("delete", 10, { RGAppStrings.Ray.Settings.deleteProfile }, destructive: true) { menu in
                    Editor.confirm(
                        in: menu, title: RGAppStrings.Ray.Settings.deleteProfile,
                        message: RGAppStrings.Ray.Settings.deleteNotice(name: p.name), action: RGAppStrings.Ray.Settings.deleteProfile,
                        destructive: true
                    ) {
                        guard self.canEdit(p) else { return }
                        self.load(deleting: p)
                    }
                }
            ]
        case .behavior:
            return self.behaviorRows(p)
        case .limits:
            return [
                action(
                    "temperature", 10, { RGAppStrings.Ray.Settings.temperature },
                    label: { p.temperature.map { String($0) } ?? RGAppStrings.Ray.Settings.defaultValue }
                ) { menu in
                    Editor.edit(
                        in: menu, title: RGAppStrings.Ray.Settings.temperature, hint: RGAppStrings.Ray.Settings.temperatureInfo,
                        value: p.temperature.map { String($0) } ?? "", keyboard: .decimalPad
                    ) { text in
                        let value = Double(text.replacingOccurrences(of: ",", with: "."))
                        guard text.isEmpty || value?.isFinite == true else {
                            menu.presentToast(RGAppStrings.Ray.Settings.invalidValue); return
                        }
                        self.update(p) { $0.temperature = value }
                    }
                },
                action(
                    "tokens", 20, { RGAppStrings.Ray.Settings.maxTokens },
                    label: { p.maxOutputTokens.map { String($0) } ?? RGAppStrings.Ray.Settings.defaultValue }
                ) { menu in
                    Editor.edit(
                        in: menu, title: RGAppStrings.Ray.Settings.maxTokens, hint: RGAppStrings.Ray.Settings.maxTokensInfo,
                        value: p.maxOutputTokens.map { String($0) } ?? "", keyboard: .numberPad
                    ) { text in
                        let value = Int(text)
                        guard text.isEmpty || (value ?? 0) > 0 else {
                            menu.presentToast(RGAppStrings.Ray.Settings.invalidValue); return
                        }
                        self.update(p) { $0.maxOutputTokens = value }
                    }
                },
                action("steps", 30, { RGAppStrings.Ray.Settings.maxIterations }, label: { String(p.maxIterations) }) { menu in
                    Editor.edit(
                        in: menu, title: RGAppStrings.Ray.Settings.maxIterations, hint: RGAppStrings.Ray.Settings.maxIterationsInfo,
                        value: String(p.maxIterations), keyboard: .numberPad
                    ) { text in
                        guard let value = Int(text), (1...100).contains(value) else {
                            menu.presentToast(RGAppStrings.Ray.Settings.invalidValue); return
                        }
                        self.update(p) { $0.maxIterations = value }
                    }
                },
            ]
        case .transfer:
            return [
                action(
                    "consent", 10, { RGAppStrings.Ray.Access.transfer },
                    detail: { self.hasConsent(p) ? RGAppStrings.Ray.Access.consentGranted : RGAppStrings.Ray.Access.consentRequired }
                ) { menu in
                    self.editConsent(p, in: menu)
                }
            ]
        case .web:
            return []
        }
    }

    private func webRows() -> [RGMenuRow] {
        let section = RGRayMenu.Group.web.id
        let account = self.account
        func action(
            _ id: String, _ order: Int, _ title: @escaping () -> String, detail: (() -> String)? = nil,
            perform: @escaping (RGMenuContext) -> Void
        ) -> RGMenuRow {
            return RGMenuRow(
                id: "ray.web." + id, section: section, order: order, title: title, subtitle: detail,
                kind: .action(perform), isEnabled: { _ in true })
        }

        let allowBinding = RGMenuBinding<Bool>(
            key: RGRaySettings.allowWebSearch.key,
            read: { RGRaySettings.allowWebSearch.value(for: $0) },
            write: { value, account in
                guard RGRaySettings.allowWebSearch.value(for: account) != value else { return }
                RGRaySettings.allowWebSearch.set(value, for: account)
                RGRayRuntime.shared.invalidateAccess(accountID: account)
            },
            isDefaultValue: { RGRaySettings.allowWebSearch.isDefault(for: $0) },
            resetValue: { account in
                guard !RGRaySettings.allowWebSearch.isDefault(for: account) else { return }
                RGRaySettings.allowWebSearch.reset(for: account)
                RGRayRuntime.shared.invalidateAccess(accountID: account)
            })

        let backendBinding = RGMenuBinding<String>(
            key: RGRaySettings.webBackend.key,
            read: { RGRaySettings.webBackend.value(for: $0) },
            write: { value, account in
                guard RGRaySettings.webBackend.value(for: account) != value else { return }
                RGRaySettings.webBackend.set(value, for: account)
                RGRayRuntime.shared.invalidateAccess(accountID: account)
            },
            isDefaultValue: { RGRaySettings.webBackend.isDefault(for: $0) },
            resetValue: { account in
                guard !RGRaySettings.webBackend.isDefault(for: account) else { return }
                RGRaySettings.webBackend.reset(for: account)
                RGRayRuntime.shared.invalidateAccess(accountID: account)
            })

        let options: [RGMenuChoiceOption] = [
            RGMenuChoiceOption(value: "", title: { RGAppStrings.Ray.Web.backendAuto }),
            RGMenuChoiceOption(value: "brave", title: { RGAppStrings.Ray.Web.backendBrave }),
            RGMenuChoiceOption(value: "tavily", title: { RGAppStrings.Ray.Web.backendTavily }),
            RGMenuChoiceOption(value: "searxng", title: { RGAppStrings.Ray.Web.backendSearxng }),
            RGMenuChoiceOption(value: "parallel", title: { RGAppStrings.Ray.Web.backendParallel }),
            RGMenuChoiceOption(value: "exa", title: { RGAppStrings.Ray.Web.backendExa }),
            RGMenuChoiceOption(value: "ddg", title: { RGAppStrings.Ray.Web.backendDDG }),
        ]

        let braveMask = RGRayRuntime.shared.webSecret(accountID: account, name: "brave").flatMap { RayAPIURL.maskedSecret($0) }
        let tavilyMask = RGRayRuntime.shared.webSecret(accountID: account, name: "tavily").flatMap { RayAPIURL.maskedSecret($0) }
        let searxng = RGRaySettings.webSearxngURL.value(for: account)
        let blocklist = RGRaySettings.encodeWebBlocklist(RGRaySettings.decodeWebBlocklist(RGRaySettings.webBlocklist.value(for: account)))
        let blocklistCount = RGRaySettings.decodeWebBlocklist(RGRaySettings.webBlocklist.value(for: account)).count

        return [
            RGMenuRow(
                id: "ray.web.allow", section: section, order: 10,
                title: { RGAppStrings.Ray.Web.allow }, subtitle: { RGAppStrings.Ray.Web.allowInfo },
                kind: .toggle(allowBinding), isEnabled: { _ in true }),
            RGMenuRow(
                id: "ray.web.backend", section: section, order: 20,
                title: { RGAppStrings.Ray.Web.backend },
                kind: .choice(backendBinding, options: options), isEnabled: { _ in true }),
            action(
                "brave", 30, { RGAppStrings.Ray.Web.braveKey },
                detail: { braveMask.map { RGAppStrings.Ray.Web.keyStored(masked: $0) } ?? RGAppStrings.Ray.Web.keyMissing }
            ) { menu in
                Editor.edit(
                    in: menu, title: RGAppStrings.Ray.Web.braveKey, hint: RGAppStrings.Ray.Web.keyInfo,
                    placeholder: braveMask, keyboard: .asciiCapable, secure: true,
                    remove: braveMask == nil ? nil : {
                        guard RGRayRuntime.shared.generation(accountID: account) >= 0 else { return }
                        RGRayRuntime.shared.setWebSecret("", accountID: account, name: "brave")
                        RGRayRuntime.shared.invalidateAccess(accountID: account)
                        self.refresh()
                    }
                ) { key in
                    guard RGRayRuntime.shared.generation(accountID: account) >= 0 else { return }
                    guard RGRayRuntime.shared.setWebSecret(key, accountID: account, name: "brave") else {
                        menu.presentToast(RGAppStrings.Ray.Error.keychain)
                        return
                    }
                    RGRayRuntime.shared.invalidateAccess(accountID: account)
                    self.refresh()
                }
            },
            action(
                "tavily", 40, { RGAppStrings.Ray.Web.tavilyKey },
                detail: { tavilyMask.map { RGAppStrings.Ray.Web.keyStored(masked: $0) } ?? RGAppStrings.Ray.Web.keyMissing }
            ) { menu in
                Editor.edit(
                    in: menu, title: RGAppStrings.Ray.Web.tavilyKey, hint: RGAppStrings.Ray.Web.keyInfo,
                    placeholder: tavilyMask, keyboard: .asciiCapable, secure: true,
                    remove: tavilyMask == nil ? nil : {
                        guard RGRayRuntime.shared.generation(accountID: account) >= 0 else { return }
                        RGRayRuntime.shared.setWebSecret("", accountID: account, name: "tavily")
                        RGRayRuntime.shared.invalidateAccess(accountID: account)
                        self.refresh()
                    }
                ) { key in
                    guard RGRayRuntime.shared.generation(accountID: account) >= 0 else { return }
                    guard RGRayRuntime.shared.setWebSecret(key, accountID: account, name: "tavily") else {
                        menu.presentToast(RGAppStrings.Ray.Error.keychain)
                        return
                    }
                    RGRayRuntime.shared.invalidateAccess(accountID: account)
                    self.refresh()
                }
            },
            action(
                "searxng", 50, { RGAppStrings.Ray.Web.searxng },
                detail: { searxng.isEmpty ? RGAppStrings.Ray.Web.searxngNone : searxng }
            ) { menu in
                Editor.edit(
                    in: menu, title: RGAppStrings.Ray.Web.searxng, hint: RGAppStrings.Ray.Web.searxngInfo,
                    value: searxng, placeholder: "https://…", keyboard: .URL
                ) { text in
                    guard RGRayRuntime.shared.generation(accountID: account) >= 0 else { return }
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        guard let url = URL(string: trimmed),
                              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                              let host = url.host, !host.isEmpty else {
                            menu.presentToast(RGAppStrings.Ray.Settings.invalidValue)
                            return
                        }
                    }
                    guard trimmed != searxng else { return }
                    RGRaySettings.webSearxngURL.set(trimmed, for: account)
                    RGRayRuntime.shared.invalidateAccess(accountID: account)
                    self.refresh()
                }
            },
            action(
                "blocklist", 60, { RGAppStrings.Ray.Web.blocklist },
                detail: { blocklistCount == 0 ? RGAppStrings.Ray.Web.blocklistNone : String(blocklistCount) }
            ) { menu in
                Editor.edit(
                    in: menu, title: RGAppStrings.Ray.Web.blocklist, hint: RGAppStrings.Ray.Web.blocklistInfo,
                    value: blocklist
                ) { text in
                    guard RGRayRuntime.shared.generation(accountID: account) >= 0 else { return }
                    let value = RGRaySettings.encodeWebBlocklist(RGRaySettings.decodeWebBlocklist(text))
                    guard value != blocklist else { return }
                    RGRaySettings.webBlocklist.set(value, for: account)
                    RGRayRuntime.shared.invalidateAccess(accountID: account)
                    self.refresh()
                }
            },
        ]
    }

    private func behaviorRows(_ p: RayProfile) -> [RGMenuRow] {
        let section = RGRayMenu.Group.behavior.id
        let stream = self.binding("stream", value: p.streaming) { value in
            self.update(p) { $0.streaming = value }
        }
        let mode = self.binding("tools", value: p.toolsMode.rawValue) { raw in
            guard let value = RayToolsMode(rawValue: raw) else { return }
            self.update(p) { $0.toolsMode = value }
        }
        let options = RayToolsMode.allCases.map { value in
            RGMenuChoiceOption(
                value: value.rawValue,
                title: {
                    switch value {
                    case .auto: return RGAppStrings.Ray.Settings.toolsAuto
                    case .enabled: return RGAppStrings.Ray.Settings.toolsEnabled
                    case .disabled: return RGAppStrings.Ray.Settings.toolsDisabled
                    }
                })
        }
        return [
            RGMenuRow(
                id: "ray.field.streaming", section: section, order: 10, title: { RGAppStrings.Ray.Settings.streaming },
                subtitle: { RGAppStrings.Ray.Settings.streamingInfo }, kind: .toggle(stream), isEnabled: { _ in !self.saving }),
            RGMenuRow(
                id: "ray.field.mode", section: section, order: 20, title: { RGAppStrings.Ray.Settings.toolsMode },
                kind: .choice(mode, options: options), isEnabled: { _ in !self.saving }),
            RGMenuRow(
                id: "ray.field.prompt", section: section, order: 30, title: { RGAppStrings.Ray.Settings.systemPrompt },
                subtitle: {
                    p.systemPrompt == RayProfile.defaultSystemPrompt
                        ? RGAppStrings.Ray.Settings.defaultValue
                        : String(p.systemPrompt.prefix(90)).replacingOccurrences(of: "\n", with: " ")
                },
                kind: .action { menu in
                    menu.present(
                        promptController(
                            context: menu.context, text: RGAppStrings.Ray.Settings.systemPrompt,
                            subtitle: RGAppStrings.Ray.Settings.systemPromptInfo, value: p.systemPrompt,
                            characterLimit: max(16000, p.systemPrompt.count),
                            apply: { text in
                                guard let text else { return }
                                self.update(p) {
                                    $0.systemPrompt =
                                        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        ? RayProfile.defaultSystemPrompt : text
                                }
                            }))
                }, isEnabled: { _ in !self.saving }),
        ]
    }

    private func editURL(_ p: RayProfile, in menu: RGMenuContext) {
        let current = try? RayAPIURL.normalizeBaseURL(p.baseURL).get()
        var hint = RGAppStrings.Ray.Settings.baseUrlInfo
        if let current {
            hint += "\n\n" + RGAppStrings.Ray.Settings.resolvedPath(path: RayAPIURL.displayPath(baseURL: current))
            hint += "\n" + RGAppStrings.Ray.Settings.resolvedModelsPath(path: RayAPIURL.displayModelsPath(baseURL: current))
        }
        Editor.edit(
            in: menu, title: RGAppStrings.Ray.Settings.baseUrl, hint: hint, value: current?.absoluteString ?? "",
            placeholder: "https://…/v1", keyboard: .URL
        ) { text in
            guard let url = try? RayAPIURL.normalizeBaseURL(text).get() else {
                menu.presentToast(RGAppStrings.Ray.Settings.invalidUrl)
                return
            }
            // Existing secrets may be keyed by the original URL including its trailing slash.
            guard url != current else { return }
            self.update(p) { $0.baseURL = url.absoluteString }
        }
    }

    private func editKey(_ p: RayProfile, in menu: RGMenuContext) {
        guard case .success = RayAPIURL.normalizeBaseURL(p.baseURL) else {
            menu.presentToast(RGAppStrings.Ray.Settings.enterUrl); return
        }
        Editor.edit(
            in: menu, title: RGAppStrings.Ray.Settings.apiKey, hint: RGAppStrings.Ray.Settings.apiKeyInfo, placeholder: self.maskedKey,
            keyboard: .asciiCapable, secure: true,
            remove: self.maskedKey == nil
                ? nil
                : {
                    guard self.canEdit(p) else { return }
                    self.runtime.deleteSecret(for: p, accountID: self.account)
                    self.runtime.invalidateAccess(accountID: self.account)
                    self.select(p)
                }
        ) { key in
            guard self.canEdit(p) else { return }
            guard self.runtime.setSecret(key, for: p, accountID: self.account) else {
                menu.presentToast(RGAppStrings.Ray.Error.keychain)
                return
            }
            self.runtime.invalidateAccess(accountID: self.account)
            self.select(p)
        }
    }

    private func hasConsent(_ p: RayProfile) -> Bool {
        RGRaySettings.accessSettings(for: self.account).policy(profileID: p.id, baseURL: p.baseURL).allowContextTransfer
    }

    private func editConsent(_ p: RayProfile, in menu: RGMenuContext) {
        let granted = self.hasConsent(p)
        let address = RGRayAccessSettings.normalizeAddress(p.baseURL)
        guard granted || (!p.model.isEmpty && (try? RayAPIURL.normalizeBaseURL(p.baseURL).get()) != nil) else {
            menu.presentToast(RGAppStrings.Ray.Access.consentInvalidUrl)
            return
        }
        let message =
            granted
            ? RGAppStrings.Ray.Access.transferAddress(address: address) + "\n" + RGAppStrings.Ray.Access.transferModel(model: p.model)
            : RGAppStrings.Ray.Access.consentMessage(model: p.model, address: address)
        Editor.confirm(
            in: menu, title: RGAppStrings.Ray.Access.consentTitle, message: message,
            action: granted ? RGAppStrings.Ray.Access.consentRevoke : RGAppStrings.Ray.Access.consentAllow, destructive: granted
        ) {
            guard self.canEdit(p), self.hasConsent(p) == granted else { return }
            if granted {
                RGRaySettings.revokeTransferConsent(for: self.account)
            } else {
                RGRaySettings.grantTransferConsent(profileID: p.id, baseURL: p.baseURL, for: self.account)
            }
            self.runtime.invalidateAccess(accountID: self.account)
            self.refresh()
        }
    }

    private func query(_ p: RayProfile, in menu: RGMenuContext, models: Bool) {
        guard self.canEdit(p), self.request == nil, let origin = menu.navigationController?.topViewController else { return }
        guard let url = try? RayAPIURL.normalizeBaseURL(p.baseURL).get() else {
            menu.presentToast(RGAppStrings.Ray.Settings.invalidUrl); return
        }
        guard models || !p.model.isEmpty else { menu.presentToast(RGAppStrings.Ray.Settings.modelInfo); return }
        let key = self.runtime.secret(for: p, accountID: self.account) ?? ""
        let transport = self.runtime.transportPolicy()
        let generation = self.runtime.generation(accountID: self.account)
        self.resetRequests()
        let id = self.requestID
        self.fetchingModels = models
        self.request = Task { [weak self, weak origin] in
            defer {
                if let self, self.requestID == id {
                    self.request = nil
                    self.refresh()
                }
            }
            do {
                if models {
                    let result = try await RayModelsService.fetch(baseURL: url, apiKey: key, transport: transport)
                    guard let self, self.requestID == id, self.runtime.isCurrent(accountID: self.account, generation: generation),
                        self.canEdit(p), let origin, origin === menu.navigationController?.topViewController
                    else { return }
                    self.modelsStatus =
                        result.isEmpty
                        ? RGAppStrings.Ray.Settings.modelsEmpty : RGAppStrings.Ray.Settings.modelsCount(count: result.count)
                    guard !result.isEmpty else { return }
                    let options = result.map { model in RGMenuChoiceOption(value: model.id, title: { model.id }) }
                    let selection = self.binding("model", value: p.model) { model in
                        guard self.requestID == id, self.runtime.isCurrent(accountID: self.account, generation: generation) else {
                            return
                        }
                        self.update(p) { $0.model = model }
                    }
                    menu.push(
                        rgMakeChoiceListController(
                            context: menu.context, title: RGAppStrings.Ray.Settings.model, options: options, binding: selection,
                            menuContext: menu))
                } else {
                    let result = try await RayConnectionChecker.check(profile: p, apiKey: key, transport: transport)
                    guard let self, self.requestID == id, self.runtime.isCurrent(accountID: self.account, generation: generation),
                        self.canEdit(p)
                    else { return }
                    self.checkStatus =
                        RGAppStrings.Ray.Settings.checkSuccess(latency: String(result.latencyMilliseconds), model: result.model) + "\n"
                        + RGAppStrings.Ray.Settings.checkReply(reply: String(result.reply.prefix(160)))
                }
            } catch {
                guard let self, self.requestID == id, self.runtime.isCurrent(accountID: self.account, generation: generation),
                    self.canEdit(p)
                else { return }
                if models {
                    self.modelsStatus = RGAppStrings.Ray.Settings.modelsFailed(error: self.errorText(error))
                } else {
                    self.checkStatus = RGAppStrings.Ray.Settings.checkFailed(error: self.errorText(error))
                }
            }
        }
        self.refresh()
    }

    private func errorText(_ error: Error) -> String {
        if let failure = error as? RayProviderFailure {
            switch failure.kind {
            case .unauthorized, .forbidden: return RGAppStrings.Ray.Error.unauthorized
            case .rateLimited: return RGAppStrings.Ray.Error.rateLimited
            case .modelUnavailable: return RGAppStrings.Ray.Error.modelUnavailable
            case .timeout: return RGAppStrings.Ray.Error.timeout
            case .transport: return RGAppStrings.Ray.Error.transport
            case .proxyRequired: return RGAppStrings.Ray.Error.proxy
            case .invalidResponse, .incompleteToolArguments: return RGAppStrings.Ray.Error.invalidResponse
            case .server, .unsupported, .cancelled: return RGAppStrings.Ray.Error.transport
            }
        }
        return RGAppStrings.Ray.Error.invalidResponse
    }
}
