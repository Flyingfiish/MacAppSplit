"""Collect the Go sources and license notices for a single target, without unrelated optional stacks."""
from collections import defaultdict
from pathlib import Path
import json
import shutil
import subprocess
import sys
import tarfile


def go(*args):
    return subprocess.check_output(["go", *args], text=True)


def packages():
    fields = ("ImportPath,Module,Dir,GoFiles,EmbedFiles,CFiles,CgoFiles,CXXFiles,SFiles,FFiles,"
              "HFiles,MFiles,SysoFiles,SwigFiles,SwigCXXFiles")
    data = go("list", "-mod=readonly", "-tags=with_gvisor", "-deps", "-json=" + fields, "./cmd/sing-box")
    decoder = json.JSONDecoder()
    offset = 0
    while offset < len(data):
        if data[offset].isspace():
            offset += 1
            continue
        entry, offset = decoder.raw_decode(data, offset)
        module = entry.get("Module")
        if module and not module.get("Main"):
            yield module, entry


def collect():
    manifest = json.loads(go("mod", "edit", "-json"))
    if manifest["Module"]["Path"] != "github.com/sagernet/sing-box" or manifest.get("Replace"):
        raise RuntimeError("Unexpected module or replacement in sing-box source")
    versions = {m["Path"]: m["Version"] for m in manifest["Require"]}
    packages_by_module = defaultdict(set)
    go_versions = {}
    files = set()
    modules = {}
    vendor = Path("vendor")
    vendor.mkdir()
    for module, entry in packages():
        name = module["Path"]
        if module["Version"] != versions[name] or not module.get("Sum"):
            raise RuntimeError("Unexpected module version for " + name)
        root = Path(module["Dir"])
        modules[name] = root
        packages_by_module[name].add(entry["ImportPath"])
        go_versions[name] = module.get("GoVersion")
        for field, names in entry.items():
            if field.endswith("Files"):
                for source in names:
                    path = Path(entry["Dir"]) / source
                    files.add((path, Path(name) / path.relative_to(root)))

    for name, root in modules.items():
        notices = [p for p in root.rglob("*") if p.is_file() and
                   p.name.upper().startswith(("LICENSE", "LICENCE", "COPYING", "NOTICE", "PATENTS", "AUTHORS"))]
        if not notices:
            raise RuntimeError("No license found for " + name)
        for path in notices:
            files.add((path, Path(name) / path.relative_to(root)))
    for source, relative in sorted(files):
        if relative.is_absolute() or ".." in relative.parts or source.is_symlink():
            raise RuntimeError("Invalid source path")
        target = vendor / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)

    with (vendor / "modules.txt").open("w") as out:
        for name, version in sorted(versions.items()):
            out.write(f"# {name} {version}\n")
            language = go_versions.get(name)
            out.write("## explicit" + ("; go " + language if language else "") + "\n")
            for package in sorted(packages_by_module[name]):
                out.write(package + "\n")
    print(f"Collected {len(files)} source and license files from {len(modules)} modules")


def archive(destination):
    # Keep metadata identical across build machines. The DMG compresses this tar.
    with tarfile.open(destination, "w", format=tarfile.GNU_FORMAT) as tar:
        for path in sorted(Path("vendor").rglob("*")):
            if not path.is_file():
                continue
            info = tarfile.TarInfo(path.as_posix())
            info.size = path.stat().st_size
            with path.open("rb") as source:
                tar.addfile(info, source)


if __name__ == "__main__":
    collect()
    if len(sys.argv) > 1:
        archive(sys.argv[1])
