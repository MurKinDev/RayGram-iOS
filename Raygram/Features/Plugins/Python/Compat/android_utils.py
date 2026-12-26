"""iOS equivalents for portable exteraGram android_utils helpers."""
from browser import window
import raygram
from raygram import rg


def log(data):
    try:
        print(data)
    except Exception:
        pass


def run_on_ui_thread(func, delay=0):
    try:
        return window.setTimeout(func, max(0, int(delay or 0)))
    except Exception:
        try:
            func()
            return 0
        except Exception as error:
            log(error)
            return None


def copy_to_clipboard(text):
    try:
        rg.__background(rg.ui.copyToClipboard(str(text)))
    except Exception:
        pass


class R:
    def __init__(self, fn):
        self.fn = fn

    def run(self):
        return self.fn()

    def __call__(self):
        return self.fn()


class OnClickListener:
    def __init__(self, fn):
        self.fn = fn

    def __call__(self, view=None):
        return self.fn(view)


class OnLongClickListener:
    def __init__(self, fn):
        self.fn = fn

    def __call__(self, view=None):
        return bool(self.fn(view))
