"""Render per-host sops files from KeePassXC and push them to the hosts (over ssh, or locally on the host itself).

Nothing secret ever lives in the repo. KeePassXC is the source of truth, laid out as:

    <root group>/                       NIXLAB_KDBX_GROUP, default "nixlab"
      shared/<sops key path>            used by every host with features.nixos.secrets.useShared, and for
                                        the keys in features.nixos.secrets.sharedAllow by the others
      <host>/<sops key path>            host specific, wins over shared
      <host>/ageKey                     the host's age identity (`age-keygen -pq`), installed at
                                        features.nixos.secrets.ageKeyFile (root:wheel 0440)
      <host>/bootstrap/<any title>      files copied by nixos-anywhere on install;
                                        custom attributes "path" (absolute) and "mode" (octal, default 0600)
      <host>/diskPassword               LUKS passphrase of hosts with features.nixos.disks.encryption; only
                                        `bootstrap --disk-key` reads it (the installer's tmpfs, never the disk)

A sops key path like features/home/git/extraConfig is a group per segment, the last one being the entry title.
The value is the entry's single attachment if it has one (multi-line files), its password otherwise.

The host decrypts with its ageKey (or, with ageKeyFile = null, its SSH host key from the bootstrap entries); the
recipient is derived from that entry, so KeePassXC is the only place a key lives.

A container (hosts.<name>.container) gets its files through the host running it, into the container's root.
"""

import argparse
import base64
import getpass
import gzip
import json
import os
import shlex
import subprocess
import sys
import tempfile
import uuid
import xml.etree.ElementTree as ET
from pathlib import Path

HOST_KEY = "/etc/ssh/ssh_host_ed25519_key"


def die(msg):
    print(f"error: {msg}", file=sys.stderr)
    sys.exit(1)


def run(cmd, data=None, check=True, **kwargs):
    res = subprocess.run(cmd, check=False, input=data, capture_output=True, **kwargs)
    if check and res.returncode != 0:
        die(f"{shlex.join(cmd)} failed:\n{res.stderr.decode(errors='replace').strip()}")
    return res


def nix_eval(attr, raw=False):
    flake = os.environ.get("NIXLAB_FLAKE", ".")
    cmd = ["nix", "eval", "--raw" if raw else "--json", f"{flake}#{attr}"]
    print(f"evaluating {attr} ...", file=sys.stderr)
    out = run(cmd).stdout.decode()
    return out if raw else json.loads(out)


def kpcli_args():
    return shlex.split(os.environ.get("KEEPASSXC_CLI_ARGS", ""))


def kdbx_path():
    path = os.environ.get("NIXLAB_KDBX")
    if not path:
        die("set NIXLAB_KDBX to the KeePassXC database holding the nixlab secrets")
    return path


# --- KeePassXC ------------------------------------------------------------------------------------------------


class KeePassXC:
    """keepassxc-cli with the password asked once and handed to every call on stdin."""

    def __init__(self):
        self.args = kpcli_args()
        self.path = kdbx_path()
        self.password = None
        if "--no-password" not in self.args:
            self.password = getpass.getpass(f"Password to unlock {self.path}: ")

    def run(self, command, *args):
        cmd = ["keepassxc-cli", command, "--quiet", *self.args, self.path, *args]
        stdin = None if self.password is None else (self.password + "\n").encode()
        res = subprocess.run(cmd, check=False, input=stdin, capture_output=True)
        if res.returncode != 0:
            die(f"keepassxc-cli {command} failed:\n{res.stderr.decode(errors='replace').strip()}")
        return res.stdout


class Entry:
    def __init__(self, kp, path, strings, attachments):
        self.kp = kp
        self.path = path
        self.strings = strings
        # name -> bytes, or None when the export left the content out (KDBX 4 exports carry no binaries)
        self.attachments = attachments

    def value(self, where):
        if len(self.attachments) > 1:
            die(f"{where}: more than one attachment, can't tell which one is the value")
        if self.attachments:
            name, data = next(iter(self.attachments.items()))
            if data is None:
                data = self.kp.run("attachment-export", self.path, name, "--stdout")
                self.attachments[name] = data
            try:
                return data.decode()
            except UnicodeDecodeError:
                die(f"{where}: attachment is not UTF-8 text")
        return self.strings.get("Password", "")


class Group:
    def __init__(self):
        self.groups = {}
        self.entries = {}

    def find(self, path):
        """Entry at a /-separated path, or None."""
        *dirs, title = path.split("/")
        group = self
        for name in dirs:
            group = group.groups.get(name)
            if group is None:
                return None
        return group.entries.get(title)

    def walk(self, prefix=""):
        for title, entry in self.entries.items():
            yield prefix + title, entry
        for name, group in self.groups.items():
            yield from group.walk(f"{prefix}{name}/")


def load_kdbx():
    """Unlock the database (password asked once) and parse its XML export in memory."""
    kp = KeePassXC()
    root = ET.fromstring(kp.run("export", "--format", "xml"))

    binaries = {}
    for binary in root.iterfind("./Meta/Binaries/Binary"):
        data = base64.b64decode(binary.text or "")
        if binary.get("Compressed") == "True":
            data = gzip.decompress(data)
        binaries[binary.get("ID")] = data
    recycle_bin = root.findtext("./Meta/RecycleBinUUID")

    def parse(elem, prefix):
        group = Group()
        for child in elem.findall("Group"):
            if child.findtext("UUID") == recycle_bin:
                continue
            name = child.findtext("Name")
            group.groups[name] = parse(child, f"{prefix}{name}/")
        for entry in elem.findall("Entry"):  # direct children only, <History> holds old versions
            strings = {s.findtext("Key"): s.findtext("Value") or "" for s in entry.findall("String")}
            attachments = {b.findtext("Key"): binaries.get(b.find("Value").get("Ref")) for b in entry.findall("Binary")}
            title = strings.get("Title", "")
            group.entries[title] = Entry(kp, prefix + title, strings, attachments)
        return group

    top = root.find("./Root/Group")
    if top is None:
        die("empty KeePassXC export")
    base = parse(top, "")
    name = os.environ.get("NIXLAB_KDBX_GROUP", "nixlab")
    for part in name.split("/"):
        base = base.groups.get(part)
        if base is None:
            die(f"group '{name}' not found in {kdbx_path()}")
    return base


# --- rendering ------------------------------------------------------------------------------------------------


def manifest(host):
    return nix_eval(f"nixosConfigurations.{host}.config.features.nixos.secrets.manifest")


def shared_allowed(man, key):
    return man["useShared"] or key in man.get("sharedAllow", [])


def resolve(db, host, man):
    """{key: (value, source)} for every key the host needs; exits listing all missing keys."""
    host_group = db.groups.get(host, Group())
    shared = db.groups.get("shared", Group())
    values, missing = {}, []
    for key in man["keys"]:
        for source, group in ((host, host_group), ("shared", shared)):
            if source == "shared" and not shared_allowed(man, key):
                continue
            entry = group.find(key)
            if entry is not None:
                values[key] = (entry.value(f"{source}/{key}"), source)
                break
        else:
            missing.append(key)
    if missing:
        where = f"'{host}'" + (" or 'shared'" if man["useShared"] else "")
        allowed = "" if man["useShared"] else " (also looked in 'shared')"
        lines = [key + (allowed if shared_allowed(man, key) else "") for key in missing]
        die(f"missing in {where}:\n  " + "\n  ".join(lines))
    return values


def bootstrap_files(db, host):
    """[(path, mode, content)] from <host>/bootstrap."""
    group = db.groups.get(host, Group()).groups.get("bootstrap", Group())
    files = []
    for title, entry in group.entries.items():
        path = entry.strings.get("path")
        if not path or not path.startswith("/"):
            die(f"{host}/bootstrap/{title}: custom attribute 'path' must be an absolute path")
        mode = int(entry.strings.get("mode") or "0600", 8)
        files.append((path, mode, entry.value(f"{host}/bootstrap/{title}")))
    return files


def age_identity(db, host):
    entry = db.groups.get(host, Group()).entries.get("ageKey")
    if entry is None:
        die(f"no {host}/ageKey entry (create one from `age-keygen -pq`)")
    return entry.value(f"{host}/ageKey").strip() + "\n"


def disk_password(db, host):
    entry = db.groups.get(host, Group()).entries.get("diskPassword")
    if entry is None:
        die(f"no {host}/diskPassword entry (the host has features.nixos.disks.encryption)")
    return entry.value(f"{host}/diskPassword").rstrip("\n")


def recipient(db, host, man):
    """age recipient matching the key the host decrypts with."""
    if man["ageKeyFile"]:
        return run(["age-keygen", "-y"], data=age_identity(db, host).encode()).stdout.decode().strip()
    files = {path: content for path, _, content in bootstrap_files(db, host)}
    private = files.get(HOST_KEY)
    if private is None:
        die(f"no {host}/bootstrap entry with path {HOST_KEY}")
    public = run(["ssh-keygen", "-y", "-f", "/dev/stdin"], data=private.encode()).stdout
    return run(["ssh-to-age"], data=public).stdout.decode().strip()


def encrypt(values, age_recipient):
    tree = {}
    for key, (value, _) in values.items():
        *dirs, leaf = key.split("/")
        node = tree
        for name in dirs:
            node = node.setdefault(name, {})
            if not isinstance(node, dict):
                die(f"{key} collides with a value at a shorter path")
        if leaf in node:
            die(f"{key} collides with a nested key")
        node[leaf] = value
    cmd = [
        "sops", "--config", "/dev/null", "encrypt",
        "--input-type", "json", "--output-type", "yaml",
        "--filename-override", "secrets.sops.yaml",
        "--age", age_recipient,
    ]  # fmt: skip
    return run(cmd, data=json.dumps(tree).encode()).stdout


def render(db, host):
    man = manifest(host)
    values = resolve(db, host, man)
    for key, (_, source) in sorted(values.items()):
        print(f"  {source:>10}  {key}", file=sys.stderr)
    return man, encrypt(values, recipient(db, host, man))


# --- commands -------------------------------------------------------------------------------------------------


def all_hosts():
    flake = os.environ.get("NIXLAB_FLAKE", ".")
    out = run(["nix", "eval", "--json", f"{flake}#nixosConfigurations", "--apply", "builtins.attrNames"])
    return json.loads(out.stdout)


def cmd_check(args):
    db = load_kdbx()
    hosts = args.hosts or all_hosts()
    used_shared, failed = set(), False
    for host in hosts:
        print(f"== {host}")
        man = manifest(host)
        host_group = db.groups.get(host, Group())
        for key in man["keys"]:
            if host_group.find(key):
                source = host
            elif shared_allowed(man, key) and db.groups.get("shared", Group()).find(key):
                source = "shared"
                used_shared.add(key)
            else:
                source, failed = "MISSING", True
            print(f"  {source:>10}  {key}")
        if man["diskPassword"]:
            present = host_group.entries.get("diskPassword") is not None
            failed = failed or not present
            print(f"  {host if present else 'MISSING':>10}  diskPassword")
        for key, _ in host_group.walk():
            if key in ("ageKey", "diskPassword") or key in man["keys"] or key.startswith("bootstrap/"):
                continue
            print(f"  {'unused':>10}  {host}/{key}")
        try:
            r = recipient(db, host, man)
            print(f"  {'recipient':>10}  {r if len(r) < 80 else r[:20] + '…' + r[-8:]}")
        except SystemExit:
            failed = True
    if not args.hosts:
        for key, _ in db.groups.get("shared", Group()).walk():
            if key not in used_shared:
                print(f"  {'unused':>10}  shared/{key}")
    sys.exit(1 if failed else 0)


def cmd_push(args):
    db = load_kdbx()
    containers = nix_eval("containerHosts")
    for host in args.hosts:
        print(f"== {host}", file=sys.stderr)
        man, encrypted = render(db, host)
        # a container (hosts.<name>.container) gets its files from the host running it, straight into its root:
        # without them it has no user password, so nothing in it could sudo yet
        container = None if args.target else containers.get(host)
        machine = container["host"] if container else host
        # hosts without an ssh server (features.nixos.ssh.server.enable = false) push from the machine itself
        local = not args.target and machine == os.uname().nodename
        target = (
            "localhost"
            if local
            else args.target
            or "{}@{}".format(
                nix_eval(f"nixosConfigurations.{machine}.config.features.nixos.user.name", raw=True),
                nix_eval(f"hostnames.{machine}", raw=True),
            )
        )

        def on_host(command, tty=False, target=target, local=local):
            return ["sh", "-c", command] if local else ["ssh", *(["-t"] if tty else []), target, command]

        if container:
            # its user namespace starts at idBase: container root and wheel (gid 1) as the host sees them
            root = shlex.quote(f"/var/lib/nixos-containers/{host}")
            owner = f"-o {container['idBase']} -g {container['idBase'] + 1}"
            # before the first start the tree isn't shifted yet, nspawn would shift these files a second time
            script = f"[ -d {root}/etc ] || {{ echo 'start container@{host} first' >&2; exit 1; }}; rc=0"
        else:
            root, owner, script = "", "-o root -g wheel", "rc=0"

        installs = [(man["file"], encrypted)]
        if man["ageKeyFile"]:
            # hosts installed before the identity existed (or rotated since) get it here
            installs.append((man["ageKeyFile"], age_identity(db, host).encode()))
        for dest, data in installs:
            # through a user-owned temp file (0600, mktemp): sudo may need the terminal for its password
            tmp = run(on_host('f=$(mktemp) && cat >"$f" && echo "$f"'), data=data).stdout.decode().strip()
            dest, tmp = root + shlex.quote(dest), shlex.quote(tmp)
            if container:
                script += f"; install -d -m 0755 {owner} $(dirname {dest}) || rc=1"
            script += f"; install -D -m 0440 {owner} {tmp} {dest} || rc=1; rm -f {tmp}"
        script += "; [ $rc -eq 0 ] || exit $rc"
        # oneshot units that copy a secret elsewhere (init-kubeconfig, init-gnupg...) have finished long ago,
        # restarting sops-nix doesn't propagate to them, so they keep serving the old copy until re-run
        refresh = (
            "systemctl --user restart sops-nix.service 2>/dev/null || exit 0; "
            "systemctl --user list-dependencies --reverse --plain sops-nix.service | tail -n +2 "
            "| grep -o '[^ ]*\\.service$' | xargs -r systemctl --user restart"
        )
        if args.apply and container:
            user = nix_eval(f"nixosConfigurations.{host}.config.features.nixos.user.name", raw=True)
            # activation inside, then the user's own manager there (through machined)
            script += f"; nixos-container run {host} -- /run/current-system/activate >/dev/null"
            script += f"; machinectl shell -q {user}@{host} /bin/sh -c {shlex.quote(refresh)} >/dev/null"
        elif args.apply:
            script += "; /run/current-system/activate >/dev/null"
        install = subprocess.run(on_host(f"sudo sh -c {shlex.quote(script)}", tty=True), check=False)
        if install.returncode != 0:
            die(f"installing {man['file']} for {host} on {target} failed")
        if args.apply:
            if not container:
                run(on_host(refresh))
            print(f"{host}: secrets updated, restart services that read them at startup", file=sys.stderr)
        else:
            print(f"{host}: {man['file']} replaced, used from the next activation on (or --apply)", file=sys.stderr)


def cmd_bootstrap(args):
    """Write the bootstrap files and the encrypted secrets file into a directory for nixos-anywhere."""
    db = load_kdbx()
    man, encrypted = render(db, args.host)
    if man["diskPassword"]:
        if not args.disk_key:
            die(f"{args.host} has disk encryption, pass --disk-key FILE (outside DIR: it must not reach the disk)")
        fd = os.open(args.disk_key, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as fh:
            fh.write(disk_password(db, args.host))
    out = Path(args.dir)
    files = bootstrap_files(db, args.host) + [(man["file"], 0o440, None)]
    if man["ageKeyFile"]:
        files.append((man["ageKeyFile"], 0o440, age_identity(db, args.host)))
    for path, mode, content in files:
        dest = out / path.lstrip("/")
        dest.parent.mkdir(parents=True, exist_ok=True)
        fd = os.open(dest, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "wb") as fh:
            fh.write(encrypted if content is None else content.encode())
        os.chmod(dest, mode)


def cmd_import(args):
    """One-off migration: decrypt the repo's old sops files and write them into a new KeePassXC database."""
    src = Path(args.checkout)
    out = Path(args.database)
    if out.exists():
        die(f"{out} exists; import creates a new database, merge it afterwards with keepassxc-cli merge")

    root = {"groups": {}, "entries": []}

    def group_at(path):
        node = root
        for name in path:
            node = node["groups"].setdefault(name, {"groups": {}, "entries": []})
        return node

    def add(path, value, extra=None):
        *dirs, title = path
        entries = group_at(dirs)["entries"]
        if any(e["title"] == title for e in entries):
            die(f"{'/'.join(path)} defined twice")
        entries.append({"title": title, "value": value, "extra": extra or {}})

    def leaves(node, prefix=()):
        if isinstance(node, dict):
            for k, v in node.items():
                yield from leaves(v, (*prefix, k))
        else:
            yield prefix, node

    skipped = []
    sops_files = sorted(src.glob("modules/**/secrets.sops.yaml"))
    if not sops_files:
        die(f"no secrets.sops.yaml under {src}/modules")
    for f in sops_files:
        rel = f.relative_to(src / "modules").parts
        if rel[0] == "hosts":
            top = rel[1]
        elif rel[0] == "features":
            top = "shared"
        else:
            die(f"don't know where {f} belongs")
        print(f"decrypting {f.relative_to(src)} -> {top}", file=sys.stderr)
        data = json.loads(run(["sops", "decrypt", "--output-type", "json", str(f)]).stdout)
        for item in data.pop("bootstrap", []):
            # the old bootstrap script wrote the content with exactly one trailing newline
            content = str(item["content"]).rstrip("\n") + "\n"
            extra = {"path": item["path"], "mode": str(item.get("mode", "0600"))}
            add((top, "bootstrap", Path(item["path"]).name), content, extra)
        for path, value in leaves(data):
            key = "/".join(path)
            if key == "features/nixos/user/homeAgeKey":
                skipped.append(f"{top}/{key}")
                continue
            add((top, *path), value if isinstance(value, str) else json.dumps(value))

    name = os.environ.get("NIXLAB_KDBX_GROUP", "nixlab")
    xml = to_keepass_xml(name, root)
    # plaintext export only ever lives in a private tmpfs file for the duration of the import
    runtime = os.environ.get("XDG_RUNTIME_DIR") or "/dev/shm"
    with tempfile.NamedTemporaryFile(dir=runtime, suffix=".xml") as tmp:
        os.chmod(tmp.name, 0o600)
        tmp.write(xml)
        tmp.flush()
        print(f"creating {out}, choose its password:", file=sys.stderr)
        if subprocess.run(["keepassxc-cli", "import", "-p", tmp.name, str(out)], check=False).returncode != 0:
            die("keepassxc-cli import failed")
    for key in skipped:
        print(f"skipped {key} (obsolete: home-manager decrypts with the host key now)", file=sys.stderr)


def to_keepass_xml(name, root):
    binaries = []

    def uid():
        return base64.b64encode(uuid.uuid4().bytes).decode()

    def group_xml(parent, gname, node):
        g = ET.SubElement(parent, "Group")
        ET.SubElement(g, "UUID").text = uid()
        ET.SubElement(g, "Name").text = gname
        for entry in node["entries"]:
            e = ET.SubElement(g, "Entry")
            ET.SubElement(e, "UUID").text = uid()
            value = entry["value"]
            strings = {"Title": entry["title"], **entry["extra"]}
            if "\n" not in value:
                strings["Password"] = value
            for key, val in strings.items():
                s = ET.SubElement(e, "String")
                ET.SubElement(s, "Key").text = key
                v = ET.SubElement(s, "Value")
                v.text = val
                if key == "Password":
                    v.set("ProtectInMemory", "True")
            if "\n" in value:
                binaries.append(value.encode())
                b = ET.SubElement(e, "Binary")
                ET.SubElement(b, "Key").text = "value"
                ET.SubElement(b, "Value").set("Ref", str(len(binaries) - 1))
        for child, cnode in sorted(node["groups"].items()):
            group_xml(g, child, cnode)

    doc = ET.Element("KeePassFile")
    meta = ET.SubElement(doc, "Meta")
    ET.SubElement(meta, "Generator").text = "nixlab-secrets"
    rootel = ET.SubElement(doc, "Root")
    top = ET.SubElement(rootel, "Group")
    ET.SubElement(top, "UUID").text = uid()
    ET.SubElement(top, "Name").text = "Root"
    parent = top
    *parents, last = name.split("/")
    for gname in parents:
        parent = ET.SubElement(parent, "Group")
        ET.SubElement(parent, "UUID").text = uid()
        ET.SubElement(parent, "Name").text = gname
    group_xml(parent, last, root)
    bins = ET.Element("Binaries")
    for i, data in enumerate(binaries):
        b = ET.SubElement(bins, "Binary", ID=str(i), Compressed="True")
        b.text = base64.b64encode(gzip.compress(data)).decode()
    meta.append(bins)
    return ET.tostring(doc, encoding="utf-8", xml_declaration=True)


def main():
    parser = argparse.ArgumentParser(
        prog="secrets", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    sub = parser.add_subparsers(required=True)

    p = sub.add_parser("check", help="show where every key of the hosts comes from, and unused entries")
    p.add_argument("hosts", nargs="*", help="default: all hosts (also reports unused shared entries)")
    p.set_defaults(func=cmd_check)

    p = sub.add_parser("push", help="render the hosts' secrets files and install them over ssh (or locally)")
    p.add_argument("--apply", action="store_true", help="re-run activation so sops-nix decrypts the new file now")
    p.add_argument(
        "--target", help="ssh destination, default <user>@<deployHostname>; none for the machine you run it on"
    )
    p.add_argument("hosts", nargs="+")
    p.set_defaults(func=cmd_push)

    p = sub.add_parser("bootstrap", help="write bootstrap files + secrets file into DIR for nixos-anywhere")
    p.add_argument("--disk-key", help="write the LUKS passphrase here when the host encrypts its disk")
    p.add_argument("host")
    p.add_argument("dir")
    p.set_defaults(func=cmd_bootstrap)

    p = sub.add_parser("import", help="one-off: move an old checkout's sops files into a new KeePassXC database")
    p.add_argument("checkout", help="checkout that still has the secrets.sops.yaml files")
    p.add_argument("database", help="new .kdbx to create")
    p.set_defaults(func=cmd_import)

    args = parser.parse_args()
    if args.func is cmd_push and args.target and len(args.hosts) > 1:
        die("--target works with a single host")
    args.func(args)


if __name__ == "__main__":
    main()
