"""Portable log_utils compatible with exteraGram plugins."""
from raygram import rg


def log(data):
    try:
        rg.log(str(data))
    except Exception:
        print(data)


def debug(data):
    log(data)


def info(data):
    log(data)


def error(data):
    log(data)
