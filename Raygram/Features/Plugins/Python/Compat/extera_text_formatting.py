"""Portable text formatting helper for extera_utils.text_formatting."""
from raygram import rg


def parse_text(text, parse_mode="Markdown", is_caption=False):
    value = str(text)
    mode = (parse_mode or "").lower()
    if mode == "markdown":
        try:
            parsed = rg.format.parseMarkdown(value)
            if parsed is not None:
                data = parsed
                message = data.text if hasattr(data, "text") else data["text"]
                entities = data.entities if hasattr(data, "entities") else data["entities"]
                return {"message": message, "entities": entities or []}
        except Exception:
            pass
        plain = value
        for token in ("**", "__", "~~", "`", "*", "_"):
            plain = plain.replace(token, "")
        return {"message": plain, "entities": []}
    if mode == "html":
        # No DOM/HTML entity parser is available in JavaScriptCore. Keep plain
        # text rather than silently sending raw markup.
        result = value
        for tag in ("<b>", "</b>", "<i>", "</i>", "<u>", "</u>", "<s>", "</s>",
                    "<code>", "</code>", "<pre>", "</pre>", "<blockquote>", "</blockquote>"):
            result = result.replace(tag, "")
        return {"message": result, "entities": []}
    return {"message": value, "entities": []}
