# eshOS

- To ship a change to installed machines (a new update or release), follow
  [the eshos-release skill](.agents/skills/eshos-release/SKILL.md).
- To publish a rebuilt installer ISO to Hugging Face, follow
  [the eshos-iso-deploy skill](.agents/skills/eshos-iso-deploy/SKILL.md).
- Commit or push only when the user asks: a pushed release script runs as root
  on every install.
- Every push must go to both the GitHub repository (`origin`) and the GitLab one
  (`gitlab`), and both must end on the same commit. The
  [skill](.agents/skills/eshos-release/SKILL.md) shows how.

The design is in [SPEC.md](SPEC.md).

## Build and test

```bash
tools/build.sh           # builds out/eshos-<date>-x86_64.iso
tools/test-install.sh    # installs it in a test machine, then checks the desktop
tools/boot-test.sh       # checks that installed disk again (--keep leaves it on)
tools/run-vm.sh          # opens the ISO in a window, with an empty disk
tools/run-vm.sh disk     # boots what you installed there
```

Everything runs in virtual machines: no root, and the computer's disks are not
touched. The first build downloads Arch's live system and packages into
`~/.cache/eshos`. The test machine's password is `test1234`; screenshots and the
report land in `out/test/`.

## Layout

| Path | What |
|---|---|
| `image/packages*.txt`, `image/aur.list`, `image/pkgs/` | What the installed system holds |
| `image/overlay/` | Base system files |
| `desktop/bin/` | `eshos-*` commands |
| `desktop/default/notch-bin/` | What turns a command's questions into notch screens |
| `desktop/shell/` | The Quickshell shell; `addons/` holds the notch and lock screen |
| `desktop/default/` | Defaults: Hyprland, menu, theme templates, login screen |
| `desktop/root/` | Files copied onto `/` |
| `desktop/skel/` | What a new account starts with |
| `desktop/themes/`, `assets/` | Themes, hand-added fonts, icon and cursor themes |
| `iso/` | The live system holding the installer |

The ISO carries a finished system as a compressed btrfs image. The installer
(`iso/airootfs/usr/local/bin/eshos-install`) partitions and encrypts the disk,
writes the image, grows it to fit, sets up the Limine boot loader and creates
the account, without a network.
