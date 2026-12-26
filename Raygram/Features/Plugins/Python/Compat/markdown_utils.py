"""Portable markdown_utils compatible with exteraGram plugins."""
from browser import window
import json
from raygram import rg


class _Entity:
    def __init__(self, raw):
        if isinstance(raw, dict):
            start = int(raw.get("start", raw.get("offset", 0)) or 0)
            end = int(raw.get("end", start + int(raw.get("length", 0) or 0)) or 0)
            self.type = str(raw.get("type", ""))
            self.url = raw.get("url")
            self.user_id = raw.get("userId")
            self.language = raw.get("language")
            self._raw = dict(raw)
        else:
            start = int(getattr(raw, "offset", getattr(raw, "start", 0)) or 0)
            length = int(getattr(raw, "length", 0) or 0)
            end = start + length
            self.type = str(getattr(raw, "type", ""))
            self.url = getattr(raw, "url", None)
            self.user_id = getattr(raw, "userId", None)
            self.language = getattr(raw, "language", None)
            self._raw = {"start": start, "end": end, "type": self.type}
        self.start = start
        self.end = end
        self.offset = start
        self.length = max(0, end - start)

    def to_tlrpc_object(self):
        return dict(self._raw)


class _ParsedMessage:
    def __init__(self, text, entities):
        self.message = text
        self.text = text
        self.entities = [_Entity(item) for item in entities]


def _plain(value):
    try:
        return json.loads(window.JSON.stringify(value))
    except Exception:
        return None


def parse_markdown(text, *args, **kwargs):
    source = str(text)
    parsed = None
    try:
        parsed = rg.format.parseMarkdown(source)
    except Exception:
        parsed = None
    if parsed is not None:
        plain = _plain(parsed)
        if isinstance(plain, dict):
            result_text = plain.get("text", source)
            entities = plain.get("entities") or []
            return _ParsedMessage(str(result_text), entities)
    cleaned = source
    for token in ("**", "__", "~~", "`", "*", "_"):
        cleaned = cleaned.replace(token, "")
    return _ParsedMessage(cleaned, [])
