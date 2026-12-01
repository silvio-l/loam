#!/usr/bin/env bash
# Public-Docs-QS — deterministisch, 0 Token. Hält die öffentlich sichtbaren
# Artefakte zum Repo-Stand konsistent:
#   (1) Root-README  (2) CLI-Hilfe (loam --help)  (3) Website web/
#
#   docs-attest.sh check     Struktur-Invarianten je Artefakt gegen
#                            der internen Public-Docs-Spec. (immer erfüllen)
#   docs-attest.sh attest    BEWUSSTE Bestätigung vor dem Push: ALLE Artefakte
#                            folgen dem Aufbau UND sind inhaltlich aktuell ->
#                            stempelt den aktuellen HEAD nach .docs-attest.
#   docs-attest.sh attested  Gibt den zuletzt attestierten Commit aus (oder leer).
#
# Genutzt vom pre-push-Hook (Schranke), pre-commit-Hook und dart-test-Gate (check).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SPEC_NAME="public-docs-spec.md" # intern, nicht exportiert
SPEC="$ROOT/docs/$SPEC_NAME"
ATTEST="$ROOT/.docs-attest"
README="$ROOT/README.md"
CLI="$ROOT/packages/loam_cli/bin/loam.dart"
WEB="$ROOT/web"
WEBPAGE="$ROOT/web/src/layouts/Layout.astro"  # Single Source des Chrome (Brand-Tokens, Versions-Chip, Footer-Links)
PUBSPEC="$ROOT/packages/loam_cli/pubspec.yaml"
PKGREADME="$ROOT/packages/loam_cli/README.md"
PKGCHANGELOG="$ROOT/packages/loam_cli/CHANGELOG.md"
VERSIONDART="$ROOT/packages/loam_cli/lib/src/version.dart"  # in-code Versionsspiegel
DEVGUIDE="$ROOT/docs/developer-guide.md"

# Anti-Vokabular (PCRE via perl -> portabel macOS/Linux). Generische Wörter
# bewusst ausgelassen, um False Positives in Prosa zu vermeiden.
ANTIVOCAB='(Firebase|Firestore|Crashlytics|\bLoam\b(?!\.dev))'
antivocab() { perl -ne "print \"  \$.: \$_\" if /$ANTIVOCAB/" "$1" 2>/dev/null || true; }

fail=0
note() { echo "  ✗ $1"; fail=1; }

# Public docs may only link files that go into the GitHub export. The public paths live only in
# internal-repo (repos/loam.public: exact files or directory prefixes ending in "/").
# LOAM_PUBLIC_PATHS names the file; otherwise a internal-repo checkout next to the main checkout
# is used. Without either (exported tree, CI) the check is skipped and the existence check alone applies.
public_list() {
  if [ -n "${LOAM_PUBLIC_PATHS:-}" ]; then printf '%s\n' "$LOAM_PUBLIC_PATHS"; return 0; fi
  local common parent d
  common="$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
  parent="$(dirname "$(dirname "$common")")"
  for d in internal-repo internal-repo; do  # internal-repo: the checkout's former name
    if [ -f "$parent/$d/repos/loam.public" ]; then printf '%s\n' "$parent/$d/repos/loam.public"; return 0; fi
  done
  return 0
}
ALLOWLIST="$(public_list)"
normpath() { perl -e '@o=(); for (split m{/}, $ARGV[0]) { next if $_ eq "" || $_ eq "."; if ($_ eq "..") { pop @o } else { push @o, $_ } } print join("/", @o)' "$1"; }
public_path() {
  [ -n "$ALLOWLIST" ] && [ -f "$ALLOWLIST" ] || return 0
  local p="$1" e
  while IFS= read -r e || [ -n "$e" ]; do
    e="${e%%#*}"; e="${e//[[:space:]]/}"; [ -z "$e" ] && continue
    if [ "$p" = "$e" ] || [ "$p/" = "$e" ]; then return 0; fi
    # A directory link is public if anything below it is exported (e.g. docs/ -> docs/developer-guide.md).
    case "$e" in "$p"/*) [ -d "$ROOT/$p" ] && return 0 ;; esac
    case "$e" in */) case "$p" in "$e"*) return 0 ;; esac ;; esac
  done < "$ALLOWLIST"
  return 1
}

# Live-Rule-IDs aus fullRegistryIds in analysis_runner.dart (die EINE Quelle für
# „welche Rule ist aktiv"). Gibt die sortierten, eindeutigen IDs (eine pro Zeile)
# auf stdout aus. Fehlt die Runner-Datei (Fresh Clone), liefert sie eine leere
# Liste — set -euo pipefail-safe, ohne zu crashen.
live_rule_ids() {
  local RUNNER="$ROOT/packages/loam_cli/lib/src/runner/analysis_runner.dart"
  [ -f "$RUNNER" ] || return 0
  awk '/fullRegistryIds = \[/{f=1;next} f&&/\]/{f=0} f' "$RUNNER" \
    | grep -oE "'[a-z][a-z0-9-]*'" | tr -d "'" | sort -u
}

check_readme() {
  # Pflicht-Marker aus der Spec (Single Source of Truth für den Aufbau)
  # Verwende den exakten Kommentar-Marker (<!-- required:start -->) damit andere
  # Marker-Blöcke (z. B. devguide-required:start) nicht irrtümlich mitgelesen werden.
  # SPEC ist intern (eingecheckt, aber nicht exportiert) -> im GitHub-Export abwesend.
  # Dann Marker-Check überspringen statt unter set -e an awk zu sterben.
  local markers=""
  [ -f "$SPEC" ] && markers="$(awk '/<!-- required:start -->/{f=1;next} /<!-- required:end -->/{f=0} f' "$SPEC" \
                            | sed '/^[[:space:]]*$/d')"
  while IFS= read -r m; do
    [ -z "$m" ] && continue
    grep -qF -- "$m" "$README" || note "README fehlt Pflicht-Marker: $m"
  done <<< "$markers"

  # relative Bild-/Link-Pfade existieren
  local refs; refs="$( { grep -oE 'src="[^"]+"' "$README" | sed -E 's/src="([^"]+)"/\1/';
                         grep -oE '\]\([^)]+\)' "$README" | sed -E 's/\]\(([^)]+)\)/\1/'; } \
                       | sort -u || true )"
  while IFS= read -r r; do
    [ -z "$r" ] && continue
    case "$r" in http://*|https://*|mailto:*|\#*) continue ;; esac
    r="${r%%#*}"; r="${r%%\?*}"; [ -z "$r" ] && continue
    [ -e "$ROOT/$r" ] || note "README verweist auf fehlenden Pfad: $r"
    public_path "$(normpath "$r")" || note "README verweist auf internen, nicht exportierten Pfad: $r"
  done <<< "$refs"

  # Anti-Vokabular
  local hits; hits="$(antivocab "$README")"
  if [ -n "$hits" ]; then note "Anti-Vokabular in README:"; echo "$hits"; fi
  return 0
}

check_cli() {
  [ -f "$CLI" ] || { note "CLI-Entry fehlt: ${CLI#$ROOT/}"; return; }
  # registrierte Commands extrahieren (name = '…') -> müssen in README stehen
  local cmds; cmds="$(grep -oE "name = '[a-z][a-z-]*'" "$CLI" \
                      | sed -E "s/name = '([a-z-]+)'/\1/" | sort -u || true)"
  while IFS= read -r c; do
    [ -z "$c" ] && continue
    grep -qF -- "loam $c" "$README" || note "CLI-Command '$c' nicht in README dokumentiert"
  done <<< "$cmds"
  return 0
}

check_web() {
  [ -d "$WEB" ] || { note "web/ fehlt"; return; }
  # Anti-Vokabular über die Web-Quelle: Astro-Pages/-Components, Markdown, CSS und
  # (falls gebaut) HTML. node_modules/ und dist/ (Build-Output) werden ausgespart —
  # die Quelle ist deterministisch immer vorhanden, der Output ist daraus abgeleitet.
  while IFS= read -r f; do
    local hits; hits="$(antivocab "$f")"
    if [ -n "$hits" ]; then note "Anti-Vokabular in ${f#$ROOT/}:"; echo "$hits"; fi
  done < <(find "$WEB" \( -path '*/node_modules/*' -o -path '*/dist/*' -o -path '*/.astro/*' \) -prune \
                 -o \( -name '*.astro' -o -name '*.md' -o -name '*.html' -o -name '*.css' \) -type f -print 2>/dev/null)

  # Regression-Guard (Slice 3): nur ausführen wenn dist/ vorhanden (Build-Output).
  local dist="$WEB/dist"
  if [ -d "$dist" ]; then
    # Assertion A: kein rohes ':global(' in gebauten HTML-Seiten.
    # ':global(' ist Astro-internes CSS-Syntax, das der Vite/Astro-Build vollständig
    # auflösen muss. Taucht es im Output auf, ist ein :global()-Block unverarbeitet
    # ausgeliefert worden (genau die in Slice 2 behobene Bug-Klasse).
    while IFS= read -r f; do
      note "web/dist: rohes ':global(' in gebauter HTML-Datei (unverarbeitetes Astro-CSS): ${f#$ROOT/}"
    done < <(grep -rlF ':global(' "$dist" --include='*.html' 2>/dev/null || true)

    # Assertion B: Guide-Seiten (EN + DE) tragen den geteilten Content-Wrapper-Marker.
    # '.prose-page' wird vom Layout der Guide-Seite gesetzt (Shared-Source aus
    # web/src/layouts/ProsePageLayout.astro). Fehlt der Marker, ist die Seite
    # ungestylt ausgeliefert worden.
    local guide_dist_en="$dist/developer-guide/index.html"
    local guide_dist_de="$dist/de/developer-guide/index.html"
    [ -f "$guide_dist_en" ] || note "web/dist: EN Developer-Guide-Seite nicht gebaut: dist/developer-guide/index.html"
    [ -f "$guide_dist_de" ] || note "web/dist: DE Developer-Guide-Seite nicht gebaut: dist/de/developer-guide/index.html"
    if [ -f "$guide_dist_en" ]; then
      grep -qF 'prose-page' "$guide_dist_en" \
        || note "web/dist: EN Developer-Guide (dist/developer-guide/index.html) trägt nicht den .prose-page-Marker (ungestylter Guide)"
    fi
    if [ -f "$guide_dist_de" ]; then
      grep -qF 'prose-page' "$guide_dist_de" \
        || note "web/dist: DE Developer-Guide (dist/de/developer-guide/index.html) trägt nicht den .prose-page-Marker (ungestylter Guide)"
    fi
  fi
  return 0
}

check_pub() {
  # pub.dev-Artefakt: pubspec `description` + die von pub.dev gerenderte Package-README.
  [ -f "$PUBSPEC" ] || { note "pubspec.yaml fehlt"; return 0; }
  local desc
  desc="$(sed -nE 's/^description:[[:space:]]*"(.*)"[[:space:]]*$/\1/p' "$PUBSPEC")"
  if [ -z "$desc" ]; then  # gefalteter Block (>-, |) als Fallback
    desc="$(awk '/^description:/{c=1;next} c==1{ if($0 ~ /^[^[:space:]]/){c=0} else {l=$0; sub(/^[[:space:]]+/,"",l); printf "%s ",l} }' "$PUBSPEC")"
  fi
  desc="$(printf '%s' "$desc" | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//')"
  local n=${#desc}
  if [ "$n" -lt 60 ] || [ "$n" -gt 180 ]; then
    note "pubspec description $n Zeichen (pub.dev-Richtwert 60–180): $desc"
  fi
  # pub.dev lehnt den Upload ab, wenn ein Wort (zwischen Leerzeichen) der
  # description länger als 64 Zeichen ist ("uses too long phrases"); v0.1.17
  # scheiterte genau daran mit einer Stichwortliste ohne Leerzeichen.
  local longword; longword="$(printf '%s' "$desc" | tr ' ' '\n' | awk 'length > 64 { print; exit }')"
  [ -z "$longword" ] || note "pubspec description: Wort mit ${#longword} Zeichen (pub.dev erlaubt höchstens 64): $longword"
  if printf '%s' "$desc" | perl -ne "exit(1) if /$ANTIVOCAB/"; then :; else note "Anti-Vokabular in pubspec description"; fi

  if [ -f "$PKGREADME" ]; then
    local hits; hits="$(antivocab "$PKGREADME")"
    if [ -n "$hits" ]; then note "Anti-Vokabular in packages/loam_cli/README.md:"; echo "$hits"; fi
    # Die pub.dev-Paketseite MUSS den einfachsten Install-Pfad zeigen.
    grep -qF -- "dart pub global activate loam" "$PKGREADME" \
      || note "Package-README fehlt pub.dev-Install-Zeile: dart pub global activate loam"
  else
    note "Package-README fehlt (pub.dev rendert sie)"
  fi
  return 0
}

# Versions-Sync: pubspec `version` ist die EINE Quelle. CHANGELOG-Top und der
# Website-Versions-Chip dürfen nicht hinterherhinken (genau die Drift-Klasse,
# die sonst beim Release still auf pub.dev/getloam.dev landet).
check_version_sync() {
  [ -f "$PUBSPEC" ] || return 0
  local ver
  ver="$(sed -nE 's/^version:[[:space:]]*([0-9]+\.[0-9]+\.[0-9]+[^[:space:]]*).*$/\1/p' "$PUBSPEC" | head -1)"
  if [ -z "$ver" ]; then note "pubspec.yaml: keine semver version gefunden"; return 0; fi

  if [ -f "$PKGCHANGELOG" ]; then
    local clver
    clver="$(grep -m1 -oE '^##[[:space:]]+[0-9]+\.[0-9]+\.[0-9]+[^[:space:]]*' "$PKGCHANGELOG" \
             | sed -E 's/^##[[:space:]]+//')"
    [ "$clver" = "$ver" ] || note "CHANGELOG-Top ($clver) ≠ pubspec version ($ver)"
  else
    note "Package-CHANGELOG fehlt (pub.dev rendert ihn)"
  fi

  if [ -f "$WEBPAGE" ]; then
    grep -qF -- "v$ver" "$WEBPAGE" || note "Website-Versions-Chip ≠ v$ver (in ${WEBPAGE#$ROOT/})"
  fi

  # In-code Versionsspiegel: die AOT-Binary (Homebrew/pub global) hat keine
  # pubspec zur Laufzeit, darum ist die Version als `loamVersion` einkompiliert.
  # Sie MUSS der pubspec-Version entsprechen, sonst zeigt der Scan-Footer eine
  # falsche Version (genau die Drift, die diese Schranke verhindert).
  if [ -f "$VERSIONDART" ]; then
    local vd
    vd="$(sed -nE "s/^const String loamVersion = '([^']+)';.*/\1/p" "$VERSIONDART" | head -1)"
    [ "$vd" = "$ver" ] || note "version.dart loamVersion ($vd) ≠ pubspec version ($ver)"
  else
    note "version.dart fehlt (in-code Versionsquelle für die kompilierte Binary)"
  fi
  return 0
}

check_brand() {
  # Corporate-Design: EINE Quelle (assets/brand/tokens.json). Drift verhindern,
  # indem Off-Token-/Legacy-Farben in den Brand-Quellen + der Website verboten sind.
  local legacy='282420|6A635A|7A7064|4A443C|ECE9E1|F2F2F2'
  for f in "$WEBPAGE" "$ROOT/assets/brand/_svg/build.py" \
           "$ROOT/assets/brand/_ascii/gen.py" "$ROOT/assets/brand/_svg/wordmark_from_font.py"; do
    [ -f "$f" ] || continue
    local h; h="$(grep -niE "#($legacy)" "$f" || true)"
    if [ -n "$h" ]; then note "Off-Token-/Legacy-Farbe in ${f#$ROOT/}:"; echo "$h"; fi
  done
  # Token-Werte müssen in der Website-Quelle vorkommen (Konsistenz zum Logo)
  [ -f "$WEBPAGE" ] || note "Website-Quelle fehlt: ${WEBPAGE#$ROOT/}"
  for v in 88C840 564F47 ECEAE3 101014; do
    grep -iqF "$v" "$WEBPAGE" 2>/dev/null || note "Token #$v fehlt in ${WEBPAGE#$ROOT/}"
  done
  return 0
}

check_devguide() {
  # Developer & Tool Guide: docs/developer-guide.md
  # Pflicht-Marker aus der Spec (§6, devguide-required:start … devguide-required:end).
  [ -f "$DEVGUIDE" ] || { note "Developer-Guide fehlt: ${DEVGUIDE#$ROOT/}"; return; }

  local markers=""
  [ -f "$SPEC" ] && markers="$(awk '/devguide-required:start/{f=1;next} /devguide-required:end/{f=0} f' "$SPEC" \
                            | sed '/^[[:space:]]*$/d')"
  while IFS= read -r m; do
    [ -z "$m" ] && continue
    grep -qF -- "$m" "$DEVGUIDE" || note "Developer-Guide fehlt Pflicht-Marker: $m"
  done <<< "$markers"

  # Alle registrierten CLI-Commands müssen im Guide vorkommen (CLI ⊆ Guide).
  [ -f "$CLI" ] || return 0
  local cmds; cmds="$(grep -oE "name = '[a-z][a-z-]*'" "$CLI" \
                      | sed -E "s/name = '([a-z-]+)'/\1/" | sort -u || true)"
  while IFS= read -r c; do
    [ -z "$c" ] && continue
    grep -qF -- "loam $c" "$DEVGUIDE" || note "Developer-Guide: CLI-Command '$c' nicht dokumentiert"
  done <<< "$cmds"

  # Relative Links/Pfade im Guide existieren.
  local refs; refs="$( { grep -oE '\]\([^)]+\)' "$DEVGUIDE" | sed -E 's/\]\(([^)]+)\)/\1/'; } \
                       | sort -u || true )"
  while IFS= read -r r; do
    [ -z "$r" ] && continue
    case "$r" in http://*|https://*|mailto:*|\#*) continue ;; esac
    r="${r%%#*}"; r="${r%%\?*}"; [ -z "$r" ] && continue
    # Links in docs/ sind relativ zu docs/; auflösen gegen docs/-Verzeichnis.
    local target; target="$(cd "$ROOT/docs" && realpath -m "$r" 2>/dev/null || echo "")"
    [ -z "$target" ] && target="$ROOT/docs/$r"
    [ -e "$target" ] || note "Developer-Guide verweist auf fehlenden Pfad: $r"
    public_path "$(normpath "docs/$r")" || note "Developer-Guide verweist auf internen, nicht exportierten Pfad: $r"
  done <<< "$refs"

  # Anti-Vokabular
  local hits; hits="$(antivocab "$DEVGUIDE")"
  if [ -n "$hits" ]; then note "Anti-Vokabular in ${DEVGUIDE#$ROOT/}:"; echo "$hits"; fi

  # README muss den Guide verlinken (GitHub-erreichbar).
  grep -qF -- "docs/developer-guide.md" "$README" \
    || note "README verweist nicht auf Developer-Guide (docs/developer-guide.md)"

  # Website rendert den Guide als EIGENE Seite (Single-Source aus docs/, via
  # Astro-Content-Layer — keine duplizierte Kopie unter web/). Geprüft wird:
  #  (a) beide Sprachfassungen der Guide-Route existieren,
  #  (b) der Content-Layer liest die eine Quelle docs/developer-guide.md,
  #  (c) das Layout (Chrome) verlinkt die On-Site-Guide-Route.
  local guide_en="$ROOT/web/src/pages/developer-guide.astro"
  local guide_de="$ROOT/web/src/pages/de/developer-guide.astro"
  local guide_loader="$ROOT/web/src/content.config.ts"
  [ -f "$guide_en" ] || note "Website: EN Developer-Guide-Seite fehlt: web/src/pages/developer-guide.astro"
  [ -f "$guide_de" ] || note "Website: DE Developer-Guide-Seite fehlt: web/src/pages/de/developer-guide.astro"
  if [ -f "$guide_loader" ]; then
    grep -qF -- "developer-guide.md" "$guide_loader" \
      || note "Website: content.config.ts liest nicht docs/developer-guide.md (Single-Source verletzt)"
  else
    note "Website: web/src/content.config.ts fehlt (Guide-Content-Loader)"
  fi
  grep -qF -- "/developer-guide" "$WEBPAGE" \
    || note "Website-Quelle (Layout.astro) verlinkt nicht die On-Site-Guide-Route /developer-guide"

  return 0
}

check_pubdev_docs() {
  # pub.dev "Provide documentation" (20/20 Punkte) absichern:
  #  (a) Das Paket hat ein Example (10 Punkte).
  #  (b) Die public API ist dokumentiert (10 Punkte; ≥20% reicht für die Punkte,
  #      loam.dev hält 100% via Lint).
  local pkgdir="$ROOT/packages/loam_cli"
  local exdir="$pkgdir/example"

  # (a) Example — pana akzeptiert eines dieser Artefakte (Reihenfolge ~ pana).
  local has_example=0 cand
  for cand in \
    "$exdir/lib/main.dart" "$exdir/main.dart" "$exdir/example.dart" \
    "$exdir/loam.dart" "$exdir/lib/loam.dart" \
    "$exdir/README.md" "$exdir/readme.md" "$exdir/example.md"; do
    [ -f "$cand" ] && { has_example=1; break; }
  done
  [ "$has_example" -eq 1 ] \
    || note "pub.dev: kein Example gefunden — lege packages/loam_cli/example/README.md (oder example/main.dart) an"

  # (b) public-API-Doku: erzwungen durch den public_member_api_docs-Lint im
  # analyze-Gate. Hier nur der Guard, dass die Enforcement nicht still entfernt
  # wurde (sonst könnte die Doku-Coverage unbemerkt unter die pub.dev-Schwelle fallen).
  local aopts="$pkgdir/analysis_options.yaml"
  if [ -f "$aopts" ]; then
    grep -qE '^[[:space:]]*-[[:space:]]*public_member_api_docs[[:space:]]*$' "$aopts" \
      || note "analysis_options.yaml: Lint 'public_member_api_docs' fehlt — erzwingt die public-API-Doku für die pub.dev-Punktzahl"
  else
    note "packages/loam_cli/analysis_options.yaml fehlt (public-API-Doku-Enforcement)"
  fi
  return 0
}

check_i18n() {
  # i18n Hard-Checks (ab Issue 01, verschärft in Issue 07 auf ALLE Inhalts-Routen):
  #  (a) Jede Inhalts-Route hat BEIDE Sprachfassungen (EN + DE).
  #  (b) Layout.astro enthält hreflang-Alternates (das Muster prüfen, nicht die
  #      gebauten HTML-Seiten, damit der Check ohne Build läuft).
  #
  # CONTENT_ROUTES: slug-relative Pfad-Segmente (ohne führenden Slash).
  # Home: EN = pages/index.astro, DE = pages/de/index.astro.
  # Restliche: EN = pages/<slug>.astro, DE = pages/de/<slug>.astro.
  # Neuen Route hinzufügen: nur hier in die Liste eintragen.
  local pages_dir="$ROOT/web/src/pages"
  local -a CONTENT_ROUTES=("" "how-it-works" "rules" "privacy" "developer-guide")
  local route
  for route in "${CONTENT_ROUTES[@]}"; do
    if [ -z "$route" ]; then
      # Home: index.astro / de/index.astro
      local en_file="$pages_dir/index.astro"
      local de_file="$pages_dir/de/index.astro"
      local label="Home (/)"
    else
      local en_file="$pages_dir/${route}.astro"
      local de_file="$pages_dir/de/${route}.astro"
      local label="${route} (/${route})"
    fi
    [ -f "$en_file" ] || note "i18n: EN ${label} fehlt: ${en_file#$ROOT/}"
    [ -f "$de_file" ] || note "i18n: DE ${label} fehlt: ${de_file#$ROOT/}"
  done
  # Jede Seite leitet ihre hreflang-Tags aus Layout.astro ab (hreflangAlternates-Aufruf).
  [ -f "$WEBPAGE" ] && {
    grep -qF 'hreflangAlternates' "$WEBPAGE" \
      || note "i18n: Layout.astro ruft hreflangAlternates nicht auf (hreflang-Alternates fehlen)"
    grep -qF 'rel="alternate"' "$WEBPAGE" \
      || note "i18n: Layout.astro rendert keine hreflang-<link>-Tags"
  }
  return 0
}

check_privacy_footer() {
  # Privacy Hard-Check (ab Issue 04):
  #  Layout.astro muss einen Footer-Link auf /privacy (EN) UND /de/privacy (DE) enthalten.
  [ -f "$WEBPAGE" ] || { note "privacy-footer: Website-Quelle fehlt: ${WEBPAGE#$ROOT/}"; return; }
  grep -qF '/privacy' "$WEBPAGE" \
    || note "privacy-footer: Footer in Layout.astro verlinkt nicht /privacy (EN)"
  grep -qF '/de/privacy' "$WEBPAGE" \
    || note "privacy-footer: Footer in Layout.astro verlinkt nicht /de/privacy (DE)"
  # Privacy-Seiten müssen als Astro-Dateien existieren.
  local priv_en="$ROOT/web/src/pages/privacy.astro"
  local priv_de="$ROOT/web/src/pages/de/privacy.astro"
  [ -f "$priv_en" ] || note "privacy-footer: EN Privacy-Seite fehlt: web/src/pages/privacy.astro"
  [ -f "$priv_de" ] || note "privacy-footer: DE Privacy-Seite fehlt: web/src/pages/de/privacy.astro"
  return 0
}

check_shipped_status() {
  # Drift-Klasse (genau der Fall, der sonst still auf getloam.dev/pub.dev landet):
  # ein AUSGELIEFERTES Feature wird öffentlich noch als planned/🚧/coming-soon
  # geführt — ODER etwas wird als live/✅ ausgegeben, das im Code nicht steckt.
  # EINE Quelle der Wahrheit: fullRegistryIds (Rules) + notImplemented-Stubs (CLI).
  local RULESEN="$ROOT/web/src/pages/rules.astro"
  local RULESDE="$ROOT/web/src/pages/de/rules.astro"

  # Live-Rule-IDs aus fullRegistryIds (die EINE Quelle für „welche Rule ist aktiv").
  local live_rules; live_rules="$(live_rule_ids)"

  # (A) Website-Rules-Seite (EN+DE): jede RuleCard-Status-Angabe MUSS fullRegistryIds
  #     spiegeln. Bidirektional — fängt „shipped, aber planned" UND „live behauptet,
  #     aber nicht im Code". Quelle (.astro) statt dist/ — deterministisch ohne Build.
  local page rid status
  for page in "$RULESEN" "$RULESDE"; do
    [ -f "$page" ] || continue
    while IFS=$'\t' read -r rid status; do
      [ -z "$rid" ] && continue
      if grep -qx -- "$rid" <<<"$live_rules"; then
        [ "$status" = "live" ] || note "shipped-status: Rule '$rid' ist live (fullRegistryIds), aber ${page#$ROOT/} zeigt status=\"$status\""
      elif [ "$status" = "live" ]; then
        note "shipped-status: ${page#$ROOT/} markiert '$rid' als live, aber die Rule ist nicht in fullRegistryIds (nicht ausgeliefert)"
      fi
    done < <(perl -0777 -ne 'while(/ruleId="([^"]+)".*?status="([^"]+)"/sg){print "$1\t$2\n"}' "$page")
  done

  # (B) Capability-Tabelle in BEIDEN READMEs (Root = GitHub-Frontpage, Package =
  #     pub.dev): die ZELLE einer live-Rule darf kein 🚧 tragen. Spaltenweise
  #     (FS="|"), damit das 🚧 der Nachbarspalte (AI-slop-Liste) nicht zählt.
  local readme
  for readme in "$README" "$PKGREADME"; do
    [ -f "$readme" ] || continue
    while IFS= read -r rid; do
      [ -z "$rid" ] && continue
      local cell_hit
      cell_hit="$(awk -F'|' -v words="$rid" '
        BEGIN { n = split(words, w, "-") }
        {
          for (i = 1; i <= NF; i++) {
            lc = tolower($i); ok = 1
            for (k = 1; k <= n; k++) if (index(lc, w[k]) == 0) ok = 0
            if (ok && index($i, "🚧") > 0) print $i
          }
        }' "$readme")"
      [ -n "$cell_hit" ] && note "shipped-status: live-Rule '$rid' steht in ${readme#$ROOT/} noch mit 🚧 (planned):${cell_hit}"
    done <<< "$live_rules"
  done

  # (C) Developer-Guide: '(coming soon)' DARF nur an echten notImplemented-Stub-
  #     Commands stehen. Shipped-Command mit '(coming soon)' = Drift; Stub OHNE
  #     '(coming soon)' = ebenfalls inkonsistent. Stub-Erkennung: notImplemented im
  #     Command-Block (bis zum nächsten `name = '…'`).
  if [ -f "$CLI" ] && [ -f "$DEVGUIDE" ]; then
    local cname cstub
    while IFS=$'\t' read -r cname cstub; do
      [ -z "$cname" ] && continue
      local coming=0
      if grep -F "loam $cname" "$DEVGUIDE" | grep -iF "coming soon" >/dev/null; then coming=1; fi
      if [ "$cstub" = "live" ] && [ "$coming" -eq 1 ]; then
        note "shipped-status: Command 'loam $cname' ist implementiert, im Developer-Guide aber als '(coming soon)' geführt"
      elif [ "$cstub" = "stub" ] && [ "$coming" -eq 0 ]; then
        note "shipped-status: Command 'loam $cname' ist ein notImplemented-Stub, im Developer-Guide aber NICHT als '(coming soon)' markiert"
      fi
    done < <(perl -ne 'if(/name = \x27([a-z][a-z-]*)\x27/){ if(defined $c){print "$c\t".($s?"stub":"live")."\n"} $c=$1;$s=0;next } $s=1 if /notImplemented/; END{ print "$c\t".($s?"stub":"live")."\n" if defined $c }' "$CLI")
  fi
  return 0
}

check_devguide_rules() {
  # Drift-Klasse: die „Currently active rules"-Tabelle im Developer-Guide hinkt
  # den Live-Rules hinterher (eine ausgelieferte Rule fehlt) ODER listet eine
  # Rule-ID, die nicht (mehr) ausgeliefert ist. Bidirektional, im Geist von
  # check_shipped_status. EINE Quelle der Wahrheit: live_rule_ids (fullRegistryIds).
  #
  # Test-Seam: LOAM_DEVGUIDE_OVERRIDE erlaubt es Negativ-Tests, eine temporäre
  # Kopie des Guides zu prüfen, ohne die eingecheckte Datei anzufassen.
  local guide="${LOAM_DEVGUIDE_OVERRIDE:-$DEVGUIDE}"
  [ -f "$guide" ] || { note "devguide-rules: Developer-Guide fehlt: ${guide#$ROOT/}"; return 0; }

  local live_rules; live_rules="$(live_rule_ids)"

  # Backtick-umrahmte Rule-IDs aus den Tabellenzeilen der Rules-Tabelle. Region:
  # ab „Currently active rules:" bis zur nächsten ###-Überschrift — damit die
  # gleich aufgebauten Backtick-IDs der Formats-/Gate-Tabellen (`human`, `sarif`,
  # …) NICHT mitzählen (analog zur RuleCard-Region in check_shipped_status).
  local table_rules; table_rules="$(awk '/Currently active rules:/{f=1;next} f&&/^### /{f=0} f' "$guide" \
                                    | grep -E '^\|' | grep -oE '`[a-z][a-z0-9-]*`' | tr -d '`' | sort -u || true)"

  # (A) Jede Live-Rule MUSS in der Guide-Tabelle stehen.
  local rid
  while IFS= read -r rid; do
    [ -z "$rid" ] && continue
    grep -qx -- "$rid" <<<"$table_rules" \
      || note "devguide-rules: Live-Rule '$rid' (fullRegistryIds) fehlt in der „Currently active rules\"-Tabelle von ${guide#$ROOT/} — Tabelle ergänzen"
  done <<< "$live_rules"

  # (B) Jede Tabellen-Rule-ID MUSS ausgeliefert sein (bidirektional).
  while IFS= read -r rid; do
    [ -z "$rid" ] && continue
    grep -qx -- "$rid" <<<"$live_rules" \
      || note "devguide-rules: ${guide#$ROOT/} listet Rule '$rid' als aktiv, sie steht aber nicht in fullRegistryIds (nicht ausgeliefert) — nicht-ausgelieferte Rule aus der Tabelle entfernen"
  done <<< "$table_rules"
  return 0
}

check_pubspec_rules() {
  # Drift-Klasse: die pub.dev-`description` (Prosa) verschweigt eine Live-Rule.
  # Die description ist KEINE Rule-ID-Liste, darum eine explizite, HIER gepflegte
  # Abbildung Rule-ID → Beschreibungs-Stichwort. Pro Live-Rule wird case-insensitiv
  # geprüft, ob ihr Stichwort in der description vorkommt. EINE Quelle der
  # Live-Rules: live_rule_ids (fullRegistryIds).
  #
  # Selbst-erzwingend: hat eine Live-Rule KEINEN Eintrag in dieser Abbildung, ist
  # das selbst ein harter Fehler — so kann die Abbildung nicht still hinter neuen
  # Rules zurückfallen.
  #
  # Test-Seams: LOAM_PUBSPEC_OVERRIDE prüft eine temporäre pubspec-Kopie ohne die
  # eingecheckte Datei anzufassen; LOAM_EXTRA_LIVE_RULE injiziert eine zusätzliche
  # Live-Rule-ID (für den „Live-Rule ohne Abbildung"-Negativtest). Beide sind
  # produktiv inert, solange die Env-Vars nicht gesetzt sind.
  local pubspec="${LOAM_PUBSPEC_OVERRIDE:-$PUBSPEC}"
  [ -f "$pubspec" ] || { note "pubspec-rules: pubspec.yaml fehlt: ${pubspec#$ROOT/}"; return 0; }

  # Abbildung Rule-ID → erwartetes Beschreibungs-Stichwort (unmittelbar bei der
  # Check-Funktion gepflegt). Neue Live-Rule → hier einen Eintrag ergänzen. Als
  # case statt assoziativem Array, damit der Check auf bash 3.2 (macOS) läuft.
  # Leerer Rückgabewert = kein Stichwort hinterlegt (Selbst-Erzwingung greift).
  # Mehrere Rules teilen sich ein Stichwort, wo die description sie als Gruppe
  # nennt ("dependencies", "slop comments"): pub.dev erlaubt höchstens 180 Zeichen,
  # eine Liste aller Einzelstichwörter passt nur noch ohne Leerzeichen hinein.
  rule_keyword() {
    case "$1" in
      a11y-form-field-label)          echo "a11y" ;;
      a11y-icon-button-label)         echo "a11y" ;;
      a11y-image-label)               echo "a11y" ;;
      a11y-interactive-semantics)     echo "a11y" ;;
      architecture-boundaries) echo "boundar" ;;
      unused-public-exports)   echo "unused" ;;
      circular-dependencies)   echo "circular" ;;
      code-duplicates)         echo "duplicat" ;;
      complexity-hotspots)     echo "complex" ;;
      hardcoded-secrets)       echo "secrets" ;;
      insecure-random)         echo "random" ;;
      insecure-tls-callback)   echo "tls" ;;
      llm-slop)                echo "llm" ;;
      dependency-no-constraint) echo "dependenc" ;;
      dependency-git-unpinned) echo "dependenc" ;;
      dependency-insecure-source) echo "dependenc" ;;
      dependency-overrides-in-published) echo "dependenc" ;;
      app-lockfile-not-committed) echo "dependenc" ;;
      slop-empty-catch)        echo "catch" ;;
      slop-narrative-comment)  echo "comment" ;;
      slop-unjustified-ignore) echo "ignore" ;;
      slop-workflow-narration-comment) echo "comment" ;;
      slop-placeholder-comment) echo "comment" ;;
      slop-unimplemented-stub) echo "stub" ;;
      slop-tautological-assertion) echo "assert" ;;
      slop-undisposed-resource) echo "resource" ;;
      slop-assertion-free-test) echo "assert" ;;
      slop-setstate-after-async-gap) echo "setstate" ;;
      *)                       echo "" ;;
    esac
  }

  local live_rules; live_rules="$(live_rule_ids)"
  [ -n "${LOAM_EXTRA_LIVE_RULE:-}" ] && live_rules="$(printf '%s\n%s\n' "$live_rules" "$LOAM_EXTRA_LIVE_RULE")"

  # description extrahieren (gleiche Logik wie check_pub: quoted line, dann
  # gefalteter Block als Fallback).
  local desc
  desc="$(sed -nE 's/^description:[[:space:]]*"(.*)"[[:space:]]*$/\1/p' "$pubspec")"
  if [ -z "$desc" ]; then
    desc="$(awk '/^description:/{c=1;next} c==1{ if($0 ~ /^[^[:space:]]/){c=0} else {l=$0; sub(/^[[:space:]]+/,"",l); printf "%s ",l} }' "$pubspec")"
  fi
  local desc_lc; desc_lc="$(printf '%s' "$desc" | tr '[:upper:]' '[:lower:]')"

  local rid
  while IFS= read -r rid; do
    [ -z "$rid" ] && continue
    local kw; kw="$(rule_keyword "$rid")"
    if [ -z "$kw" ]; then
      note "pubspec-rules: kein Description-Stichwort für Live-Rule '$rid' hinterlegt — Abbildung in check_pubspec_rules ($(basename "${BASH_SOURCE[0]}")) ergänzen"
      continue
    fi
    case "$desc_lc" in
      *"$kw"*) : ;;
      *) note "pubspec-rules: Live-Rule '$rid' fehlt in der pubspec description (erwartetes Stichwort \"$kw\") — description in ${pubspec#$ROOT/} ergänzen" ;;
    esac
  done <<< "$live_rules"
  return 0
}

check_demo_report_fresh() {
  # Drift-Klasse: der eingecheckte Demo-Report (web/public/demo-report.html) friert
  # auf einem alten Stand ein — zeigt eine veraltete Version ODER verschweigt eine
  # frisch ausgelieferte Rule. Bewusst REINE grep-Logik auf der eingecheckten Datei,
  # KEIN Rebuild / kein `dart run` — das Always-on-Gate muss schnell bleiben. Der
  # byte-genaue Rebuild-Abgleich bleibt der manuellen tool/gen-demo-report.sh-Ausführung
  # vorbehalten. EINE Quelle der Live-Rules: live_rule_ids (fullRegistryIds); die
  # Version über die bestehende pubspec-Extraktion (wie check_version_sync).
  #
  # Test-Seam: LOAM_DEMOREPORT_OVERRIDE prüft eine temporäre Kopie ohne die
  # eingecheckte Datei anzufassen. Produktiv inert, solange die Env-Var nicht gesetzt ist.
  local report="${LOAM_DEMOREPORT_OVERRIDE:-$ROOT/web/public/demo-report.html}"
  [ -f "$report" ] || { note "demo-report-fresh: Demo-Report fehlt: ${report#$ROOT/}"; return 0; }
  [ -f "$PUBSPEC" ] || return 0

  local hint="tool/gen-demo-report.sh neu bauen"

  # (a) aktuelle pubspec-Version (gleiche Extraktion wie check_version_sync).
  local ver
  ver="$(sed -nE 's/^version:[[:space:]]*([0-9]+\.[0-9]+\.[0-9]+[^[:space:]]*).*$/\1/p' "$PUBSPEC" | head -1)"
  if [ -n "$ver" ]; then
    grep -qF -- "$ver" "$report" \
      || note "demo-report-fresh: ${report#$ROOT/} trägt nicht die aktuelle Version $ver — $hint"
  fi

  # (b) jede Live-Rule-ID muss im Demo-Report stehen.
  # Opt-in-Rules (optInRuleIds, nur mit Flag aktiv) laufen im Default-Scan nicht
  # und kommen deshalb im Demo-Report nicht vor.
  local live_rules; live_rules="$(live_rule_ids)"
  local opt_in; opt_in="$(sed -n '/optInRuleIds = {/,/}/p' "$ROOT/packages/loam_cli/lib/src/runner/analysis_runner.dart" | grep -oE "'[a-z][a-z0-9-]*'" | tr -d "'" || true)"
  local rid
  while IFS= read -r rid; do
    [ -z "$rid" ] && continue
    grep -qx -- "$rid" <<<"$opt_in" && continue
    grep -qF -- "$rid" "$report" \
      || note "demo-report-fresh: Live-Rule '$rid' (fullRegistryIds) fehlt in ${report#$ROOT/} — $hint"
  done <<< "$live_rules"
  return 0
}

cmd_check() {
  fail=0
  # public-docs-spec.md ist intern (eingecheckt, nicht
  # exportiert). Vorhanden -> Marker-Checks laufen normal. Fehlt sie (Clone des
  # GitHub-Exports), sichtbar überspringen statt still durchrutschen.
  [ -f "$SPEC" ] || echo "  ⚠ ${SPEC#$ROOT/} nicht vorhanden (intern, nicht exportiert) — Marker-Checks übersprungen." >&2
  [ -n "$ALLOWLIST" ] || echo "  ⚠ Liste der öffentlichen Pfade (internal-repo repos/loam.public, LOAM_PUBLIC_PATHS) nicht gefunden — Export-Check der Doku-Links übersprungen." >&2
  check_readme; check_cli; check_web; check_pub; check_brand; check_version_sync; check_devguide; check_devguide_rules; check_pubspec_rules; check_demo_report_fresh; check_pubdev_docs; check_i18n; check_privacy_footer; check_shipped_status
  [ "$fail" -eq 0 ] || { echo "Public-Docs-QS (check) fehlgeschlagen." >&2; exit 1; }
  echo "Public-Docs-QS check: ok (README · CLI · web/ · pub.dev · brand-tokens · version-sync · developer-guide · devguide-rules · pubspec-rules · demo-report-fresh · pub-points · i18n · privacy-footer · dist-regression-guard · shipped-status)"
}

cmd_attest() {
  cmd_check
  git -C "$ROOT" rev-parse HEAD > "$ATTEST"
  echo "Öffentliche Docs als aktuell & aufbaukonform bestätigt für $(cat "$ATTEST")."
  echo "Hinweis: attest = README, CLI-Hilfe, web/, pub.dev-Beschreibung und Developer-Guide GELESEN und gegen den Repo-Stand geprüft."
}

cmd_attested() { [ -f "$ATTEST" ] && cat "$ATTEST" || true; }

case "${1:-}" in
  check)    cmd_check ;;
  attest)   cmd_attest ;;
  attested) cmd_attested ;;
  *) echo "usage: $0 {check|attest|attested}" >&2; exit 2 ;;
esac
