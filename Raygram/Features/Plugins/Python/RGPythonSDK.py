"""RayGram iOS plugin API and a compatibility subset of the exteraGram source API."""
from browser import window

rg = window.rg
fetch = window.fetch


class HookStrategy:
    DEFAULT = "default"
    CANCEL = "cancel"
    MODIFY = "modify"
    MODIFY_FINAL = "modify_final"


class HookResult:
    def __init__(self, strategy=HookStrategy.DEFAULT, params=None, request=None,
                 response=None, update=None, updates=None):
        self.strategy = strategy
        self.params = params
        self.request = request
        self.response = response
        self.update = update
        self.updates = updates


class AppEvent:
    START = "start"
    STOP = "stop"
    PAUSE = "pause"
    RESUME = "resume"


class MenuItemType:
    MESSAGE_CONTEXT_MENU = "messageContextMenu"
    DRAWER_MENU = "drawerMenu"
    MAIN_MENU = "mainMenu"
    CHAT_ACTION_MENU = "chatActionMenu"
    PROFILE_ACTION_MENU = "profileActionMenu"
    SEND_MENU = "sendMenu"


class MenuItemData:
    def __init__(self, menu_type, text, on_click, item_id=None, icon=None,
                 subtext=None, condition=None, priority=0, on_long_click=None, **kwargs):
        self.menu_type = menu_type
        self.text = text
        self.on_click = on_click
        self.item_id = item_id
        self.icon = icon
        self.subtext = subtext
        self.condition = condition
        self.priority = priority
        self.on_long_click = on_long_click


class Logger:
    def __init__(self, name):
        self.name = name

    def _write(self, level, message, *args):
        try:
            text = str(message)
            if args:
                try:
                    text = text % args
                except Exception:
                    text = " ".join([text] + [str(item) for item in args])
            rg.log("[" + level + "] " + text)
        except Exception:
            pass

    def debug(self, message, *args):
        self._write("DEBUG", message, *args)

    def info(self, message, *args):
        self._write("INFO", message, *args)

    def warning(self, message, *args):
        self._write("WARNING", message, *args)

    def warn(self, message, *args):
        self._write("WARNING", message, *args)

    def error(self, message, *args):
        self._write("ERROR", message, *args)

    def exception(self, message, *args):
        try:
            import sys
            error = sys.exc_info()[1]
        except Exception:
            error = None
        if error is not None:
            self._write("ERROR", str(message) + ": " + repr(error), *args)
        else:
            self._write("ERROR", message, *args)

    def dump(self, value, *args):
        self._write("DEBUG", repr(value), *args)


def _background(value):
    try:
        rg.__background(value)
    except Exception:
        pass


def _plain(value):
    try:
        import json
        return json.loads(window.JSON.stringify(value))
    except Exception:
        return value


class _TextParams:
    def __init__(self, event):
        self.message = event.get("text", "")
        self.peer = int(event.get("dialogId", 0) or 0)
        self.dialogId = self.peer
        self.entities = event.get("entities", [])
        self.parse_mode = None


class BasePlugin:
    id = rg.plugin.id
    _send_enabled = False
    _send_priority = 0

    def log(self, message):
        rg.log(str(message))

    @property
    def logger(self):
        custom = getattr(self, "_custom_logger", None)
        if custom is not None:
            return custom
        return Logger(str(self.id))

    @logger.setter
    def logger(self, value):
        self._custom_logger = value

    def client(self, account=None):
        from client_utils import get_client
        return get_client(account)

    def get_setting(self, key, default=None):
        return rg.settings.get(key, default)

    def set_setting(self, key, value, reload_settings=False):
        saved = rg.settings.set(key, value)
        if saved and reload_settings:
            _background(rg.ui.reloadSettings())
        return saved

    def export_settings(self):
        return _plain(rg.settings.all()) or {}

    def import_settings(self, settings, reload_settings=True):
        if not isinstance(settings, dict):
            return False
        for key, value in settings.items():
            rg.settings.set(str(key), value)
        if reload_settings:
            _background(rg.ui.reloadSettings())
        return True

    def add_on_send_message_hook(self, priority=0):
        if "composer" not in rg.plugin.permissions:
            raise PermissionError("Declare # @permissions composer")
        self._send_enabled = True
        self._send_priority = priority

    def add_on_app_event_hook(self):
        # Native runtime always delivers on_app_event to Python plugins.
        return True

    def add_hook(self, name, match_substring=False, priority=0):
        # Request/update hooks depend on Android Telegram internals.
        self.logger.warning("Telegram request/update hook '{}' is not available on iOS".format(name))
        return False

    def __getattr__(self, name):
        android_only = {
            "hook_method", "hook_all_methods", "hook_all_constructors", "unhook_method",
            "hook_call_site", "hook_field_read", "hook_field_write", "hook_string_constant",
            "hook_return_value", "get_method", "get_field", "get_private_field",
            "set_private_field", "hook_all_constructors", "hook_method",
        }
        if name in android_only:
            raise NotImplementedError("Android method/field hook '{}' is not available on RayGram iOS".format(name))
        raise AttributeError(name)

    def add_menu_item(self, menu_item_data):
        if not isinstance(menu_item_data, MenuItemData):
            return None
        locations = {
            MenuItemType.MESSAGE_CONTEXT_MENU: MenuItemType.MESSAGE_CONTEXT_MENU,
            MenuItemType.CHAT_ACTION_MENU: MenuItemType.CHAT_ACTION_MENU,
            MenuItemType.PROFILE_ACTION_MENU: MenuItemType.CHAT_ACTION_MENU,
            MenuItemType.SEND_MENU: MenuItemType.SEND_MENU,
            MenuItemType.MAIN_MENU: MenuItemType.MAIN_MENU,
            MenuItemType.DRAWER_MENU: MenuItemType.DRAWER_MENU,
        }
        location = locations.get(menu_item_data.menu_type)
        if location is None:
            self.logger.warning("Menu type '{}' is not available on iOS".format(menu_item_data.menu_type))
            return None
        item_id = menu_item_data.item_id or ("extera-" + str(rg.utils.uuid()))
        payload = {
            "id": item_id,
            "location": location,
            "position": "top" if (menu_item_data.priority or 0) >= 0 else "bottom",
            "text": menu_item_data.text,
        }
        if menu_item_data.condition:
            payload["condition"] = menu_item_data.condition
        if menu_item_data.icon:
            payload["icon"] = menu_item_data.icon
        if menu_item_data.subtext:
            payload["subtext"] = menu_item_data.subtext
        ok = rg.menu.add(payload, menu_item_data.on_click)
        return item_id if ok else None

    def remove_menu_item(self, item_id):
        if not item_id:
            return False
        return bool(rg.menu.remove(str(item_id)))

    def _before_send(self, event):
        if not self._send_enabled:
            return None
        params = _TextParams(event)
        result = self.on_send_message_hook(0, params)
        if result is None or result.strategy == HookStrategy.DEFAULT:
            return None
        if result.strategy == HookStrategy.CANCEL:
            return {"cancel": True}
        if result.strategy in (HookStrategy.MODIFY, HookStrategy.MODIFY_FINAL) and result.params is not None:
            modified = {"text": result.params.message}
            entities = getattr(result.params, "entities", None)
            if entities:
                modified["entities"] = entities
            mode = getattr(result.params, "parse_mode", None)
            if mode:
                modified["parseMode"] = "markdown" if str(mode).lower() in ("markdown", "md") else "plain"
            return modified
        return None

    def _before_app_event(self, event):
        raw = event.get("event", "") if isinstance(event, dict) else str(event)
        mapped = {
            "start": AppEvent.START,
            "stop": AppEvent.STOP,
            "background": AppEvent.PAUSE,
            "resignActive": AppEvent.PAUSE,
            "active": AppEvent.RESUME,
        }.get(raw, raw)
        return self.on_app_event(mapped)


def _resolve(module):
    classes = [item for item in vars(module).values()
               if isinstance(item, type) and item is not BasePlugin and issubclass(item, BasePlugin)]
    if len(classes) != 1:
        raise ValueError("Define one BasePlugin subclass")
    return classes[0]()


def Header(text, **kwargs):
    return {"type": "header", "text": text}


def Divider(text=None, **kwargs):
    return {"type": "divider", "text": text}


def Switch(key, text, default, subtext=None, icon=None, on_change=None, **kwargs):
    return {"type": "switch", "key": key, "text": text, "default": default,
            "subtext": subtext, "icon": icon, "onChange": on_change}


def Input(key, text, default="", subtext=None, icon=None, on_change=None, **kwargs):
    return {"type": "input", "key": key, "text": text, "default": default,
            "subtext": subtext, "icon": icon, "onChange": on_change}


def Selector(key, text, default, items, icon=None, on_change=None, **kwargs):
    return {"type": "selector", "key": key, "text": text, "default": default,
            "items": items, "icon": icon, "onChange": on_change}


def EditText(key, hint, default="", multiline=False, max_length=None, *, on_change=None, **kwargs):
    limit = 4096 if max_length is None else int(max_length)
    return {"type": "editText", "key": key, "text": hint, "hint": hint, "default": default,
            "multiline": multiline, "maxLength": limit, "onChange": on_change}


def Text(text, subtext=None, icon=None, accent=False, red=False, on_click=None,
         on_long_click=None, create_sub_fragment=None, link_alias=None, **kwargs):
    return {"type": "text", "text": text, "subtext": subtext, "icon": icon,
            "accent": accent, "red": red, "onClick": (lambda: on_click(None)) if on_click else None,
            "createSubScreen": create_sub_fragment}
