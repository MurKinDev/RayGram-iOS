// TypeScript declarations for the JavaScript globals provided by RayGram.
// Use with the ES2020 library. There is no DOM or Node.js host.
declare namespace RayGram {
    type JSONValue = null | boolean | number | string | JSONValue[] | { [key: string]: JSONValue };
    type Permission = "network" | "messages" | "send" | "edit" | "delete" | "manage" | "ui" | "menus" | "decorations" | "composer" | "secrets" | "files";
    type PeerID = string;
    type MaybePromise<T> = T | PromiseLike<T>;
    type ParseMode = "markdown" | "plain";

    interface MessageID { peerId: PeerID; namespace: number; id: number }
    interface Peer { id: PeerID; title: string; type: string; username?: string; isVerified?: boolean }
    interface Entity { start: number; end: number; type: string; url?: string; language?: string; userId?: PeerID }
    interface Message extends MessageID {
        text: string;
        timestamp: number;
        authorId?: PeerID | null;
        isOutgoing: boolean;
        hasMedia?: boolean;
        forwardCount?: number;
        viewCount?: number;
        entities?: Entity[];
    }
    interface MessagePayload extends Partial<Message> {
        [key: string]: unknown;
    }
    interface ComposerEvent { text: string; peerId?: PeerID; entities?: Entity[]; threadId?: string }
    interface ComposerResult { text?: string; entities?: Entity[]; parseMode?: ParseMode; cancel?: boolean }
    interface Decoration {
        alpha?: number;
        statusPrefix?: string;
        textOverride?: string;
        footnote?: string;
        footnoteAlpha?: number;
        revealsSpoilers?: boolean;
        hidesViaBot?: boolean;
    }
    interface AppEvent { event: "start" | "active" | "resignActive" | "background" | "stop" }
    interface ScreenshotEvent { timestamp: number }
    interface Events {
        willSendText: ComposerEvent;
        sendMessage: MessagePayload;
        incomingMessage: MessagePayload;
        messageEdited: MessagePayload;
        messageDeleted: MessagePayload;
        messageDecoration: MessagePayload;
        appEvent: AppEvent;
        screenshot: ScreenshotEvent;
    }
    interface HookResults {
        willSendText: ComposerResult | void;
        sendMessage: void;
        incomingMessage: void;
        messageEdited: void;
        messageDeleted: void;
        messageDecoration: Decoration | void;
        appEvent: void;
        screenshot: void;
    }

    interface RowText { text?: string; title?: string; subtext?: string; subtitle?: string; icon?: string }
    interface Setting<T> extends RowText { key: string; default?: T; onChange?: (value: T) => void }
    interface SettingsRow { readonly type: "header" | "switch" | "selector" | "input" | "editText" | "text" | "divider" }
    interface SettingsFactory {
        Header(options: string | RowText): SettingsRow;
        Switch(options: Setting<boolean>): SettingsRow;
        Selector(options: Setting<number> & { items: string[] }): SettingsRow;
        Input(options: Setting<string> & { hint?: string; placeholder?: string }): SettingsRow;
        EditText(options: Setting<string> & { hint?: string; placeholder?: string; multiline?: boolean; maxLength?: number }): SettingsRow;
        Text(options: RowText & { accent?: boolean; destructive?: boolean; onClick?: () => void; createSubScreen?: () => SettingsRow[] }): SettingsRow;
        Divider(options?: string | { text?: string }): SettingsRow;
    }
    interface MenuPayload { [key: string]: unknown }
    interface MenuItem {
        id: string;
        location: "messageContextMenu" | "chatActionMenu" | "sendMenu" | "mainMenu" | "drawerMenu";
        /**
         * Where the item appears. Default: "submenu".
         * - "top" — in the main menu, above Telegram's own items.
         * - "bottom" — in the main menu, below Telegram's own items.
         * - "submenu" — inside the «RayGram» submenu of the main menu. Use it when the plugin adds
         *   several items; a single item is easier to find with "top" or "bottom".
         */
        position?: "top" | "bottom" | "submenu";
        text: string;
        subtext?: string;
        icon?: string;
        destructive?: boolean;
        priority?: number;
        condition?: (context: MenuPayload) => MaybePromise<boolean>;
        onClick?: (context: MenuPayload) => void;
    }
    interface Button { id: string; title: string; style?: "default" | "cancel" | "destructive" }
    interface AlertOptions { title?: string; message?: string; buttons?: Button[] }
    interface ConfirmOptions { title?: string; message?: string; confirmText?: string; cancelText?: string; destructive?: boolean }
    interface PromptOptions extends ConfirmOptions { defaultValue?: string; placeholder?: string }
    interface SendOptions { parseMode?: ParseMode; silent?: boolean; replyToMessageId?: number | MessageID }
    interface EditOptions { parseMode?: ParseMode; disableLinkPreview?: boolean }
    type MediaType = "photo" | "video" | "audio" | "voice" | "document" | "roundVideo";
    interface MediaOptions extends SendOptions {
        mediaType?: MediaType;
        fileName?: string;
        mimeType?: string;
        caption?: string;
        width?: number;
        height?: number;
        duration?: number;
        round?: boolean;
        isVoice?: boolean;
        title?: string;
        performer?: string;
    }
    interface SearchMessagesOptions {
        query?: string;
        fromSelf?: boolean;
        limit?: number;
        /** Collect multiple pages up to 1000 messages. */
        all?: boolean;
        minDate?: number;
        maxDate?: number;
        threadId?: number;
    }
    interface ForwardOptions { silent?: boolean; hideAuthors?: boolean; hideCaptions?: boolean }
    interface PinOptions { unpin?: boolean; silent?: boolean }
    interface PickedFile {
        path: string;
        name: string;
        size: number;
        mimeType: string;
        mediaType: string;
        width: number;
        height: number;
        duration: number;
    }
    interface PickFileOptions { types?: Array<"image" | "video" | "audio" | "document" | "any">; maxBytes?: number }
    interface PickPeerOptions {
        title?: string;
        multiple?: boolean;
        filter?: "any" | "users" | "groups" | "channels" | "writeable";
        excludeSelf?: boolean;
    }
    interface NotifyOptions { title?: string; body: string }
    interface KeyValue {
        get(key: string): JSONValue | undefined;
        get<T extends JSONValue>(key: string, fallback: T): T;
        set(key: string, value: JSONValue): boolean;
        remove(key: string): boolean;
    }
    interface FetchOptions {
        method?: "GET" | "HEAD" | "POST" | "PUT" | "PATCH" | "DELETE";
        headers?: Record<string, string>;
        body?: JSONValue;
        /** Request timeout in seconds. */
        timeout?: number;
    }
    interface FetchResponse {
        ok: boolean;
        status: number;
        statusText: string;
        headers: Record<string, string>;
        text(): Promise<string>;
        json(): Promise<JSONValue>;
    }
    interface Plugin {
        id?: string;
        name?: string;
        version?: string;
        author?: string;
        description?: string;
        minVersion?: string;
        onLoad?(): MaybePromise<void>;
        onUnload?(): void;
        createSettings?(): SettingsRow[];
        onWillSendText?(event: ComposerEvent): MaybePromise<ComposerResult | void>;
        onSendMessage?(event: MessagePayload): void;
        onIncomingMessage?(event: MessagePayload): void;
        onMessageEdited?(event: MessagePayload): void;
        onMessageDeleted?(event: MessagePayload): void;
        onMessageDecoration?(event: MessagePayload): MaybePromise<Decoration | void>;
        onAppEvent?(event: AppEvent): void;
        onScreenshot?(event: ScreenshotEvent): MaybePromise<void>;
    }
    type FormFieldType = "text" | "secure" | "multiline" | "switch" | "select";
    interface FormField {
        key: string;
        type: FormFieldType;
        label: string;
        placeholder?: string;
        defaultValue?: string | boolean | number;
        required?: boolean;
        maxLength?: number;
        items?: string[];
    }
    interface FormOptions {
        title?: string;
        message?: string;
        confirmText?: string;
        cancelText?: string;
        fields: FormField[];
    }
    type FormResult = Record<string, string | boolean>;
    interface API {
        readonly plugin: Readonly<{ id: string; name: string; version: string; author: string; description: string; permissions: readonly Permission[] }>;
        log(...values: unknown[]): void;
        settings: KeyValue & { all(): Record<string, JSONValue> };
        storage: KeyValue & { keys(): string[]; clear(): boolean };
        /** Device-only Keychain values, namespaced by plugin ID; needs the `secrets` grant. Strings only. */
        secrets: {
            get(key: string, fallback?: string | null): string | null;
            set(key: string, value: string): boolean;
            remove(key: string): boolean;
            clear(): boolean;
        };
        hooks: { on<K extends keyof Events>(kind: K, handler: (event: Events[K]) => MaybePromise<HookResults[K]>): boolean };
        menu: { add(item: MenuItem, action?: (context: MenuPayload) => void): boolean; remove(id: string): boolean };
        ui: {
            settings: SettingsFactory;
            alert(options: AlertOptions): Promise<string | null>;
            confirm(options: ConfirmOptions): Promise<boolean>;
            prompt(options: PromptOptions): Promise<string | null>;
            actionSheet(options: { title?: string; items: Button[] }): Promise<string | null>;
            /** Native declarative form; checks required/maxLength and returns typed values or null. */
            presentForm(options: FormOptions): Promise<FormResult | null>;
            /** Native document picker; copies the picked file into the plugin sandbox (max 25 MB). Needs `ui` + `files`. */
            pickFile(options?: PickFileOptions): Promise<PickedFile | null>;
            /** Native peer picker; returns a Peer, an array of Peers when `multiple`, or null. Needs `ui`. */
            pickPeer(options?: PickPeerOptions): Promise<Peer | Peer[] | null>;
            bulletin(text: string): Promise<boolean>;
            copyToClipboard(text: string): Promise<boolean>;
            openURL(url: string): Promise<boolean>;
            openChat(peer: string): Promise<boolean>;
            openProfile(peer: string): Promise<boolean>;
            /** Local notification; asks for permission once when not determined. */
            notify(options: NotifyOptions): Promise<boolean>;
            replaceComposerText(text: string, parseMode?: ParseMode): Promise<boolean>;
            redrawMessage(peerId: PeerID, namespace: number, id: number): Promise<boolean>;
            redrawAllMessages(): Promise<boolean>;
            reloadSettings(): Promise<boolean>;
        };
        telegram: {
            getSelf(): Promise<Peer | null>;
            getPeer(id: PeerID): Promise<Peer | null>;
            resolveUsername(username: string): Promise<Peer | null>;
            getMessage(peerId: PeerID, namespace: number, id: number): Promise<Message | null>;
            searchMessages(peerId: PeerID, options?: SearchMessagesOptions): Promise<Message[]>;
            sendMessage(peerId: PeerID, text: string, options?: SendOptions): Promise<MessageID[]>;
            /** Sends a sandbox file as a document (legacy alias). Needs `send` + `files`. */
            sendFile(peerId: PeerID, relativePath: string, options?: MediaOptions): Promise<MessageID[]>;
            /** Sends a sandbox file with real photo/video/audio/voice/document attributes. Needs `send` + `files`. */
            sendMedia(peerId: PeerID, relativePath: string, options?: MediaOptions): Promise<MessageID[]>;
            sendPhoto(peerId: PeerID, relativePath: string, options?: MediaOptions): Promise<MessageID[]>;
            sendVideo(peerId: PeerID, relativePath: string, options?: MediaOptions): Promise<MessageID[]>;
            sendAudio(peerId: PeerID, relativePath: string, options?: MediaOptions): Promise<MessageID[]>;
            sendVoice(peerId: PeerID, relativePath: string, options?: MediaOptions): Promise<MessageID[]>;
            sendDocument(peerId: PeerID, relativePath: string, options?: MediaOptions): Promise<MessageID[]>;
            forwardMessages(fromPeerId: PeerID, messageIds: (MessageID | number)[], toPeerId: PeerID, options?: ForwardOptions): Promise<MessageID[]>;
            editMessage(peerId: PeerID, namespace: number, id: number, text: string, options?: EditOptions): Promise<boolean>;
            deleteMessages(peerId: PeerID, ids: (MessageID | number)[], forEveryone?: boolean): Promise<boolean>;
            pinMessage(peerId: PeerID, namespace: number, id: number, options?: PinOptions): Promise<boolean>;
            archiveChat(peerId: PeerID, archived: boolean): Promise<boolean>;
            setMuted(peerId: PeerID, muted: boolean): Promise<boolean>;
            markChatRead(peerId: PeerID): Promise<boolean>;
            markAllChatsRead(): Promise<boolean>;
            exportMessageLink(peerId: PeerID, namespace: number, id: number): Promise<string | null>;
        };
        accounts: { selected(): number; list(): number[] };
        format: { parseMarkdown(text: string): { text: string; entities: Entity[] } | null };
        utils: {
            sleep(milliseconds: number): Promise<void>;
            uuid(): string;
            /** Current app language code (e.g. "ru", "en"). */
            language(): string;
            /** JSON serialization helper for host proxies / arrays. */
            toJSON(value: unknown): string;
            /** Start async work from a fast synchronous hook; errors are logged. */
            spawn(task: (() => void | PromiseLike<void>) | PromiseLike<void>): boolean;
        };
    }
}

declare const rg: RayGram.API;
declare const raygram: RayGram.API;
declare const console: Record<"log" | "info" | "debug" | "warn" | "error", (...values: unknown[]) => void>;
declare function definePlugin<T extends RayGram.Plugin>(plugin: T | (new () => T)): T | (new () => T);
declare const registerPlugin: typeof definePlugin;
declare class BasePlugin {}
declare const module: { exports: RayGram.Plugin | (new () => RayGram.Plugin) };
declare const exports: RayGram.Plugin;
declare function fetch(input: string | { href: string }, options?: RayGram.FetchOptions): Promise<RayGram.FetchResponse>;
declare function setTimeout(callback: (...args: any[]) => void, milliseconds?: number, ...args: unknown[]): number;
declare const setInterval: typeof setTimeout;
declare function clearTimeout(timer: number): void;
declare const clearInterval: typeof clearTimeout;
declare function atob(base64: string): string;
declare function btoa(data: string): string;
