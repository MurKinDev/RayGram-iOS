"""Android hook_utils compatibility: explicit errors instead of silent stubs."""

_MESSAGE = "hook_utils requires Android/Java reflection and is not available on RayGram iOS"


def find_class(name):
    raise NotImplementedError(_MESSAGE + ": find_class(" + str(name) + ")")


def get_private_field(obj, name):
    raise NotImplementedError(_MESSAGE + ": get_private_field(" + str(name) + ")")


def set_private_field(obj, name, value):
    raise NotImplementedError(_MESSAGE + ": set_private_field(" + str(name) + ")")


def find_method(*args, **kwargs):
    raise NotImplementedError(_MESSAGE + ": find_method")


def jarray(*args, **kwargs):
    raise NotImplementedError(_MESSAGE + ": jarray")
