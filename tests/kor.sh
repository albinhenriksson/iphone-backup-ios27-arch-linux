#!/usr/bin/env bash
#
# Kör iphone-backup.sh mot en påhittad iPhone. Rör varken telefon, system eller ~/iPhone-backup.
# Kräver att motorn finns: ./iphone-backup.sh installera
#
#   tests/kor.sh                      i en tempkatalog
#   TESTROT=~/ngnstans tests/kor.sh   på valfritt filsystem. Snapshot-testet kräver btrfs

set -uo pipefail
HAR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
SKRIPT="${SKRIPT:-$HAR/../iphone-backup.sh}"
LOSEN='-långt lösenord å@%s'       # streck, mellanslag, utf-8 och % på en gång
TMP="$(mktemp -d "${TESTROT:-${TMPDIR:-/tmp}}/iphone-backup-test.XXXXXX")"
stada() {  # skrivskyddade btrfs-snapshots måste låsas upp innan rm biter
    local s
    for s in "$TMP"/ib/snapshots/*/; do [[ -d "$s" ]] && btrfs property set -ts "$s" ro false; done
    rm -rf "${@}"
}
trap 'stada "$TMP"' EXIT
export FEJK_LAGE="$TMP/lage" IPHONE_BACKUP_DIR="$TMP/ib" XDG_RUNTIME_DIR="$TMP/run" PYTHONDONTWRITEBYTECODE=1
export PYTHONPATH="$HAR/fejk/python" PATH="$HAR/fejk/bin:$PATH"
AKTUELL="$IPHONE_BACKUP_DIR/aktuell/00008110-000A1B2C3D4E5F60"
bra=0 fel=0 UT="" KOD=0

nollstall() { stada "$FEJK_LAGE" "$IPHONE_BACKUP_DIR" "$XDG_RUNTIME_DIR"; mkdir -p "$FEJK_LAGE" "$XDG_RUNTIME_DIR"; }
kor() {  # kor <fel> <kommando...>   svaren läses från SVAR
    local f="$1"; shift
    UT="$(printf '%s\n' "${SVAR[@]}" | FEJK_FEL="$f" bash "$SKRIPT" "$@" 2>&1)"; KOD=$?
}
kolla() {  # kolla <namn> <villkor...>
    local namn="$1"; shift
    if "$@"; then bra=$((bra + 1)); printf '[OK]  %s\n' "$namn"
    else fel=$((fel + 1)); printf '[FEL] %s (kod %s)\n' "$namn" "$KOD"; tail -n 12 <<<"$UT" | sed 's/^/        | /'; fi
}
gick()      { (( KOD == 0 )) && [[ "$UT" == *"$1"* ]]; }
stoppade()  { (( KOD != 0 )) && [[ "$UT" == *"$1"* ]]; }
frisk_bas() { nollstall; SVAR=("$LOSEN" "$LOSEN"); kor "" backup; SVAR=("$LOSEN"); }

nollstall
SVAR=(kort kort "$LOSEN" "$LOSEN")
kor "" allt
kolla "allt från noll: parar, krypterar, tar backup, verifierar" gick "Backupen är krypterad, komplett och går att öppna"
if [[ "$KOD" != 0 && "$UT" == *uv* ]]; then echo "Saknas motorn? Kör ./iphone-backup.sh installera"; exit 1; fi
kolla "för kort lösenord avvisas" gick "Minst 12 tecken"
kolla "lösenordet syns aldrig i någon kommandorad" bash -c '! grep -aq "långt lösenord" "$FEJK_LAGE/cmdline.log"'
kolla "ingen dekrypterad Manifest.db blir kvar i temp" test -z "$(ls -A "$XDG_RUNTIME_DIR")"
kolla "backupmappen är privat (0700)" test "$(stat -c %a "$IPHONE_BACKUP_DIR")" = 700
if [[ "$(stat -f -c %T "$TMP")" == btrfs ]]; then
    kolla "btrfs: skrivskyddad snapshot" bash -c 's=("$IPHONE_BACKUP_DIR"/snapshots/*); [[ -d "${s[0]}" ]] && ! touch "${s[0]}/x" 2>/dev/null'
else
    echo "[--]  btrfs-snapshot (testkatalogen ligger inte på btrfs)"
fi

SVAR=("$LOSEN")
kor "" backup;                  kolla "andra körningen: krypteringen redan på" gick "Redan på"
kor "" verifiera --djup;        kolla "djup verifiering tar alla filer" gick "600 av 600"
SVAR=(heltfel);  kor "" verifiera; kolla "fel lösenord upptäcks" stoppade "Fel backup-lösenord"
SVAR=("");       kor "" backup;    kolla "bortglömt lösenord stoppar före backupen" stoppade "måste bytas först"
SVAR=("$LOSEN")
kor "" packa-upp
kolla "packa-upp ger ett läsbart träd" bash -c 'ls "$IPHONE_BACKUP_DIR"/klartext-*/HomeDomain/Library/SMS/del1.db >/dev/null'
SVAR=(ja);                      kor "" aterstall; kolla "återställning kräver exakt bekräftelse" stoppade "Inget är rört"
kolla "  och rörde inte telefonen" bash -c '! grep -q restore "$FEJK_LAGE/anrop.log"'
SVAR=("SKRIV ÖVER" "$LOSEN");   kor "" aterstall; kolla "återställning med bekräftelse" gick "Klart."

frisk_bas; kor saknade_filer backup;   kolla "saknade filer upptäcks" stoppade "Filer saknas"
frisk_bas; kor trasiga_filer backup;   kolla "trasiga filer upptäcks" stoppade "Filer är trasiga"
frisk_bas; kor okrypterad backup;      kolla "okrypterad backup underkänns" stoppade "INTE krypterad"
frisk_bas; kor tva_enheter backup;     kolla "två inkopplade enheter" stoppade "Flera Apple-enheter"
frisk_bas; kor avbrott backup;         kolla "avbruten backup ger fel" stoppade "Backupen avbröts"
kor "" verifiera;                      kolla "  och den förra går fortfarande att öppna" gick "går att öppna"

frisk_bas; kor "" backup --full;       kolla "full backup" gick "går att öppna"
frisk_bas; kor avbrott backup --full;  kolla "avbruten full backup ger fel" stoppade "Backupen avbröts"
undan=("$IPHONE_BACKUP_DIR"/undanlagd-*)
if [[ -d "${undan[0]}" ]]; then rm -rf "$IPHONE_BACKUP_DIR/aktuell"; mv "${undan[0]}" "$IPHONE_BACKUP_DIR/aktuell"; fi
kor "" verifiera;                      kolla "  och den förra går fortfarande att öppna" gick "går att öppna"
kolla "motorns egen --full används aldrig" bash -c '! grep -q -e --full "$FEJK_LAGE/anrop.log"'

nollstall; SVAR=("$LOSEN" "$LOSEN")
kor tyst_kryptering backup;            kolla "kryptering som tyst uteblir stoppar allt" stoppade "fortfarande av"
kolla "  och ingen backup togs" test ! -e "$AKTUELL"
kolla "sudo anropades aldrig" test ! -e "$FEJK_LAGE/sudo"

printf '\n%s av %s gick igenom\n' "$bra" "$((bra + fel))"
(( fel == 0 ))
