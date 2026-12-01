#!/usr/bin/env python3
"""Session clipboard history. Only this process writes the history store."""
import argparse
import asyncio
import ctypes as c
from dataclasses import dataclass
import errno
import fcntl
import hashlib
import os
from pathlib import Path
import re
import secrets
import shutil
import signal
import sys
import tempfile
import time

IMAGES = dict(zip(("image/png", "image/webp", "image/jpeg", "image/gif", "image/bmp"),
                  ("png", "webp", "jpg", "gif", "bmp")))
TEXT = {"text/plain;charset=utf-8", "text/plain", "UTF8_STRING", "STRING", "TEXT"}
ID = re.compile(r"[0-9]+_[0-9a-f]+")
HASH = re.compile(r"[0-9a-f]{64}")
TRANSFER_TIMEOUT = 3


def atomic_write(path, data):
    fd, tmp = tempfile.mkstemp(prefix=".clipboard-", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(data)
        os.replace(tmp, path)
    finally:
        Path(tmp).unlink(missing_ok=True)


@dataclass
class Item:
    id: str
    kind: str
    mime: str
    size: int
    timestamp: int
    digest: str
    width: int
    height: int
    preview: str

    @classmethod
    def parse(cls, line):
        i, kind, mime, size, ts, digest, w, h, preview = line.split("\t", 8)
        if not ID.fullmatch(i) or not HASH.fullmatch(digest):
            raise ValueError("invalid clip ID or hash")
        if not ((kind == "text" and mime in TEXT) or (kind == "image" and mime in IMAGES)):
            raise ValueError("invalid clip type")
        return cls(i, kind, mime, int(size), int(ts), digest, int(w or 0), int(h or 0), preview)

    def line(self):
        return "\t".join(map(str, vars(self).values())) + "\n"


class History:
    def __init__(self, root, max_items, max_bytes):
        self.root = root
        self.max_items, self.max_bytes = max_items, max_bytes
        self.items = []
        self.current = ""
        self.seq = self.read_number("seq")
        try:
            index = (root / "index.tsv").read_text(errors="replace")
        except FileNotFoundError:
            index = ""
        for line in index.split("\n"):
            try:
                item = Item.parse(line)
                if self.path(item).is_file():
                    self.items.append(item)
            except ValueError:
                continue

    def read_number(self, name):
        try:
            return int((self.root / name).read_text())
        except (FileNotFoundError, ValueError):
            return 0

    def path(self, item):
        return self.root / "items" / f"{item.id}.{IMAGES.get(item.mime, 'txt')}"

    def commit(self, items):
        kept = items[:self.max_items]
        kept_ids = {item.id for item in kept}
        removed = {item.id: item for item in [*self.items, *items] if item.id not in kept_ids}
        atomic_write(self.root / "index.tsv", "".join(item.line() for item in kept).encode())
        self.items = kept
        for item in removed.values():
            self.path(item).unlink(missing_ok=True)
            (self.root / "thumbs" / f"{item.id}.png").unlink(missing_ok=True)
        self.mark_current(self.current if any(i.digest == self.current for i in kept) else "")
        self.seq += 1
        atomic_write(self.root / "seq", f"{self.seq}\n".encode())

    def mark_current(self, digest):
        self.current = digest
        atomic_write(self.root / "current.hash", (digest + "\n").encode())

    def capture(self, mime, data):
        if not data or len(data) > self.max_bytes or mime not in IMAGES and mime not in TEXT:
            return
        if mime in TEXT and not data.decode("latin1" if mime == "STRING" else "utf-8", "replace").strip():
            return
        digest = hashlib.sha256(data).hexdigest()
        kind = "image" if mime in IMAGES else "text"
        now = int(time.time())
        # MIME is part of the identity: a byte string offered as text must not
        # later be restored as an image (or vice versa).
        item = next((i for i in self.items if (i.digest, i.mime) == (digest, mime)), None)
        if item is None:
            if kind == "image":
                preview = f"{IMAGES[mime].upper()} image"
            else:
                text = data[:2048].decode("latin1" if mime == "STRING" else "utf-8", "replace")
                preview = " ".join("".join(ch if ch.isprintable() else " " for ch in text).split())[:180]
            item = Item(f"{now}_{secrets.token_hex(8)}", kind, mime, len(data), now, digest, 0, 0, preview)
            atomic_write(self.path(item), data)
        else:
            item.timestamp = now
        self.current = digest
        self.commit([item, *(i for i in self.items if i.id != item.id)])
        return item

    def find(self, clip_id):
        return next((item for item in self.items if item.id == clip_id), None)


RECEIVE = c.CFUNCTYPE(None, c.c_char_p, c.c_int)
SEND = c.CFUNCTYPE(None, c.c_int)
CANCEL = c.CFUNCTYPE(None)


async def fd_ready(fd, writing=False):
    loop = asyncio.get_running_loop()
    future = loop.create_future()
    add = loop.add_writer if writing else loop.add_reader
    remove = loop.remove_writer if writing else loop.remove_reader

    def ready():
        remove(fd)
        if not future.done():
            future.set_result(None)

    add(fd, ready)
    try:
        await future
    finally:
        remove(fd)


class Wayland:
    def __init__(self, library, history, stop):
        self.lib = c.CDLL(library, use_errno=True)
        self.lib.ht_clip_open.argtypes = [c.c_char_p, RECEIVE, SEND, CANCEL]
        self.lib.ht_clip_open.restype = c.c_void_p
        for fn in ("fd", "dispatch", "flush", "copy", "close"):
            getattr(self.lib, f"ht_clip_{fn}").argtypes = [c.c_void_p] + ([c.c_char_p] if fn == "copy" else [])
        self.lib.ht_clip_close.restype = None
        self.loop = asyncio.get_running_loop()
        self.history = history
        self.stop = stop
        self.capture = None
        self.source_data = None
        self.tasks = set()
        self.thumbnails = set()
        self.magick = shutil.which("magick")
        self.callbacks = RECEIVE(self.receive), SEND(self.send), CANCEL(self.cancel)
        marker = f"application/x-ht-shell-clipboard-{secrets.token_hex(12)}".encode()
        self.ctx = self.lib.ht_clip_open(marker, *self.callbacks)
        if not self.ctx:
            raise RuntimeError("compositor does not expose ext-data-control-v1 or a seat")
        self.fd = self.lib.ht_clip_fd(self.ctx)
        self.loop.add_reader(self.fd, self.dispatch)
        self.flush()

    def dispatch(self):
        if self.lib.ht_clip_dispatch(self.ctx) < 0:
            self.stop.set()
            return
        self.flush()

    def flush(self):
        if self.lib.ht_clip_flush(self.ctx) >= 0:
            self.loop.remove_writer(self.fd)
        elif c.get_errno() == errno.EAGAIN:
            self.loop.add_writer(self.fd, self.flush)
        else:
            self.stop.set()

    def transfer(self, fd, action):
        # The done callback owns the fd, even if the task is cancelled before it runs.
        task = self.loop.create_task(action)
        self.tasks.add(task)

        def done(finished):
            os.close(fd)
            self.tasks.discard(finished)
            if not finished.cancelled() and (error := finished.exception()):
                print(f"ht-clipboardd: transfer failed: {error}", file=sys.stderr)

        task.add_done_callback(done)
        return task

    def receive(self, mime, fd):
        if fd < 0:
            if fd == -1 and self.history.current:
                self.loop.call_soon(self.history.mark_current, "")
            return
        if self.capture is not None and not self.capture.done():
            self.capture.cancel()
        self.capture = self.transfer(fd, self.read_offer(mime.decode("ascii"), fd))

    async def read_offer(self, mime, fd):
        os.set_blocking(fd, False)
        data = bytearray()
        try:
            async with asyncio.timeout(TRANSFER_TIMEOUT):
                while len(data) <= self.history.max_bytes:
                    try:
                        chunk = os.read(fd, min(65536, self.history.max_bytes + 1 - len(data)))
                    except BlockingIOError:
                        await fd_ready(fd)
                        continue
                    if not chunk:
                        item = self.history.capture(mime, data)
                        if (item and item.kind == "image" and item.width == 0 and self.magick
                                and len(self.thumbnails) < 2):
                            task = self.loop.create_task(self.thumbnail(item))
                            self.thumbnails.add(task)
                            task.add_done_callback(self.thumbnails.discard)
                        return
                    data.extend(chunk)
        except TimeoutError:
            return

    async def thumbnail(self, item):
        # Decode only the advertised raster format, with bounded resources.
        thumb_dir = self.history.root / "thumbs"
        try:
            with tempfile.TemporaryDirectory(dir=thumb_dir) as work:
                output = Path(work) / "thumb.png"
                codec = "jpeg" if item.mime == "image/jpeg" else IMAGES[item.mime]
                proc = await asyncio.create_subprocess_exec(
                    self.magick, "-limit", "memory", "64MiB", "-limit", "map", "128MiB", "-limit", "disk", "0",
                    "-limit", "width", "16384", "-limit", "height", "16384", "-limit", "thread", "2",
                    f"{codec}:{self.history.path(item)}[0]", "-format", "%w %h", "-write", "info:-",
                    "-auto-orient", "-thumbnail", "180x110>", f"png:{output}",
                    stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL,
                )
                try:
                    raw, _ = await asyncio.wait_for(proc.communicate(), TRANSFER_TIMEOUT)
                finally:
                    if proc.returncode is None:
                        proc.kill()
                        await proc.wait()
                if proc.returncode or self.history.find(item.id) is None:
                    return
                w, h = map(int, raw.split())
                os.replace(output, thumb_dir / f"{item.id}.png")
                item.width, item.height = w, h
                item.preview = f"{IMAGES[item.mime].upper()} {w}x{h}"
                self.history.commit(self.history.items)
        except (OSError, TimeoutError, ValueError):
            return

    def send(self, fd):
        if self.source_data is None or len(self.tasks) >= 32:
            os.close(fd)
            return
        self.transfer(fd, self.write_offer(fd, memoryview(self.source_data)))

    @staticmethod
    async def write_offer(fd, data):
        os.set_blocking(fd, False)
        try:
            async with asyncio.timeout(TRANSFER_TIMEOUT):
                while data:
                    try:
                        data = data[os.write(fd, data):]
                    except BlockingIOError:
                        await fd_ready(fd, writing=True)
        except (BrokenPipeError, TimeoutError):
            return

    def cancel(self):
        self.source_data = None

    def copy(self, item):
        if self.stop.is_set() or not self.ctx or not 0 < item.size <= 100 * 1024 * 1024:
            return False
        with self.history.path(item).open("rb") as stream:
            data = stream.read(item.size + 1)
        if len(data) != item.size or self.lib.ht_clip_copy(self.ctx, item.mime.encode()) < 0:
            return False
        if self.capture is not None and not self.capture.done():
            self.capture.cancel()
        self.source_data = data
        self.flush()
        self.history.mark_current(item.digest)
        return not self.stop.is_set()

    async def close(self):
        self.loop.remove_reader(self.fd)
        self.loop.remove_writer(self.fd)
        self.lib.ht_clip_close(self.ctx)
        self.ctx = None
        tasks = self.tasks | self.thumbnails
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)


def limits(items, size):
    items, size = int(items), int(size)
    if items < 1 or size < 1:
        raise ValueError("clipboard limits must be positive")
    return items, size


def stop_legacy_watcher(root):
    """Retire only ht-shell's own watcher for this exact store, not cliphist."""
    pidpath = root / "watcher.pid"
    try:
        pid = int(pidpath.read_text())
        if pid <= 1:
            return
        process = os.pidfd_open(pid)
        try:
            args = Path(f"/proc/{pid}/cmdline").read_bytes().split(b"\0")
            if (len(args) > 3 and os.path.basename(args[0]) == b"wl-paste" and args[1] == b"--watch"
                    and os.path.basename(args[2]) == b"clipboard_watch.sh" and os.fsdecode(args[3]) == str(root)):
                signal.pidfd_send_signal(process, signal.SIGTERM)
                pidpath.unlink(missing_ok=True)
        finally:
            os.close(process)
    except (FileNotFoundError, ProcessLookupError, ValueError):
        pass


def prepare(root):
    for path in (root, root / "items", root / "thumbs"):
        path.mkdir(parents=True, exist_ok=True, mode=0o700)
        path.chmod(0o700)


async def serve(args):
    loop = asyncio.get_running_loop()
    stop = asyncio.Event()
    for sig in (signal.SIGINT, signal.SIGTERM):
        loop.add_signal_handler(sig, stop.set)
    root = args.store
    prepare(root)
    with (root / "daemon.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        sock = root / "daemon.sock"
        sock.unlink(missing_ok=True)
        # Verify the replacement can connect before retiring the old watcher.
        wayland = Wayland(args.library, None, stop)
        try:
            stop_legacy_watcher(root)
            # An already-running legacy capture can finish before we read its index.
            with (root / "store.lock").open("a") as legacy_lock:
                fcntl.flock(legacy_lock, fcntl.LOCK_EX)
                hist = History(root, *limits(args.items, args.bytes))
                hist.commit(hist.items)
            wayland.history = hist
        except BaseException:
            await wayland.close()
            raise

        async def command(reader, writer):
            ok = False
            line = b""
            try:
                line = await asyncio.wait_for(reader.readline(), 1)
                parts = [] if stop.is_set() else line.decode("ascii").split()
                if parts == ["ping"]:
                    ok = True
                elif parts == ["clear"]:
                    if wayland.capture is not None:
                        wayland.capture.cancel()
                    hist.commit([])
                    ok = True
                elif len(parts) == 2 and parts[0] in {"copy", "delete"}:
                    if item := hist.find(parts[1]):
                        if parts[0] == "copy":
                            ok = wayland.copy(item)
                        else:
                            hist.commit([i for i in hist.items if i.id != item.id])
                            ok = True
                elif len(parts) == 3 and parts[0] == "limits":
                    hist.max_items, hist.max_bytes = limits(*parts[1:])
                    if len(hist.items) > hist.max_items:
                        hist.commit(hist.items)
                    ok = True
            except (ValueError, OSError, TimeoutError):
                pass
            try:
                if line:
                    writer.write(b"ok\n" if ok else b"error\n")
                    await writer.drain()
            except OSError:
                pass
            finally:
                writer.close()

        try:
            server = await asyncio.start_unix_server(command, path=sock, limit=128)
            async with server:
                await stop.wait()
        finally:
            sock.unlink(missing_ok=True)
            await wayland.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("store", type=Path)
    parser.add_argument("library")
    parser.add_argument("items", type=int)
    parser.add_argument("bytes", type=int)
    os.umask(0o077)
    try:
        asyncio.run(serve(parser.parse_args()))
    except (OSError, RuntimeError, ValueError) as error:
        print(f"ht-clipboardd: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
