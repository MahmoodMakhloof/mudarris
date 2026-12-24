"""Lets a virtual phone reach a server that only exists on this machine: its names, and the authority its Caddy signs with."""
import subprocess

STORE = "/system/etc/security/cacerts"
# Since Android 14 the authorities come in a module of their own, which each app sees by a mount it got from the zygote.
MODULE = "/apex/com.android.conscrypt/cacerts"


def introduce(phone, ca, domain):
    names = " ".join(f"{p}{domain}" for p in ("", "www.", "api.", "files."))
    # Android finds an authority by the old hash of its subject.
    name = subprocess.run(
        ["openssl", "x509", "-in", ca, "-noout", "-subject_hash_old"], capture_output=True, text=True, check=True
    ).stdout.strip()
    phone.root()
    phone.adb("push", ca, f"/data/local/tmp/{name}.0")
    # /system is read only: other folders are put in its place until the phone restarts. 10.0.2.2 is this machine.
    phone.shell(
        "set -e; cd /data/local/tmp; rm -rf roots; mkdir roots; "
        f"if [ -d {MODULE} ]; then cp {MODULE}/* roots/; else cp {STORE}/* roots/; fi; cp {name}.0 roots/; "
        f"mount -t tmpfs tmpfs {STORE}; cp roots/* {STORE}/; "
        f"chown root:root {STORE}/*; chmod 755 {STORE}; chmod 644 {STORE}/*; "
        f"chcon u:object_r:system_file:s0 {STORE} {STORE}/*; "
        f"if [ -d {MODULE} ]; then for z in $(pidof zygote64 zygote); do "
        f"nsenter --mount=/proc/$z/ns/mnt -- mount -o bind {STORE} {MODULE}; done; fi; "
        f"cat /system/etc/hosts > hosts; echo >> hosts; echo '10.0.2.2 {names}' >> hosts; "
        "chmod 644 hosts; chcon u:object_r:system_file:s0 hosts; mount -o bind hosts /system/etc/hosts"
    )
