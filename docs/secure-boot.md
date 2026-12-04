# Secure Boot on eshOS

eshOS installs with Secure Boot **off**. You can turn it on afterwards by
signing the boot files with keys of your own. This is optional.

It has been tested on one laptop (an HP EliteBook with AMD graphics). Firmware
differs between makers, so menu names on yours may too.

## Before you start

- Install eshOS first. The installer USB does not boot with Secure Boot on.
- Know your disk password.
- Know how to open your firmware (BIOS) setup, and where "restore factory
  Secure Boot keys" is. That is your way back.
- Dual booting Windows with BitLocker? Have the recovery key, as changing keys
  can make Windows ask for it.

## What it protects

Your computer checks that Limine, the boot loader, was signed by you. The
steps below do **not** make Limine check the boot menu or the initramfs, so
this is not complete protection against someone who can change your disk.

## 1. Create keys and sign the boot files

```bash
sudo pacman -Syu sbctl
sudo sbctl create-keys
sudo sbctl sign -s /boot/EFI/BOOT/BOOTX64.EFI
sudo sbctl sign -s /boot/vmlinuz-linux
```

If you installed another kernel, sign its `/boot/vmlinuz-...` file too.

## 2. Keep Limine signed after updates

An update to Limine puts an unsigned copy back. This hook signs it again:

```bash
sudo tee /etc/pacman.d/hooks/zz-sign-limine.hook >/dev/null <<'HOOK'
[Trigger]
Operation = Install
Operation = Upgrade
Type = Package
Target = limine

[Action]
Description = Signing Limine for Secure Boot...
When = PostTransaction
Exec = /usr/bin/sbctl sign /boot/EFI/BOOT/BOOTX64.EFI
HOOK
```

## 3. Clear the old keys in your firmware

```bash
systemctl reboot --firmware-setup
```

Find the Secure Boot settings and choose **Clear Secure Boot keys** (some call
it "Setup Mode"). Leave Secure Boot **off**, save, and boot eshOS.

On HP laptops, the option is greyed out until you turn off **Sure Start Secure
Boot Keys Protection** (under BIOS Sure Start). It may also need a BIOS
administrator password, and ask you to type a code on the next start.

## 4. Enroll your keys

Check that `sudo sbctl status` says Setup Mode is enabled, then:

```bash
sudo sbctl enroll-keys --microsoft --firmware-builtin
```

`--microsoft` keeps Microsoft's keys, which Windows and some hardware need.
**Do not leave it out.** `--firmware-builtin` keeps your maker's keys. On ASUS
and Gigabyte boards, leave `--firmware-builtin` out, as it can cause a Secure
Boot violation.

## 5. Turn Secure Boot on

Check that both boot files are listed as signed:

```bash
sudo sbctl verify
```

Then run `systemctl reboot --firmware-setup`, turn **Secure Boot** on, save and
boot. Do not clear or reset the keys this time.

Confirm it worked:

```bash
bootctl status | grep "Secure Boot"
```

It should say `enabled`.

## If it does not boot

Open the firmware setup and turn Secure Boot off. eshOS starts as before. To
undo everything, also restore the factory Secure Boot keys there.

## Fortnite: the anti-cheat kernel (optional)

Turning Secure Boot on does **not** by itself make Fortnite work. Easy
Anti-Cheat needs CachyOS's signed kernel and boot manager, in a separate boot
entry. eshOS does not ship this; you set it up by hand, following
[CachyOS's guide](https://wiki.cachyos.org/configuration/easy_anti_cheat/).

**Experimental.** The result boots on one laptop (HP, AMD graphics). These exact
steps have not been run from a fresh install, and a Fortnite match has not been
confirmed. Finish steps 1 to 5 above first. You need TPM 2.0 and IOMMU turned on
in the firmware. NVIDIA graphics need extra packages: see CachyOS's guide.

While on this kernel, drivers you build yourself (DKMS) do not load,
hibernation is off, and some low-level hardware tools do not work.

### Install

Boot normal eshOS. Trust CachyOS's package key:

```bash
sudo pacman-key --recv-keys F3B607488DB35A47 --keyserver keyserver.ubuntu.com
sudo pacman-key --lsign-key F3B607488DB35A47
```

Add this at the **very end** of `/etc/pacman.conf`:

```ini
[cachyos]
Usage = Sync Search
Server = https://mirror.cachyos.org/repo/x86_64/cachyos
```

`Usage = Sync Search` means nothing is installed or upgraded from CachyOS unless
you name it as `cachyos/...`. Everything else keeps coming from Arch.

Install the signing key package first, then the kernel:

```bash
sudo pacman -Syu sbsigntools efibootmgr cachyos/cachyos-keyring cachyos/cachyos-eac-signing-key
sudo pacman -S cachyos/linux-cachyos-eac
```

Add CachyOS's certificate to your Secure Boot keys. **Run this once only:**

```bash
sudo sbctl enroll-keys --append --partial db --custom --ignore-immutable
sudo sbctl list-enrolled-keys   # must list "CachyOS EAC CA"
```

### Add the boot entry

Take only the signed boot manager out of its package. **Never** run
`bootctl install`, and never sign this file or the anti-cheat kernel with
`sbctl`:

```bash
sudo pacman -Sw cachyos/systemd-boot-cachyos-signed
pkg=$(ls /var/cache/pacman/pkg/systemd-boot-cachyos-signed-*.pkg.tar.zst | sort -V | tail -1)
bsdtar -xOf "$pkg" usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed |
  sudo install -Dm644 /dev/stdin /boot/EFI/cachyos-eac/systemd-bootx64.efi
```

Write its menu, using your current kernel options plus the anti-cheat ones:

```bash
options="$(sed -E 's/(^| )(BOOT_IMAGE|initrd)=[^ ]*//g' /proc/cmdline) lockdown=integrity lsm=landlock,lockdown,yama,integrity,bpf iommu.passthrough=0 intel_iommu=on module.sig_enforce=1 sysctl.kernel.kexec_load_disabled=1"
printf 'title   eshOS (Fortnite)\nlinux   /vmlinuz-linux-cachyos-eac\ninitrd  /initramfs-linux-cachyos-eac.img\noptions %s\n' "$options" |
  sudo install -Dm644 /dev/stdin /boot/loader/entries/cachyos-eac.conf
printf 'default cachyos-eac.conf\ntimeout 0\n' |
  sudo install -Dm644 /dev/stdin /boot/loader/loader.conf
```

Create the firmware entry:

```bash
part=$(findmnt -no SOURCE /boot)
sudo efibootmgr --create-only --disk "/dev/$(lsblk -no PKNAME "$part")" \
  --part "$(cat "/sys/class/block/${part##*/}/partition")" \
  --label "CachyOS EAC" --loader '\EFI\cachyos-eac\systemd-bootx64.efi'
```

The Limine menu also gains a `linux-cachyos-eac` entry. It does **not** pass the
anti-cheat check; use the firmware entry below.

### Try it once

This boots the anti-cheat kernel for one restart only:

```bash
eac=$(efibootmgr | sed -n 's/^Boot\([0-9A-F]\{4\}\)\*\{0,1\} *CachyOS EAC.*/\1/p')
sudo efibootmgr --bootnext "$eac" && systemctl reboot
```

If it hangs, turn the computer off and on: you are back on normal eshOS. Check
that `uname -r` ends in `cachyos-eac` before going on.

### Make it the default

```bash
eac=$(efibootmgr | sed -n 's/^Boot\([0-9A-F]\{4\}\)\*\{0,1\} *CachyOS EAC.*/\1/p')
rest=$(efibootmgr | sed -n 's/^BootOrder: //p' | tr , '\n' | grep -vx "$eac" | paste -sd,)
sudo efibootmgr -o "$eac,$rest"
```

### Update the anti-cheat kernel

**CachyOS packages are upgraded only by hand.** They never update by themselves:
not through eshOS's Update button, and not through `pacman -Syu` on its own.
Those keep updating your Arch packages (and your AUR and Flatpak ones, as
before), never anything from CachyOS.

Check for new versions now and then, especially if Fortnite stops accepting your
setup. This upgrades the kernel along with the rest of your system:

```bash
sudo pacman -Syu --needed cachyos/linux-cachyos-eac
```

The signing key packages change rarely. Add them to the same command to upgrade
them: `cachyos/cachyos-keyring cachyos/cachyos-eac-signing-key`.

This does not replace the boot manager copied in **Add the boot entry**.

### Go back to the normal kernel

This makes normal eshOS the default again and restarts into it:

```bash
normal=$(efibootmgr | sed -n 's/^Boot\([0-9A-F]\{4\}\)\*\{0,1\} *eshOS.*/\1/p' | head -1)
rest=$(efibootmgr | sed -n 's/^BootOrder: //p' | tr , '\n' | grep -vx "$normal" | paste -sd,)
sudo efibootmgr -o "$normal,$rest" && systemctl reboot
```

Secure Boot stays on. Some firmware changes the boot order by itself, for
example after a firmware update; if so, run **Make it the default** again.
