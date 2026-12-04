#!/usr/bin/bash
# Prototype, not shipped: adds a separate "CachyOS EAC" firmware boot entry for
# Fortnite beside Limine and signs eshOS's own boot files. Run as root. It
# changes no Secure Boot keys and not the boot order. Safe to run twice.
set -euo pipefail
cache=${1:?usage: prepare.sh <directory with the CachyOS files>}

(cd "$cache" && sha256sum -c) <<'SUMS'
1f016955f3064d6d2e8bc29260feb6a6cee15c05cea8656a935b7590d34d4cc3  linux-cachyos-eac-7.3.7-3-x86_64.pkg.tar.zst
aa7af8efed0ac20818a0fc423221507242376abab3249bac41524ddf3b4bc48d  cachyos-eac-signing-key-1-2-any.pkg.tar.zst
a7e096f6cb7bcdc4f32282f5b2ddbeb22ea2e870f2f5cbde26ec89542764e261  systemd-bootx64.efi.signed
SUMS

esp=/boot
[[ -f $esp/limine.conf && -f $esp/EFI/BOOT/BOOTX64.EFI ]]

pacman -S --needed --noconfirm sbctl sbsigntools tpm2-tools efibootmgr
# The key package first: it stops sbctl's hook from re-signing the EAC kernel.
pacman -U --needed --noconfirm "$cache/cachyos-eac-signing-key-1-2-any.pkg.tar.zst"
[[ -d /var/lib/sbctl/keys/db ]] || sbctl create-keys
pacman -U --needed --noconfirm "$cache/linux-cachyos-eac-7.3.7-3-x86_64.pkg.tar.zst"

ca=/usr/share/cachyos-eac/cachyos-eac-ca.crt
sbverify --cert "$ca" $esp/vmlinuz-linux-cachyos-eac
sbverify --cert "$ca" "$cache/systemd-bootx64.efi.signed"
[[ -s $esp/initramfs-linux-cachyos-eac.img ]]

install -Dm644 "$cache/systemd-bootx64.efi.signed" $esp/EFI/cachyos-eac/systemd-bootx64.efi
options="$(sed -E 's/(^| )(BOOT_IMAGE|initrd)=[^ ]*//g' /proc/cmdline) lockdown=integrity lsm=landlock,lockdown,yama,integrity,bpf iommu.passthrough=0 intel_iommu=on module.sig_enforce=1 sysctl.kernel.kexec_load_disabled=1"
[[ $options == *root=* ]]
install -d $esp/loader/entries
printf 'title   eshOS (Fortnite)\nlinux   /vmlinuz-linux-cachyos-eac\ninitrd  /initramfs-linux-cachyos-eac.img\noptions %s\n' "$options" >$esp/loader/entries/cachyos-eac.conf
printf 'default cachyos-eac.conf\ntimeout 0\n' >$esp/loader/loader.conf

if ! efibootmgr | grep -q 'CachyOS EAC'; then
  part=$(findmnt -no SOURCE $esp)
  order=$(efibootmgr | sed -n 's/^BootOrder: //p')
  efibootmgr --create-only --disk "/dev/$(lsblk -no PKNAME "$part")" \
    --part "$(cat "/sys/class/block/${part##*/}/partition")" \
    --label "CachyOS EAC" --loader '\EFI\cachyos-eac\systemd-bootx64.efi' >/dev/null
  [[ $(efibootmgr | sed -n 's/^BootOrder: //p') == "$order" ]] || efibootmgr -o "$order" >/dev/null
fi

# Sign eshOS's own boot path, and again whenever Limine is updated.
[[ -f $esp/limine-unsigned.efi.bak ]] || cp $esp/EFI/BOOT/BOOTX64.EFI $esp/limine-unsigned.efi.bak
sbctl sign -s $esp/EFI/BOOT/BOOTX64.EFI
sbctl sign -s $esp/vmlinuz-linux
cat >/etc/pacman.d/hooks/zz-eshos-fortnite-sign.hook <<'HOOK'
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

sbverify --cert "$ca" $esp/vmlinuz-linux-cachyos-eac
sbctl verify || true
efibootmgr | grep -E 'BootOrder|eshOS|CachyOS'
echo "PREPARED"
