"""Bygger en liten men äkta krypterad iOS-backup: keybag, AES key wrap, Manifest.db och MBFile-arkiv."""
import datetime
import hashlib
import os
import plistlib
import sqlite3
import struct
import tempfile
from pathlib import Path

from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
from cryptography.hazmat.primitives.keywrap import aes_key_wrap

UID = plistlib.UID


def kryptera(nyckel: bytes, data: bytes) -> bytes:
    n = 16 - len(data) % 16
    e = Cipher(algorithms.AES(nyckel), modes.CBC(bytes(16))).encryptor()
    return e.update(data + bytes([n]) * n) + e.finalize()


def tlv(tagg: bytes, varde) -> bytes:
    if isinstance(varde, int):
        varde = struct.pack(">I", varde)
    return tagg + struct.pack(">I", len(varde)) + varde


def mbfile(sokvag: str, storlek: int, nyckel: bytes, mode: int = 0o100644) -> bytes:
    t = 1766700000
    objekt = [
        "$null",
        {"$class": UID(4), "RelativePath": UID(2), "EncryptionKey": UID(3), "LastModified": t, "LastStatusChange": t,
         "Birth": t, "Size": storlek, "Mode": mode, "GroupID": 501, "UserID": 501, "InodeNumber": 1, "Flags": 0,
         "ProtectionClass": 3},
        sokvag,
        {"NS.data": nyckel, "$class": UID(5)},
        {"$classname": "MBFile", "$classes": ["MBFile", "NSObject"]},
        {"$classname": "NSMutableData", "$classes": ["NSMutableData", "NSData", "NSObject"]},
    ]
    return plistlib.dumps({"$version": 100000, "$archiver": "NSKeyedArchiver", "$top": {"root": UID(1)},
                           "$objects": objekt}, fmt=plistlib.FMT_BINARY)


def skapa(enhet: Path, losen: str, antal: int = 600, krypterad: bool = True) -> None:
    enhet.mkdir(parents=True, exist_ok=True)
    salt, dpsl, iterationer, dpic = os.urandom(20), os.urandom(20), 1000, 10000
    k = hashlib.pbkdf2_hmac("sha256", losen.encode(), dpsl, dpic, 32)
    k = hashlib.pbkdf2_hmac("sha1", k, salt, iterationer, 32)
    klasser = {c: os.urandom(32) for c in range(1, 12)}
    keybag = b"".join([
        tlv(b"VERS", 5), tlv(b"TYPE", 1), tlv(b"UUID", os.urandom(16)), tlv(b"HMCK", os.urandom(40)), tlv(b"WRAP", 1),
        tlv(b"SALT", salt), tlv(b"ITER", iterationer), tlv(b"DPWT", 1), tlv(b"DPIC", dpic), tlv(b"DPSL", dpsl)])
    for c, klassnyckel in klasser.items():
        keybag += (tlv(b"UUID", os.urandom(16)) + tlv(b"CLAS", c) + tlv(b"WRAP", 2) + tlv(b"KTYP", 0)
                   + tlv(b"WPKY", aes_key_wrap(k, klassnyckel)))

    with tempfile.TemporaryDirectory() as tmp:
        fil = Path(tmp) / "manifest"
        db = sqlite3.connect(fil)
        db.execute("CREATE TABLE Files (fileID TEXT PRIMARY KEY, domain TEXT, relativePath TEXT, flags INTEGER, file BLOB)")
        for i in range(antal):
            doman, rel = (("HomeDomain", f"Library/SMS/del{i}.db") if i % 2
                          else ("CameraRollDomain", f"Media/DCIM/100APPLE/IMG_{i:04}.HEIC"))
            fid = hashlib.sha1(f"{doman}-{rel}".encode()).hexdigest()
            data, filnyckel = os.urandom(i * 7 % 9000), os.urandom(32)
            (enhet / fid[:2]).mkdir(exist_ok=True)
            (enhet / fid[:2] / fid).write_bytes(kryptera(filnyckel, data) if data else b"")
            inslagen = struct.pack("<I", 3) + aes_key_wrap(klasser[3], filnyckel)
            db.execute("INSERT INTO Files VALUES (?,?,?,1,?)", (fid, doman, rel, mbfile(rel, len(data), inslagen)))
        for i in range(20):  # kataloger har ingen fil på disk och ska inte räknas som saknade
            db.execute("INSERT INTO Files VALUES (?,?,?,2,?)",
                       (f"{i:040x}", "HomeDomain", f"Library/katalog{i}", mbfile("k", 0, b"", 0o40755)))
        db.commit()
        db.close()
        rad = fil.read_bytes()

    manifestnyckel = os.urandom(32)
    (enhet / "Manifest.db").write_bytes(kryptera(manifestnyckel, rad))
    (enhet / "Manifest.plist").write_bytes(plistlib.dumps({
        "IsEncrypted": krypterad, "BackupKeyBag": keybag, "Version": "10.0", "Lockdown": {"ProductVersion": "27.3.1"},
        "ManifestKey": struct.pack("<I", 4) + aes_key_wrap(klasser[4], manifestnyckel)}, fmt=plistlib.FMT_BINARY))
    (enhet / "Status.plist").write_bytes(plistlib.dumps({
        "SnapshotState": "finished", "IsFullBackup": True, "Date": datetime.datetime(2026, 12, 26), "Version": "3.3"}))
    (enhet / "Info.plist").write_bytes(plistlib.dumps({"Target Identifier": enhet.name, "Device Name": "Fejkfon"}))
