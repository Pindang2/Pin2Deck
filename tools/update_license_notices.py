"""Refresh the license catalogs from the Windows and Android release builds.

Build both apps first. Use --help to supply different APK or build report paths.
Cargo packages and Android archives come from the local build caches. Missing
Maven POMs are read from Google Maven or Maven Central.
"""

import argparse
from collections import defaultdict
import gzip
from html.parser import HTMLParser
import json
import os
from pathlib import Path
import re
import subprocess
from urllib.error import HTTPError
from urllib.request import urlopen
from xml.etree import ElementTree
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parents[1]
EDITOR = ROOT / "client/apps/editor"
MOBILE = ROOT / "client/apps/mobile"
HOST = ROOT / "host"
TARGET = "x86_64-pc-windows-msvc"
GRADLE_CACHE = (
    Path(os.environ.get("GRADLE_USER_HOME", Path.home() / ".gradle"))
    / "caches/modules-2/files-2.1"
)
LICENSE_NAME = re.compile(r"^(licen[cs]e|notice|copying|copyright|unlicense)", re.I)
FLUTTER_SEPARATOR = "\n" + "-" * 80 + "\n"


def command(*args, cwd=HOST):
    return subprocess.check_output(args, cwd=cwd, encoding="utf-8").strip()


def read_text(path):
    return path.read_text(encoding="utf-8-sig")


def text_from_bytes(contents):
    return contents.decode("utf-8-sig").replace("\r\n", "\n").strip()


def flutter_notices(archive):
    text = text_from_bytes(gzip.decompress(archive))
    entries = set()
    for entry in text.split(FLUTTER_SEPARATOR):
        names, separator, license_text = entry.partition("\n\n")
        if not separator:
            raise ValueError("Invalid Flutter NOTICES.Z entry")
        entries.update((name.strip(), license_text.strip()) for name in names.splitlines())
    return entries


def mobile_flutter_notices(apk, windows_notices):
    with ZipFile(apk) as archive:
        mobile_notices = flutter_notices(archive.read("assets/flutter_assets/NOTICES.Z"))
    windows_entries = flutter_notices(windows_notices.read_bytes())
    for name, text in sorted(mobile_notices - windows_entries):
        yield f"모바일 · {name}", text


class CopyrightText(HTMLParser):
    def __init__(self):
        super().__init__()
        self.parts = []

    def handle_data(self, data):
        self.parts.append(data)

    def handle_endtag(self, tag):
        if tag in {"h1", "h2", "p", "li", "pre"}:
            self.parts.append("\n")


def host_notices(rust_docs):
    manifest = json.loads(command(
        "cargo", "metadata", "--locked", "--offline", "--format-version", "1",
        "--filter-platform", TARGET,
    ))
    tree = command(
        "cargo", "tree", "--locked", "--offline", "--target", TARGET,
        "--package", "pin2deck-server", "--edges", "normal", "--prefix", "none",
    )
    dependencies = set(re.findall(r"^([\w-]+) v([^\s]+)", tree, re.M))
    for package in manifest["packages"]:
        name, version = package["name"], package["version"]
        if not package["source"] or (name, version) not in dependencies:
            continue
        directory = Path(package["manifest_path"]).parent
        files = {
            path for path in directory.iterdir()
            if path.is_file() and LICENSE_NAME.match(path.name)
        }
        if package["license_file"]:
            files.add(directory / package["license_file"])
        if not files:
            raise ValueError(f"Missing license text for {name} {version}")
        for path in sorted(files):
            yield f"호스트 · {name} {version}", read_text(path)

    standard_library = "호스트 · Rust 표준 라이브러리"
    copyright_text = CopyrightText()
    copyright_text.feed(read_text(rust_docs / "COPYRIGHT-library.html"))
    yield standard_library, re.sub(r"\n(?:[ \t]*\n){2,}", "\n\n", "".join(copyright_text.parts))
    for name in ("MIT.txt", "Apache-2.0.txt"):
        yield standard_library, read_text(rust_docs / "licenses" / name)


def maven_license_entries(group, name, version):
    poms = sorted((GRADLE_CACHE / group / name / version).glob("*/*.pom"))
    if poms:
        pom = ElementTree.parse(poms[0]).getroot()
    else:
        path = f"{group.replace('.', '/')}/{name}/{version}/{name}-{version}.pom"
        google = "https://dl.google.com/dl/android/maven2"
        central = "https://repo.maven.apache.org/maven2"
        repositories = (google, central) if group.startswith("androidx.") else (central, google)
        for repository in repositories:
            try:
                with urlopen(f"{repository}/{path}", timeout=12) as response:
                    pom = ElementTree.fromstring(response.read())
                break
            except HTTPError as error:
                if error.code != 404:
                    raise
        else:
            raise ValueError(f"Missing Maven POM for {group}:{name}:{version}")

    entries = pom.findall("{*}licenses/{*}license")
    parent = pom.find("{*}parent")
    if not entries and parent is not None:
        coordinates = [parent.findtext(f"{{*}}{part}") for part in ("groupId", "artifactId", "version")]
        return maven_license_entries(*coordinates)
    return [(item.findtext("{*}name"), item.findtext("{*}url")) for item in entries]


def embedded_android_notices(archive, package):
    filenames = archive.namelist()
    if "third_party_licenses.json" in filenames:
        metadata = json.loads(archive.read("third_party_licenses.json"))
        texts = archive.read("third_party_licenses.txt")
        for name, bounds in metadata.items():
            start, length = bounds["start"], bounds["length"]
            if start < 0 or length <= 0 or start + length > len(texts):
                raise ValueError(f"Invalid bundled license for {package}: {name}")
            yield f"모바일 SDK · {name}", text_from_bytes(texts[start:start + length])
    for filename in filenames:
        if LICENSE_NAME.match(Path(filename).name) and not filename.endswith("/"):
            yield package, text_from_bytes(archive.read(filename))


def android_notices(report, apache):
    coordinates = set(re.findall(
        r'groupId: "([^"]+)"\s+artifactId: "([^"]+)"\s+version: "([^"]+)"',
        read_text(report),
    ))
    if not coordinates:
        raise ValueError(f"No Android dependencies found in {report}")
    for group, name, version in sorted(coordinates):
        if group == "io.flutter":
            continue  # Flutter's engine notices come from NOTICES.Z in the APK.
        package = f"모바일 Android · {group}:{name} {version}"
        directory = GRADLE_CACHE / group / name / version
        embedded = []
        for artifact in sorted([*directory.glob("*/*.aar"), *directory.glob("*/*.jar")]):
            with ZipFile(artifact) as archive:
                embedded.extend(embedded_android_notices(archive, package))
        yield from embedded

        licenses = maven_license_entries(group, name, version)
        if not licenses and not embedded:
            raise ValueError(f"Missing Android license for {group}:{name}:{version}")
        for title, url in licenses:
            if url in {
                "http://www.apache.org/licenses/LICENSE-2.0.txt",
                "https://www.apache.org/licenses/LICENSE-2.0.txt",
            }:
                yield package, apache
            elif title == "BSD-3-Clause" and any(label == package for label, _ in embedded):
                # CameraX includes the BSD copyright notice in its own archive.
                continue
            elif title in {"Android Software Development Kit License", "ML Kit Terms of Service"}:
                yield f"{package} (이용약관)", f"{title}\n\n{url}"
            else:
                raise ValueError(f"Review license {title!r} for {group}:{name}:{version}: {url}")


def write_catalog(output, notices):
    licenses = defaultdict(set)
    for package, text in notices:
        licenses[text.strip()].add(package)

    # Flutter selects the first registered entry when opening the desktop page.
    catalog = {text: sorted(names) for text, names in licenses.items()}
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(gzip.compress(json.dumps(catalog, ensure_ascii=False).encode("utf-8"), mtime=0))
    print(f"{output.name}: {len({name for names in catalog.values() for name in names})} packages, "
          f"{len(catalog)} unique license texts")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mobile-apk", type=Path, default=(
        MOBILE / "build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk"
    ))
    parser.add_argument("--android-report", type=Path, default=(
        MOBILE / "build/app/outputs/sdk-dependencies/release/sdkDependencies.txt"
    ))
    parser.add_argument("--windows-notices", type=Path, default=(
        EDITOR / "build/windows/x64/runner/Release/data/flutter_assets/NOTICES.Z"
    ))
    args = parser.parse_args()

    rust_docs = Path(command("rustc", "--print", "sysroot")) / "share/doc/rust"
    shared = [("Pin2Deck (MIT)", read_text(ROOT / "LICENSE"))]
    for path in sorted((ROOT / "client/packages/widgets/assets/fonts/licenses").glob("*-OFL.txt")):
        shared.append((path.stem.removesuffix("-OFL"), read_text(path)))
    android = list(android_notices(args.android_report, read_text(rust_docs / "licenses/Apache-2.0.txt")))
    write_catalog(EDITOR / "assets/licenses/suite-notices.json.gz", [
        *shared,
        *host_notices(rust_docs),
        *mobile_flutter_notices(args.mobile_apk, args.windows_notices),
        *android,
    ])
    # Flutter adds the Android build's own Dart and engine notices at runtime.
    write_catalog(MOBILE / "assets/licenses/mobile-notices.json.gz", [*shared, *android])


if __name__ == "__main__":
    main()
