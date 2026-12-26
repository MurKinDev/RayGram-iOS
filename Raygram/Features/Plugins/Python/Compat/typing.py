"""Small typing-compatible facade for exteraGram plugin annotations."""
TYPE_CHECKING = False
Any = object
AnyStr = object
Text = str
NoReturn = type(None)


class _Alias:
    def __init__(self, name):
        self.name = name

    def __getitem__(self, item):
        return self

    def __call__(self, *args, **kwargs):
        return None

    def __repr__(self):
        return self.name


List = _Alias("List")
Dict = _Alias("Dict")
Tuple = _Alias("Tuple")
Set = _Alias("Set")
FrozenSet = _Alias("FrozenSet")
Optional = _Alias("Optional")
Union = _Alias("Union")
Callable = _Alias("Callable")
Iterable = _Alias("Iterable")
Iterator = _Alias("Iterator")
Sequence = _Alias("Sequence")
Mapping = _Alias("Mapping")
MutableMapping = _Alias("MutableMapping")
MutableSequence = _Alias("MutableSequence")
Literal = _Alias("Literal")
Final = _Alias("Final")
ClassVar = _Alias("ClassVar")
Annotated = _Alias("Annotated")
Protocol = _Alias("Protocol")
TypedDict = _Alias("TypedDict")
Type = _Alias("Type")
Pattern = _Alias("Pattern")
Match = _Alias("Match")


def TypeVar(name, *args, **kwargs):
    return _Alias(str(name))


def cast(typ, value):
    return value


def overload(func):
    return func


class Generic:
    def __class_getitem__(cls, item):
        return cls
