# Samba-Server auf Alpine Linux (Proxmox LXC)

Automatisiert die Anleitung
[Create Samba Server with Alpine Linux LXC Container Proxmox](https://medium.com/@sud0/create-samba-server-with-alpine-linux-lxc-container-proxmox-a037b29f5d28)
von Adam.

| Datei | Wo ausführen? | Aufgabe |
| --- | --- | --- |
| `create-samba-ct.sh` | Proxmox-Host | Lädt das Alpine-Template, erstellt den Container und startet darin `setup-samba.sh` |
| `setup-samba.sh` | Alpine-Container | Installiert und konfiguriert nur Samba |

## Neuer Container

Als root in der Shell des Proxmox-Hosts:

```sh
wget https://raw.githubusercontent.com/tgru-dev/proxmox-alpine-samba/main/create-samba-ct.sh
wget https://raw.githubusercontent.com/tgru-dev/proxmox-alpine-samba/main/setup-samba.sh
bash create-samba-ct.sh
```

Das Samba-Passwort wird abgefragt. Mit eigenen Einstellungen:

```sh
CTID=120 CT_IP=192.168.1.50/24 CT_GATEWAY=192.168.1.1 CT_DISK=32 bash create-samba-ct.sh
```

## Vorhandener Alpine-Container

Als root im Container:

```sh
wget https://raw.githubusercontent.com/tgru-dev/proxmox-alpine-samba/main/setup-samba.sh
sh setup-samba.sh
```

Achtung: Eine vorhandene `/etc/samba/smb.conf` wird ersetzt. Vorher wird eine
Sicherung mit Zeitstempel daneben angelegt.

## Einstellungen

Samba (beide Skripte):

| Variable | Standard | Bedeutung |
| --- | --- | --- |
| `SAMBA_USER` | `sambauser` | Benutzername |
| `SHARE_NAME` | `nas` | Name der Freigabe |
| `SHARE_PATH` | `/samba` | Ordner im Container |
| `WORKGROUP` | `WORKGROUP` | Windows-Arbeitsgruppe |
| `ENABLE_SSH` | `no` | `yes` installiert SSH und erlaubt den root-Login |

Container (nur `create-samba-ct.sh`):

| Variable | Standard | Bedeutung |
| --- | --- | --- |
| `CTID` | nächste freie ID | Container-ID |
| `CT_HOSTNAME` | `samba` | Hostname |
| `CT_CORES` | `1` | CPU-Kerne |
| `CT_MEMORY` / `CT_SWAP` | `512` / `512` | RAM / Swap in MB |
| `CT_DISK` | `8` | Festplatte in GB |
| `CT_STORAGE` | `local-lvm` | Speicher für die Festplatte |
| `TEMPLATE_STORAGE` | `local` | Speicher für das Template |
| `CT_BRIDGE` | `vmbr0` | Netzwerk-Bridge |
| `CT_IP` | `dhcp` | `dhcp` oder IP mit Netzmaske |
| `CT_GATEWAY` | leer | Gateway bei fester IP |

## Verbinden

Unter Windows `Win + R` drücken und `\\<IP-des-Containers>\nas` eingeben.

## Unterschiede zur Anleitung

- Der Ordner ist nur für den Samba-Benutzer zugänglich (`2770` statt `0777`).
- Der Samba-Benutzer kann sich nicht an der Shell anmelden.
- SSH mit root-Login ist standardmäßig aus. Zugang vom Host: `pct enter <CTID>`.
- Der Editor `nano` wird nicht installiert.
