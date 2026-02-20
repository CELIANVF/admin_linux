#!/bin/bash
# =============================================================================
# Script d'installation automatisée Arch Linux
# Partiel Linux Administration Avancée
# =============================================================================
# Requis : boot sur l'ISO Arch Linux en mode UEFI
# Disque cible : /dev/sda (80G)
# =============================================================================

set -e  # Arrêt immédiat en cas d'erreur

# ─────────────────────────────────────────────
# VARIABLES
# ─────────────────────────────────────────────
DISK="/dev/sda"
HOSTNAME="archlinux"
PASSWORD="azerty123"

# Noms des utilisateurs
USER_PARENT="jean"
USER_FILS="lucas"

# Noms des volumes logiques
VG_NAME="vg0"
LV_ROOT="lv_root"
LV_SWAP="lv_swap"
LV_LUKS="lv_luks"       # Volume chiffré monté à la main (10G)
LV_VBOX="lv_vbox"       # Stockage VirtualBox
LV_SHARED="lv_shared"   # Dossier partagé père/fils

# ─────────────────────────────────────────────
# 1. PARTITIONNEMENT DU DISQUE
# ─────────────────────────────────────────────
echo "==> Partitionnement du disque $DISK..."

# Effacement et création d'une table GPT
sgdisk --zap-all "$DISK"
sgdisk --clear "$DISK"

# Partition 1 : EFI (512M)
sgdisk -n 1:0:+512M -t 1:ef00 -c 1:"EFI" "$DISK"
# Partition 2 : /boot (1G)
sgdisk -n 2:0:+1G   -t 2:8300 -c 2:"boot" "$DISK"
# Partition 3 : LVM (reste ~78.5G)
sgdisk -n 3:0:0     -t 3:8e00 -c 3:"lvm" "$DISK"

partprobe "$DISK"
sleep 2

EFI_PART="${DISK}1"
BOOT_PART="${DISK}2"
LVM_PART="${DISK}3"

# ─────────────────────────────────────────────
# 2. CHIFFREMENT LUKS SUR LA PARTITION LVM
# ─────────────────────────────────────────────
echo "==> Chiffrement LUKS de la partition LVM..."

echo -n "$PASSWORD" | cryptsetup luksFormat --type luks2 "$LVM_PART" -
echo -n "$PASSWORD" | cryptsetup open "$LVM_PART" cryptlvm -

# ─────────────────────────────────────────────
# 3. LVM DANS LE CONTENEUR LUKS
# ─────────────────────────────────────────────
echo "==> Création du groupe de volumes LVM..."

pvcreate /dev/mapper/cryptlvm
vgcreate "$VG_NAME" /dev/mapper/cryptlvm

# Volumes logiques
# swap = 2G (règle classique : égal ou double de la RAM pour hibernation)
lvcreate -L 2G   -n "$LV_SWAP"   "$VG_NAME"
# Volume chiffré LUKS secondaire (10G) - monté à la main par l'utilisateur
lvcreate -L 10G  -n "$LV_LUKS"   "$VG_NAME"
# Stockage VirtualBox (20G - machines virtuelles)
lvcreate -L 20G  -n "$LV_VBOX"   "$VG_NAME"
# Dossier partagé père/fils (5G)
lvcreate -L 5G   -n "$LV_SHARED" "$VG_NAME"
# Root = reste (~41.5G)
lvcreate -l 100%FREE -n "$LV_ROOT" "$VG_NAME"

# ─────────────────────────────────────────────
# 4. FORMATAGE DES SYSTÈMES DE FICHIERS
# ─────────────────────────────────────────────
echo "==> Formatage des partitions..."

# EFI
mkfs.fat -F32 "$EFI_PART"
# /boot
mkfs.ext4 -F "$BOOT_PART"
# /
mkfs.ext4 -F "/dev/$VG_NAME/$LV_ROOT"
# swap
mkswap "/dev/$VG_NAME/$LV_SWAP"
# VirtualBox
mkfs.ext4 -F "/dev/$VG_NAME/$LV_VBOX"
# Partagé
mkfs.ext4 -F "/dev/$VG_NAME/$LV_SHARED"

# Volume LUKS secondaire : chiffrement LUKS + système de fichier (sans point de montage)
echo -n "$PASSWORD" | cryptsetup luksFormat --type luks2 "/dev/$VG_NAME/$LV_LUKS" -
echo -n "$PASSWORD" | cryptsetup open "/dev/$VG_NAME/$LV_LUKS" cryptdata -
mkfs.ext4 -F /dev/mapper/cryptdata
cryptsetup close cryptdata

# ─────────────────────────────────────────────
# 5. MONTAGE
# ─────────────────────────────────────────────
echo "==> Montage des partitions..."

mount "/dev/$VG_NAME/$LV_ROOT" /mnt

mkdir -p /mnt/{boot,efi,home,vms,shared}

mount "$BOOT_PART" /mnt/boot
mount "$EFI_PART"  /mnt/efi
mount "/dev/$VG_NAME/$LV_VBOX"   /mnt/vms
mount "/dev/$VG_NAME/$LV_SHARED" /mnt/shared

swapon "/dev/$VG_NAME/$LV_SWAP"

# ─────────────────────────────────────────────
# 6. INSTALLATION DU SYSTÈME DE BASE
# ─────────────────────────────────────────────
echo "==> Installation des paquets de base..."

pacstrap /mnt \
  base base-devel linux linux-firmware \
  lvm2 cryptsetup \
  grub efibootmgr \
  networkmanager \
  sudo vim nano git \
  gcc gdb make cmake \
  i3-wm i3status i3lock dmenu \
  xorg xorg-xinit xterm \
  alacritty \
  firefox \
  htop neofetch tree wget curl \
  virtualbox virtualbox-host-modules-arch \
  python python-pip \
  man-db man-pages \
  ttf-dejavu ttf-liberation noto-fonts \
  pipewire pipewire-pulse wireplumber \
  thunar \
  lightdm lightdm-gtk-greeter

# ─────────────────────────────────────────────
# 7. GÉNÉRATION DU FSTAB
# ─────────────────────────────────────────────
echo "==> Génération du fstab..."
genfstab -U /mnt >> /mnt/etc/fstab

# ─────────────────────────────────────────────
# 8. CONFIGURATION DANS LE CHROOT
# ─────────────────────────────────────────────
echo "==> Configuration du système (chroot)..."

arch-chroot /mnt /bin/bash <<CHROOT

set -e

# ── Locale et timezone ──
ln -sf /usr/share/zoneinfo/Europe/Paris /etc/localtime
hwclock --systohc

sed -i 's/^#fr_FR.UTF-8/fr_FR.UTF-8/' /etc/locale.gen
sed -i 's/^#en_US.UTF-8/en_US.UTF-8/' /etc/locale.gen
locale-gen
echo "LANG=fr_FR.UTF-8" > /etc/locale.conf
echo "KEYMAP=fr" > /etc/vconsole.conf

# ── Hostname ──
echo "$HOSTNAME" > /etc/hostname
cat > /etc/hosts <<EOF
127.0.0.1   localhost
::1         localhost
127.0.1.1   $HOSTNAME.localdomain $HOSTNAME
EOF

# ── mkinitcpio : hooks LUKS+LVM ──
sed -i 's/^HOOKS=.*/HOOKS=(base udev autodetect modconf block encrypt lvm2 filesystems keyboard fsck)/' /etc/mkinitcpio.conf
mkinitcpio -P

# ── GRUB (UEFI) avec support LUKS ──
# UUID de la partition LVM chiffrée
LUKS_UUID=\$(blkid -s UUID -o value ${LVM_PART})

sed -i "s|^GRUB_CMDLINE_LINUX=.*|GRUB_CMDLINE_LINUX=\"cryptdevice=UUID=\${LUKS_UUID}:cryptlvm root=/dev/$VG_NAME/$LV_ROOT\"|" /etc/default/grub
sed -i 's/^#GRUB_ENABLE_CRYPTODISK/GRUB_ENABLE_CRYPTODISK/' /etc/default/grub

grub-install --target=x86_64-efi --efi-directory=/efi --bootloader-id=GRUB
grub-mkconfig -o /boot/grub/grub.cfg

# ── Mot de passe root ──
echo "root:$PASSWORD" | chpasswd

# ── Utilisateur parent (jean) ──
useradd -m -G wheel,audio,video,storage,optical,vboxusers -s /bin/bash "$USER_PARENT"
echo "$USER_PARENT:$PASSWORD" | chpasswd

# ── Utilisateur fils (lucas) ──
useradd -m -G audio,video -s /bin/bash "$USER_FILS"
echo "$USER_FILS:$PASSWORD" | chpasswd

# ── Sudo pour le groupe wheel ──
sed -i 's/^# %wheel ALL=(ALL:ALL) ALL/%wheel ALL=(ALL:ALL) ALL/' /etc/sudoers

# ── Dossier partagé père/fils ──
groupadd famille
usermod -aG famille "$USER_PARENT"
usermod -aG famille "$USER_FILS"
chown root:famille /shared
chmod 2775 /shared   # setgid : tous les fichiers créés héritent du groupe

# ── Services ──
systemctl enable NetworkManager
systemctl enable lightdm

# ── Configuration i3 pour jean ──
mkdir -p /home/$USER_PARENT/.config/i3
cat > /home/$USER_PARENT/.config/i3/config <<'I3CONF'
# ── Config i3 customisée ──
set \$mod Mod4

font pango:DejaVu Sans Mono 10

# Lancement automatique
exec --no-startup-id nm-applet
exec --no-startup-id picom --daemon

# Barre de statut
bar {
    status_command i3status
    position top
    colors {
        background #1e1e2e
        statusline #cdd6f4
        focused_workspace  #89b4fa #89b4fa #1e1e2e
        inactive_workspace #313244 #313244 #cdd6f4
    }
}

# Couleurs des bordures
client.focused          #89b4fa #1e1e2e #cdd6f4 #89b4fa
client.unfocused        #313244 #1e1e2e #585b70 #313244
client.focused_inactive #313244 #1e1e2e #585b70 #313244

# Gaps
gaps inner 8
gaps outer 4
for_window [class=".*"] border pixel 2

# Raccourcis
bindsym \$mod+Return exec alacritty
bindsym \$mod+d      exec dmenu_run
bindsym \$mod+Shift+q kill
bindsym \$mod+Shift+r restart
bindsym \$mod+Shift+e exit

# Navigation
bindsym \$mod+h focus left
bindsym \$mod+j focus down
bindsym \$mod+k focus up
bindsym \$mod+l focus right

# Déplacement
bindsym \$mod+Shift+h move left
bindsym \$mod+Shift+j move down
bindsym \$mod+Shift+k move up
bindsym \$mod+Shift+l move right

# Layouts
bindsym \$mod+v split v
bindsym \$mod+b split h
bindsym \$mod+f fullscreen toggle
bindsym \$mod+e layout toggle split
bindsym \$mod+s layout stacking
bindsym \$mod+w layout tabbed

# Workspaces
set \$ws1 "1:term"
set \$ws2 "2:web"
set \$ws3 "3:code"
set \$ws4 "4:virt"

bindsym \$mod+1 workspace \$ws1
bindsym \$mod+2 workspace \$ws2
bindsym \$mod+3 workspace \$ws3
bindsym \$mod+4 workspace \$ws4
bindsym \$mod+Shift+1 move container to workspace \$ws1
bindsym \$mod+Shift+2 move container to workspace \$ws2
bindsym \$mod+Shift+3 move container to workspace \$ws3
bindsym \$mod+Shift+4 move container to workspace \$ws4

# Flottant
bindsym \$mod+Shift+space floating toggle
floating_modifier \$mod

# Volume
bindsym XF86AudioRaiseVolume exec pactl set-sink-volume @DEFAULT_SINK@ +5%
bindsym XF86AudioLowerVolume exec pactl set-sink-volume @DEFAULT_SINK@ -5%
bindsym XF86AudioMute        exec pactl set-sink-mute @DEFAULT_SINK@ toggle

# Verrouillage
bindsym \$mod+Shift+x exec i3lock -c 1e1e2e
I3CONF

# i3status config
mkdir -p /home/$USER_PARENT/.config/i3status
cat > /home/$USER_PARENT/.config/i3status/config <<'I3STATUS'
general {
    colors = true
    interval = 5
    color_good     = "#a6e3a1"
    color_degraded = "#f9e2af"
    color_bad      = "#f38ba8"
}
order += "disk /"
order += "disk /vms"
order += "memory"
order += "cpu_usage"
order += "tztime local"

disk "/" {
    format = " / %avail"
}
disk "/vms" {
    format = " VMs %avail"
}
memory {
    format = " RAM %used / %total"
    threshold_degraded = "1G"
}
cpu_usage {
    format = " CPU %usage"
}
tztime local {
    format = " %d/%m/%Y %H:%M"
}
I3STATUS

# .xinitrc pour jean (si démarrage sans LightDM)
echo "exec i3" > /home/$USER_PARENT/.xinitrc

# Droits
chown -R $USER_PARENT:$USER_PARENT /home/$USER_PARENT/.config /home/$USER_PARENT/.xinitrc

# ── Outils C pour lucas (pas d'IDE) ──
# gcc, gdb, make, cmake déjà installés via pacstrap
# Éditeur texte simple : vim + nano

# ── fstab : ajout du volume partagé et VMs ──
# Déjà fait via genfstab, on vérifie que /shared et /vms y sont

# ── Modules VirtualBox ──
# Chargement automatique du module au boot
echo "vboxdrv" > /etc/modules-load.d/virtualbox.conf

CHROOT

# ─────────────────────────────────────────────
# 9. NETTOYAGE ET FIN
# ─────────────────────────────────────────────
echo "==> Installation terminée ! Démontage..."

umount -R /mnt
swapoff "/dev/$VG_NAME/$LV_SWAP"
cryptsetup close cryptlvm

echo ""
echo "╔══════════════════════════════════════════════════╗"
echo "║     Installation Arch Linux terminée !           ║"
echo "║                                                  ║"
echo "║  Retirez le support d'installation et rebootez. ║"
echo "║                                                  ║"
echo "║  Comptes créés :                                 ║"
echo "║    root   / azerty123                            ║"
echo "║    jean   / azerty123  (parent, sudo, vbox)      ║"
echo "║    lucas  / azerty123  (fils, outils C)          ║"
echo "║                                                  ║"
echo "║  Partitionnement :                               ║"
echo "║    /efi   → EFI (512M)                           ║"
echo "║    /boot  → ext4 (1G)                            ║"
echo "║    /      → LVM+LUKS, lv_root                   ║"
echo "║    swap   → 2G                                   ║"
echo "║    /vms   → 20G (VirtualBox)                     ║"
echo "║    /shared→ 5G (partagé jean+lucas)              ║"
echo "║    lv_luks→ 10G (LUKS manuel, pas de montage)   ║"
echo "║                                                  ║"
echo "║  Pour monter le volume chiffré manuel :          ║"
echo "║    cryptsetup open /dev/vg0/lv_luks cryptdata   ║"
echo "║    mount /dev/mapper/cryptdata /mnt/monpoint     ║"
echo "╚══════════════════════════════════════════════════╝"
