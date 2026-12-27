---
name: eshos-release
description: Create, edit, test or publish an eshOS update (a release script in updates/) so installed machines receive a change through the Update button. Use whenever the user asks for a new release, update or version of eshOS, wants a fix or change shipped to existing installs, or asks why an install does not get an update, even if they only say "push this to users".
---

# eshOS releases

**The ISO is not rebuilt for updates.** Everyone installs the 1.0 ISO, and
every later change reaches them as a release; editing the source alone reaches
nobody. Rebuild the ISO only when the owner asks (before anyone had installed it,
changes went straight into it). Machines change through
**release scripts**: one shell script per version in `updates/`, listed in
`updates/releases`. The Update button runs `eshos-update`, which snapshots the
system, runs each script the machine has not run yet (oldest first), and then
updates system, AUR and Flatpak packages. The runner is
`image/overlay/usr/lib/eshos/releases`; read it if behavior is unclear.

A pushed script runs **as root on every install**, unsigned. The owner chose
this to keep things simple, so do not add signing or keys. It also means:
commit or push only when the user asks for it.

**Every push goes to both GitHub and GitLab** (step 6), releases or not.

## The owner's taste comes first

eshOS is an opinionated system: it looks and behaves the way its owner likes it.
That comes before what would suit other people. It is open source so that anyone
who likes it can use it without maintaining a system of their own. So ship the
owner's choices as eshOS's defaults, and do not water them down to something
neutral. This does not relax the rule below or the one about publishing only
when asked.

## Never touch users' own files

A release may change **only the files eshOS itself ships**. It must not edit,
move, delete or overwrite anything a person created on their machine, unless the
owner of this repository (the person asking you for the release) explicitly
tells you to. People trust an update not to cost them their work.

- Home folders are off limits, including settings that began as a copy of
  eshOS's defaults, such as `~/.config`. They may hold the person's own edits.
- A new file whose path is already taken by something eshOS did not ship: leave
  theirs in place.
- In a system file eshOS ships, change only the lines the release is about.
- If a change cannot work without touching their files, stop and ask first.
  Say which files and what would happen to them. Permission covers that release
  only.
- This covers every route: the release script, and any command or service the
  release installs.

## Releases are permanent

A new install starts at 1.0 and runs **every** release in order. So never delete,
renumber or edit a published release, and write each one to work on a machine
that has the 1.0 ISO plus the releases before it, however old that ISO's
packages are.

## 1. Make the change in the source

Change the files under `desktop/` or `image/` first. The release is what
delivers that change.

## 2. Write the release

Pick the next version after the last line of `updates/releases` (after 1.0 comes 1.1).
**Never two digits after the dot:** after x.9 comes the next whole number
(after 2.9 comes 3.0, not 2.10). The owner requires this.
Run from the repository root:

```bash
python3 .agents/skills/eshos-release/scripts/release.py new 1.1 \
  --note "The clock shows seconds." \
  --file desktop/shell/path/to/File.qml \
  --file desktop/bin/eshos-example
```

This embeds the files with the right paths and permissions, adds the
`/usr/bin` links and boot image rebuild where the paths call for them, adds the
version to the list, and updates the version under the README's download
button, which always shows the latest release. Include `README.md` in the
release commit.

If the last release is **not yet pushed**, you may add to it instead of making
another: edit its script, or after editing an embedded source run
`release.py sync <version>`. A **pushed** release is never edited, because
machines that ran it will not run it again; make a new one.

To mark a release as important (a security or can't-boot fix), add the line
`# important: <version>` above the versions in `updates/releases`. Machines announce
it and color the Update button. Keep the line exactly in
that form: older machines read it as a comment, and any other change to a version
line breaks their updates.

## 3. Add what copying files does not do

Append commands to the script by hand for these. Compare with
`image/build-image.sh` and `iso/airootfs/usr/local/bin/eshos-install`, which do
the same work for new installs.

| Change | Step in the release script |
|---|---|
| `desktop/skel/` (defaults for accounts) | It reaches new accounts only. Leave existing homes alone; ask first if they need the change. |
| A setting the installer or image build writes, such as `/boot/limine.conf` or a `sed` on `/etc` | Make the same edit on the installed file |
| A deleted or renamed file | `rm -f` the old path, and its `/usr/bin` link |
| A new Arch package | Add it to `image/packages*.txt`, and `pacman -Syu --needed --noconfirm name`. Never `-S` after a sync alone: partial upgrades break Arch. |
| An AUR or local package (`image/aur.list`, `image/pkgs/`) | Scripts run as root, where `makepkg` and `yay` refuse to build. Ask the user how to deliver it. |
| A systemd unit | `systemctl daemon-reload`, and `enable` it (user units: `systemctl --global enable`) |
| Boot splash or initramfs files | `eshos-update-boot-splash`. `eshos-boot-sync-initcpio` does nothing on eshOS and reports success. |
| Fonts or icons from `assets/` | Install to the paths in `image/build-image.sh`, then `fc-cache` or `gtk-update-icon-cache` |

A change to Pilot (`pilot/`) reaches nobody until `tools/build-pilot.sh` rebuilds the
binary and a release installs it, pinned as in 5.8 (`pin=`, `sum=`). `release.py check`
fails while the built binary has no release. The script must replace `/usr/bin/eshos-pilot`
with `mv`; the running daemon notices and restarts.

A change to the installer (`iso/`) reaches nobody unless the ISO is rebuilt.

## Rules a script must follow

- **Safe to run twice.** A failure leaves the version unchanged, and the whole
  script runs again at the next update. Check before appending to a file;
  replace files whole.
- **Root, no terminal, no questions.** Use `--noconfirm`. The working directory
  is a temporary folder, so use absolute paths.
- **Stop on errors.** Keep `set -euo pipefail`. Let a cosmetic step that may
  fail say so and continue, or it blocks every later update.
- **Protect the boot.** For a file the machine cannot start without, write a
  copy beside it, then `mv`.
- **If the owner allows a change in a home folder,** make it as that account
  (`runuser -u`), and change only an untouched default.
- **Stay small.** Each download has 30 seconds. For large files, download from
  a URL pinned to a commit and check its SHA-256.
- **No personal details or secrets.** The repository is public.
- The note lines at the top describe the change to the user. Keep them true.

## 4. Check

```bash
python3 .agents/skills/eshos-release/scripts/release.py check
python3 -B -m unittest tests/releases_test.py
```

`check` confirms the list, scripts, syntax, README and
`image/overlay/var/lib/eshos/version` agree, and that an
unpushed latest release still matches its sources. It cannot tell whether the
script works.

## 5. Try it in a virtual machine

Offer this before publishing; skip it if the user says they will test. It needs
the installed disk that `tools/test-install.sh` leaves in `~/.cache/eshos`.
Work on a copy so the original keeps its old version:

```bash
# bash
lab=$(mktemp -d ~/.cache/eshos/lab.XXXXXX)
qemu-img create -q -f qcow2 -b ~/.cache/eshos/test.qcow2 -F qcow2 "$lab/test.qcow2"
cp ~/.cache/eshos/test-vars.fd ~/.cache/eshos/key ~/.cache/eshos/key.pub "$lab/"
ESHOS_CACHE=$lab tools/boot-test.sh --keep      # about 10 minutes, leaves SSH on 2232

repo=$PWD; ESHOS_CACHE=$lab; source tools/vm.sh
tar -C updates -cf - . | ssh_vm 2232 'mkdir -p /root/feed && tar -C /root/feed -xf -'
ssh_vm 2232 'bash -s' <.agents/skills/eshos-release/scripts/serve-feed.sh
ssh_vm 2232 'systemd-run --wait --collect --unit=eshos-release-update /usr/lib/eshos/releases apply;
  journalctl -u eshos-release-update --no-pager -o cat | tail -30; cat /var/lib/eshos/version'
```

Then confirm the change itself, not only the exit status: compare the files,
run the new script a second time, reboot and look. `tools/vm.sh` has `shot` and
`monitor` for the guest's screen. Only photograph the virtual machine, never the
user's own screen. Shut the machine down and delete `$lab` afterwards.

## 6. Publish, when the user asks

1. Review `git status` and the diff. A push to `updates/` goes live to every
   install, so include nothing unfinished: list only releases that are ready.
2. Check the commit author is the repository's own setting (a GitHub no-reply
   address), not a personal name or email.
3. Commit, then push `main` to **both repositories. You must do both**:
   `eshos.eshayat.com` can be switched to either, so they have to match.

   ```bash
   git push origin main    # github.com/ESHAYAT102/eshOS
   git push gitlab main    # gitlab.eshayat.com/eshayat/eshos
   git fetch --all --quiet && git rev-parse main origin/main gitlab/main
   ```

   The three commit IDs must be identical. Push to GitLab over SSH, because large
   pushes fail over its web address. On the owner's computer the `gitlab` remote
   is `gitlab-homelab:eshayat/eshos.git`; if it is missing, add it. If either
   push fails, say which, and do not report the change as published.
4. After a few minutes, confirm the live files:
   `curl -fsS "$(cat image/overlay/etc/eshos/update-url)/releases"`.

Machines read that address (`image/overlay/etc/eshos/update-url`). If the
repository is missing or private, they report that no releases are published.

## When an install does not get an update

- `/usr/lib/eshos/releases check` lists what is pending.
- `cat /var/lib/eshos/version` shows what the machine has completed.
- `journalctl -u eshos-release-update` shows why a script failed.
- A gray Update button checks again when clicked.
