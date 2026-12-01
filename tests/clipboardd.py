#!/usr/bin/env python3
"""Run from the project root: python3 -B tests/clipboardd.py."""
import hashlib
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "lib"))
from clipboardd import History, prepare  # noqa: E402


class HistoryTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        prepare(self.root)

    def test_legacy_index_keeps_payloads_and_thumbs(self):
        data = b"legacy\n"
        digest = hashlib.sha256(data).hexdigest()
        item = self.root / "items" / "123_4.txt"
        item.write_bytes(data)
        index = self.root / "index.tsv"
        index.write_bytes(f"123_4\ttext\ttext/plain\t7\t123\t{digest}\t0\t0\tlegacy\n".encode())
        (self.root / "seq").write_text("57\n")
        hist = History(self.root, 100, 64)
        hist.commit(hist.items)
        self.assertEqual(hist.path(hist.items[0]), item)
        self.assertEqual(item.read_bytes(), data)
        self.assertEqual(int((self.root / "seq").read_text()), 58)
        self.assertEqual(self.root.stat().st_mode & 0o777, 0o700)
        self.assertIsNotNone(History(self.root, 10, 3).find("123_4"))

    def test_dedup_preserves_mime_and_does_not_duplicate(self):
        hist = History(self.root, 100, 64)
        head = hist.capture("text/plain", b"alpha\n")
        hist.capture("text/plain", b"beta")
        hist.capture("text/plain", b"alpha\n")
        self.assertEqual(len(hist.items), 2)
        self.assertEqual(hist.items[0].id, head.id)
        self.assertEqual(hist.path(head).read_bytes(), b"alpha\n")
        hist.capture("image/png", b"alpha\n")
        self.assertEqual(len(hist.items), 3)
        self.assertEqual(hist.items[0].mime, "image/png")

    def test_mutations_retention_and_restore_dont_reorder(self):
        hist = History(self.root, 2, 10)
        first = hist.capture("image/png", b"first")
        thumb = self.root / "thumbs" / f"{first.id}.png"
        thumb.write_bytes(b"fake")
        second = hist.capture("text/plain", b"second")
        third = hist.capture("text/plain", b"third")
        self.assertEqual(hist.items, [third, second])
        self.assertFalse(hist.path(first).exists())
        self.assertFalse(thumb.exists())
        seq = hist.seq
        hist.mark_current(second.digest)
        self.assertEqual(hist.seq, seq)
        self.assertEqual(hist.items, [third, second])
        hist.commit([third])
        self.assertFalse(hist.path(second).exists())
        self.assertEqual(hist.current, "")
        hist.commit([])
        self.assertEqual(History(self.root, 2, 10).items, [])
        self.assertEqual(list((self.root / "items").iterdir()), [])

    def test_rejects_empty_unknown_or_oversized(self):
        hist = History(self.root, 10, 3)
        for mime, payload in [("text/plain", b"   "), ("text/plain", b"four"),
                              ("image/png", b""), ("application/octet-stream", b"abc")]:
            self.assertIsNone(hist.capture(mime, payload))
        item = hist.capture("text/plain", "é".encode())
        self.assertEqual(item.preview, "é")
        self.assertEqual(hist.path(item).stat().st_mode & 0o777, 0o600)


if __name__ == "__main__":
    unittest.main()
