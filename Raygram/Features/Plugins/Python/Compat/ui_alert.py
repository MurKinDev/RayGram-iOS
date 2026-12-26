"""Portable AlertDialogBuilder facade backed by RayGram's native UI alert."""
from raygram import rg


class AlertDialogBuilder:
    ALERT_TYPE_MESSAGE = 0
    ALERT_TYPE_ITEMS = 1

    def __init__(self, *args, **kwargs):
        self._title = None
        self._message = None
        self._positive = None
        self._negative = None
        self._neutral = None

    def set_title(self, title):
        self._title = str(title)
        return self

    def set_message(self, message):
        self._message = str(message)
        return self

    def set_positive_button(self, text, callback=None):
        self._positive = (str(text), callback)
        return self

    def set_negative_button(self, text, callback=None):
        self._negative = (str(text), callback)
        return self

    def set_neutral_button(self, text, callback=None):
        self._neutral = (str(text), callback)
        return self

    def set_items(self, items, callback=None):
        self._items = (items, callback)
        return self

    def dismiss(self):
        return None

    def show(self):
        buttons = []
        callbacks = {}
        if self._positive:
            title, callback = self._positive
            buttons.append({"id": "positive", "title": title, "style": "default"})
            callbacks["positive"] = (callback, -1)
        if self._negative:
            title, callback = self._negative
            buttons.append({"id": "negative", "title": title, "style": "cancel"})
            callbacks["negative"] = (callback, -2)
        if self._neutral:
            title, callback = self._neutral
            buttons.append({"id": "neutral", "title": title, "style": "default"})
            callbacks["neutral"] = (callback, -3)
        if not buttons:
            buttons.append({"id": "ok", "title": "OK", "style": "default"})
        options = {"title": self._title, "message": self._message or "", "buttons": buttons}
        try:
            def on_done(choice):
                try:
                    selected = "" if choice is None else str(choice)
                    entry = callbacks.get(selected)
                    if entry is not None and callable(entry[0]):
                        entry[0](self, entry[1])
                except Exception as error:
                    print("Alert callback error: " + str(error))
            promise = rg.ui.alert(options)
            promise.then(on_done)
        except Exception as error:
            print("AlertDialogBuilder.show is unavailable: " + str(error))
        return self


AlertDialog = AlertDialogBuilder
