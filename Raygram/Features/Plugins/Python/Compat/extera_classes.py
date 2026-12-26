"""extera_utils.classes compatibility: Java proxy helpers fail explicitly on iOS."""

_MESSAGE = "extera_utils.classes requires Android/Java subclassing and is not available on RayGram iOS"


class Base:
    def __init__(self, *args, **kwargs):
        self._args = args
        self._kwargs = kwargs


def java_subclass(*args, **kwargs):
    raise NotImplementedError(_MESSAGE + ": java_subclass")


def joverload(func):
    return func


def joverride(func):
    return func
