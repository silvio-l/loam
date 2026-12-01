#!/usr/bin/env bash
# Local release build + publish for loam (issue #15).
#
# The release binaries are NOT built on GitHub runners any more (Actions
# minutes are scarce). This script builds them where the platforms live:
#
#   macOS arm64   this Mac, `dart compile exe`
#   Linux x86_64  Lenovo test lab guest `ubu` (labctl lease)
#   Windows x64   Lenovo test lab guest `win` (labctl lease)
#
# A release runs in steps, because the pub.dev package is the second,
# independent channel for the archive checksums (#105): the self-updater only
# swaps in an archive whose SHA-256 the GitHub `.sha256` AND the
# `release_checksums.json` inside the published pub.dev package both name.
# pub.dev publishes on the tag push, so the checksums must be committed before
# the tag:
#
#   1. tool/release-local.sh --stage v1.2.3
#        builds from HEAD (clean tree, pubspec version = tag), keeps the
#        archives in .release/v1.2.3/ (git-ignored) and writes
#        packages/loam_cli/release_checksums.json.
#   2. commit that file on the internal forge (PR into dev, release PR dev ->
#      main), tag v1.2.3 on that main commit, and let the maintainers' export
#      carry main and the tag to GitHub. Nobody pushes to GitHub directly;
#      GitHub only accepts the export. The public tag starts release.yml,
#      which publishes to pub.dev and refuses a checksums file of another
#      version.
#   3. tool/release-local.sh --export-dir <checkout> --tap-dir <checkout> v1.2.3
#        builds nothing and never talks to GitHub (no GitHub login anywhere):
#        checks that the tag holds the staged source and the staged checksums,
#        sits on origin/main and is pushed to origin, then stages the archives
#        + `.sha256` files on the INTERNAL release of the tag with the export
#        tool's bin/stage-release and commits the Homebrew formula into the
#        internal source repo of the tap (never a GitHub remote).
#   4. the export carries it all to GitHub: `bin/export-now loam --sha <tag
#      commit> --branch main --tag v1.2.3 --release` exports main and the tag
#      and turns the internal release into the GitHub release (notes from the
#      CHANGELOG section), then `bin/export-now homebrew-loam --sha <tap
#      commit>` exports the formula. Both commands are printed at the end.
#
# The asset names and the `.sha256` format (bare 64-char hex digest + newline)
# are a contract with the self-updater, see
# packages/loam_cli/lib/src/update/integrity.dart (`binaryAssetName`,
# `parseSha256File`) and tool/homebrew/loam.rb.tmpl. Do not rename them.
#
# Usage:
#   tool/release-local.sh --stage [--only mac,linux,windows] <tag>
#   tool/release-local.sh --export-dir <checkout> --tap-dir <checkout> <tag>
#   tool/release-local.sh --dry-run [--ref <git-ref>] [--only mac,linux,windows] <tag>
#
#   <tag>       release tag, e.g. v0.1.16; must match packages/loam_cli/pubspec.yaml.
#   --stage     phase 1: build from HEAD, write the checksums file (see above).
#   --export-dir phase 3: checkout of the maintainers' export tool, which
#               holds bin/stage-release and bin/export-now (also LOAM_EXPORT_DIR).
#   --tap-dir   phase 3: git checkout of the tap's internal source repo (also
#               LOAM_TAP_DIR). Its origin must not be GitHub.
#   --dry-run   build + verify + render the formula, upload NOTHING and change
#               nothing in the tree. --ref defaults to the tag, else HEAD.
#               Output (checksums file included) lands in the printed work dir.
#
# The pub.dev publish stays on GitHub (.github/workflows/release.yml, OIDC,
# runs on the tag push) and is independent of this script.
set -euo pipefail

TAP_DIR="${LOAM_TAP_DIR:-}"
EXPORT_DIR="${LOAM_EXPORT_DIR:-}"
# The release files, exactly the set the export's release step accepts for
# loam; names and .sha256 format are a contract with the self-updater.
ASSETS=(loam-macos-arm64.tar.gz loam-linux-x86_64.tar.gz loam-windows-x86_64.zip)
LABCTL="${LABCTL:-$HOME/.claude/bin/labctl}"
GUEST_TIMEOUT="${GUEST_TIMEOUT:-1500}"

MODE=publish; REF=""; ONLY="mac,linux,windows"; TAG=""
# Contract with the self-updater: kReleaseChecksumsFile in
# packages/loam_cli/lib/src/update/pub_checksums.dart.
CHECKSUMS=release_checksums.json
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) MODE=dry ;;
    --stage) MODE=stage ;;
    --ref) REF="$2"; shift ;;
    --tap-dir) TAP_DIR="$2"; shift ;;
    --export-dir) EXPORT_DIR="$2"; shift ;;
    --only) ONLY="$2"; shift ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "unknown option: $1" >&2; exit 2 ;;
    *) TAG="$1" ;;
  esac
  shift
done
[ -n "$TAG" ] || { echo "usage: $0 [--stage | --dry-run [--ref REF]] [--only LIST] <tag>" >&2; exit 2; }
case "$TAG" in v[0-9]*) ;; *) echo "tag must look like v1.2.3: $TAG" >&2; exit 2 ;; esac
VERSION="${TAG#v}"

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"
die() { echo "$*" >&2; exit 1; }
has_tag() { git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; }
[ -z "$REF" ] || [ "$MODE" = dry ] || die "--ref only works with --dry-run"
case "$MODE" in
  dry) [ -n "$REF" ] || { if has_tag; then REF="$TAG"; else REF="HEAD"; fi; } ;;
  stage)
    has_tag && die "tag $TAG already exists; --stage comes before the tag"
    want_all=",$ONLY,"
    for p in mac linux windows; do
      case "$want_all" in *,"$p",*) ;; *) die "a release needs mac, linux and windows" ;; esac
    done
    REF="HEAD" ;;
  publish)
    has_tag || die "tag $TAG does not exist locally; stage, commit, tag + push first"
    REF="$TAG" ;;
esac

# The version baked into the binary comes from pubspec.yaml: it has to be the tag.
PUB_VERSION="$(git show "$REF:packages/loam_cli/pubspec.yaml" | sed -n 's/^version: *//p' | head -1 | tr -d '[:space:]')"
[ "$PUB_VERSION" = "$VERSION" ] || { echo "pubspec version $PUB_VERSION at $REF != tag $TAG" >&2; exit 1; }
if [ "$MODE" != dry ]; then
  [ -z "$(git status --porcelain --untracked-files=no)" ] || die "working tree not clean"
fi

# Staged builds live here between phase 1 and phase 3 (git-ignored).
STAGE="$ROOT/.release/$TAG"

# ---- phase 3: publish what --stage built ------------------------------------
if [ "$MODE" = publish ]; then
  [ -s "$STAGE/source-commit" ] || die "no staged build in $STAGE; run --stage $TAG first"
  SRC="$(cat "$STAGE/source-commit")"
  # The binaries were built from SRC; the tag may only add the checksums file.
  git diff --quiet "$SRC" "$TAG" -- packages/loam_cli .github/workflows/release.yml \
      ":(exclude)packages/loam_cli/$CHECKSUMS" \
    || die "tag $TAG differs from the staged source $SRC; stage again"
  git show "$TAG:packages/loam_cli/$CHECKSUMS" 2>/dev/null | cmp -s - "$STAGE/$CHECKSUMS" \
    || die "packages/loam_cli/$CHECKSUMS at $TAG is not the staged one; pub.dev would pin other digests"
  WORK="$STAGE"; DIST="$STAGE/dist"
  for f in "$DIST"/loam-*.tar.gz "$DIST"/loam-*.zip; do
    [ -f "$f" ] || continue
    [ "$(shasum -a 256 "$f" | awk '{print $1}')" = "$(tr -d '[:space:]' < "$f.sha256")" ] \
      || die "staged $f no longer matches its checksum"
  done
  [ -s "$WORK/loam.rb" ] || die "no staged Homebrew formula in $WORK"
  # Releases leave from main only; the export refuses anything else, so
  # catch it before uploading.
  git fetch -q origin main 2>/dev/null || die "cannot fetch origin/main"
  git merge-base --is-ancestor "$TAG^{commit}" origin/main \
    || die "tag $TAG is not on origin/main; release PR dev -> main first"
  # The export's release step takes the notes from this CHANGELOG section of
  # the public tag; catch a missing one before anything is staged.
  git show "$TAG:packages/loam_cli/CHANGELOG.md" \
    | awk -v v="## $VERSION" '$0==v{f=1;next} /^## /{if(f)exit} f' | grep -q '[^[:space:]]' \
    || die "no '## $VERSION' section in CHANGELOG.md at $TAG"
  echo "== publishing staged loam $VERSION from $STAGE"
fi

# Every platform builds with the Dart SDK pinned in the pub.dev workflow (#94),
# so the binaries match the published package. A guest with another SDK aborts.
DART_PIN="$(git show "$REF:.github/workflows/release.yml" | sed -n "s/^ *sdk: *'\\([0-9][0-9.]*\\)'.*/\\1/p" | head -1)"
[ -n "$DART_PIN" ] || { echo "no Dart sdk pin found in .github/workflows/release.yml at $REF" >&2; exit 1; }

if [ "$MODE" = stage ]; then
  rm -rf "$STAGE"; mkdir -p "$STAGE"; WORK="$STAGE"
elif [ "$MODE" = dry ]; then
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/loam-release.XXXXXX")"
fi
if [ "$MODE" != publish ]; then
DIST="$WORK/dist"; mkdir -p "$DIST"
echo "== loam $VERSION (ref $REF, Dart $DART_PIN, mode $MODE), work dir $WORK"
git archive --format=tar.gz -o "$WORK/src.tar.gz" "$REF" packages/loam_cli

want() { case ",$ONLY," in *",$1,"*) return 0 ;; *) return 1 ;; esac; }
fail=0
note() { echo "-- $*"; }

sha_of() { shasum -a 256 "$1" | awk '{print $1}'; }

# ---- macOS (local) -------------------------------------------------------
build_mac() {
  local d="$WORK/mac"; mkdir -p "$d"; tar xzf "$WORK/src.tar.gz" -C "$d"
  ( cd "$d/packages/loam_cli"
    dart --version 2>&1 | sed 's/^/   /'
    dart --version 2>&1 | grep -q "^Dart SDK version: $DART_PIN " \
      || { echo "macOS: Dart SDK is not the pinned $DART_PIN" >&2; exit 1; }
    dart pub get >/dev/null
    mkdir -p dist
    # The define marks the official release build: only such a binary replaces
    # itself on update; a local `dart compile exe` never does (#9).
    dart compile exe -Dloam.release_binary=true bin/loam.dart -o dist/loam >/dev/null
    ./dist/loam --version | head -1 | grep -qx "loam $VERSION"
    COPYFILE_DISABLE=1 tar czf "$DIST/loam-macos-arm64.tar.gz" -C dist loam )
}

# ---- guests (Linux / Windows) ---------------------------------------------
# The guests are shared test machines whose installed Dart moves on. A release
# never builds with it: the Mac fetches the pinned SDK once, checks it against
# the SHA-256 the Dart archive publishes, keeps it in SDK_CACHE and copies it
# to the guest with the source; the guest builds with exactly that SDK.
SDK_CACHE="${LOAM_SDK_CACHE:-$HOME/.cache/loam-release/dart-sdk}"
pinned_sdk() { # <platform, e.g. linux-x64> -> path of the verified SDK zip
  local plat="$1" dir="$SDK_CACHE/$DART_PIN" name want got
  name="dartsdk-$plat-release.zip"
  local url="https://storage.googleapis.com/dart-archive/channels/stable/release/$DART_PIN/sdk/$name"
  mkdir -p "$dir"
  if [ ! -f "$dir/$name.ok" ]; then
    want="$(curl -fsS "$url.sha256sum" | awk '{print $1}')" || { echo "cannot fetch $url.sha256sum" >&2; return 1; }
    [ "${#want}" = 64 ] || { echo "no SHA-256 for $name" >&2; return 1; }
    curl -fsS -o "$dir/$name.part" "$url" || { echo "cannot fetch $url" >&2; return 1; }
    got="$(sha_of "$dir/$name.part")"
    [ "$got" = "$want" ] || { rm -f "$dir/$name.part"; echo "$name: SHA-256 $got, expected $want" >&2; return 1; }
    mv "$dir/$name.part" "$dir/$name" && echo "$want" > "$dir/$name.ok"
  fi
  [ "$(sha_of "$dir/$name")" = "$(cat "$dir/$name.ok")" ] || { echo "cached $name changed" >&2; return 1; }
  printf '%s\n' "$dir/$name"
}

# Source and SDK go in with `labctl put`, the finished archive comes back with
# `labctl get`; the build itself runs under a lease (`labctl lease run`),
# which waits for the guest slot and is always ended again.
lease_build() { # <guest> <remote src> <remote script> <remote archive> <local archive> <guest cmd> <sdk zip> <remote sdk>
  local guest="$1" rsrc="$2" rscript="$3" rarch="$4" larch="$5" cmd="$6" sdk="$7" rsdk="$8" lease out
  out="$("$LABCTL" lease start --guest "$guest" --ttl "$(( GUEST_TIMEOUT / 60 + 5 ))" --note "loam release build")" || return 1
  lease="$(printf '%s\n' "$out" | sed -n 's/^LEASE //p' | tail -1)"
  [ -n "$lease" ] || { echo "no lease id from labctl: $out" >&2; return 1; }
  local rc=0
  { "$LABCTL" put "$guest" "$WORK/src.tar.gz" "$rsrc" \
    && "$LABCTL" put "$guest" "$sdk" "$rsdk" \
    && "$LABCTL" put "$guest" "$WORK/guest-script" "$rscript" \
    && "$LABCTL" lease run "$lease" "$guest" "$cmd" \
    && "$LABCTL" get "$guest" "$rarch" "$larch"; } || rc=$?
  "$LABCTL" lease end "$lease" >/dev/null || true
  return "$rc"
}
build_linux() {
  local guest_script="$WORK/build-linux.sh" sdk
  sdk="$(pinned_sdk linux-x64)" || return 1
  cat > "$guest_script" <<EOS
set -e
rm -rf loam-build && mkdir loam-build && cd loam-build
unzip -q ../loam-dart-sdk.zip
export PATH="\$PWD/dart-sdk/bin:\$PATH" PUB_CACHE="\$PWD/pub-cache"
tar xzf ../loam-src.tar.gz
cd packages/loam_cli
dart --version 2>&1
dart --version 2>&1 | grep -q "^Dart SDK version: $DART_PIN " \
  || { echo "Linux: Dart SDK is not the pinned $DART_PIN" >&2; exit 1; }
dart pub get >/dev/null
mkdir -p dist
dart compile exe -Dloam.release_binary=true bin/loam.dart -o dist/loam >/dev/null
./dist/loam --version | head -1 | grep -qx "loam $VERSION"
tar czf ../../../loam-linux-x86_64.tar.gz -C dist loam
EOS
  cp "$guest_script" "$WORK/guest-script"
  lease_build ubu loam-src.tar.gz loam-build.sh loam-linux-x86_64.tar.gz \
    "$DIST/loam-linux-x86_64.tar.gz" 'bash loam-build.sh' "$sdk" loam-dart-sdk.zip
}

build_windows() {
  local guest_script="$WORK/build-windows.ps1" sdk
  sdk="$(pinned_sdk windows-x64)" || return 1
  cat > "$guest_script" <<EOS
\$ErrorActionPreference = 'Stop'
Set-Location \$HOME
if (Test-Path loam-build) { Remove-Item -Recurse -Force loam-build }
New-Item -ItemType Directory loam-build | Out-Null
tar -xf loam-dart-sdk.zip -C loam-build
if (\$LASTEXITCODE -ne 0) { throw 'unpacking the pinned Dart SDK failed' }
\$env:PATH = "\$HOME\\loam-build\\dart-sdk\\bin;\$env:PATH"
\$env:PUB_CACHE = "\$HOME\\loam-build\\pub-cache"
tar xzf loam-src.tar.gz -C loam-build
Set-Location loam-build/packages/loam_cli
# dart --version prints to stderr; PowerShell 5.1 turns redirected native
# stderr into error records, so relax the preference around the capture.
\$ErrorActionPreference = 'Continue'
\$dv = (dart --version 2>&1 | ForEach-Object { \$_.ToString() }) -join ' '
\$ErrorActionPreference = 'Stop'
\$dv
if (-not \$dv.StartsWith('Dart SDK version: $DART_PIN ')) { throw 'Windows: Dart SDK is not the pinned $DART_PIN' }
dart pub get | Out-Null
if (\$LASTEXITCODE -ne 0) { throw 'dart pub get failed' }
New-Item -ItemType Directory dist | Out-Null
# PowerShell splits an unquoted -Dloam.x=y at the dot, so the define is quoted.
dart compile exe '-Dloam.release_binary=true' bin/loam.dart -o dist/loam.exe | Out-Null
if (\$LASTEXITCODE -ne 0) { throw 'dart compile exe failed' }
\$v = (& ./dist/loam.exe --version | Select-Object -First 1)
if (\$v -ne 'loam $VERSION') { throw "unexpected version: \$v" }
Set-Location dist
tar -a -cf ../../../../loam-windows-x86_64.zip loam.exe
if (\$LASTEXITCODE -ne 0) { throw 'zip failed' }
EOS
  cp "$guest_script" "$WORK/guest-script"
  lease_build win C:/Users/tester/loam-src.tar.gz C:/Users/tester/loam-build.ps1 \
    C:/Users/tester/loam-windows-x86_64.zip "$DIST/loam-windows-x86_64.zip" \
    'powershell -NoProfile -ExecutionPolicy Bypass -File C:/Users/tester/loam-build.ps1' \
    "$sdk" C:/Users/tester/loam-dart-sdk.zip
}

run_step() {
  local name="$1"; shift
  note "build $name"
  if "$@"; then note "$name: ok"; else note "$name: FAILED"; fail=1; fi
}
want mac     && run_step macos   build_mac
want linux   && run_step linux   build_linux
want windows && run_step windows build_windows
[ "$fail" = 0 ] || { echo "a platform build failed; nothing uploaded (work dir $WORK)" >&2; exit 1; }

# ---- checksums ------------------------------------------------------------
# Bare hex digest + newline, exactly what the former workflow wrote and what
# parseSha256File() reads.
for f in "$DIST"/loam-*.tar.gz "$DIST"/loam-*.zip; do
  [ -f "$f" ] || continue
  sha_of "$f" > "$f.sha256"
  grep -Eq '^[0-9a-f]{64}$' "$f.sha256" || { echo "bad checksum file for $f" >&2; exit 1; }
done
ls -l "$DIST"

# Self-update + Homebrew need these two; fail early if one is missing.
need=(); want mac && need+=(loam-macos-arm64.tar.gz); want linux && need+=(loam-linux-x86_64.tar.gz)
for a in ${need[@]+"${need[@]}"}; do
  [ -s "$DIST/$a" ] && [ -s "$DIST/$a.sha256" ] || { echo "missing asset $a" >&2; exit 1; }
  tar tzf "$DIST/$a" | grep -qx loam || { echo "$a does not contain 'loam'" >&2; exit 1; }
done

# ---- Homebrew formula -----------------------------------------------------
if want mac && want linux; then
  sha() { tr -d '[:space:]' < "$DIST/$1.sha256"; }
  sed -e "s|__VERSION__|${VERSION}|g" \
      -e "s|__SHA_MACOS_ARM64__|$(sha loam-macos-arm64.tar.gz)|g" \
      -e "s|__SHA_LINUX_X86_64__|$(sha loam-linux-x86_64.tar.gz)|g" \
      tool/homebrew/loam.rb.tmpl > "$WORK/loam.rb"
  if grep -q '__[A-Z_0-9]*__' "$WORK/loam.rb"; then echo "formula has unrendered placeholders" >&2; exit 1; fi
  ruby -c "$WORK/loam.rb" >/dev/null 2>&1 || note "ruby syntax check skipped/failed (ruby missing?)"
  note "formula rendered: $WORK/loam.rb"
fi

# ---- release_checksums.json (second channel, #105) -------------------------
# Same digests as the .sha256 files, keyed by asset name. Shipped inside the
# pub.dev package, read by the self-updater (parseReleaseChecksums).
{ printf '{\n  "version": "%s",\n  "sha256": {' "$VERSION"
  sep=""
  for f in "$DIST"/loam-*.tar.gz "$DIST"/loam-*.zip; do
    [ -f "$f" ] || continue
    printf '%s\n    "%s": "%s"' "$sep" "$(basename "$f")" "$(tr -d '[:space:]' < "$f.sha256")"
    sep=","
  done
  printf '\n  }\n}\n'; } > "$WORK/$CHECKSUMS"
note "checksums: $WORK/$CHECKSUMS"

if [ "$MODE" = dry ]; then
  echo "== DRY RUN complete: nothing uploaded, tree unchanged. Assets in $DIST"
  exit 0
fi

git rev-parse HEAD > "$STAGE/source-commit"
cp "$WORK/$CHECKSUMS" "packages/loam_cli/$CHECKSUMS"
cat <<MSG
== staged loam $VERSION in $STAGE
Next (see the header of this script, phase 2):
  git switch -c chore/checksums-$TAG && git add packages/loam_cli/$CHECKSUMS
  git commit -m "chore(release): checksums for $TAG"   # PR into dev, then release PR dev -> main
  # maintainer: tag $TAG on the main commit and push the tag to origin
  tool/release-local.sh --export-dir <export tool> --tap-dir <tap checkout> $TAG
MSG
exit 0
fi # end of the build (stage / dry-run)

# ---- publish --------------------------------------------------------------
# Nothing here talks to GitHub: the files go to the internal release of the
# tag, the formula to the tap's internal repo, and the export carries both.
for a in "${ASSETS[@]}"; do
  [ -s "$DIST/$a" ] && [ -s "$DIST/$a.sha256" ] || die "a real release needs all three platforms; $a is not staged"
done
[ -n "$EXPORT_DIR" ] || die "--export-dir <checkout of the export tool> is required"
STAGE_RELEASE="$EXPORT_DIR/bin/stage-release"
[ -x "$STAGE_RELEASE" ] || die "no bin/stage-release in $EXPORT_DIR"

# The formula goes into the tap's internal source repo, never straight to
# GitHub. Check the checkout before anything is staged, so a release never
# stops half way.
[ -n "$TAP_DIR" ] || die "--tap-dir <checkout of the tap's internal source repo> is required"
git -C "$TAP_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "--tap-dir $TAP_DIR is not a git checkout"
TAP_ORIGIN="$(git -C "$TAP_DIR" remote get-url origin 2>/dev/null || true)"
case "$TAP_ORIGIN" in
  "") die "tap checkout $TAP_DIR has no origin" ;;
  *github.com*) die "tap checkout $TAP_DIR points at GitHub ($TAP_ORIGIN); GitHub only takes the export" ;;
esac
[ -z "$(git -C "$TAP_DIR" status --porcelain)" ] || die "tap checkout $TAP_DIR is not clean"
git -C "$TAP_DIR" fetch -q origin main || die "cannot fetch origin/main in $TAP_DIR"

# stage-release attaches the files to the tag on origin: it has to be there
# and name the commit the staged build belongs to.
INTERNAL_SHA="$(git rev-parse "$TAG^{commit}")"
REMOTE_SHA="$(git ls-remote --tags origin "refs/tags/$TAG" "refs/tags/$TAG^{}" | sort -k2 | awk 'END{print $1}')"
[ "$REMOTE_SHA" = "$INTERNAL_SHA" ] || die "tag $TAG on origin is missing or not $INTERNAL_SHA; push the tag first"

# Idempotent: files already staged with the same digest are skipped, a
# different file under the same name is refused.
files=()
for a in "${ASSETS[@]}"; do files+=("$DIST/$a" "$DIST/$a.sha256"); done
"$STAGE_RELEASE" loam --tag "$TAG" "${files[@]}" || die "stage-release refused the files; nothing exported"
"$STAGE_RELEASE" loam --tag "$TAG" --check || die "the internal release of $TAG is incomplete"

git -C "$TAP_DIR" switch -q main
git -C "$TAP_DIR" merge -q --ff-only origin/main || die "tap main cannot fast-forward to origin/main"
mkdir -p "$TAP_DIR/Formula"
cp "$WORK/loam.rb" "$TAP_DIR/Formula/loam.rb"
if [ -z "$(git -C "$TAP_DIR" status --porcelain -- Formula/loam.rb)" ]; then
  echo "-- tap formula already at $VERSION"
else
  git -C "$TAP_DIR" add Formula/loam.rb
  git -C "$TAP_DIR" commit -q -m "chore(formula): loam $VERSION"
  git -C "$TAP_DIR" push -q origin HEAD:main || die "push of the tap formula to $TAP_ORIGIN failed"
fi
TAP_SHA="$(git -C "$TAP_DIR" rev-parse HEAD)"
cat <<MSG
== loam $VERSION staged: release files on the internal release of $TAG, formula in the tap ($TAP_SHA)
Now let the export publish it (from $EXPORT_DIR):
  bin/export-now loam --sha $INTERNAL_SHA --branch main --tag $TAG --release
  bin/export-now homebrew-loam --sha $TAP_SHA
MSG
