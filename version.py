"""Check release metadata, or advance one decimal step with --next."""
from pathlib import Path
import argparse
import re
import plistlib

ROOT = Path(__file__).resolve().parent


def advance(version):
    major, minor, patch = map(int, version.split("."))
    major, rest = divmod(100 * major + 10 * minor + patch + 1, 100)
    return f"{major}.{rest // 10}.{rest % 10}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--next", action="store_true", help="Advance the version in release files")
    args = parser.parse_args()
    version = (ROOT / "VERSION").read_text(encoding="utf8").strip()
    if not re.fullmatch(r"(0|[1-9][0-9]*)\.[0-9]\.[0-9]", version):
        raise SystemExit("Invalid decimal version in VERSION")
    new = advance(version) if args.next else version
    markers = {
        "main.go": "Mimaji ",
        "public/app.js": "密码集 ",
        "public/navigation.js": "密码集 ",
        "public/views.js": "个人版 · ",
        "compose.test.yaml": "image: mimaji-test:",
        ".github/workflows/test-115.yml": "Test NAS amd64 ",
        "compose.yaml": "image: mimaji:",
        "Dockerfile": 'org.opencontainers.image.version="',
        "README.md": "# 密码集 ",
        "GUIDE.md": "# 运维手册 · ",
    }
    edits = {}
    for name, marker in markers.items():
        path = ROOT / name
        content = path.read_text(encoding="utf8")
        if content.count(marker + version) != 1:
            raise SystemExit(f"Expected {marker}{version} once in {name}")
        updated = content.replace(marker + version, marker + new, 1)
        if name in ("README.md", "GUIDE.md", ".github/workflows/test-115.yml"):
            # Only change active image, archive and section references.
            for prefix in ("mimaji:", "mimaji-test:", "mimaji-", "mimaji-test-", "## 测试版 ", "## "):
                updated = updated.replace(prefix + version, prefix + new)
        edits[path] = updated
    mobile = plistlib.loads((ROOT / "iOS/Info.plist").read_bytes())["CFBundleShortVersionString"]
    major, minor, patch = map(int, mobile.split("."))
    gradle = (ROOT / "Android/native/build.gradle").read_text(encoding="utf8")
    code = major * 10000 + minor * 100 + patch
    if f"versionName '{mobile}'" not in gradle or f"versionCode {code}\n" not in gradle:
        raise SystemExit("Android and iOS release metadata disagree")
    for filename in ("iOS/Native.swift", "iOS/Mimaji.swift", "Android/native/src/main/java/Main.kt"):
        if mobile not in (ROOT / filename).read_text(encoding="utf8"):
            raise SystemExit(f"Expected mobile version {mobile} in {filename}")
    if args.next:
        edits[ROOT / "VERSION"] = new + "\n"
        for path, content in edits.items():
            path.write_text(content, encoding="utf8", newline="\n")
    print(new)


if __name__ == "__main__":
    main()
