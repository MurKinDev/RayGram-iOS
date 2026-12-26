"""Portable subset of exteraGram client_utils for RayGram iOS."""
from browser import window
import raygram
from raygram import rg

STAGE_QUEUE = "stageQueue"
GLOBAL_QUEUE = "globalQueue"
CACHE_CLEAR_QUEUE = "cacheClearQueue"
SEARCH_QUEUE = "searchQueue"
PHONE_BOOK_QUEUE = "phoneBookQueue"
THEME_QUEUE = "themeQueue"
EXTERNAL_NETWORK_QUEUE = "externalNetworkQueue"
PLUGINS_QUEUE = "pluginsQueue"

_hook_account = None


class _AccountScope:
    def __init__(self, account):
        self.account = account
        self.previous = None

    def __enter__(self):
        global _hook_account
        self.previous = _hook_account
        _hook_account = self.account
        return self

    def __exit__(self, *args):
        global _hook_account
        _hook_account = self.previous
        return False


def account_scope(account):
    return _AccountScope(account)


def get_selected_account():
    # RayGram's plugin host is bound to the single selected account.
    return 0


def get_hook_account():
    return _hook_account


def _resolve_account(account, helper):
    if account is not None:
        return int(account)
    if _hook_account is not None:
        return int(_hook_account)
    return 0


def _background(promise):
    try:
        rg.__background(promise)
    except Exception:
        pass


def run_on_queue(fn, queue_name=PLUGINS_QUEUE, delay=0):
    try:
        return window.setTimeout(fn, max(0, int(delay or 0)))
    except Exception as error:
        print("run_on_queue error: " + str(error))
        return None


def get_queue_by_name(queue_name):
    return None


def get_last_fragment():
    return None


def get_account_instance(account=None):
    return None


def get_messages_controller(account=None):
    return None


def get_contacts_controller(account=None):
    return None


def get_media_data_controller(account=None):
    return None


def get_connections_manager(account=None):
    return None


def get_location_controller(account=None):
    return None


def get_notifications_controller(account=None):
    return None


def get_messages_storage(account=None):
    class _MessagesStorage:
        def readAllDialogs(self, folder_id=-1):
            try:
                rg.__background(rg.telegram.markAllChatsRead())
            except Exception as error:
                print("readAllDialogs is unavailable on iOS: " + str(error))
            return True
    return _MessagesStorage()


def get_send_messages_helper(account=None):
    return None


def get_file_loader(account=None):
    return None


def get_secret_chat_helper(account=None):
    return None


def get_download_controller(account=None):
    return None


def get_notifications_settings(account=None):
    return None


def get_notification_center(account=None):
    return None


def get_media_controller():
    return None


def get_user_config(account=None):
    return None


def send_request(request, fn, *, account=None):
    print("send_request is not available on iOS")
    return 0


def _parse_mode(parse_mode):
    if not parse_mode:
        return None
    value = str(parse_mode).lower()
    if value == "markdown":
        return "markdown"
    if value == "html":
        print("HTML parse_mode is not supported by RayGram; sending plain text")
        return "plain"
    raise ValueError("Invalid parse mode: " + str(parse_mode))


def send_text(peer, text, *, account=None, parse_mode=None, **kwargs):
    options = {}
    mode = _parse_mode(parse_mode)
    if mode:
        options["parseMode"] = mode
    if kwargs.get("replyToMsg") is not None:
        options["replyToMessageId"] = int(kwargs["replyToMsg"])
    if kwargs.get("notify") is False:
        options["silent"] = True
    _background(rg.telegram.sendMessage(str(peer), str(text), options))


def send_message(params, parse_mode=None, *, account=None):
    if not isinstance(params, dict):
        return None
    peer = params.get("peer")
    text = params.get("message") if params.get("message") is not None else params.get("caption")
    path = params.get("path")
    has_media = any(params.get(key) is not None for key in ("photo", "document", "video", "audio", "videoEditedInfo"))
    if has_media or path:
        if not path:
            print("Media objects cannot be constructed from Python on iOS; pass a sandbox path instead")
            return None
        if peer is not None:
            _send_file(peer, str(path), caption=str(text or ""), parse_mode=parse_mode, account=account)
        return None
    unsupported = [key for key in ("location", "poll", "game") if params.get(key) is not None]
    if unsupported:
        print("Unsupported send_message parameters on iOS: " + ", ".join(unsupported))
        return None
    if peer is None or text is None:
        return None
    kwargs = {}
    if params.get("replyToMsg") is not None:
        kwargs["replyToMsg"] = params["replyToMsg"]
    if params.get("notify") is False:
        kwargs["notify"] = False
    send_text(peer, text, account=account, parse_mode=parse_mode, **kwargs)


def _sandbox_path(file_path):
    text = str(file_path).strip().replace("\\", "/")
    if text.startswith("plugin/"):
        text = text[len("plugin/"):]
    if text.startswith("/"):
        raise ValueError("Absolute paths are not available in the plugin sandbox")
    if any(part in ("", ".", "..") for part in text.split("/")):
        raise ValueError("Invalid sandbox path")
    return text


def _send_file(peer, file_path, caption="", parse_mode=None, account=None, media_type="document", **kwargs):
    try:
        relative = _sandbox_path(file_path)
    except Exception as error:
        print(str(error))
        return None
    options = {"mediaType": str(media_type)}
    name = relative.rsplit("/", 1)[-1]
    options["fileName"] = str(kwargs.get("file_name") or kwargs.get("fileName") or name)
    mime = kwargs.get("mime_type") or kwargs.get("mimeType")
    if mime:
        options["mimeType"] = str(mime)
    if caption:
        options["caption"] = str(caption)
        mode = _parse_mode(parse_mode)
        if mode:
            options["parseMode"] = mode
    if kwargs.get("notify") is False:
        options["silent"] = True
    for key in ("width", "height", "duration", "round", "isVoice", "title", "performer"):
        if kwargs.get(key) is not None:
            options[key] = kwargs[key]
    if kwargs.get("replyToMsg") is not None:
        options["replyToMessageId"] = int(kwargs["replyToMsg"])
    if str(media_type) == "document":
        options.pop("mediaType", None)
        options.pop("round", None)
        _background(rg.telegram.sendFile(str(peer), relative, options))
    else:
        _background(rg.telegram.sendMedia(str(peer), relative, options))


def send_media(peer, file_path, media_type="auto", caption="", *, account=None, parse_mode=None, **kwargs):
    return _send_file(peer, file_path, caption=caption, parse_mode=parse_mode, account=account, media_type=media_type, **kwargs)


def send_photo(peer, file_path, caption="", high_quality=False, *, account=None, parse_mode=None, **kwargs):
    return _send_file(peer, file_path, caption=caption, parse_mode=parse_mode, account=account, media_type="photo", **kwargs)


def send_document(peer, file_path, caption="", *, account=None, parse_mode=None, **kwargs):
    return _send_file(peer, file_path, caption=caption, parse_mode=parse_mode, account=account, media_type="document", **kwargs)


def send_video(peer, file_path, caption="", *, account=None, parse_mode=None, **kwargs):
    is_round = bool(kwargs.get("round") or kwargs.get("isRound") or kwargs.get("round_video") or kwargs.get("as_round"))
    return _send_file(peer, file_path, caption=caption, parse_mode=parse_mode, account=account, media_type="video", round=is_round, **kwargs)


def send_audio(peer, file_path, caption="", *, account=None, parse_mode=None, **kwargs):
    return _send_file(peer, file_path, caption=caption, parse_mode=parse_mode, account=account, media_type="audio", **kwargs)


def edit_message(message_obj, text=None, file_path=None, with_spoiler=False,
                 *, account=None, parse_mode=None, **kwargs):
    if file_path:
        print("Media replacement in edit_message is not available on iOS")
        return None
    if text is None or message_obj is None:
        return None
    try:
        peer_id = message_obj["peerId"] if isinstance(message_obj, dict) else message_obj.peerId
        namespace = int(message_obj["namespace"] if isinstance(message_obj, dict) else message_obj.namespace)
        message_id = int(message_obj["id"] if isinstance(message_obj, dict) else message_obj.id)
    except Exception:
        print("edit_message requires a RayGram message object")
        return None
    options = {}
    mode = _parse_mode(parse_mode)
    if mode:
        options["parseMode"] = mode
    _background(rg.telegram.editMessage(str(peer_id), namespace, message_id, str(text), options))


class AccountClient:
    def __init__(self, account=0):
        self.account = int(account)

    def __repr__(self):
        return "AccountClient(account=%s)" % self.account

    def send_text(self, peer, text, *, parse_mode=None, **kwargs):
        return send_text(peer, text, account=self.account, parse_mode=parse_mode, **kwargs)

    def send_message(self, params, parse_mode=None):
        return send_message(params, parse_mode, account=self.account)

    def edit_message(self, message_obj, text=None, file_path=None, with_spoiler=False,
                     *, parse_mode=None, **kwargs):
        return edit_message(message_obj, text, file_path, with_spoiler,
                            account=self.account, parse_mode=parse_mode, **kwargs)

    def send_photo(self, peer, file_path, caption="", high_quality=False, *, parse_mode=None, **kwargs):
        return send_photo(peer, file_path, caption, high_quality, account=self.account, parse_mode=parse_mode, **kwargs)

    def send_document(self, peer, file_path, caption="", *, parse_mode=None, **kwargs):
        return send_document(peer, file_path, caption, account=self.account, parse_mode=parse_mode, **kwargs)

    def send_video(self, peer, file_path, caption="", *, parse_mode=None, **kwargs):
        return send_video(peer, file_path, caption, account=self.account, parse_mode=parse_mode, **kwargs)

    def send_audio(self, peer, file_path, caption="", *, parse_mode=None, **kwargs):
        return send_audio(peer, file_path, caption, account=self.account, parse_mode=parse_mode, **kwargs)

    def send_media(self, peer, file_path, media_type="auto", caption="", *, parse_mode=None, **kwargs):
        return send_media(peer, file_path, media_type, caption, account=self.account, parse_mode=parse_mode, **kwargs)

    def delete_messages(self, peer, message_ids, for_everyone=True):
        try:
            _background(rg.telegram.deleteMessages(str(peer), list(message_ids), bool(for_everyone)))
        except Exception as error:
            print(str(error))
        return True

    def forward_messages(self, from_peer, message_ids, to_peer, **kwargs):
        try:
            _background(rg.telegram.forwardMessages(str(from_peer), list(message_ids), str(to_peer), kwargs))
        except Exception as error:
            print(str(error))
        return True

    def search_messages(self, peer, **options):
        try:
            return rg.telegram.searchMessages(str(peer), options)
        except Exception as error:
            print(str(error))
            return None


def get_client(account=None):
    return AccountClient(_resolve_account(account, "get_client"))


class NotificationCenterDelegate:
    def didReceivedNotification(self, id, account, args):
        pass


class RequestCallback:
    def __init__(self, callback=None):
        self.callback = callback

    def __call__(self, response=None, error=None):
        if callable(self.callback):
            return self.callback(response, error)
        return None
