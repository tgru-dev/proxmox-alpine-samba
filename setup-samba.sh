#!/bin/sh
# Richtet Samba in einem Alpine-Linux-Container ein.
# Als root IM Container ausführen. Wird auch von create-samba-ct.sh benutzt.
#
# Einstellungen per Umgebungsvariable:
#   SAMBA_USER   Benutzername          (Standard: sambauser)
#   SHARE_NAME   Name der Freigabe     (Standard: nas)
#   SHARE_PATH   Ordner der Freigabe   (Standard: /samba)
#   WORKGROUP    Windows-Arbeitsgruppe (Standard: WORKGROUP)
#   ENABLE_SSH   yes = SSH-Server mit root-Login (Standard: no)
#
# Das Passwort wird abgefragt oder mit --password-stdin über stdin gelesen.
set -eu

SAMBA_USER=${SAMBA_USER:-sambauser}
SHARE_NAME=${SHARE_NAME:-nas}
SHARE_PATH=${SHARE_PATH:-/samba}
WORKGROUP=${WORKGROUP:-WORKGROUP}
ENABLE_SSH=${ENABLE_SSH:-no}
CONF=/etc/samba/smb.conf

info() { printf '==> %s\n' "$*"; }
die() { printf 'FEHLER: %s\n' "$*" >&2; exit 1; }

# --- Prüfungen ---------------------------------------------------------------
[ "$(id -u)" -eq 0 ] || die "Bitte als root ausführen."
[ -f /etc/alpine-release ] || die "Dieses Skript läuft nur unter Alpine Linux."

case $SAMBA_USER in
    root) die "root ist als Samba-Benutzer nicht erlaubt." ;;
    ''|[!a-z_]*|*[!a-z0-9_-]*) die "Ungültiger Benutzername: $SAMBA_USER" ;;
esac
case $SHARE_NAME in
    global|homes|printers) die "Reservierter Freigabename: $SHARE_NAME" ;;
    ''|*[!A-Za-z0-9_-]*) die "Ungültiger Freigabename: $SHARE_NAME" ;;
esac
case $WORKGROUP in
    ''|*[!A-Za-z0-9_-]*) die "Ungültige Arbeitsgruppe: $WORKGROUP" ;;
esac
case $SHARE_PATH in
    *[!A-Za-z0-9_./-]*|*..*|*//*|*/./*|*/.|*/) die "Ungültiger Pfad: $SHARE_PATH" ;;
    /bin|/bin/*|/boot|/boot/*|/dev|/dev/*|/etc|/etc/*|/lib|/lib/*|/proc|/proc/*|\
    /root|/root/*|/run|/run/*|/sbin|/sbin/*|/sys|/sys/*|/usr|/usr/*|\
    /home|/media|/mnt|/opt|/srv|/tmp|/var)
        die "Systemordner können nicht freigegeben werden: $SHARE_PATH" ;;
    /*) ;;
    *) die "SHARE_PATH muss ein absoluter Pfad sein." ;;
esac

# --- Passwort ----------------------------------------------------------------
if [ "${1:-}" = "--password-stdin" ]; then
    IFS= read -r PASSWORD || true
elif [ -t 0 ]; then
    trap 'stty echo' EXIT
    trap 'exit 130' INT TERM
    stty -echo
    printf 'Passwort für %s: ' "$SAMBA_USER"
    IFS= read -r PASSWORD
    printf '\nPasswort wiederholen: '
    IFS= read -r PASSWORD2
    printf '\n'
    stty echo
    trap - EXIT INT TERM
    [ "$PASSWORD" = "$PASSWORD2" ] || die "Die Passwörter stimmen nicht überein."
else
    die "Kein Terminal vorhanden. Bitte --password-stdin verwenden."
fi
[ -n "$PASSWORD" ] || die "Das Passwort darf nicht leer sein."

# --- Pakete ------------------------------------------------------------------
info "Aktualisiere Pakete und installiere Samba"
apk -U upgrade
apk add samba samba-common-tools

# --- Benutzer und Ordner -----------------------------------------------------
if ! id "$SAMBA_USER" >/dev/null 2>&1; then
    info "Lege Benutzer $SAMBA_USER an (ohne Shell-Zugang)"
    adduser -D -H -s /sbin/nologin "$SAMBA_USER"
fi
SAMBA_GROUP=$(id -gn "$SAMBA_USER")

info "Richte $SHARE_PATH ein"
mkdir -p "$SHARE_PATH"
chown "$SAMBA_USER:$SAMBA_GROUP" "$SHARE_PATH"
chmod 2770 "$SHARE_PATH"

# --- Konfiguration -----------------------------------------------------------
info "Schreibe $CONF"
if [ -f "$CONF" ]; then
    BACKUP="$CONF.bak.$(date +%Y%m%d-%H%M%S)"
    cp -p "$CONF" "$BACKUP"
    info "Alte Konfiguration gesichert: $BACKUP"
fi
cat > "$CONF" <<EOF
[global]
    workgroup = $WORKGROUP
    server string = Samba auf Alpine Linux
    server role = standalone server
    server min protocol = SMB2
    map to guest = Never
    load printers = no
    printcap name = /dev/null
    disable spoolss = yes

[$SHARE_NAME]
    path = $SHARE_PATH
    browseable = yes
    writeable = yes
    guest ok = no
    valid users = $SAMBA_USER
    create mask = 0660
    directory mask = 2770
EOF
testparm -s "$CONF" >/dev/null || die "Die Samba-Konfiguration ist ungültig."

info "Setze Samba-Passwort"
printf '%s\n%s\n' "$PASSWORD" "$PASSWORD" | smbpasswd -s -a "$SAMBA_USER"
unset PASSWORD PASSWORD2

# --- SSH (optional) ----------------------------------------------------------
if [ "$ENABLE_SSH" = yes ]; then
    info "Installiere SSH-Server mit root-Login"
    apk add openssh
    SSHD=/etc/ssh/sshd_config
    # sshd nimmt den ersten Treffer, deshalb kommt die Zeile an den Anfang.
    sed -i '/^[[:space:]]*PermitRootLogin[[:space:]]/d' "$SSHD"
    { echo 'PermitRootLogin yes'; cat "$SSHD"; } > "$SSHD.new"
    cat "$SSHD.new" > "$SSHD"
    rm "$SSHD.new"
    rc-update add sshd default
    rc-service sshd restart
fi

# --- Dienst ------------------------------------------------------------------
info "Starte Samba und aktiviere den Autostart"
rc-update add samba default
rc-service samba restart

IP=$(ip -4 -o addr show dev eth0 2>/dev/null | awk '{sub(/\/.*/, "", $4); print $4; exit}')
info "Fertig!"
printf '    Windows:  \\\\%s\\%s\n' "${IP:-<IP-des-Containers>}" "$SHARE_NAME"
printf '    Benutzer: %s\n' "$SAMBA_USER"
