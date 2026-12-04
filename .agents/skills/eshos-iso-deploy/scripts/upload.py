#!/usr/bin/env python3
"""Replace the public eshOS ISO and checksum in one Hugging Face commit."""

import argparse
import hashlib
from pathlib import Path
import sys


REPO = "esh-ayat/eshos"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("iso", type=Path, help="Path to the verified installer ISO")
    parser.add_argument("--token-stdin", action="store_true", help="Read a write token from stdin")
    args = parser.parse_args()

    iso = args.iso.resolve()
    if not iso.is_file() or iso.stat().st_size == 0:
        parser.error("the ISO must be a nonempty file")
    token = sys.stdin.readline().strip() if args.token_stdin else None
    if args.token_stdin and not token:
        parser.error("stdin did not contain a token")

    try:
        from huggingface_hub import CommitOperationAdd, HfApi
    except ImportError:
        parser.error("install huggingface_hub in the Python environment used for this upload")

    api = HfApi(endpoint="https://huggingface.co", token=token)
    target = {"repo_id": REPO, "repo_type": "dataset", "revision": "main"}
    parent = api.repo_info(**target).sha
    size = iso.stat().st_size
    with iso.open("rb") as source:
        digest = hashlib.file_digest(source, "sha256").hexdigest()
    checksum = f"{digest}  eshos.iso\n"
    print(f"Uploading {size} bytes to {REPO}/main.", flush=True)
    print(checksum, end="", flush=True)

    commit = api.create_commit(
        **target,
        parent_commit=parent,
        commit_message="Publish updated eshOS installer ISO",
        operations=[
            CommitOperationAdd(path_in_repo="eshos.iso", path_or_fileobj=str(iso)),
            CommitOperationAdd(path_in_repo="eshos.iso.sha256", path_or_fileobj=checksum.encode("ascii")),
        ],
    )
    print(f"Published Hugging Face commit {commit.oid}.", flush=True)


if __name__ == "__main__":
    main()
