from raygram import rg


class BulletinHelper:
    @staticmethod
    def _show(text):
        try:
            rg.__background(rg.ui.bulletin(str(text)))
        except Exception:
            pass

    @staticmethod
    def show_info(text, *args, **kwargs):
        BulletinHelper._show(text)

    @staticmethod
    def show_error(text, *args, **kwargs):
        BulletinHelper._show(text)

    @staticmethod
    def show_success(text, *args, **kwargs):
        BulletinHelper._show(text)

    @staticmethod
    def show_neutral(text, *args, **kwargs):
        BulletinHelper._show(text)

    @staticmethod
    def show_simple(text, *args, **kwargs):
        BulletinHelper._show(text)

    @staticmethod
    def show_with_button(text, icon, button_text, on_click=None, *args, **kwargs):
        try:
            def chosen(choice):
                if str(choice) == "button" and callable(on_click):
                    on_click()
            rg.ui.alert({
                "title": None,
                "message": str(text),
                "buttons": [
                    {"id": "cancel", "title": "OK", "style": "cancel"},
                    {"id": "button", "title": str(button_text), "style": "default"},
                ],
            }).then(chosen)
        except Exception:
            BulletinHelper._show(text)
