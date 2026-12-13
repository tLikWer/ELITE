#!/usr/bin/env python3
"""Optional, bounded, authenticated Codemagic cache of Bazel action results.

Only ciphertext goes in cache_paths. API/signing data can occur inside compiled
objects, so the raw disk cache must still be erased by elite.py cleanup.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile
import time
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "build-input/cache-python"))
MAGIC = b"ELITE-BAZEL-1\0"
CHUNK = 1024 * 1024
# Below Codemagic's 3 GB personal-workflow limit, including ZIP/encryption overhead.
MAX_ARCHIVE = 2_700_000_000
MAX_EXPANDED = 20 * 1024**3
MAX_FILES = 200_000
ENTRY = re.compile(r"(?:ac|cas)/[0-9a-f]{2}/[0-9a-f]{64}\Z")


def cache_key(env, versions, settings):
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.kdf.hkdf import HKDF
    secret = env.get("TELEGRAM_API_HASH", "").strip()
    if not re.fullmatch(r"[0-9a-fA-F]{32}", secret):
        raise ValueError("Cache key unavailable")
    # Rotate automatically for a different toolchain, application or API identity.
    context = json.dumps({"versions": versions, "bundle_id": settings["bundle_id"],
                          "api_id": env.get("TELEGRAM_API_ID", "").strip()},
                         sort_keys=True).encode()
    return HKDF(algorithm=hashes.SHA256(), length=32,
                salt=hashlib.sha256(context).digest(), info=MAGIC).derive(bytes.fromhex(secret))


def encrypt(source, destination, key):
    from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
    nonce = os.urandom(12)
    cipher = Cipher(algorithms.AES(key), modes.GCM(nonce)).encryptor()
    cipher.authenticate_additional_data(MAGIC)
    with source.open("rb") as reader, destination.open("wb") as writer:
        destination.chmod(0o600)
        writer.write(MAGIC + nonce)
        while block := reader.read(CHUNK):
            writer.write(cipher.update(block))
        writer.write(cipher.finalize())
        writer.write(cipher.tag)


def decrypt(source, destination, key):
    from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
    length = source.stat().st_size
    if not len(MAGIC) + 28 <= length <= MAX_ARCHIVE:
        raise ValueError("Invalid cache size")
    with source.open("rb") as reader, destination.open("wb") as writer:
        destination.chmod(0o600)
        if reader.read(len(MAGIC)) != MAGIC:
            raise ValueError("Unsupported cache format")
        nonce = reader.read(12)
        reader.seek(-16, os.SEEK_END)
        tag = reader.read(16)
        reader.seek(len(MAGIC) + 12)
        cipher = Cipher(algorithms.AES(key), modes.GCM(nonce, tag)).decryptor()
        cipher.authenticate_additional_data(MAGIC)
        remaining = length - len(MAGIC) - 28
        while remaining:
            block = reader.read(min(CHUNK, remaining))
            if not block:
                raise ValueError("Truncated cache")
            remaining -= len(block)
            writer.write(cipher.update(block))
        # Nothing reads the temporary plaintext until the authentication tag passes.
        writer.write(cipher.finalize())


def pack(cache, archive, max_bytes=MAX_ARCHIVE):
    candidates = []
    for namespace in ("ac", "cas"):
        for path in (cache / namespace).glob("*/*"):
            relative = path.relative_to(cache).as_posix()
            if ENTRY.fullmatch(relative) and not path.is_symlink() and not path.parent.is_symlink() and path.is_file():
                candidates.append((relative, path, path.stat()))
    # Keep the small action index first, then the most recently used content.
    # Missing blobs are ordinary Bazel cache misses, never reused partial outputs.
    candidates.sort(key=lambda item: (not item[0].startswith("ac/"), -item[2].st_mtime_ns))
    count = skipped = expanded = 0
    with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=1) as writer:
        for name, path, stat in candidates:
            # Reserve central-directory space, encryption header/tag, and DEFLATE
            # worst-case growth, so even incompressible data stays under the cap.
            reserve = 4096 + (count + 1) * 512 + stat.st_size // 1000
            if (count >= MAX_FILES or expanded + stat.st_size > MAX_EXPANDED
                    or writer.fp.tell() + stat.st_size + reserve > max_bytes):
                skipped += 1
                continue
            writer.write(path, name)
            expanded += stat.st_size
            count += 1
    archive.chmod(0o600)
    return {"files": count, "omitted_files": skipped, "expanded_bytes": expanded}


def unpack(archive, destination):
    with zipfile.ZipFile(archive) as reader:
        entries = reader.infolist()
        if len(entries) > MAX_FILES or sum(x.file_size for x in entries) > MAX_EXPANDED:
            raise ValueError("Cache exceeds extraction limits")
        names = set()
        for entry in entries:
            if (not ENTRY.fullmatch(entry.filename) or entry.filename in names
                    or (entry.external_attr >> 16) & 0o170000 not in (0, 0o100000)):
                raise ValueError("Unexpected cache entry")
            names.add(entry.filename)
        # Extract to a new private staging directory, never over existing paths.
        destination.mkdir(mode=0o700)
        for entry in entries:
            path = destination / entry.filename
            path.parent.mkdir(parents=True, exist_ok=True)
            with reader.open(entry) as source, path.open("xb") as target:
                shutil.copyfileobj(source, target, CHUNK)
            path.chmod(0o600)
    return len(entries)


def run(operation, root=ROOT, env=None, *, required=False):
    env = os.environ if env is None else env
    if env.get("ELITE_BAZEL_CACHE", "1") == "0":
        if required or operation == "check":
            raise ValueError("Cache disabled")
        print("Bazel cache disabled; using a clean build")
        return
    cache = root / "build-input/bazel-cache"
    persisted = root / "build-input/elite-ci-cache"
    sealed = persisted / "bazel-cache.aesgcm"
    private = root / "elite-private"
    # Release prepares this directory first and its EXIT trap always cleans it.
    if not private.is_dir():
        raise ValueError("Release private directory is missing")
    if operation == "restore" and not sealed.is_file():
        if required:
            raise ValueError("Prepared cache missing")
        print("Bazel cache: cold build (no saved cache yet)")
        return
    if operation == "save" and not cache.is_dir():
        if required:
            raise ValueError("Missing Bazel action data")
        print("Bazel cache: no action results to save")
        return
    key = cache_key(env, json.loads((root / "versions.json").read_text()),
                    json.loads((root / "elite/project.json").read_text()))
    if operation == "check":
        # Fail before a long preparation job if the crypto wheel is unavailable.
        from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
        Cipher(algorithms.AES(key), modes.GCM(os.urandom(12))).encryptor().finalize()
        print("Bazel cache encryption available")
        return
    started = time.monotonic()
    with tempfile.TemporaryDirectory(prefix="cache-", dir=private) as temporary:
        staging = Path(temporary)
        archive = staging / "cache.zip"
        if operation == "restore":
            if cache.exists():
                raise ValueError("Refusing to replace an existing disk cache")
            decrypt(sealed, archive, key)
            count = unpack(archive, staging / "unpacked")
            if required:
                check_contents(staging / "unpacked")
            cache.parent.mkdir(parents=True, exist_ok=True)
            (staging / "unpacked").rename(cache)
            report = {"files": count}
        else:
            if required:
                check_contents(cache)
            report = pack(cache, archive)
            pending = staging / "cache.aesgcm"
            encrypt(archive, pending, key)
            if pending.stat().st_size > MAX_ARCHIVE:
                raise ValueError("Encrypted cache exceeds storage budget")
            persisted.mkdir(parents=True, exist_ok=True)
            pending.replace(sealed)
        report.update(operation=operation, seconds=round(time.monotonic() - started, 2),
                      encrypted_bytes=sealed.stat().st_size)
        print("Bazel cache: " + json.dumps(report, sort_keys=True))


def check_contents(directory):
    for namespace in ("ac", "cas"):
        if not any(ENTRY.fullmatch(p.relative_to(directory).as_posix()) and p.is_file()
                   and not p.is_symlink() and not p.parent.is_symlink()
                   for p in (directory / namespace).glob("*/*")):
            raise ValueError("Incomplete Bazel cache")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=("restore", "save", "check"))
    parser.add_argument("--required", action="store_true", help="Stop rather than retry a cold build")
    args = parser.parse_args()
    try:
        run(args.operation, required=args.required)
    except Exception as exc:
        # Cache corruption, key rotation, missing wheel or storage trouble must not
        # turn a valid build red. Do not print exception data that may contain secrets.
        if args.required or args.operation == "check":
            raise SystemExit(f"Bazel cache {args.operation} failed ({type(exc).__name__}); stopping before a cold retry") from None
        print(f"Bazel cache {args.operation} skipped ({type(exc).__name__}); continuing without it")


if __name__ == "__main__":
    main()
