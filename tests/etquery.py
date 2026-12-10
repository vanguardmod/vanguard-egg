#!/usr/bin/env python3
"""Tiny ET/Quake3 UDP query client for the CI smoke test.

    etquery.py [--host H] --port P getstatus
        prints the serverinfo as key=value lines, then one line per player
    etquery.py [--host H] --port P rcon PASSWORD COMMAND...
        prints the rcon reply (the server's console output for the command)

The password is read from the RCON_PASSWORD environment variable when the
PASSWORD argument is "-", so CI logs never show it.

Why not an existing tool: it would add a dependency for 40 lines of
protocol (out-of-band packets start with four 0xFF bytes).
"""

from __future__ import annotations

import argparse
import os
import socket
import sys

OOB = b"\xff\xff\xff\xff"


def query(host: str, port: int, payload: bytes, timeout: float = 3.0, tries: int = 3) -> bytes:
    """Send one OOB packet and collect every reply packet until a quiet gap.

    rcon replies longer than one packet arrive as several datagrams, so we
    keep reading until nothing arrives for a short while. A server that is
    busy loading a map (map_restart, per-map fun settings) does not answer
    for a moment, so an unanswered query is retried a few times.
    """
    for attempt in range(tries):
        try:
            return _query_once(host, port, payload, timeout)
        except TimeoutError:
            if attempt == tries - 1:
                raise SystemExit(f"no reply from {host}:{port}")
    raise AssertionError("unreachable")


def _query_once(host: str, port: int, payload: bytes, timeout: float) -> bytes:
    """One request/response round; raises TimeoutError without any reply."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.settimeout(timeout)
        sock.sendto(OOB + payload, (host, port))
        chunks: list[bytes] = []
        try:
            while True:
                data, _ = sock.recvfrom(65535)
                chunks.append(data)
                sock.settimeout(0.5)
        except socket.timeout:
            pass
    if not chunks:
        raise TimeoutError
    return b"".join(chunks)


def main() -> int:
    """Parse arguments and run getstatus or rcon."""
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, required=True)
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("getstatus")
    rc = sub.add_parser("rcon")
    rc.add_argument("password")
    rc.add_argument("command", nargs="+")
    args = ap.parse_args()

    if args.cmd == "getstatus":
        raw = query(args.host, args.port, b"getstatus")
        text = raw.decode("latin-1")
        lines = text.split("\n")
        # lines[0] = "\xff\xff\xff\xffstatusResponse", lines[1] = \k\v\k\v...
        parts = lines[1].split("\\")[1:] if len(lines) > 1 else []
        for key, value in zip(parts[0::2], parts[1::2]):
            print(f"{key}={value}")
        for player in lines[2:]:
            if player.strip():
                print(f"player {player}")
        return 0

    password = os.environ.get("RCON_PASSWORD", "") if args.password == "-" else args.password
    raw = query(args.host, args.port, f"rcon {password} {' '.join(args.command)}".encode())
    # Every packet starts with OOB + "print\n"; strip those markers.
    out = raw.replace(OOB + b"print\n", b"").decode("latin-1")
    sys.stdout.write(out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
