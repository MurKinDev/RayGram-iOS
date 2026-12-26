"""Lightweight re module backed by JavaScript RegExp for common exteraGram patterns."""
from browser import window
import json

I = IGNORECASE = 2
L = LOCALE = 4
M = MULTILINE = 8
S = DOTALL = 16
U = UNICODE = 32
X = VERBOSE = 64
A = ASCII = 256
IGNORECASE = 2
MULTILINE = 8
DOTALL = 16
VERBOSE = 64
ASCII = 256


class error(Exception):
    pass


PatternError = error


def _js_flags(flags):
    result = ""
    if flags & I:
        result += "i"
    if flags & M:
        result += "m"
    if flags & S:
        result += "s"
    return result


def _convert_pattern(pattern, flags):
    text = str(pattern)
    if flags & X:
        cleaned = []
        escaped = False
        in_class = False
        for index, char in enumerate(text):
            if escaped:
                cleaned.append(char)
                escaped = False
                continue
            if char == "\\":
                cleaned.append(char)
                escaped = True
                continue
            if char == "[":
                in_class = True
            elif char == "]":
                in_class = False
            if not in_class and char == "#":
                newline = text.find("\n", index)
                if newline < 0:
                    break
                continue
            if not in_class and char in " \t\r\n":
                continue
            cleaned.append(char)
        text = "".join(cleaned)
    text = text.replace("(?P<", "(?<")
    text = text.replace("(?P=", "\\k<")
    text = text.replace("\\A", "^").replace("\\Z", "$")
    return text


def _loads(value):
    data = json.loads(value)
    if isinstance(data, dict) and "error" in data:
        raise error(data["error"])
    return data


class Match:
    def __init__(self, data, string, offset=0):
        self._data = data
        self.string = string
        self._offset = offset
        self._items = data.get("items") or [data.get("value")]
        self._named = data.get("named") or {}
        self._pos = int(data.get("index", 0)) + offset

    def group(self, *groups):
        if not groups:
            return self._items[0]
        values = [self._one(group) for group in groups]
        return values[0] if len(values) == 1 else tuple(values)

    def _one(self, group):
        if isinstance(group, str):
            return self._named.get(group)
        if group == 0:
            return self._items[0]
        return self._items[group] if 0 <= group < len(self._items) else None

    def __getitem__(self, group):
        return self._one(group)

    def groups(self, default=None):
        return tuple(default if item is None else item for item in self._items[1:])

    def groupdict(self, default=None):
        return {key: (default if value is None else value) for key, value in self._named.items()}

    def start(self, group=0):
        if group == 0:
            return self._pos
        value = self._one(group)
        if value is None:
            return -1
        found = self._items[0].find(value)
        return self._pos + found if found >= 0 else -1

    def end(self, group=0):
        if group == 0:
            return self._pos + len(self._items[0])
        start = self.start(group)
        if start < 0:
            return -1
        return start + len(self._one(group))

    def span(self, group=0):
        return self.start(group), self.end(group)

    def expand(self, template):
        return _expand(template, self)

    def __repr__(self):
        return "<re.Match object; span=(%d, %d), match=%r>" % (self.start(), self.end(), self._items[0])


def _expand(template, match):
    text = str(template)
    out = []
    index = 0
    while index < len(text):
        char = text[index]
        if char != "\\" or index + 1 >= len(text):
            out.append(char)
            index += 1
            continue
        nxt = text[index + 1]
        if nxt == "g" and index + 2 < len(text) and text[index + 2] == "<":
            end = text.find(">", index + 3)
            if end < 0:
                out.append(text[index:])
                break
            name = text[index + 3:end]
            value = match.group(int(name) if name.isdigit() else name)
            out.append("" if value is None else str(value))
            index = end + 1
            continue
        if nxt.isdigit():
            value = match.group(int(nxt))
            out.append("" if value is None else str(value))
            index += 2
            continue
        if nxt == "n":
            out.append("\n")
        elif nxt == "t":
            out.append("\t")
        else:
            out.append(nxt)
        index += 2
    return "".join(out)


class Pattern:
    def __init__(self, pattern, flags=0):
        self.pattern = pattern
        self.flags = flags
        self._js_pattern = _convert_pattern(pattern, flags)
        self._js_flags = _js_flags(flags)
        # Validate the expression before first use.
        _loads(window._rgRegexOne(self._js_pattern, self._js_flags, "", 0, False) or "null")
        self.groups = self._count_groups(self._js_pattern)

    @staticmethod
    def _count_groups(pattern):
        count = 0
        escaped = False
        in_class = False
        index = 0
        while index < len(pattern):
            char = pattern[index]
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == "[":
                in_class = True
            elif char == "]":
                in_class = False
            elif char == "(" and not in_class:
                if index + 1 >= len(pattern) or pattern[index + 1] != "?":
                    count += 1
                elif pattern[index + 1:index + 3] == "?<" and pattern[index + 3:index + 4] != "=" and pattern[index + 3:index + 4] != "!":
                    count += 1
            index += 1
        return count

    def _one(self, string, pos, sticky):
        value = window._rgRegexOne(self._js_pattern, self._js_flags, str(string), pos, sticky)
        data = _loads(value) if value is not None else None
        return Match(data, string) if data is not None else None

    def match(self, string, pos=0, endpos=None):
        endpos = len(string) if endpos is None else min(endpos, len(string))
        start = max(0, int(pos))
        if start > len(string):
            return None
        data = _loads(window._rgRegexOne(self._js_pattern, self._js_flags, str(string)[:endpos], start, True) or "null")
        return Match(data, string) if data is not None else None

    def fullmatch(self, string, pos=0, endpos=None):
        endpos = len(string) if endpos is None else min(endpos, len(string))
        match = self.match(string, pos, endpos)
        if match is None:
            return None
        return match if match.end() == endpos else None

    def search(self, string, pos=0, endpos=None):
        endpos = len(string) if endpos is None else min(endpos, len(string))
        start = max(0, int(pos))
        if start > len(string):
            return None
        value = window._rgRegexOne(self._js_pattern, self._js_flags, str(string)[:endpos], start, False)
        data = _loads(value) if value is not None else None
        return Match(data, string) if data is not None else None

    def finditer(self, string, pos=0, endpos=None):
        text = str(string)[:len(string) if endpos is None else min(endpos, len(string))]
        items = _loads(window._rgRegexAll(self._js_pattern, self._js_flags, text) or "[]")
        for data in items:
            if data.get("index", 0) < pos:
                continue
            yield Match(data, string)

    def findall(self, string, pos=0, endpos=None):
        result = []
        for match in self.finditer(string, pos, endpos):
            if self.groups == 0:
                result.append(match.group(0))
            elif self.groups == 1:
                result.append(match.group(1))
            else:
                result.append(match.groups())
        return result

    def sub(self, repl, string, count=0):
        text = str(string)
        matches = list(self.finditer(text))
        if count and count > 0:
            matches = matches[:count]
        output = []
        last = 0
        for match in matches:
            output.append(text[last:match.start()])
            replacement = repl(match) if callable(repl) else _expand(repl, match)
            output.append(str(replacement))
            last = match.end()
        output.append(text[last:])
        return "".join(output)

    def subn(self, repl, string, count=0):
        text = str(string)
        matches = list(self.finditer(text))
        if count and count > 0:
            matches = matches[:count]
        if not matches:
            return text, 0
        return self.sub(repl, text, count), len(matches)

    def split(self, string, maxsplit=0):
        text = str(string)
        result = []
        last = 0
        splits = 0
        for match in self.finditer(text):
            if maxsplit and splits >= maxsplit:
                break
            start, end = match.start(), match.end()
            if start == end and start == last and last == 0:
                continue
            result.append(text[last:start])
            if self.groups:
                result.extend(match.groups())
            last = end
            splits += 1
        result.append(text[last:])
        return result


def compile(pattern, flags=0):
    return pattern if isinstance(pattern, Pattern) and pattern.flags == flags else Pattern(pattern, flags)


def match(pattern, string, flags=0):
    return compile(pattern, flags).match(string)


def fullmatch(pattern, string, flags=0):
    return compile(pattern, flags).fullmatch(string)


def search(pattern, string, flags=0):
    return compile(pattern, flags).search(string)


def finditer(pattern, string, flags=0):
    return compile(pattern, flags).finditer(string)


def findall(pattern, string, flags=0):
    return compile(pattern, flags).findall(string)


def sub(pattern, repl, string, count=0, flags=0):
    return compile(pattern, flags).sub(repl, string, count)


def subn(pattern, repl, string, count=0, flags=0):
    return compile(pattern, flags).subn(repl, string, count)


def split(pattern, string, maxsplit=0, flags=0):
    return compile(pattern, flags).split(string, maxsplit)


def escape(pattern):
    special = "()[]{}?+*|^$\\.-"
    return "".join(("\\" + char) if char in special else char for char in str(pattern))


def purge():
    return None
