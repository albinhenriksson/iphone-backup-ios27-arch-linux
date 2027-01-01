"""Låtsas-pymobiledevice3: samma kommandon som skriptet använder, men mot en påhittad telefon.

Läget ligger i $FEJK_LAGE. $FEJK_FEL väljer vad som ska gå sönder.
"""
import os
import sys
from pathlib import Path

LAGE = Path(os.environ["FEJK_LAGE"])
FEL = os.environ.get("FEJK_FEL", "")
UDID = "00008110-000A1B2C3D4E5F60"


def backup(rot: Path, full: bool, losen: Path) -> int:
    enhet = rot / UDID
    if full:
        # Som riktiga pymobiledevice3 11.85.1: nycklarna raderas innan telefonen har svarat.
        (enhet / "Manifest.plist").unlink(missing_ok=True)
    if FEL == "avbrott":
        print("ERROR Connection terminated", file=sys.stderr)
        return 1
    from pymobiledevice3.syntetisk_backup import skapa

    skapa(enhet, losen.read_text(), krypterad=FEL != "okrypterad")
    filer = sorted(p for p in enhet.glob("??/*") if p.stat().st_size > 32)
    if FEL == "saknade_filer":
        for p in filer[:3]:
            p.unlink()
    if FEL == "trasiga_filer":
        for p in filer:
            p.write_bytes(os.urandom(p.stat().st_size))
    return 0


def main() -> int:
    a = sys.argv[1:]
    losen = LAGE / "losen"
    with open(LAGE / "anrop.log", "a") as f:
        f.write(repr(a) + "\n")
    with open(LAGE / "cmdline.log", "ab") as f:
        f.write(Path("/proc/self/cmdline").read_bytes() + b"\n")

    if "--help" in a:
        return 0
    if a == ["version"]:
        print("0.0-fejk")
        return 0
    if a[:1] == ["lockdown"]:
        return 0 if (LAGE / "parad").exists() else 1
    if a == ["backup2", "encryption"]:
        print("on" if losen.exists() else "off")
        return 0
    if a[:2] == ["backup2", "encryption"]:
        assert a[2] == "-b" and Path(a[3]).is_dir() and a[4:6] == ["--", "on"], a
        if FEL != "tyst_kryptering":
            losen.write_text(a[6])
        return 0
    if a[:2] == ["backup2", "backup"]:
        return backup(Path(a[-1]), "--full" in a, losen)
    if a[:2] == ["backup2", "restore"]:
        assert a[2:5] == ["--system", "--no-settings", "--password"] and a[5] == losen.read_text(), a
        return 0
    print("okänt kommando", a, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
