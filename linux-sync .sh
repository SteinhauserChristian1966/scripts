#!/usr/bin/env bash
set -e

echo "=========================================================="
echo "   UNIVERSAL LINUX SELF-HEAL & STAGED SYNC MASTER-SKRIPT"
echo "=========================================================="

# ----------------------------------------------------------
# 1. SYSTEM-ERKENNUNG ("Wo und was bin ich?")
# ----------------------------------------------------------
if [ -f /etc/os-release ]; then
    . /etc/os-release
    DISTRO_ID="${ID,,}"
    DISTRO_LIKE="${ID_LIKE,,}"
    DISTRO_NAME="$PRETTY_NAME"
else
    echo "FEHLER: /etc/os-release nicht gefunden. Breche ab."
    exit 1
fi

ARCH_BASED=false
DEBIAN_BASED=false

if [[ "$DISTRO_ID" =~ ^(cachyos|endeavouros|arch)$ ]] || [[ "$DISTRO_LIKE" == *"arch"* ]]; then
    ARCH_BASED=true
elif [[ "$DISTRO_ID" =~ ^(ubuntu|debian)$ ]] || [[ "$DISTRO_LIKE" =~ (ubuntu|debian) ]]; then
    DEBIAN_BASED=true
else
    echo "Unbekannte Distribution: $DISTRO_NAME – breche sicherheitshalber ab."
    exit 1
fi

echo "[INFO] Erkanntes System: $DISTRO_NAME"
echo "[INFO] Hostname: $(hostname) | Kernel: $(uname -r)"

# Funktion zur dynamischen Berechnung des Netto-Speichers (inkl. 20% Reserve)
get_usable_gb() {
    local total_gb avail_gb reserve_gb
    total_gb=$(df -BG / | awk 'NR==2 {gsub("G",""); print $2}')
    avail_gb=$(df -BG / | awk 'NR==2 {gsub("G",""); print $4}')
    reserve_gb=$(( total_gb * 20 / 100 ))
    echo $(( avail_gb - reserve_gb ))
}

TOTAL_GB=$(df -BG / | awk 'NR==2 {gsub("G",""); print $2}')

# ----------------------------------------------------------
# 2. SELBSTHEILUNG & REPARATUR (immer zuerst!)
# ----------------------------------------------------------
echo ""
echo "=== PHASE 1: System-Diagnose & Reparatur ==="

FAILED_UNITS=$(systemctl --failed --plain --no-legend | awk '{print $1}')
if [ -n "$FAILED_UNITS" ]; then
    echo "[WARNUNG] Fehlgeschlagene Systemd-Dienste gefunden -> Neustart..."
    for unit in $FAILED_UNITS; do
        echo "  -> Starte $unit neu..."
        sudo systemctl restart "$unit" || true
    done
else
    echo "[OK] Alle Systemd-Dienste laufen fehlerfrei."
fi

if [ "$ARCH_BASED" = true ]; then
    if [ -f /var/lib/pacman/db.lck ] && ! pgrep -x pacman > /dev/null; then
        echo "[REPARATUR] Entferne verwaiste /var/lib/pacman/db.lck..."
        sudo rm -f /var/lib/pacman/db.lck
    fi
    echo "[REPARATUR] Aktualisiere Keyrings..."
    sudo pacman -Sy --needed --noconfirm archlinux-keyring || true
    if pacman -Qi cachyos-keyring &> /dev/null; then
        sudo pacman -S --needed --noconfirm cachyos-keyring || true
    fi
elif [ "$DEBIAN_BASED" = true ]; then
    echo "[REPARATUR] Repariere dpkg & APT..."
    sudo dpkg --configure -a
    sudo apt-get install -f -y
    sudo apt-get update
fi

# ----------------------------------------------------------
# 3. NETZWERK-SPEED & BASIS-SYSTEM-UPDATE
# ----------------------------------------------------------
echo ""
echo "=== PHASE 2: Netzwerk-Check & System-Update ==="

SPEED_BYTES=$(curl -s -m 4 -w '%{speed_download}' -o /dev/null "https://speed.cloudflare.com/__down?bytes=10000000" || echo "0")
SPEED_MBPS=$(awk "BEGIN {printf \"%.0f\", ($SPEED_BYTES * 8) / 1000000}")
echo "[NETZWERK] Download-Geschwindigkeit: ~${SPEED_MBPS} Mbit/s"

FAST_INTERNET=true
if [ "$SPEED_MBPS" -lt 15 ]; then
    echo "[HINWEIS] Langsames Netz (< 15 Mbit/s) -> Nach System-Update Stopp!"
    FAST_INTERNET=false
fi

if [ "$ARCH_BASED" = true ]; then
    sudo pacman -Syu --noconfirm
    sudo pacman -S --needed --noconfirm git base-devel curl wget flatpak
    if ! command -v paru &> /dev/null; then
        echo "[FRESH INSTALL] Installiere paru (AUR)..."
        sudo pacman -S --needed --noconfirm paru || {
            git clone https://aur.archlinux.org/paru-bin.git /tmp/paru-bin
            (cd /tmp/paru-bin && makepkg -si --noconfirm)
            rm -rf /tmp/paru-bin
        }
    fi
elif [ "$DEBIAN_BASED" = true ]; then
    sudo apt-get upgrade -y
    sudo apt-get install -y git curl wget flatpak
fi

# Flathub systemweit aktivieren (wichtig für alle User!)
sudo flatpak remote-add --if-not-exists --system flathub https://dl.flathub.org/repo/flathub.flatpakrepo

if [ "$FAST_INTERNET" = false ]; then
    echo "[STOPP] Leitung zu langsam für große Programmpakete. System ist aber repariert & aktuell!"
    exit 0
fi

# ----------------------------------------------------------
# STUFE 1: ABSOLUTE PFLICHT-BASIS (Full KDE + Google Chrome + Codecs + Standard-Tools)
# ----------------------------------------------------------
USABLE=$(get_usable_gb)
echo ""
echo "=== STUFE 1: Pflicht-Basis (Full KDE, Google Chrome, Codecs, Tools) [Netto frei: ${USABLE} GB] ==="

if [ "$USABLE" -ge 3 ]; then
    if [ "$ARCH_BASED" = true ]; then
        sudo pacman -S --needed --noconfirm             plasma-meta kde-applications-meta             ffmpeg gst-plugins-base gst-plugins-good gst-plugins-bad gst-plugins-ugly gst-libav             libdvdcss lame flac opus vorbis-tools             fish btop fastfetch nmap cifs-utils p7zip unrar unzip ark kate dolphin konsole spectacle

        # Original Google Chrome (AUR -> Systemweit)
        paru -S --needed --noconfirm google-chrome || true
    elif [ "$DEBIAN_BASED" = true ]; then
        sudo apt-get install -y             kde-full             ffmpeg gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-plugins-bad gstreamer1.0-plugins-ugly gstreamer1.0-libav             ubuntu-restricted-extras             fish btop fastfetch nmap cifs-utils p7zip-full unrar unzip

        # Original Google Chrome (.deb direkt von Google -> Systemweit)
        if ! command -v google-chrome &> /dev/null; then
            wget -qO /tmp/google-chrome.deb "https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb"
            sudo apt-get install -y /tmp/google-chrome.deb || sudo apt-get install -f -y
            rm -f /tmp/google-chrome.deb
        fi
    fi

    # Zusätzlicher Google Chrome als systemweites Flatpak (falls gewünscht/Fallback)
    flatpak install --system --noninteractive -y flathub com.google.Chrome || true
else
    echo "[ABBRUCH] Weniger als 3 GB Netto-Platz über der 20%-Reserve!"
    exit 0
fi

# ----------------------------------------------------------
# STUFE 2: VIDEO- & AUDIO-PLAYER (Filme gucken & Musik hören)
# ----------------------------------------------------------
USABLE=$(get_usable_gb)
echo ""
echo "=== STUFE 2: Video- & Audio-Player [Netto frei: ${USABLE} GB] ==="

if [ "$USABLE" -ge 6 ]; then
    if [ "$ARCH_BASED" = true ]; then
        sudo pacman -S --needed --noconfirm vlc mpv smplayer elisa
    elif [ "$DEBIAN_BASED" = true ]; then
        sudo apt-get install -y vlc mpv smplayer elisa
    fi
    flatpak install --system --noninteractive -y flathub org.videolan.VLC || true
else
    echo "[ÜBERSPRUNGEN] Zu wenig Netto-Platz (< 6 GB) für Stufe 2."
fi

# ----------------------------------------------------------
# STUFE 3: MUSIK PRODUZIEREN & AUDIO-BEARBEITUNG (DAW, Synth, Mixer)
# ----------------------------------------------------------
USABLE=$(get_usable_gb)
echo ""
echo "=== STUFE 3: Musik-Produktion & Audio-Studio [Netto frei: ${USABLE} GB] ==="

if [ "$USABLE" -ge 10 ]; then
    if [ "$ARCH_BASED" = true ]; then
        sudo pacman -S --needed --noconfirm audacity lmms ardour hydrogen calf lsp-plugins
    elif [ "$DEBIAN_BASED" = true ]; then
        sudo apt-get install -y audacity lmms ardour hydrogen calf-plugins lsp-plugins
    fi
else
    echo "[ÜBERSPRUNGEN] Zu wenig Netto-Platz (< 10 GB) für Stufe 3."
fi

# ----------------------------------------------------------
# STUFE 4: VIDEO-SCHNITT, GRAFIK & STREAMING (Kdenlive, OBS, GIMP)
# ----------------------------------------------------------
USABLE=$(get_usable_gb)
echo ""
echo "=== STUFE 4: Video-Schnitt, Grafik & Streaming (OBS) [Netto frei: ${USABLE} GB] ==="

if [ "$USABLE" -ge 15 ]; then
    if [ "$ARCH_BASED" = true ]; then
        sudo pacman -S --needed --noconfirm kdenlive obs-studio gimp
    elif [ "$DEBIAN_BASED" = true ]; then
        sudo apt-get install -y kdenlive obs-studio gimp
    fi
    flatpak install --system --noninteractive -y flathub com.obsproject.Studio || true
    flatpak install --system --noninteractive -y flathub org.kde.kdenlive || true
else
    echo "[ÜBERSPRUNGEN] Zu wenig Netto-Platz (< 15 GB) für Stufe 4."
fi

# ----------------------------------------------------------
# STUFE 5: SPIELE & WAYDROID (Nur große Platte > 550 GB + genug Reserve)
# ----------------------------------------------------------
USABLE=$(get_usable_gb)
echo ""
echo "=== STUFE 5: Spiele & Waydroid [Gesamt: ${TOTAL_GB} GB | Netto frei: ${USABLE} GB] ==="

if [ "$TOTAL_GB" -gt 550 ] && [ "$USABLE" -ge 40 ]; then
    echo "[ENTSCHEIDUNG] Große Platte + genug Reserve -> Installiere Steam, Lutris & Waydroid..."
    if [ "$ARCH_BASED" = true ]; then
        sudo pacman -S --needed --noconfirm steam lutris waydroid
    elif [ "$DEBIAN_BASED" = true ]; then
        sudo apt-get install -y steam lutris
    fi
elif [ "$USABLE" -ge 15 ]; then
    echo "[ENTSCHEIDUNG] Kleine Platte -> Installiere nur schlanken Lutris-Client (ohne Steam/Waydroid)..."
    if [ "$ARCH_BASED" = true ]; then
        sudo pacman -S --needed --noconfirm lutris
    elif [ "$DEBIAN_BASED" = true ]; then
        sudo apt-get install -y lutris
    fi
else
    echo "[ÜBERSPRUNGEN] Zu wenig Netto-Platz für Spiele."
fi

# ----------------------------------------------------------
# 6. FLATPAK-UPDATES, UNGENUTZTE RUNTIMES & CACHE-BEREINIGUNG
# ----------------------------------------------------------
echo ""
echo "=== ABSCHLUSS: Flatpaks aktualisieren & ungenutzte Runtimes/Caches aufräumen ==="
flatpak update --system -y || true
flatpak uninstall --system --unused -y || true

if [ "$ARCH_BASED" = true ]; then
    if command -v paccache &> /dev/null; then
        sudo paccache -rk2
    fi
elif [ "$DEBIAN_BASED" = true ]; then
    sudo apt-get autoremove -y
    sudo apt-get autoclean -y
fi

# ----------------------------------------------------------
# 7. MONATLICHE SOFTWARE-INVENTUR (CSV / EXCEL-TABELLE ALLER PLATTEN)
# ----------------------------------------------------------
echo ""
echo "=== PHASE 7: Monatliche Software-Inventur (Excel / LibreOffice Calc CSV) ==="

INVENTORY_DIR="/var/log/linux-sync-inventory"
sudo mkdir -p "$INVENTORY_DIR"
STAMP_FILE="$INVENTORY_DIR/last_inventory_month.txt"
CURRENT_MONTH=$(date +%Y-%m)
LAST_MONTH=$(cat "$STAMP_FILE" 2>/dev/null || echo "")

# Läuft automatisch einmal pro Kalendermonat (oder sofort mit: sync-linux --inventur)
if [ "$CURRENT_MONTH" != "$LAST_MONTH" ] || [ "$1" = "--inventur" ]; then
    DATE_STR=$(date +%Y-%m-%d)
    OUT_FILE="$HOME/Software-Inventur_${DATE_STR}.csv"

    # Auch auf das FRITZ!Box-NAS kopieren, falls eingehängt
    NAS_DIR=""
    for m in /mnt/fritz7590* /mnt/fritz7490*; do
        if mountpoint -q "$m" 2>/dev/null; then
            NAS_DIR="$m"
            break
        fi
    done

    echo "[INVENTUR] Erstelle monatliche Software-Liste für alle eingehängten Systeme..."
    printf "System_Platte;Paket_Typ;Programm_Name;Groesse_MB;Letzte_Nutzung_oder_Installiert;Beschreibung
" > "$OUT_FILE"

    # 1. Aktuelles Hauptsystem (Pacman)
    if [ "$ARCH_BASED" = true ]; then
        pacman -Qi | awk -v sys="Hauptsystem ($(hostname))" '
            /^Name/ {name=$3}
            /^Größe|^Installed Size/ {
                val=$4; unit=$5;
                gsub(",", ".", val);
                if (unit ~ /KiB/) val = val / 1024;
                else if (unit ~ /GiB/) val = val * 1024;
                size=sprintf("%.2f", val)
            }
            /^Installationsdatum|^Install Date/ {
                $1=""; $2=""; sub(/^ +/, ""); idate=$0
            }
            /^Beschreibung|^Description/ {
                $1=""; sub(/^ +/, ""); desc=$0;
                gsub(/;/, ",", desc);
                printf "%s;Pacman;%s;%s;%s;%s
", sys, name, size, idate, desc
            }
        ' >> "$OUT_FILE"
    elif [ "$DEBIAN_BASED" = true ]; then
        dpkg-query -W -f="${Host};APT;\${Package};\${Installed-Size};Systempaket;\${binary:Summary}
" | awk -F';' '
            {
                mb = sprintf("%.2f", $4 / 1024);
                gsub(/;/, ",", $6);
                printf "%s;%s;%s;%s;%s;%s
", $1, $2, $3, mb, $5, $6
            }
        ' >> "$OUT_FILE"
    fi

    # 2. Systemweite Flatpaks (inkl. Größe in MB)
    if command -v flatpak &> /dev/null; then
        flatpak list --system --app --columns=name,application,size,description | while IFS=$'	' read -r fname fapp fsize fdesc; do
            clean_size=$(echo "$fsize" | sed 's/[^0-9.,]//g' | tr ',' '.')
            [[ "$fsize" == *"GB"* ]] && clean_size=$(awk "BEGIN {printf "%.2f", $clean_size * 1024}")
            [[ "$fsize" == *"kB"* ]] && clean_size=$(awk "BEGIN {printf "%.2f", $clean_size / 1024}")
            clean_desc=$(echo "$fdesc" | tr ';' ',')
            printf "Hauptsystem (%s);Flatpak;%s (%s);%s;Flatpak-App;%s
" "$(hostname)" "$fname" "$fapp" "${clean_size:-0}" "$clean_desc" >> "$OUT_FILE"
        done
    fi

    # 3. Alle weiteren eingehängten Linux-Festplatten unter /run/media/ auslesen!
    for disk in /run/media/"$USER"/*; do
        [ -d "$disk" ] || continue
        DISK_NAME=$(basename "$disk")

        # Andere Arch / CachyOS Platten
        if [ -d "$disk/var/lib/pacman/local" ]; then
            pacman --dbpath "$disk/var/lib/pacman" -Qi 2>/dev/null | awk -v sys="$DISK_NAME" '
                /^Name/ {name=$3}
                /^Größe|^Installed Size/ {
                    val=$4; unit=$5;
                    gsub(",", ".", val);
                    if (unit ~ /KiB/) val = val / 1024;
                    else if (unit ~ /GiB/) val = val * 1024;
                    size=sprintf("%.2f", val)
                }
                /^Installationsdatum|^Install Date/ {
                    $1=""; $2=""; sub(/^ +/, ""); idate=$0
                }
                /^Beschreibung|^Description/ {
                    $1=""; sub(/^ +/, ""); desc=$0;
                    gsub(/;/, ",", desc);
                    printf "%s;Pacman;%s;%s;%s;%s
", sys, name, size, idate, desc
                }
            ' >> "$OUT_FILE"
        fi

        # Ubuntu Studio / Debian / Kali Platten
        if [ -f "$disk/var/lib/dpkg/status" ]; then
            awk -v sys="$DISK_NAME" '
                /^Package:/ {pkg=$2; size=0; desc=""}
                /^Installed-Size:/ {size=sprintf("%.2f", $2 / 1024)}
                /^Description:/ {$1=""; sub(/^ +/, ""); desc=$0; gsub(/;/, ",", desc)}
                /^$/ {if (pkg != "") printf "%s;APT/DPKG;%s;%s;Zweit-Platte;%s
", sys, pkg, size, desc; pkg=""}
            ' "$disk/var/lib/dpkg/status" >> "$OUT_FILE"
        fi
    done

    echo "$CURRENT_MONTH" | sudo tee "$STAMP_FILE" > /dev/null
    echo "[INVENTUR] Fertig gespeichert unter: $OUT_FILE"

    if [ -n "$NAS_DIR" ]; then
        cp "$OUT_FILE" "$NAS_DIR/" 2>/dev/null && echo "[INVENTUR] Backup-Kopie auf FRITZ!Box-NAS ($NAS_DIR) abgelegt!"
    fi
else
    echo "[INVENTUR] Diesen Monat ($CURRENT_MONTH) bereits erledigt. (Sofort erzwingen mit: sync-linux --inventur)"
fi

echo ""
echo "=========================================================="
echo "   FERTIG! Alle Stufen entsprechend deinem Platz erledigt."
echo "=========================================================="
