"""Common collections helpers implemented in pure Python for Brython."""


class Counter(dict):
    def __init__(self, iterable=None, **kwargs):
        super().__init__()
        if iterable is not None:
            if isinstance(iterable, dict):
                for key, value in iterable.items():
                    self[key] = value
            else:
                for item in iterable:
                    self[item] = self.get(item, 0) + 1
        for key, value in kwargs.items():
            self[key] = value

    def update(self, iterable=None, **kwargs):
        if iterable is not None:
            if isinstance(iterable, dict):
                for key, value in iterable.items():
                    self[key] = self.get(key, 0) + value
            else:
                for item in iterable:
                    self[item] = self.get(item, 0) + 1
        for key, value in kwargs.items():
            self[key] = self.get(key, 0) + value

    def subtract(self, iterable=None, **kwargs):
        if iterable is not None:
            for item in (iterable.keys() if isinstance(iterable, dict) else iterable):
                self[item] = self.get(item, 0) - (iterable[item] if isinstance(iterable, dict) else 1)
        for key, value in kwargs.items():
            self[key] = self.get(key, 0) - value

    def most_common(self, n=None):
        items = sorted(self.items(), key=lambda pair: pair[1], reverse=True)
        return items if n is None else items[:n]

    def elements(self):
        for item, count in self.items():
            for _ in range(max(0, int(count))):
                yield item

    def total(self):
        return sum(self.values())

    def __missing__(self, key):
        return 0

    def __add__(self, other):
        result = Counter(self)
        result.update(other)
        return result

    def __sub__(self, other):
        result = Counter(self)
        result.subtract(other)
        return result


class defaultdict(dict):
    def __init__(self, default_factory=None, *args, **kwargs):
        self.default_factory = default_factory
        super().__init__(*args, **kwargs)

    def __missing__(self, key):
        if self.default_factory is None:
            raise KeyError(key)
        value = self.default_factory()
        self[key] = value
        return value


class OrderedDict(dict):
    def move_to_end(self, key, last=True):
        if key not in self:
            raise KeyError(key)
        value = self.pop(key)
        if last:
            self[key] = value
        else:
            items = list(self.items())
            self.clear()
            self[key] = value
            for item_key, item_value in items:
                self[item_key] = item_value

    def popitem(self, last=True):
        if not self:
            raise KeyError("dictionary is empty")
        key = list(self.keys())[-1 if last else 0]
        value = self.pop(key)
        return key, value

    def setdefault(self, key, default=None):
        if key not in self:
            self[key] = default
        return self[key]


class deque:
    def __init__(self, iterable=None, maxlen=None):
        if maxlen is not None and maxlen < 0:
            raise ValueError("maxlen must be non-negative")
        self._items = list(iterable) if iterable is not None else []
        self.maxlen = maxlen
        self._trim()

    def _trim(self):
        if self.maxlen is not None and len(self._items) > self.maxlen:
            self._items = self._items[-self.maxlen:] if self.maxlen else []

    def append(self, value):
        self._items.append(value)
        self._trim()

    def appendleft(self, value):
        self._items.insert(0, value)
        self._trim()

    def extend(self, iterable):
        self._items.extend(iterable)
        self._trim()

    def extendleft(self, iterable):
        for value in iterable:
            self.appendleft(value)

    def pop(self):
        if not self._items:
            raise IndexError("pop from an empty deque")
        return self._items.pop()

    def popleft(self):
        if not self._items:
            raise IndexError("pop from an empty deque")
        return self._items.pop(0)

    def clear(self):
        self._items.clear()

    def rotate(self, n=1):
        if not self._items:
            return
        n = n % len(self._items)
        if n:
            self._items = self._items[-n:] + self._items[:-n]

    def reverse(self):
        self._items.reverse()

    def count(self, value):
        return self._items.count(value)

    def remove(self, value):
        self._items.remove(value)

    def copy(self):
        return deque(self._items, self.maxlen)

    def __len__(self):
        return len(self._items)

    def __iter__(self):
        return iter(self._items)

    def __reversed__(self):
        return reversed(self._items)

    def __contains__(self, value):
        return value in self._items

    def __getitem__(self, index):
        return self._items[index]

    def __setitem__(self, index, value):
        self._items[index] = value

    def __delitem__(self, index):
        del self._items[index]

    def __bool__(self):
        return bool(self._items)

    def __repr__(self):
        return "deque(%r%s)" % (self._items, "" if self.maxlen is None else ", maxlen=%d" % self.maxlen)


def namedtuple(typename, field_names, defaults=None):
    if isinstance(field_names, str):
        fields = field_names.replace(",", " ").split()
    else:
        fields = list(field_names)

    class _Tuple(tuple):
        _fields = tuple(fields)
        _field_defaults = {}

        def __new__(cls, *args, **kwargs):
            values = list(args)
            if len(values) > len(cls._fields):
                raise TypeError("Expected %d arguments, got %d" % (len(cls._fields), len(values)))
            for name in cls._fields[len(values):]:
                if name in kwargs:
                    values.append(kwargs.pop(name))
                elif name in cls._field_defaults:
                    values.append(cls._field_defaults[name])
                else:
                    raise TypeError("Missing required argument: %s" % name)
            if kwargs:
                raise TypeError("Unexpected keyword argument: %s" % next(iter(kwargs)))
            return tuple.__new__(cls, values)

        def _asdict(self):
            return dict(zip(self._fields, self))

        def _replace(self, **kwargs):
            values = list(self)
            for key, value in kwargs.items():
                if key not in self._fields:
                    raise ValueError("Unknown field: %s" % key)
                values[self._fields.index(key)] = value
            return self.__class__(*values)

        def __getattr__(self, name):
            if name in self._fields:
                return self[self._fields.index(name)]
            raise AttributeError(name)

        def __repr__(self):
            return "%s(%s)" % (self.__class__.__name__, ", ".join("%s=%r" % item for item in zip(self._fields, self)))

    _Tuple.__name__ = str(typename)
    _Tuple.__qualname__ = str(typename)
    if defaults is not None:
        if not isinstance(defaults, (tuple, list)):
            defaults = (defaults,)
        _Tuple._field_defaults = dict(zip(fields[len(fields) - len(defaults):], defaults))
    _Tuple.__new__.__defaults__ = tuple(defaults or ())
    return _Tuple


class ChainMap:
    def __init__(self, *maps):
        self.maps = list(maps) if maps else [{}]

    def __getitem__(self, key):
        for mapping in self.maps:
            if key in mapping:
                return mapping[key]
        raise KeyError(key)

    def __setitem__(self, key, value):
        self.maps[0][key] = value

    def __delitem__(self, key):
        del self.maps[0][key]

    def get(self, key, default=None):
        try:
            return self[key]
        except KeyError:
            return default

    def __contains__(self, key):
        return any(key in mapping for mapping in self.maps)

    def __iter__(self):
        seen = set()
        for mapping in self.maps:
            for key in mapping:
                if key not in seen:
                    seen.add(key)
                    yield key

    def __len__(self):
        return len(set().union(*[mapping.keys() for mapping in self.maps])) if self.maps else 0

    def keys(self):
        return list(self)

    def values(self):
        return [self[key] for key in self]

    def items(self):
        return [(key, self[key]) for key in self]

    def new_child(self, mapping=None):
        return ChainMap(mapping or {}, *self.maps)

    @property
    def parents(self):
        return ChainMap(*self.maps[1:])


class UserDict(dict):
    def __init__(self, *args, **kwargs):
        super().__init__()
        self.data = self
        if args or kwargs:
            self.update(*args, **kwargs)


class UserList(list):
    def __init__(self, initlist=None):
        super().__init__(initlist or [])


class UserString(str):
    def __new__(cls, value=""):
        return super().__new__(cls, str(value))
    @property
    def data(self):
        return self
