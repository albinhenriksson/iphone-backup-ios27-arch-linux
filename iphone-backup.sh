#!/usr/bin/env bash
#
# iphone-backup.sh: full krypterad iPhone-backup över USB på CachyOS/Arch
# Skriven 2026-12-26 för iPhone 13 Pro Max / iOS 27.3.1.
#
#   iphone-backup.sh                   allt: installera vid behov, backup, verifiera, snapshot
#   iphone-backup.sh installera        bara paketen. Kör igen efter iOS-uppdateringar, den uppgraderar motorn
#   iphone-backup.sh backup            bara backupen (inkrementell om det finns en sedan förut)
#   iphone-backup.sh backup --full     full backup från noll. Den gamla läggs undan, så det krävs plats för båda
#   iphone-backup.sh verifiera         dekryptera 300 slumpade filer som bevis
#   iphone-backup.sh verifiera --djup  dekryptera varenda fil
#   iphone-backup.sh foton             kopiera DCIM (fångar det som iCloud-bilder håller utanför backupen)
#   iphone-backup.sh packa-upp         dekryptera hela backupen till ett läsbart filträd
#   iphone-backup.sh aterstall         skriv tillbaka backupen till telefonen (förstör det som finns där)
#   iphone-backup.sh status            vad finns, hur stort, vilka snapshots
#
# Annan plats:  IPHONE_BACKUP_DIR=/mnt/disk/iPhone-backup iphone-backup.sh

set -uo pipefail

ROT="${IPHONE_BACKUP_DIR:-$HOME/iPhone-backup}"
AKTUELL="$ROT/aktuell"
SNAPSHOTS="$ROT/snapshots"
FOTON="$ROT/foton"

# Behövs.
REPO_KRAV=(base-devel git libusb usbmuxd libimobiledevice uv)
# Motorn, pymobiledevice3, tas från PyPI med uv och inte från AUR. Testat 2026-12-26: AUR-paketet drar in
# 34 AUR-paket, faller i check() och får sedan qh3 2.x från extra fast det kräver qh3 <2, så delar av det kraschar.
# Behövs inte, men gör livet bättre:
#   ifuse + rsync   montera telefonen och kopiera DCIM
#   libheif         heif-dec, HEIC till JPEG/PNG
#   sqlitebrowser   läs sms.db och vänner ur en uppackad backup
#   libnotify       notis när backupen är klar
#   idescriptor     GUI för iPhone på Linux
#   idevicerestore  installera om iOS från Linux om telefonen dör
REPO_EXTRA=(ifuse rsync libheif sqlitebrowser libnotify)
AUR_EXTRA=(idescriptor idevicerestore)

PMD=""     # sökväg till pymobiledevice3
PMD_PY=""  # pythontolken som hör till
UDID=""
LOSEN=""
UNDANLAGD=""  # dit den gamla backupen flyttas vid --full

GLOMT=("På telefonen: Inställningar > Allmänt > Överför eller nollställ iPhone > Nollställ > Nollställ alla inställningar."
       "Data och appar ligger kvar. Inställningar och backup-lösenordet försvinner, och äldre krypterade backuper"
       "går fortfarande bara att öppna med det gamla lösenordet. Kör sedan om skriptet, det sätter ett nytt.")

# ---------- utskrift (fetstil och text, ingen färgkodning) ----------

if [[ -t 1 ]]; then F=$'\e[1m'; N=$'\e[0m'; else F=""; N=""; fi
steg() { printf '\n%s==> %s%s\n' "$F" "$*" "$N"; }
ok()   { printf '    [OK] %s\n' "$*"; }
info() { printf '         %s\n' "$*"; }
varn() { printf '    %s[VARNING]%s %s\n' "$F" "$N" "$*" >&2; }
do_()  { printf '\n    %s>>> PÅ TELEFONEN: %s%s\n' "$F" "$*" "$N"; }
dod()  { printf '\n%s[STOPP] %s%s\n' "$F" "$1" "$N" >&2; shift; for r in "$@"; do [[ -z "$r" ]] || printf '         %s\n' "$r" >&2; done; exit 1; }
har()  { command -v "$1" >/dev/null 2>&1; }

# ---------- motorn ----------

hitta_motor() {  # provkör på riktigt, inte bara "finns filen"
    local bin
    har uv || return 1
    bin="$(uv tool dir 2>/dev/null)/pymobiledevice3/bin"
    [[ -x "$bin/pymobiledevice3" && -x "$bin/python" ]] || return 1
    timeout 90 "$bin/pymobiledevice3" lockdown info --help >/dev/null 2>&1 || return 1
    timeout 90 "$bin/pymobiledevice3" backup2 backup --help >/dev/null 2>&1 || return 1
    timeout 60 "$bin/python" -c 'import pyiosbackup, cryptography' >/dev/null 2>&1 || return 1
    PMD="$bin/pymobiledevice3"; PMD_PY="$bin/python"
}

# Kör pymobiledevice3 med lösenordet via stdin. Ordet @LOSEN@ byts ut inne i processen,
# så lösenordet syns varken i ps, i /proc/*/cmdline eller i fish-historiken.
pmd_hemligt() {
    printf '%s' "$LOSEN" | "$PMD_PY" -c '
import sys
pw = sys.stdin.buffer.read().decode()
sys.argv = ["pymobiledevice3"] + [pw if a == "@LOSEN@" else a for a in sys.argv[1:]]
from pymobiledevice3.__main__ import main
sys.exit(main())' "$@"
}

# ---------- installation ----------

installera() {
    local p
    har pacman || dod "Ingen pacman här. Skriptet är för CachyOS/Arch."

    steg "Paket från repona"
    if ! sudo pacman -S --needed --noconfirm "${REPO_KRAV[@]}"; then
        varn "pacman misslyckades. Oftast är paketdatabasen gammal och en full uppgradering löser det."
        read -rp "    Köra 'sudo pacman -Syu' nu? [j/N] " p
        [[ "$p" == [jJyY]* ]] || dod "Kör 'sudo pacman -Syu' när det passar och starta om skriptet."
        sudo pacman -Syu --needed "${REPO_KRAV[@]}" || dod "pacman -Syu gick inte igenom. Läs felet ovanför."
    fi
    ok "Grunden sitter"

    steg "Motorn: pymobiledevice3 via uv"
    # Egen Python och egna beroenden, så att en systemuppgradering inte kan ha sönder den.
    uv tool install --quiet --upgrade --python 3.13 pymobiledevice3 \
        || dod "uv kunde inte installera pymobiledevice3." "Kör för hand och läs felet: uv tool install --python 3.13 pymobiledevice3"
    hitta_motor || dod "pymobiledevice3 är installerat men startar inte." "Testa: uv tool install --force --python 3.13 pymobiledevice3"
    ok "pymobiledevice3 $("$PMD" version 2>/dev/null | tail -n1)"

    steg "Livsförbättrande paket (ett fel här stoppar ingenting)"
    for p in "${REPO_EXTRA[@]}"; do
        if sudo pacman -S --needed --noconfirm "$p" >/dev/null 2>&1; then ok "$p"; else varn "hoppade över $p"; fi
    done
    har paru || sudo pacman -S --needed --noconfirm paru >/dev/null 2>&1 || varn "paru saknas, hoppar över AUR"
    if har paru; then
        # idescriptor kräver en nyckelring. Finns ingen väljer --noconfirm första bästa, så vi väljer själva.
        [[ -z "$(pacman -T org.freedesktop.secrets)" ]] || sudo pacman -S --needed --noconfirm gnome-keyring >/dev/null
        for p in "${AUR_EXTRA[@]}"; do
            if paru -S --needed --noconfirm --skipreview --nocheck --sudoloop "$p"; then ok "$p"; else varn "hoppade över $p"; fi
        done
    fi
}

# ---------- telefonen ----------

apple_pa_usb() { grep -qsx 05ac /sys/bus/usb/devices/*/idVendor; }

vanta_pa_telefon() {
    local i sagt=0 startad=0 enheter
    steg "Letar efter telefonen"
    for (( i = 0; i < 90; i++ )); do
        mapfile -t enheter < <(idevice_id -l 2>/dev/null | sort -u)
        case "${#enheter[@]}" in
            0) ;;
            1) UDID="${enheter[0]}"; break ;;
            *) dod "Flera Apple-enheter är inkopplade. Dra ur alla utom iPhonen." ;;
        esac
        if (( ! sagt )); then
            do_ "lås upp den och koppla in kabeln direkt i datorn (inte via dockan). Tryck 'Tillåt' om den frågar om tillbehör."
            sagt=1
        fi
        # udev startar usbmuxd när kabeln sätts i. Satt den redan i vid installationen måste vi putta på.
        if (( i >= 3 && ! startad )) && apple_pa_usb; then
            info "Kabeln är i men usbmuxd ser inget. Startar om den."
            sudo systemctl restart usbmuxd || dod "usbmuxd startar inte." "Kolla: journalctl -u usbmuxd -n 50"
            startad=1
        fi
        sleep 2
    done
    [[ -n "$UDID" ]] || dod "Hittar ingen iPhone efter tre minuter." \
        "1. Är den upplåst? iOS stänger av USB-data när den varit låst ett tag." \
        "2. Syns den alls?  lsusb | grep 05ac" \
        "3. Prova en annan port, vänd Lightning-kontakten, starta om telefonen."
    export PYMOBILEDEVICE3_UDID="$UDID"
    ok "Hittade $UDID"
}

para_ihop() {
    local i sagt=0
    steg "Parkoppling"
    for (( i = 0; i < 60; i++ )); do
        idevicepair -u "$UDID" validate >/dev/null 2>&1 && break
        idevicepair -u "$UDID" pair >/dev/null 2>&1 && break
        if (( ! sagt )); then
            do_ "lås upp, tryck 'Lita på' och slå in koden."
            sagt=1
        fi
        sleep 3
    done
    # Facit är om motorn själv kommer in, inte vad idevicepair tycker.
    if ! "$PMD" lockdown info >/dev/null 2>&1; then
        "$PMD" lockdown pair || true
        "$PMD" lockdown info >/dev/null 2>&1 || dod "Telefonen litar inte på datorn." \
            "På telefonen: Inställningar > Allmänt > Överför eller nollställ iPhone > Nollställ > Nollställ plats och integritet." \
            "Dra ur kabeln, sätt i den igen och kör om skriptet."
    fi
    local namn ios
    namn="$(ideviceinfo -u "$UDID" -k DeviceName 2>/dev/null)"
    ios="$(ideviceinfo -u "$UDID" -k ProductVersion 2>/dev/null)"
    ok "Inne: ${namn:-iPhone}, iOS ${ios:-?}"
}

kryptering_lage() { "$PMD" backup2 encryption 2>/dev/null | tail -n1; }

fraga_losen() {  # $1 = ledtext
    IFS= read -rsp "    $1: " LOSEN; echo
    [[ -n "$LOSEN" ]] || dod "Tomt lösenord."
}

sakra_kryptering() {
    local lage forsta
    steg "Kryptering"
    lage="$(kryptering_lage)"
    case "$lage" in
        on)
            ok "Redan på. Telefonen har ett backup-lösenord sedan tidigare."
            info "Det är lösenordet du en gång valde i iTunes/Finder/iMazing, inte skärmkoden."
            IFS= read -rsp "    Backup-lösenordet (för verifieringen efteråt, tom rad = minns inte): " LOSEN; echo
            [[ -n "$LOSEN" ]] || dod "Utan lösenordet är backupen oläsbar, så det måste bytas först." "${GLOMT[@]}"
            ;;
        off)
            info "Välj ett backup-lösenord. Glömmer du det är backupen slumpdata, och ingen kan hjälpa dig."
            while :; do
                fraga_losen "Nytt backup-lösenord"; forsta="$LOSEN"
                fraga_losen "Samma igen"
                [[ "$forsta" == "$LOSEN" ]] || { varn "De skiljer sig. Försök igen."; continue; }
                (( ${#LOSEN} >= 12 )) || { varn "Minst 12 tecken, det här är hela ditt liv i en mapp."; continue; }
                break
            done
            do_ "slå in koden när den frågar."
            # -b måste vara med: utan den kan kommandot avslutas tyst utan att något slagits på.
            pmd_hemligt backup2 encryption -b "$AKTUELL" -- on @LOSEN@ || dod "Telefonen nekade krypteringen." "Slog du in koden? Kör om skriptet."
            lage="$(kryptering_lage)"
            [[ "$lage" == "on" ]] || dod "Kommandot sa OK men krypteringen är fortfarande av. Avbryter hellre än tar en okrypterad backup."
            ok "Påslagen, och bekräftad av telefonen"
            ;;
        *) dod "Kan inte läsa krypteringsläget från telefonen." "Lås upp den och kör om." ;;
    esac
}

# ---------- disken ----------

pa_btrfs() { [[ "$(stat -f -c %T "$1" 2>/dev/null)" == btrfs ]]; }

forbered_mapp() {
    mkdir -p "$ROT" || dod "Kan inte skapa $ROT"
    chmod 700 "$ROT"
    if [[ ! -d "$AKTUELL" ]]; then
        if pa_btrfs "$ROT" && har btrfs && btrfs subvolume create "$AKTUELL" >/dev/null 2>&1; then
            ok "$AKTUELL (egen btrfs-subvolym)"
        else
            mkdir -p "$AKTUELL"; ok "$AKTUELL"
        fi
    fi
}

kolla_plats() {
    local tot fri anvant ledigt
    ledigt="$(df -B1 --output=avail "$ROT" | tail -n1 | tr -d ' ')"
    tot="$(ideviceinfo -u "$UDID" -q com.apple.disk_usage -k TotalDataCapacity 2>/dev/null)"
    fri="$(ideviceinfo -u "$UDID" -q com.apple.disk_usage -k TotalDataAvailable 2>/dev/null)"
    info "Ledigt på disken: $(numfmt --to=iec "$ledigt")B"
    [[ "$tot" =~ ^[0-9]+$ && "$fri" =~ ^[0-9]+$ ]] || return 0
    anvant=$(( tot - fri ))
    info "Använt på telefonen: $(numfmt --to=iec "$anvant")B. Värsta fall $(( anvant / 28000000 / 60 )) min i 28 MB/s."
    if (( ledigt < anvant )) && [[ ! -s "$AKTUELL/$UDID/Manifest.db" ]]; then
        varn "Disken är mindre än det telefonen har på sig. Kan räcka ändå (appar följer inte med), men räkna inte med det."
    fi
}

# ---------- backup ----------

hall_vaken() {  # kör kommandot utan att datorn somnar, om logind går med på det
    local vad
    for vad in sleep:idle:handle-lid-switch sleep:idle; do
        if systemd-inhibit --what="$vad" --who=iphone-backup --why=backup true 2>/dev/null; then
            systemd-inhibit --what="$vad" --who=iphone-backup --why="iPhone-backup pågår" "$@"
            return
        fi
    done
    "$@"
}

# Motorns egen --full raderar Manifest.plist, alltså nycklarna till den gamla backupen, innan telefonen
# ens har svarat (pymobiledevice3 11.85.1). Avbryts den står man utan båda. Därför flyttas den gamla
# undan istället, och en tom mapp ger en full backup av sig själv.
lagg_undan() {
    [[ -n "$(ls -A "$AKTUELL" 2>/dev/null)" ]] || return 0
    UNDANLAGD="$ROT/undanlagd-$(date +%F_%H%M%S)"
    steg "Full backup"
    mv -T "$AKTUELL" "$UNDANLAGD" || dod "Kan inte flytta undan $AKTUELL"
    ok "Den gamla ligger orörd i $UNDANLAGD"
    forbered_mapp
}

ta_backup() {
    local start slut
    [[ "${1:-}" == "--full" ]] && lagg_undan
    steg "Backup till $AKTUELL"
    kolla_plats
    do_ "slå in koden när den frågar. iOS 27 vill ha den varje gång. Ligger allt kvar på 0 % så väntar den på dig."
    start=$SECONDS
    hall_vaken "$PMD" backup2 backup "$AKTUELL" || dod "Backupen avbröts." \
        "Kör om samma kommando med telefonen upplåst. Den fortsätter eller börjar om själv, beroende på hur långt den kom." \
        "${UNDANLAGD:+Den förra backupen är orörd: $UNDANLAGD}" \
        "Snapshots av äldre backuper är orörda."
    slut=$(( SECONDS - start ))
    ok "Överföringen klar på $(( slut / 60 )) min $(( slut % 60 )) s"
}

# ---------- verifiering ----------

valj_backup() {  # sätter UDID utifrån vad som ligger på disk om telefonen inte är med
    [[ -n "$UDID" ]] && return 0
    local m=("$AKTUELL"/*/Manifest.plist)
    [[ -f "${m[0]}" ]] || dod "Ingen backup i $AKTUELL"
    (( ${#m[@]} == 1 )) || dod "Flera telefoner i $AKTUELL." "Välj med: PYMOBILEDEVICE3_UDID=<udid> iphone-backup.sh ..."
    UDID="$(basename "$(dirname "${m[0]}")")"
}

verifiera() {
    local antal=300
    [[ "${1:-}" == "--djup" ]] && antal=0
    valj_backup
    steg "Verifierar $AKTUELL/$UDID"
    [[ -n "$LOSEN" ]] || fraga_losen "Backup-lösenordet"
    printf '%s' "$LOSEN" | "$PMD_PY" -c '
import os, plistlib, random, sys, tempfile
from pathlib import Path

mapp, antal = Path(sys.argv[1]), int(sys.argv[2])
pw = sys.stdin.buffer.read().decode()

def stopp(text, kod):
    print("    [FEL] " + text); sys.exit(kod)

for namn in ("Manifest.plist", "Manifest.db", "Status.plist", "Info.plist"):
    if not (mapp / namn).is_file() or not (mapp / namn).stat().st_size:
        stopp(f"{namn} saknas eller är tom. Backupen är inte komplett.", 2)
manifest = plistlib.loads((mapp / "Manifest.plist").read_bytes())
status = plistlib.loads((mapp / "Status.plist").read_bytes())
if not manifest.get("IsEncrypted"):
    stopp("Backupen är INTE krypterad.", 3)
if status.get("SnapshotState") != "finished":
    stopp("Status är " + repr(status.get("SnapshotState")) + ", inte finished. Backupen är ofullständig.", 2)

from pyiosbackup import Backup
from cryptography.hazmat.primitives.keywrap import InvalidUnwrap

# pyiosbackup lägger en dekrypterad Manifest.db i temp och lämnar den. Styr den till RAM och städa.
with tempfile.TemporaryDirectory(dir=os.environ.get("XDG_RUNTIME_DIR") or "/dev/shm") as tmp:
    tempfile.tempdir = tmp
    try:
        b = Backup.from_path(mapp, pw)
    except InvalidUnwrap:
        stopp("Fel lösenord. Backupen finns, men det här lösenordet öppnar den inte.", 4)

    db = b._manifest_db
    # Samma urval som iOS själv gör när den kontrollerar en backup.
    rader = db._cursor.execute("SELECT fileID, domain, relativePath FROM Files "
                               "WHERE (flags & 54) = 0 AND file IS NOT NULL").fetchall()
    if not rader:
        stopp("Manifestet innehåller inga filer.", 2)
    pa_disk = {}
    for hink in os.scandir(mapp):
        if hink.is_dir() and len(hink.name) == 2:
            for f in os.scandir(hink.path):
                pa_disk[f.name] = f.stat().st_size
    saknas = [r for r in rader if r["fileID"] not in pa_disk]
    byte = sum(pa_disk.values())
    print("    [OK] Lösenordet stämmer, manifestet går att läsa")
    print(f"         {len(rader)} filer i manifestet, {len(saknas)} saknas på disk, {byte / 1e9:.1f} GB")
    for r in saknas[:5]:
        print("         saknas:", r["domain"], r["relativePath"])

    urval = [r for r in rader if r["fileID"] in pa_disk]
    if antal:
        urval = [r for r in urval if pa_disk[r["fileID"]] < 256 * 2**20]
        urval = random.sample(urval, min(antal, len(urval)))
    trasiga = []
    for i, r in enumerate(urval, 1):
        try:
            if pa_disk[r["fileID"]]:
                b.get_entry_by_id(r["fileID"]).read_bytes()  # packar upp AES-nyckeln, kontrollerar paddingen
        except Exception as fel:
            trasiga.append((r, fel))
        if i % 1000 == 0 and sys.stdout.isatty():
            print(f"\r         {i}/{len(urval)}", end="", flush=True)
    if sys.stdout.isatty() and len(urval) >= 1000:
        print("\r", end="")
    lapp = "FEL" if trasiga else "OK"
    print(f"    [{lapp}] {len(urval) - len(trasiga)} av {len(urval)} testade filer dekrypterade felfritt")
    for r, fel in trasiga[:5]:
        print("         trasig:", r["domain"], r["relativePath"], type(fel).__name__)
    sys.exit(6 if trasiga else 5 if saknas else 0)
' "$AKTUELL/$UDID" "$antal"
    case $? in
        0) ok "Backupen är krypterad, komplett och går att öppna" ;;
        4) dod "Fel backup-lösenord. Skrev du fel: iphone-backup.sh verifiera" "Har du glömt det:" "${GLOMT[@]}" ;;
        5) dod "Filer saknas." "Kör: iphone-backup.sh backup   (iOS jämför mot manifestet och skickar om det som saknas)" ;;
        6) dod "Filer är trasiga på disken." "Kör: iphone-backup.sh backup --full   (iOS ser inte innehållet, så en inkrementell räcker inte)" ;;
        *) dod "Verifieringen föll. Lita inte på den här backupen." ;;
    esac
}

ta_snapshot() {
    # Inod 256 på btrfs = roten på en subvolym. Annars finns inget att snapshotta.
    pa_btrfs "$AKTUELL" && har btrfs && [[ "$(stat -c %i "$AKTUELL")" == 256 ]] || return 0
    local mal
    mal="$SNAPSHOTS/$(date +%F_%H%M%S)"
    steg "Snapshot"
    mkdir -p "$SNAPSHOTS"
    if btrfs subvolume snapshot -r "$AKTUELL" "$mal" >/dev/null; then
        ok "$mal (skrivskyddad, tar bara plats för det som ändras sen)"
    else
        varn "Kunde inte ta snapshot. Backupen i sig är klar."
    fi
}

tipsa_om_undanlagd() {
    [[ -n "$UNDANLAGD" ]] || return 0
    steg "Den gamla backupen tar fortfarande plats"
    info "När du är nöjd med den nya: rm -rf '$UNDANLAGD'"
}

# ---------- extra ----------

kopiera_foton() {
    if ! har ifuse || ! har rsync; then dod "ifuse eller rsync saknas." "Kör: iphone-backup.sh installera"; fi
    local mnt rc
    mnt="$(mktemp -d)"
    steg "Kopierar DCIM till $FOTON"
    ifuse -u "$UDID" "$mnt" || { rmdir "$mnt"; dod "ifuse kunde inte montera telefonen." "Lås upp den och försök igen."; }
    mkdir -p "$FOTON"
    # Ingen --delete: det som försvinner från telefonen ligger kvar här.
    rsync -rt --partial --info=progress2 "$mnt/DCIM/" "$FOTON/DCIM/"; rc=$?
    fusermount3 -u "$mnt"; rmdir "$mnt"
    (( rc == 0 )) || dod "rsync avbröts (kod $rc). Kör om, den fortsätter där den var."
    ok "$(find "$FOTON/DCIM" -type f | wc -l) filer i $FOTON/DCIM"
    info "Är 'Optimera lagring' på i iCloud-bilder ligger originalen inte på telefonen, och då kan ingen kabel i världen hämta dem."
}

packa_upp() {
    valj_backup
    local mal
    mal="$ROT/klartext-$(date +%F_%H%M%S)"
    steg "Dekrypterar till $mal"
    varn "Resultatet är okrypterat. Radera det när du är klar."
    fraga_losen "Backup-lösenordet"
    mkdir -m 700 "$mal"
    printf '%s' "$LOSEN" | "$PMD_PY" -c '
import os, sys, tempfile
from pyiosbackup import Backup
pw = sys.stdin.buffer.read().decode()
with tempfile.TemporaryDirectory(dir=os.environ.get("XDG_RUNTIME_DIR") or "/dev/shm") as tmp:
    tempfile.tempdir = tmp
    Backup.from_path(sys.argv[1], pw).unback(sys.argv[2])
' "$AKTUELL/$UDID" "$mal" || dod "Gick inte. Fel lösenord?"
    ok "Klart: $mal"
    info "SMS/iMessage: HomeDomain/Library/SMS/sms.db    Bilder: CameraRollDomain/Media/DCIM"
}

aterstall() {
    valj_backup
    [[ -f "$AKTUELL/$UDID/Manifest.db" ]] || dod "Ingen backup för $UDID i $AKTUELL"
    local svar
    steg "Återställning"
    varn "Det här skriver över det som finns på telefonen med backupen."
    info "Stäng av 'Hitta min iPhone' först. iOS på telefonen får inte vara äldre än backupen."
    read -rp "    Skriv SKRIV ÖVER för att fortsätta: " svar
    [[ "$svar" == "SKRIV ÖVER" ]] || dod "Avbrutet. Inget är rört."
    fraga_losen "Backup-lösenordet"
    # --no-settings ser bakvänt ut: flaggan matar RestorePreserveSettings, alltså "behåll telefonens
    # nuvarande inställningar". Vi vill ha backupens.
    pmd_hemligt backup2 restore --system --no-settings --password @LOSEN@ "$AKTUELL" \
        || dod "Återställningen avbröts." "MBErrorDomain/211 betyder att 'Hitta min iPhone' är på."
    ok "Klart. Telefonen startar om och laddar ner apparna från App Store."
}

status() {
    local s
    steg "$ROT"
    [[ -d "$AKTUELL" ]] || dod "Ingen backup än."
    du -sh "$AKTUELL"/*/ 2>/dev/null | sed 's/^/    /'
    [[ -d "$SNAPSHOTS" ]] && { echo "    Snapshots:"; for s in "$SNAPSHOTS"/*/; do printf '      %s\n' "$(basename "$s")"; done; }
    for s in "$ROT"/undanlagd-*/ "$ROT"/klartext-*/; do [[ -d "$s" ]] && printf '    Ligger kvar: %s\n' "$s"; done
    df -h "$ROT" | sed 's/^/    /'
    info "Ta bort en snapshot: sudo btrfs subvolume delete $SNAPSHOTS/<namn>"
}

# ---------- huvudprogram ----------

allt_finns() { hitta_motor && har idevicepair; }
krav_motor() { allt_finns || dod "Motorn saknas." "Kör: iphone-backup.sh installera"; }
telefon()    { krav_motor; vanta_pa_telefon; para_ihop; }
hela_backupen() { forbered_mapp; telefon; sakra_kryptering; ta_backup "${1:-}"; verifiera; ta_snapshot; tipsa_om_undanlagd; }

(( EUID != 0 )) || dod "Kör inte som root. Skriptet frågar efter sudo när det behövs."
UDID="${PYMOBILEDEVICE3_UDID:-}"

case "${1:-allt}" in
    allt)
        if allt_finns; then ok "Allt är redan installerat"; else installera; fi
        UDID=""; hela_backupen
        har notify-send && notify-send "iPhone-backup klar" "Krypterad, komplett och testad." 2>/dev/null
        steg "Klart: $AKTUELL/$UDID"
        ;;
    installera) installera ;;
    backup)     UDID=""; hela_backupen "${2:-}" ;;
    verifiera)  krav_motor; verifiera "${2:-}" ;;
    foton)      mkdir -p "$ROT" && chmod 700 "$ROT"; UDID=""; telefon; kopiera_foton ;;
    packa-upp)  krav_motor; packa_upp ;;
    aterstall|återställ) UDID=""; telefon; aterstall ;;
    status)     status ;;
    *)          sed -n '3,20s/^# \{0,1\}//p' "$0" ;;
esac
