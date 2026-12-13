// TypeScript declarations for the JavaScript globals provided by RayGram.
// Use with the ES2020 library. There is no DOM or Node.js host.
declare namespace RayGram {
    type JSONValue = null | boolean | number | string | JSONValue[] | { [key: string]: JSONValue };
    type Permission = "network" | "messages" | "send" | "edit" | "delete" | "ui" | "menus" | "decorations" | "composer";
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
        entities?: Entity[];
    }
    interface MessagePayload extends Partial<Message> {
        [key: string]: unknown;
    }
    interface ComposerEvent { text: string; peerId?: PeerID; entities?: Entity[] }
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
    interface Events {
        willSendText: ComposerEvent;
        sendMessage: MessagePayload;
        incomingMessage: MessagePayload;
        messageEdited: MessagePayload;
        messageDeleted: MessagePayload;
        messageDecoration: MessagePayload;
        appEvent: AppEvent;
    }
    interface HookResults {
        willSendText: ComposerResult | void;
        sendMessage: void;
        incomingMessage: void;
        messageEdited: void;
        messageDeleted: void;
        messageDecoration: Decoration | void;
        appEvent: void;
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
        location: "messageContextMenu" | "chatActionMenu" | "sendMenu";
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
    }
    interface API {
        readonly plugin: Readonly<{ id: string; name: string; version: string; author: string; description: string; permissions: readonly Permission[] }>;
        log(...values: unknown[]): void;
        settings: KeyValue & { all(): Record<string, JSONValue> };
        storage: KeyValue & { keys(): string[]; clear(): boolean };
        hooks: { on<K extends keyof Events>(kind: K, handler: (event: Events[K]) => MaybePromise<HookResults[K]>): boolean };
        menu: { add(item: MenuItem, action?: (context: MenuPayload) => void): boolean; remove(id: string): boolean };
        ui: {
            settings: SettingsFactory;
            alert(options: AlertOptions): Promise<string | null>;
            confirm(options: ConfirmOptions): Promise<boolean>;
            prompt(options: PromptOptions): Promise<string | null>;
            actionSheet(options: { title?: string; items: Button[] }): Promise<string | null>;
            bulletin(text: string): Promise<boolean>;
            copyToClipboard(text: string): Promise<boolean>;
            openURL(url: string): Promise<boolean>;
            openChat(peer: string): Promise<boolean>;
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
            sendMessage(peerId: PeerID, text: string, options?: SendOptions): Promise<MessageID[]>;
            editMessage(peerId: PeerID, namespace: number, id: number, text: string, options?: EditOptions): Promise<boolean>;
            deleteMessages(peerId: PeerID, ids: (MessageID | number)[], forEveryone?: boolean): Promise<boolean>;
            exportMessageLink(peerId: PeerID, namespace: number, id: number): Promise<string | null>;
        };
        format: { parseMarkdown(text: string): { text: string; entities: Entity[] } | null };
        utils: { sleep(milliseconds: number): Promise<void>; uuid(): string };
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
