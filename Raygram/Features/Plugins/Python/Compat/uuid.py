"""UUID helper compatible with the common uuid.uuid4() plugin call."""
from raygram import rg


class UUID:
    def __init__(self, value):
        self.value = str(value)

    def __str__(self):
        return self.value

    @property
    def hex(self):
        return self.value.replace("-", "")

    def __repr__(self):
        return "UUID('%s')" % self.value


def uuid4():
    return UUID(rg.utils.uuid())
