"""Per-user, encrypted checkpoints for reviewed Windows inference stages."""
from hashlib import sha256
from pathlib import Path
import sqlite3
import time

from .security import _win_dpapi_protect, _win_dpapi_unprotect


class GuideCheckpoints:
    def __init__(self, folder: Path, namespace: bytes):
        self.file = folder / "guide-checkpoints.sqlite3"
        self.namespace = namespace

    def key(self, prompt_key):
        return sha256(self.namespace + prompt_key).digest()

    def get(self, prompt_key):
        if not self.file.exists():
            return None
        try:
            with sqlite3.connect(self.file, timeout=0.2) as db:
                result = db.execute("SELECT body FROM stage WHERE id=? AND created>?",
                                    (self.key(prompt_key), int(time.time()) - 7*86400)).fetchone()
            if result:
                raw = _win_dpapi_unprotect(result[0])
                return raw.decode("utf8") if raw else None
        except (OSError, sqlite3.Error, UnicodeError):
            pass
        return None

    def put(self, prompt_key, text):
        raw = _win_dpapi_protect(text.encode("utf8"))
        if not raw:
            return
        try:
            self.file.parent.mkdir(parents=True, exist_ok=True)
            with sqlite3.connect(self.file, timeout=0.2) as db:
                db.execute("CREATE TABLE IF NOT EXISTS stage(id BLOB PRIMARY KEY, created INTEGER, body BLOB)")
                db.execute("INSERT OR REPLACE INTO stage VALUES(?,?,?)",
                           (self.key(prompt_key), int(time.time()), raw))
                db.execute("DELETE FROM stage WHERE created<?", (int(time.time()) - 7*86400,))
                db.execute("DELETE FROM stage WHERE rowid IN (SELECT rowid FROM stage ORDER BY created DESC LIMIT -1 OFFSET 768)")
        except (sqlite3.Error, OSError):
            pass
