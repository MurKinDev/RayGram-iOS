"""Per-plugin sandbox file helpers compatible with exteraGram file_utils."""
from browser import window
from raygram import rg
import json
from base64 import b64encode, b64decode

_VIRTUAL_PREFIX = "plugin"


def _clean(path):
    text = str(path).replace("\\", "/").strip()
    if text in ("", ".", "plugin"):
        return ""
    if text.startswith("plugin/"):
        text = text[len("plugin/"):]
    if text.startswith("/"):
        raise ValueError("Absolute paths are not available in the plugin sandbox")
    return text


def _display(path):
    text = str(path).strip()
    if not text or text in (".", "plugin"):
        return _VIRTUAL_PREFIX
    return text


def _join(base, name):
    base = base.rstrip("/")
    return (base + "/" + name) if base else name


def get_plugins_dir():
    return _VIRTUAL_PREFIX


def get_cache_dir():
    return "plugin/cache"


def get_files_dir():
    return "plugin/files"


def get_images_dir():
    return "plugin/images"


def get_videos_dir():
    return "plugin/videos"


def get_audios_dir():
    return "plugin/audios"


def get_documents_dir():
    return "plugin/documents"


def ensure_dir_exists(path):
    try:
        return rg.files.mkdir(_clean(path))
    except Exception:
        return False


def write_file(path, content):
    try:
        return rg.files.writeText(_clean(path), str(content))
    except Exception:
        return False


def read_file(path):
    try:
        return rg.files.readText(_clean(path), None)
    except Exception:
        return None


def write_file_bytes(path, content):
    try:
        encoded = b64encode(bytes(content)).decode("ascii")
        return rg.files.writeBase64(_clean(path), encoded)
    except Exception:
        return False


def read_file_bytes(path):
    try:
        encoded = rg.files.readBase64(_clean(path))
        if encoded is None:
            return None
        return b64decode(str(encoded))
    except Exception:
        return None


def delete_file(path):
    try:
        return rg.files.remove(_clean(path))
    except Exception:
        return False


def _entries(path):
    try:
        raw = rg.files.list(_clean(path))
        if raw is None:
            return []
        return json.loads(window.JSON.stringify(raw))
    except Exception:
        return []


def list_dir(path="", recursive=False, include_files=True, include_dirs=False, extensions=None):
    result = []
    suffixes = None
    if extensions:
        suffixes = tuple(str(item).lower() for item in extensions)

    def visit(fs_path, display_path):
        for entry in _entries(fs_path):
            name = str(entry.get("name", ""))
            if not name:
                continue
            is_dir = bool(entry.get("isDir", False))
            fs_child = _join(fs_path, name)
            shown = _join(display_path, name)
            if is_dir:
                if include_dirs:
                    result.append(shown)
                if recursive:
                    visit(fs_child, shown)
            elif include_files:
                if suffixes is None or name.lower().endswith(suffixes):
                    result.append(shown)

    visit(_clean(path), _display(path))
    return result


class FilesController:
    SUPPORT_ICONS = False

    class ExtensionAlreadyRegistered(Exception):
        pass

    class ExtensionNotRegistered(Exception):
        pass

    class SecretInvalid(Exception):
        pass

    class Place:
        UNKNOWN = "unknown"
        ChatActivity = "chat_activity"
        FilteredSearchView = "filtered_search_view"
        SharedMediaLayout = "shared_media_layout"
        SearchDownloadsContainer = "search_downloads_container"
        ChannelAdminLogActivity = "channel_admin_log_activity"

    class OnClickArgs:
        def __init__(self, **kwargs):
            for key, value in kwargs.items():
                setattr(self, key, value)

    class FileInfo:
        def __init__(self, ext, on_click, whitelist_places=None, blacklist_places=None, get_icon=None):
            self.ext = ext
            self.on_click = on_click
            self.whitelist_places = whitelist_places or []
            self.blacklist_places = blacklist_places or []
            self.get_icon = get_icon

    @staticmethod
    def register(file_info):
        raise NotImplementedError("FilesController is not available on iOS")

    @staticmethod
    def unregister(ext, secret):
        raise NotImplementedError("FilesController is not available on iOS")
