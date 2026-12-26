"""Small pure-Python subset of urllib.parse for portable exteraGram plugins."""


class _SplitResult:
    def __init__(self, scheme, netloc, path, params, query, fragment):
        self.scheme = scheme
        self.netloc = netloc
        self.path = path
        self.params = params
        self.query = query
        self.fragment = fragment
        host = netloc.rsplit("@", 1)[-1]
        port = None
        if host.startswith("["):
            end = host.find("]")
            if end != -1:
                hostonly = host[1:end]
                rest = host[end + 1:]
                host = hostonly
                if rest.startswith(":"):
                    port = rest[1:]
        elif ":" in host:
            host, port_text = host.rsplit(":", 1)
            port = port_text
        self.hostname = host.lower() or None
        try:
            self.port = int(port) if port else None
        except Exception:
            self.port = None

    def _replace(self, **changes):
        values = {
            "scheme": self.scheme, "netloc": self.netloc, "path": self.path,
            "params": self.params, "query": self.query, "fragment": self.fragment,
        }
        values.update(changes)
        return _SplitResult(values["scheme"], values["netloc"], values["path"],
                            values["params"], values["query"], values["fragment"])

    def geturl(self):
        return urlunparse(self)


def urlsplit(url):
    value = str(url or "")
    scheme = ""
    fragment = ""
    if "#" in value:
        value, fragment = value.split("#", 1)
    query = ""
    if "?" in value:
        value, query = value.split("?", 1)
    netloc = ""
    if "://" in value:
        scheme, value = value.split("://", 1)
        if "/" in value:
            netloc, value = value.split("/", 1)
            path = "/" + value
        else:
            netloc, path = value, ""
    else:
        path = value
    params = ""
    if ";" in path:
        path, params = path.split(";", 1)
    return _SplitResult(scheme, netloc, path, params, query, fragment)


def urlparse(url):
    return urlsplit(url)


def urlunparse(parts):
    if isinstance(parts, _SplitResult):
        scheme, netloc, path, params, query, fragment = (
            parts.scheme, parts.netloc, parts.path, parts.params, parts.query, parts.fragment)
    else:
        scheme, netloc, path, params, query, fragment = parts
    result = ""
    if scheme:
        result += scheme + ":"
    if netloc:
        result += "//" + netloc
    result += path or ""
    if params:
        result += ";" + params
    if query:
        result += "?" + query
    if fragment:
        result += "#" + fragment
    return result


def urlunsplit(parts):
    if isinstance(parts, _SplitResult):
        return urlunparse(parts._replace(params=""))
    scheme, netloc, path, query, fragment = parts
    return urlunparse((scheme, netloc, path, "", query, fragment))


def parse_qsl(query, keep_blank_values=False):
    result = []
    query = str(query or "")
    if query.startswith("?"):
        query = query[1:]
    if not query:
        return result
    for part in query.split("&"):
        if not part:
            continue
        if "=" in part:
            key, value = part.split("=", 1)
        else:
            key, value = part, ""
        key = unquote_plus(key)
        value = unquote_plus(value)
        if value == "" and not keep_blank_values:
            continue
        result.append((key, value))
    return result


def parse_qs(query, keep_blank_values=False):
    result = {}
    for key, value in parse_qsl(query, keep_blank_values=keep_blank_values):
        result.setdefault(key, []).append(value)
    return result


def urlencode(query, doseq=False):
    items = []
    if isinstance(query, dict):
        source = list(query.items())
    else:
        source = list(query)
    for key, value in source:
        if doseq and isinstance(value, (list, tuple)):
            for item in value:
                items.append((key, item))
        else:
            items.append((key, value))
    return "&".join(quote(str(key), safe="") + "=" + quote(str(value), safe="") for key, value in items)


def quote(text, safe="/"):
    value = str(text)
    allowed = set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-~")
    allowed.update(safe)
    out = []
    for ch in value:
        if ch in allowed:
            out.append(ch)
        else:
            for byte in ch.encode("utf-8"):
                out.append("%%%02X" % byte)
    return "".join(out)


def quote_plus(text, safe=""):
    return quote(text, safe).replace("%20", "+")


def unquote(text):
    value = str(text)
    result = bytearray()
    index = 0
    while index < len(value):
        ch = value[index]
        if ch == "%" and index + 2 < len(value) + 0 and index + 2 <= len(value) - 1:
            try:
                result.append(int(value[index + 1:index + 3], 16))
                index += 3
                continue
            except Exception:
                pass
        result.extend(ch.encode("utf-8"))
        index += 1
    return result.decode("utf-8", "replace")


def unquote_plus(text):
    return unquote(str(text).replace("+", " "))
