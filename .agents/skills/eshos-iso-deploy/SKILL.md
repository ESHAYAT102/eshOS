---
name: eshos-iso-deploy
description: Publish or verify the eshOS installer ISO and SHA-256 on Hugging Face. Use when the owner asks to deploy an ISO change to the public download. Use eshos-release for updates installed through the Update button.
---

# Deploy the eshOS ISO

Publish the tested ISO to the existing public Hugging Face dataset `esh-ayat/eshos` on `main`. Keep the public filenames `eshos.iso` and `eshos.iso.sha256`. The GitHub and GitLab READMEs use [the branded download](https://eshos.eshayat.com/download) and [checksum](https://eshos.eshayat.com/download.sha256). The download redirect records starts for [the stats page](https://eshos.eshayat.com/count), so keep direct Hugging Face links out of the project READMEs. The eshOS link on the dataset card also points to the branded site.

## Prepare

1. Identify the exact ISO the owner wants to publish. A staged file is usually at `/home/eshayat/eshos-releases/eshos.iso` on `eshayat@homelab`. Use the machine that already holds the verified artifact. Compare the staged file with the build or remaster checksum before publishing. If a build is part of the request, use `tools/build.sh` or `tools/remaster.sh` as appropriate and verify it boots using the project’s VM tools.
2. Publish on the owner's authorization. Use an existing Hugging Face login with write access to the dataset, or request a write token through the secure secret tool. Pass the token through stdin or the runtime's `HF_TOKEN` environment. Keep it out of chat, command arguments, logs, and repository files.

## Publish

Run [the upload helper](scripts/upload.py) with Python 3.11 or newer and `huggingface_hub` installed. The helper calculates the ISO hash, uploads both files in one commit, and rejects a concurrent change to the dataset branch.

```bash
python3 .agents/skills/eshos-iso-deploy/scripts/upload.py path/to/verified.iso
```

On homelab, the previous upload used `~/eshos-releases/hf/venv/bin/python`. Check that it still exists. Copy only the helper there if the ISO is already on that machine. With a secret delivered as a file, use the helper's `--token-stdin` option and redirect stdin from the secret file. Wait for the upload to finish. If the connection drops or the commit result is unclear, inspect the public file metadata and checksum before retrying.

## Verify

- Compare the size and `lfs.oid` of `eshos.iso` from [the dataset file API](https://huggingface.co/api/datasets/esh-ayat/eshos/tree/main) with the size and SHA-256 printed by the helper. Comparing the public metadata avoids a second multi-gigabyte transfer.
- Resolve the branded download with `curl -fsSIL --max-time 20 https://eshos.eshayat.com/download` and check that it reaches Hugging Face and serves the expected ISO size. Use HEAD so verification does not inflate the counter.
- Fetch the branded checksum with `curl -fsSL --max-time 20 https://eshos.eshayat.com/download.sha256`. It must match the new hash and name `eshos.iso`. Allow for a short propagation delay. If the links continue to serve different files, report which link failed and the Hugging Face commit. The redirect is deployed from `~/work/get-eshayat/worker.js` on homelab. Stable filenames normally need no Worker redeploy.

Report the published dataset commit, checksum, and verification results. ISO publishing does not require a GitHub or GitLab commit or an eshOS update-feed release. Follow the repository's push instructions if a repository edit is also requested.
