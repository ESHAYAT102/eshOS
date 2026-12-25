"""Regression tests for Limine snapshot restore using directory-backed mocks."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest


RESTORE = Path(__file__).resolve().parents[1] / "desktop/bin/eshos-snapshot-restore"

MOCK = """#!/bin/bash
set -eu
case ${0##*/} in
  findmnt)
    case $2 in
      FSTYPE) echo btrfs ;;
      FSROOT) echo "$RUNNING" ;;
      *) echo /dev/mock ;;
    esac
    ;;
  mktemp)
    if [[ $* == *eshos-snapshot* ]]; then
      printf '%s\\n' "$FIXTURE/top"
    else
      exec /usr/bin/mktemp "$@"
    fi
    ;;
  mount)
    if [[ $1 == --bind ]]; then printf '%s\\n' "$2" > "$FIXTURE/bound"; fi
    ;;
  mountpoint) [[ $2 == "$FIXTURE/boot" || $2 == "$FIXTURE/top" ]] ;;
  umount|sync) ;;
  btrfs)
    case $2 in
      snapshot) /usr/bin/cp -a -- "$3" "$4" ;;
      delete) /usr/bin/rm -rf -- "$4" ;;
      *) exit 99 ;;
    esac
    ;;
  arch-chroot)
    stage=$(<"$FIXTURE/bound")
    [[ $(<"$FIXTURE/top/@/identity") == live && $(<"$FIXTURE/boot/vmlinuz-linux") == live-kernel ]]
    [[ $(<"$stage/vmlinuz-linux") == restored-kernel ]]
    case $2 in
      mkinitcpio)
        [[ $FAILURE != build ]] || exit 31
        if [[ $FAILURE == interrupt-build ]]; then kill -TERM "$PPID"; exit 0; fi
        echo restored-initramfs > "$stage/initramfs-linux.img"
        echo restored-fallback > "$stage/initramfs-linux-fallback.img"
        ;;
      eshos-boot-entries)
        [[ $FAILURE != menu ]] || exit 32
        echo restored-menu > "$stage/limine.conf"
        ;;
      *) exit 99 ;;
    esac
    ;;
  mv)
    if [[ $FAILURE == root && ${*: -2:1} == */next && ${*: -1} == "$FIXTURE/top/@" ]]; then
      exit 33
    fi
    if [[ $FAILURE == publish && ${*: -2:1} == */new/limine.conf ]]; then
      exit 34
    fi
    if [[ $FAILURE == keep && ${*: -2:1} == */next && ${*: -1} == */@before-restore ]]; then
      exit 35
    fi
    if [[ $INTERRUPT == publish && ${*: -2:1} == */new/vmlinuz-linux ]]; then
      /usr/bin/mv "$@"
      kill -TERM "$PPID"
      exit 0
    fi
    exec /usr/bin/mv "$@"
    ;;
  rmdir)
    [[ $1 == "$FIXTURE/top" ]] || exec /usr/bin/rmdir "$@"
    ;;
  sudo) exit 99 ;;
  *) exit 99 ;;
esac
"""


class SnapshotRestoreTest(unittest.TestCase):
    def restore(self, failure="", *, has_older=True, interrupt="", running="/@"):
        with tempfile.TemporaryDirectory() as directory:
            fixture = Path(directory)
            top = fixture / "top"
            boot = fixture / "boot"
            live = top / "@"
            older = top / "@before-restore"
            snapshot = top / "@snapshots/42/snapshot"
            modules = snapshot / "usr/lib/modules/fixture"
            commands = fixture / "bin"
            for path in (boot, live, snapshot / "boot", modules, commands):
                path.mkdir(parents=True)
            if has_older:
                older.mkdir()
                (older / "identity").write_text("older\n")
            (live / "identity").write_text("live\n")
            (snapshot / "identity").write_text("restored\n")
            (modules / "pkgbase").write_text("linux\n")
            (modules / "vmlinuz").write_text("restored-kernel\n")
            live_boot = {
                "vmlinuz-linux": "live-kernel\n",
                "initramfs-linux.img": "live-initramfs\n",
                "limine.conf": "live-menu\n",
                "unrelated": "keep\n",
            }
            for name, content in live_boot.items():
                (boot / name).write_text(content)

            mock = fixture / "mock"
            mock.write_text(MOCK)
            mock.chmod(0o755)
            for name in (
                "findmnt", "mount", "mountpoint", "umount", "sync", "btrfs",
                "arch-chroot", "mktemp", "mv", "rmdir", "sudo",
            ):
                (commands / name).symlink_to(mock)

            # Only redirect the privilege gate and fixed host paths. All mount,
            # kernel-build and subvolume operations must go through the mocks.
            script = RESTORE.read_text()
            script = script.replace('(( EUID == 0 )) || exec sudo "$(readlink -f "$0")" "$number"', ":")
            script = script.replace("boot=/boot", 'boot="$FIXTURE/boot"')
            script = script.replace(">/run/eshos-boot.lock", '>"$FIXTURE/boot.lock"')
            self.assertNotIn(">/run/", script)
            self.assertIn('boot="$FIXTURE/boot"', script)

            result = subprocess.run(
                ["/bin/bash", "-s", "--", "42"],
                input=script, text=True, capture_output=True, check=False,
                env={**os.environ, "FIXTURE": directory, "FAILURE": failure,
                     "INTERRUPT": interrupt, "RUNNING": running,
                     "PATH": f"{commands}:/usr/bin:/bin"},
            )
            if failure:
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertEqual((live / "identity").read_text(), "live\n")
                if has_older:
                    self.assertEqual((older / "identity").read_text(), "older\n")
                else:
                    self.assertFalse(older.exists())
                self.assertEqual({p.name: p.read_text() for p in boot.iterdir()}, live_boot)
            else:
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual((live / "identity").read_text(), "restored\n")
                # The running system is the one to keep, wherever it is by now.
                kept = "older\n" if running == "/@before-restore" else "live\n"
                self.assertEqual((older / "identity").read_text(), kept)
                self.assertEqual((boot / "vmlinuz-linux").read_text(), "restored-kernel\n")
                self.assertEqual((boot / "initramfs-linux.img").read_text(), "restored-initramfs\n")
                self.assertEqual((boot / "limine.conf").read_text(), "restored-menu\n")
                self.assertEqual((boot / "unrelated").read_text(), "keep\n")
            self.assertFalse(list(top.glob(".eshos-restore.*")))
            self.assertFalse(list(boot.glob(".eshos-restore.*")))

    def test_success(self):
        self.restore()

    def test_build_failure_leaves_live_files_in_place(self):
        self.restore("build")

    def test_menu_failure_leaves_live_files_in_place(self):
        self.restore("menu")

    def test_root_promotion_failure_restores_both_roots(self):
        self.restore("root")

    def test_publish_failure_restores_boot_files_and_both_roots(self):
        self.restore("publish")

    def test_publish_failure_without_an_older_restore(self):
        self.restore("publish", has_older=False)

    def test_success_without_an_older_restore(self):
        self.restore(has_older=False)

    def test_second_restore_before_a_restart_keeps_the_running_system(self):
        self.restore(running="/@before-restore")

    def test_second_restore_publish_failure_keeps_both_roots(self):
        self.restore("publish", running="/@before-restore")

    def test_keeping_the_replaced_root_fails(self):
        self.restore("keep")
        self.restore("keep", has_older=False)

    def test_interrupt_while_building_leaves_live_files_in_place(self):
        self.restore("interrupt-build")

    def test_interrupt_during_activation_does_not_stop_it_halfway(self):
        self.restore(interrupt="publish")


if __name__ == "__main__":
    unittest.main()
