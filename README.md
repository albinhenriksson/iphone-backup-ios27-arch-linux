# iphone-backup

Full krypterad iPhone-backup över USB på CachyOS/Arch, i samma format som Finder och iTunes använder.
Ett bash-skript runt [pymobiledevice3](https://github.com/doronz88/pymobiledevice3) som parar telefonen,
slår på krypteringen, tar backupen, bevisar att den går att öppna och tar en btrfs-snapshot.

Skrivet för iPhone 13 Pro Max med iOS 27.3.1.

## Kom igång

```fish
git clone git@github.com:albinhenriksson/iphone-backup.git ~/Git/iphone-backup
mkdir -p ~/bin
ln -sf ~/Git/iphone-backup/iphone-backup.sh ~/bin/iphone-backup
~/bin/iphone-backup
```

Koppla kabeln direkt i datorn, inte via en docka. Telefonen vill ha skärmkoden när den paras, när
krypteringen slås på och i början av varje backup. Står det på 0 % väntar den på koden.

**Glömmer du backup-lösenordet är backupen oläsbar.** Det finns ingen väg runt.

## Kommandon

| Kommando | Gör |
|---|---|
| `iphone-backup` | Allt: installerar vid behov, backup, verifiering, snapshot |
| `iphone-backup installera` | Bara paketen. Kör igen efter iOS-uppdateringar, den uppgraderar motorn |
| `iphone-backup backup` | Bara backupen, inkrementell om det finns en sedan förut |
| `iphone-backup backup --full` | Full backup från noll. Den gamla läggs undan, så det krävs plats för båda |
| `iphone-backup verifiera` | Dekrypterar 300 slumpade filer. `--djup` tar alla |
| `iphone-backup foton` | Kopierar DCIM. Raderar aldrig något på datorn |
| `iphone-backup packa-upp` | Dekrypterar allt till ett vanligt filträd. Resultatet är okrypterat |
| `iphone-backup aterstall` | Skriver tillbaka backupen till telefonen. Förstör det som finns där |
| `iphone-backup status` | Storlek, snapshots och vad som ligger kvar |

Allt hamnar i `~/iPhone-backup`. Annan plats: `IPHONE_BACKUP_DIR=/mnt/disk/iPhone-backup iphone-backup`

```
~/iPhone-backup/
  aktuell/<UDID>/     den levande backupen
  snapshots/<datum>/  skrivskyddade btrfs-snapshots, en per godkänd backup
  foton/DCIM/         från iphone-backup foton
```

## Vad som inte följer med

Apple tillåter ingen komplett diskavbild. Utanför backupen hamnar Face ID, Apple Pay, Mail, apparna själva
och [allt som redan synkas till iCloud](https://support.apple.com/guide/platform-support/supd99445260/web),
även bilder och meddelanden.

- **Bilder:** välj "Hämta och behåll original" i iCloud-bilder, vänta klart och kör `iphone-backup foton`.
- **Meddelanden:** stäng av Meddelanden i iCloud före backupen.

## Varför det är gjort så här

- **Motorn kommer från PyPI via uv, inte från AUR.** AUR-paketet drog den 26 december 2026 in 34 AUR-paket,
  föll i `check()` och fick sedan `qh3` 2.x från extra, fast det kräver `qh3 <2`. Delar av det kraschade.
- **Lösenordet skickas via stdin.** Det syns varken i `ps`, i `/proc/*/cmdline` eller i fish-historiken.
- **Motorns egen `--full` används aldrig.** Den raderar `Manifest.plist`, alltså nycklarna till den gamla
  backupen, innan telefonen har svarat (sett i 11.85.1). Skriptet flyttar undan den gamla istället.
- **Krypteringsläget läses tillbaka från telefonen.** Kommandot kan rapportera OK utan att något slagits på.

## Tester

```fish
~/Git/iphone-backup/tests/kor.sh
env TESTROT=$HOME ~/Git/iphone-backup/tests/kor.sh   # på btrfs, då testas även snapshots
```

Testerna kör hela flödet mot en påhittad iPhone med en äkta krypterad liten backup, och går igenom avbrott,
fel lösenord, trasiga filer och så vidare. De rör varken telefon, system eller `~/iPhone-backup`.

## Status

- Installationen är körd på riktigt i Arch.
- Backup, `foton` och `aterstall` är **inte** körda mot en riktig telefon av den som skrev skriptet.
  Backup och återställning är testade mot simulatorn, `foton` inte alls.
- Samma motor har tagit [krypterade USB-backuper på iOS 27.2](https://github.com/louij2/ios-backup/issues/1).
  iOS 27.3.1 ändrade i MobileBackup och är obekräftat.
