#!/usr/bin/env python3
"""Signs a Hailstone add-on manifest (hailstone-addon.txt) with an Ed25519 key.

Hailstone checks a manifest with Ed25519: its `signature` line signs every byte before it,
including the `key` line (the public key, 64 hex digits) and that line's newline. That is what
Hailstone's own hailstone_sign writes; this script writes the same two lines with Python's
`cryptography` package, so no client build is needed. Its key file is a PKCS#8 PEM file, not
hailstone_sign's format, so sign every release with this script and the same key.

    python tools/sign_manifest.py keygen  <secret-key-file>
    python tools/sign_manifest.py pubkey  <secret-key-file>
    python tools/sign_manifest.py sign    <secret-key-file> <hailstone-addon.txt>
    python tools/sign_manifest.py verify  <hailstone-addon.txt> [--key HEX] [--dir FOLDER]
    python tools/sign_manifest.py release <tag> <secret-key-file>

`release` needs the GitHub CLI (gh), run inside this repository: it downloads the tag's
manifest and zip, signs the manifest, checks it against the zip, uploads it in place of the
unsigned one, publishes the release if it is still a draft, and checks what GitHub then serves.

Keep the secret key out of this repository and back it up. Players' clients refuse an update
signed with another key, so a lost key means everyone has to reinstall.
"""

import argparse
import hashlib
import os
import subprocess
import sys
import tempfile

try:
    from cryptography.exceptions import InvalidSignature
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric.ed25519 import (
        Ed25519PrivateKey,
        Ed25519PublicKey,
    )
except ImportError:
    sys.exit("This needs Python's cryptography package: python -m pip install cryptography")

MANIFEST = "hailstone-addon.txt"
HEADER = "hailstone-addon 1"


def fail(msg):
    sys.exit("error: " + msg)


def load_secret(path):
    with open(path, "rb") as f:
        key = serialization.load_pem_private_key(f.read(), password=None)
    if not isinstance(key, Ed25519PrivateKey):
        fail(path + " is not an Ed25519 key")
    return key


def public_hex(secret):
    raw = secret.public_key().public_bytes(
        serialization.Encoding.Raw, serialization.PublicFormat.Raw
    )
    return raw.hex()


def lines_of(data):
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        fail("the manifest is not UTF-8 text")
    if "\r" in text:
        fail("the manifest has CR line endings; Hailstone's are LF")
    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    if not lines or lines[0] != HEADER:
        fail("not a Hailstone add-on manifest (no '" + HEADER + "' first line)")
    return lines


def sign_bytes(secret, data):
    """The manifest with its key and signature lines (any old ones replaced)."""
    lines = lines_of(data)
    while lines and lines[-1].startswith(("key ", "signature ")):
        lines.pop()
    if any(l.startswith(("key ", "signature ")) for l in lines):
        fail("the manifest has a key or signature line before its end")
    body = "\n".join(lines + ["key " + public_hex(secret)]) + "\n"
    signature = secret.sign(body.encode("utf-8"))
    return (body + "signature " + signature.hex() + "\n").encode("utf-8")


def check(data, want_key=None, folder=None):
    """Returns the manifest's key if its signature holds (and, given a folder, its packages
    match the files there); exits with the reason otherwise."""
    lines = lines_of(data)
    if len(lines) < 3 or not lines[-1].startswith("signature ") or not lines[-2].startswith("key "):
        fail("not signed: the last two lines must be 'key' and 'signature'")
    key_hex = lines[-2].split()[1].lower()
    sig_hex = lines[-1].split()[1].lower()
    if want_key and key_hex != want_key.lower():
        fail("signed with " + key_hex + ", not the expected " + want_key.lower())
    body = ("\n".join(lines[:-1]) + "\n").encode("utf-8")
    try:
        Ed25519PublicKey.from_public_bytes(bytes.fromhex(key_hex)).verify(bytes.fromhex(sig_hex), body)
    except (InvalidSignature, ValueError):
        fail("the signature does not match the manifest")
    if folder:
        packages = [l.split() for l in lines if l.startswith("package ")]
        if not packages:
            fail("the manifest names no package")
        for _, _platform, size, sha, name in packages:
            path = os.path.join(folder, name)
            if not os.path.isfile(path):
                fail("package " + name + " is not beside the manifest")
            with open(path, "rb") as f:
                blob = f.read()
            if len(blob) != int(size) or hashlib.sha256(blob).hexdigest() != sha.lower():
                fail("package " + name + " does not match the manifest's size and hash")
    return key_hex


def gh(*args, capture=False):
    try:
        done = subprocess.run(["gh", *args], check=True, text=True,
                              capture_output=capture)
    except FileNotFoundError:
        fail("the GitHub CLI (gh) is not installed")
    except subprocess.CalledProcessError as e:
        fail("gh " + " ".join(args) + " failed" + (": " + e.stderr.strip() if e.stderr else ""))
    return done.stdout if capture else None


def download(tag, folder):
    gh("release", "download", tag, "--pattern", MANIFEST, "--pattern", "*.zip", "--dir", folder)
    path = os.path.join(folder, MANIFEST)
    if not os.path.isfile(path):
        fail("release " + tag + " has no " + MANIFEST)
    return path


def cmd_keygen(args):
    if os.path.exists(args.secret):
        fail(args.secret + " already exists; a signing key is never overwritten")
    folder = os.path.dirname(os.path.abspath(args.secret))
    os.makedirs(folder, exist_ok=True)
    key = Ed25519PrivateKey.generate()
    pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                            serialization.NoEncryption())
    fd = os.open(args.secret, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "wb") as f:
        f.write(pem)
    print(public_hex(key))


def cmd_pubkey(args):
    print(public_hex(load_secret(args.secret)))


def cmd_sign(args):
    secret = load_secret(args.secret)
    with open(args.manifest, "rb") as f:
        signed = sign_bytes(secret, f.read())
    check(signed, public_hex(secret), os.path.dirname(os.path.abspath(args.manifest)))
    with open(args.manifest, "wb") as f:
        f.write(signed)
    print("signed " + args.manifest + " with " + public_hex(secret))


def cmd_verify(args):
    with open(args.manifest, "rb") as f:
        key = check(f.read(), args.key, args.dir)
    print("good signature by " + key + (" and packages match" if args.dir else ""))


def cmd_release(args):
    secret = load_secret(args.secret)
    pub = public_hex(secret)
    with tempfile.TemporaryDirectory() as tmp:
        path = download(args.tag, tmp)
        with open(path, "rb") as f:
            signed = sign_bytes(secret, f.read())
        check(signed, pub, tmp)
        with open(path, "wb") as f:
            f.write(signed)
        gh("release", "upload", args.tag, path, "--clobber")
    if gh("release", "view", args.tag, "--json", "isDraft", "--jq", ".isDraft",
          capture=True).strip() == "true":
        gh("release", "edit", args.tag, "--draft=false")
    with tempfile.TemporaryDirectory() as tmp:
        with open(download(args.tag, tmp), "rb") as f:
            check(f.read(), pub, tmp)
    print(args.tag + ": signed with " + pub + ", published, and checked as GitHub serves it")


def main():
    p = argparse.ArgumentParser(description="Sign Hailstone add-on manifests (Ed25519).")
    sub = p.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("keygen", help="make a new secret key file and print its public key")
    s.add_argument("secret")
    s.set_defaults(fn=cmd_keygen)
    s = sub.add_parser("pubkey", help="print a secret key file's public key")
    s.add_argument("secret")
    s.set_defaults(fn=cmd_pubkey)
    s = sub.add_parser("sign", help="sign a manifest in place")
    s.add_argument("secret")
    s.add_argument("manifest")
    s.set_defaults(fn=cmd_sign)
    s = sub.add_parser("verify", help="check a manifest's signature")
    s.add_argument("manifest")
    s.add_argument("--key", help="the public key it must be signed with")
    s.add_argument("--dir", help="also check the packages in this folder")
    s.set_defaults(fn=cmd_verify)
    s = sub.add_parser("release", help="sign and publish a GitHub release's manifest (needs gh)")
    s.add_argument("tag")
    s.add_argument("secret")
    s.set_defaults(fn=cmd_release)
    args = p.parse_args()
    args.fn(args)


if __name__ == "__main__":
    main()
