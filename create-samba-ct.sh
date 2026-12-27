#!/usr/bin/env bash
# Erstellt auf einem Proxmox-VE-Host einen Alpine-LXC-Container und richtet
# darin mit setup-samba.sh einen Samba-Server ein.
# Als root auf dem PROXMOX-HOST ausführen. Einstellungen: siehe README.md.
set -euo pipefail

CT_HOSTNAME=${CT_HOSTNAME:-samba}
CT_CORES=${CT_CORES:-1}
CT_MEMORY=${CT_MEMORY:-512}
CT_SWAP=${CT_SWAP:-512}
CT_DISK=${CT_DISK:-8}
CT_STORAGE=${CT_STORAGE:-local-lvm}
TEMPLATE_STORAGE=${TEMPLATE_STORAGE:-local}
CT_BRIDGE=${CT_BRIDGE:-vmbr0}
CT_IP=${CT_IP:-dhcp}
CT_GATEWAY=${CT_GATEWAY:-}

SAMBA_USER=${SAMBA_USER:-sambauser}
SHARE_NAME=${SHARE_NAME:-nas}
SHARE_PATH=${SHARE_PATH:-/samba}
WORKGROUP=${WORKGROUP:-WORKGROUP}
ENABLE_SSH=${ENABLE_SSH:-no}

SETUP="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/setup-samba.sh"

info() { printf '==> %s\n' "$*"; }
die() { printf 'FEHLER: %s\n' "$*" >&2; exit 1; }

ask_password() { # $1 = Beschreibung, Ergebnis in REPLY_PASSWORD
    local first second
    [[ -t 0 ]] || die "Zur Passworteingabe wird ein Terminal benötigt."
    read -rsp "Passwort für $1: " first; echo
    read -rsp "Passwort wiederholen: " second; echo
    [[ -n $first ]] || die "Das Passwort darf nicht leer sein."
    [[ $first == "$second" ]] || die "Die Passwörter stimmen nicht überein."
    REPLY_PASSWORD=$first
}

# --- Prüfungen ---------------------------------------------------------------
[[ $EUID -eq 0 ]] || die "Bitte als root ausführen."
for cmd in pct pveam pvesh; do
    command -v "$cmd" >/dev/null || die "$cmd fehlt. Läuft das Skript auf dem Proxmox-Host?"
done
[[ -f $SETUP ]] || die "setup-samba.sh muss im selben Ordner liegen."
if [[ $CT_IP != dhcp && $CT_IP != */* ]]; then
    die "CT_IP braucht eine Netzmaske, z. B. 192.168.1.50/24."
fi

CTID=${CTID:-$(pvesh get /cluster/nextid --output-format json | tr -d '"[:space:]')}
[[ $CTID =~ ^[0-9]+$ ]] || die "Ungültige Container-ID: $CTID"

# --- Passwörter --------------------------------------------------------------
ask_password "Samba-Benutzer $SAMBA_USER"
SAMBA_PASSWORD=$REPLY_PASSWORD
ROOT_PASSWORD=
if [[ $ENABLE_SSH == yes ]]; then
    ask_password "root im Container (für SSH)"
    ROOT_PASSWORD=$REPLY_PASSWORD
fi

# --- Template ----------------------------------------------------------------
info "Suche das neueste Alpine-Template"
pveam update >/dev/null
TEMPLATE=$(pveam available --section system |
    awk '$2 ~ /^alpine-.*_amd64\.tar/ {print $2}' | sort -V | tail -n 1)
[[ -n $TEMPLATE ]] || die "Kein Alpine-Template gefunden."

TEMPLATE_LIST=$(pveam list "$TEMPLATE_STORAGE")
if [[ $TEMPLATE_LIST != *"/$TEMPLATE"* ]]; then
    info "Lade $TEMPLATE herunter"
    pveam download "$TEMPLATE_STORAGE" "$TEMPLATE"
fi

# --- Container ---------------------------------------------------------------
NET="name=eth0,bridge=$CT_BRIDGE,ip=$CT_IP"
[[ -z $CT_GATEWAY ]] || NET+=",gw=$CT_GATEWAY"

info "Erstelle Container $CTID ($CT_HOSTNAME)"
pct create "$CTID" "$TEMPLATE_STORAGE:vztmpl/$TEMPLATE" \
    --hostname "$CT_HOSTNAME" \
    --ostype alpine \
    --unprivileged 1 \
    --cores "$CT_CORES" \
    --memory "$CT_MEMORY" \
    --swap "$CT_SWAP" \
    --rootfs "$CT_STORAGE:$CT_DISK" \
    --net0 "$NET" \
    --onboot 1
trap 'echo "Abgebrochen. Container $CTID bleibt zur Fehlersuche bestehen (Zugang: pct enter $CTID)." >&2' ERR
pct start "$CTID"

info "Warte auf das Netzwerk"
ready=no
for _ in {1..30}; do
    if pct exec "$CTID" -- nslookup dl-cdn.alpinelinux.org >/dev/null 2>&1; then
        ready=yes
        break
    fi
    sleep 2
done
[[ $ready == yes ]] || die "Container $CTID hat kein Netzwerk/DNS. Bitte CT_IP, CT_GATEWAY und CT_BRIDGE prüfen."

# --- Samba -------------------------------------------------------------------
if [[ -n $ROOT_PASSWORD ]]; then
    printf 'root:%s\n' "$ROOT_PASSWORD" | pct exec "$CTID" -- chpasswd
fi

info "Richte Samba im Container ein"
pct push "$CTID" "$SETUP" /root/setup-samba.sh --perms 0700
printf '%s\n' "$SAMBA_PASSWORD" | pct exec "$CTID" -- env \
    SAMBA_USER="$SAMBA_USER" \
    SHARE_NAME="$SHARE_NAME" \
    SHARE_PATH="$SHARE_PATH" \
    WORKGROUP="$WORKGROUP" \
    ENABLE_SSH="$ENABLE_SSH" \
    sh /root/setup-samba.sh --password-stdin

info "Container $CTID ist bereit. Zugang vom Host: pct enter $CTID"
