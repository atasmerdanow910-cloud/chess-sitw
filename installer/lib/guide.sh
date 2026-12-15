# qxd-install: the manual installation ("By hand" on the start screen,
# qxd-install --guide). The same steps as the installer, one command each, in
# the order the installer runs them; every tool named here is on the live
# medium (Base and Desktop).
# shellcheck shell=sh

qi_guide() {
    local _src _seed
    _src=$QI_MEDIUM_REPO _seed=${QI_SEED:-/qxd/store}
    if [ -n "$ROVER_RU" ]; then cat <<EOF
Qxd Linux: установка вручную
(как в Void или Arch, но вся система описана одним файлом)
==========================================================
/dev/nvme0n1 ниже — пример: имя своего диска покажет  lsblk.
Все команды выполняются от root.

1. Сеть (не нужна при установке с носителя)
     # кабель подключается сам (dhcpcd); Wi-Fi:
     iwctl                   # station wlan0 connect ИМЯ_СЕТИ, затем exit

2. Разметка: GPT, раздел EFI 1 ГиБ и корень
     cfdisk /dev/nvme0n1
     # 1G «EFI System», остальное «Linux root (x86-64)»;
     # для BIOS первым добавьте 1M «BIOS boot»

3. Файловые системы и подтома Btrfs
     mkfs.fat -F 32 -n QXD-ESP /dev/nvme0n1p1
     mkfs.btrfs -L qxd-root /dev/nvme0n1p2
     mount /dev/nvme0n1p2 /mnt
     for v in @ @home @var_log @var_cache @snapshots; do
         btrfs subvolume create /mnt/\$v; done
     umount /mnt
     o=noatime,compress=zstd:1
     mount -o \$o,subvol=@ /dev/nvme0n1p2 /mnt
     mkdir -p /mnt/home /mnt/var/log /mnt/var/cache /mnt/.snapshots /mnt/boot
     mount -o \$o,subvol=@home /dev/nvme0n1p2 /mnt/home
     # так же: @var_log → /mnt/var/log, @var_cache → /mnt/var/cache,
     #         @snapshots → /mnt/.snapshots
     mount -o umask=0077 /dev/nvme0n1p1 /mnt/boot
     # шифрование: сначала cryptsetup luksFormat --type luks2 /dev/nvme0n1p2
     # и cryptsetup open /dev/nvme0n1p2 qxdroot; дальше вместо раздела —
     # /dev/mapper/qxdroot, а в /mnt/etc/crypttab — строка с x-initrd.attach

4. fstab — до установки: по нему rover строит меню загрузки (root=UUID=...)
     mkdir -p /mnt/etc && qxd-genfstab /mnt > /mnt/etc/fstab

5. Базовая система — первый rover switch нового корня
     rover --root /mnt init --repo $_src \\
           --key $QI_REPO_KEY
     nano /mnt/etc/qxd/system.toml
     # [desktop] profile = "minimal" — консоль и сеть;
     # [users.ИМЯ] — пользователь; остальное — по вкусу
     rover --root /mnt --seed $_seed switch
     # --seed: пакеты копируются с носителя и сверяются
     # с подписанным индексом; сеть не нужна

6. Загрузчик (меню limine.conf и ядро на ESP уже записал rover)
     # UEFI:
     install -D /mnt/usr/share/limine/BOOTX64.EFI \\
                /mnt/boot/EFI/BOOT/BOOTX64.EFI
     efibootmgr --create --disk /dev/nvme0n1 --part 1 \\
                --label "Qxd Linux" --loader '\\EFI\\BOOT\\BOOTX64.EFI'
     # BIOS:
     cp /mnt/usr/share/limine/limine-bios.sys /mnt/boot/
     /mnt/usr/bin/limine bios-install /dev/nvme0n1

7. Внутри новой системы (chroot): пароли и всё, что нужно
     qxd-chroot /mnt         # свои /proc /sys /dev /run; после exit всё
                             # размонтируется само
       passwd                # пароль root (без него вход — через doas)
       passwd ИМЯ            # пароль пользователя из [users.ИМЯ]
       rover install sway foot     # или: rover install plasma
       exit

8. Готово
     umount -R /mnt && reboot

То же делает «Собери сам» в qxd-install, а qxd-install --plan plan.toml —
без вопросов.
EOF
    else cat <<EOF
Qxd Linux: manual installation
(like Void or Arch, but the whole system is described by one file)
==================================================================
/dev/nvme0n1 below is an example: lsblk shows the name of your disk.
Run everything as root.

1. Network (not needed when installing from the medium)
     # a cable comes up by itself (dhcpcd); Wi-Fi:
     iwctl                   # station wlan0 connect NETWORK, then exit

2. Partitions: GPT, a 1 GiB EFI partition and the root
     cfdisk /dev/nvme0n1
     # 1G "EFI System", the rest "Linux root (x86-64)";
     # for BIOS add a 1M "BIOS boot" first

3. File systems and Btrfs subvolumes
     mkfs.fat -F 32 -n QXD-ESP /dev/nvme0n1p1
     mkfs.btrfs -L qxd-root /dev/nvme0n1p2
     mount /dev/nvme0n1p2 /mnt
     for v in @ @home @var_log @var_cache @snapshots; do
         btrfs subvolume create /mnt/\$v; done
     umount /mnt
     o=noatime,compress=zstd:1
     mount -o \$o,subvol=@ /dev/nvme0n1p2 /mnt
     mkdir -p /mnt/home /mnt/var/log /mnt/var/cache /mnt/.snapshots /mnt/boot
     mount -o \$o,subvol=@home /dev/nvme0n1p2 /mnt/home
     # likewise: @var_log → /mnt/var/log, @var_cache → /mnt/var/cache,
     #           @snapshots → /mnt/.snapshots
     mount -o umask=0077 /dev/nvme0n1p1 /mnt/boot
     # encryption: first cryptsetup luksFormat --type luks2 /dev/nvme0n1p2
     # and cryptsetup open /dev/nvme0n1p2 qxdroot; then use
     # /dev/mapper/qxdroot, and in /mnt/etc/crypttab a line with x-initrd.attach

4. fstab, before installing: rover builds the boot menu from it (root=UUID=...)
     mkdir -p /mnt/etc && qxd-genfstab /mnt > /mnt/etc/fstab

5. The base system: the first rover switch of the new root
     rover --root /mnt init --repo $_src \\
           --key $QI_REPO_KEY
     nano /mnt/etc/qxd/system.toml
     # [desktop] profile = "minimal" is the console and the network;
     # [users.NAME] adds a user; the rest as you like
     rover --root /mnt --seed $_seed switch
     # --seed: packages are copied from the medium and checked
     # against the signed index; no network needed

6. Boot loader (rover already wrote limine.conf and the kernel to the ESP)
     # UEFI:
     install -D /mnt/usr/share/limine/BOOTX64.EFI \\
                /mnt/boot/EFI/BOOT/BOOTX64.EFI
     efibootmgr --create --disk /dev/nvme0n1 --part 1 \\
                --label "Qxd Linux" --loader '\\EFI\\BOOT\\BOOTX64.EFI'
     # BIOS:
     cp /mnt/usr/share/limine/limine-bios.sys /mnt/boot/
     /mnt/usr/bin/limine bios-install /dev/nvme0n1

7. Inside the new system (chroot): passwords and whatever you want
     qxd-chroot /mnt         # own /proc /sys /dev /run; all of it is
                             # unmounted after exit
       passwd                # root password (without one: doas)
       passwd NAME           # password of the user from [users.NAME]
       rover install sway foot     # or: rover install plasma
       exit

8. Done
     umount -R /mnt && reboot

"Build it yourself" in qxd-install does the same; qxd-install --plan
plan.toml does it unattended.
EOF
    fi
}
