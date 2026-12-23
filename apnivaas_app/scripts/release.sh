#!/usr/bin/env bash
#
# Build the release APK and AAB, verify them, and stage them in dist/.
#
# WHY THIS EXISTS — two failures this project actually had.
#
# 1. A BUILD THAT LIED ABOUT WHAT IT BUILT. This repo sits inside OneDrive, which holds file
#    handles while it uploads while Gradle deletes and recreates its output directories. They
#    race, and a build dies with AccessDeniedException on a different directory each run. The
#    obvious fix — point the Gradle output somewhere OneDrive does not watch — is worse than the
#    problem: `flutter build apk` looks for its artifact at build/app/outputs/flutter-apk/ by
#    convention, and if the real output moved, it reports whatever stale file already sits
#    there. Two consecutive builds printed the same size while the real artifact was elsewhere.
#    So the output stays where Flutter expects it, this script clears the directories that lose
#    the race, retries a lock, and then REFUSES ANY ARTIFACT OLDER THAN THIS RUN.
#
# 2. Six specific things that have each shipped broken here at least once. They are checked
#    below, and none of them is hypothetical.
#
# The durable fix for (1) is to exclude apnivaas_app/build from OneDrive sync, or move the repo
# out of OneDrive entirely. Both remove the race instead of working around it.
#
# Usage:  bash scripts/release.sh          (from apnivaas_app/)

set -euo pipefail

cd "$(dirname "$0")/.."
APP_DIR="$PWD"
DIST="$(cd .. && pwd)/dist"
export PATH="/c/Users/shahu/flutter/bin:$PATH"
: "${ANDROID_HOME:=/c/Users/shahu/AppData/Local/Android/Sdk}"
export ANDROID_HOME ANDROID_SDK_ROOT="$ANDROID_HOME"

BT="$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)"
VERSION="$(grep -m1 '^version:' pubspec.yaml | sed 's/version: *//' | cut -d+ -f1)"
STARTED=$(date +%s)

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
die() { printf '\n\033[31mFAILED: %s\033[0m\n' "$*" >&2; exit 1; }

# These are public client IDs, not provider secrets. All three must reach Dart or
# the sign-in and sign-up screens hide their buttons, even when Android's SDK is present.
SOCIAL_CONFIG="${APNIVAAS_SOCIAL_CONFIG:-$HOME/.hostelpro-keys/social.properties}"
if [ -f "$SOCIAL_CONFIG" ]; then
  while IFS='=' read -r key value; do
    value="${value%$'\r'}"
    case "$key" in
      GOOGLE_WEB_CLIENT_ID|FACEBOOK_APP_ID|TRUECALLER_CLIENT_ID)
        if [ -z "${!key:-}" ]; then printf -v "$key" '%s' "$value"; fi ;;
    esac
  done < "$SOCIAL_CONFIG"
fi
[[ "${GOOGLE_WEB_CLIENT_ID:-}" == *.apps.googleusercontent.com ]] ||
  die "GOOGLE_WEB_CLIENT_ID is missing or invalid in $SOCIAL_CONFIG"
[[ "${FACEBOOK_APP_ID:-}" =~ ^[0-9]+$ ]] ||
  die "FACEBOOK_APP_ID is missing or invalid in $SOCIAL_CONFIG"
[[ -n "${TRUECALLER_CLIENT_ID:-}" ]] ||
  die "TRUECALLER_CLIENT_ID is missing in $SOCIAL_CONFIG"
SOCIAL_DEFINES=(
  "--dart-define=GOOGLE_WEB_CLIENT_ID=$GOOGLE_WEB_CLIENT_ID"
  "--dart-define=FACEBOOK_APP_ID=$FACEBOOK_APP_ID"
  "--dart-define=TRUECALLER_CLIENT_ID=$TRUECALLER_CLIENT_ID"
)
encoded_defines=()
for definition in "GOOGLE_WEB_CLIENT_ID=$GOOGLE_WEB_CLIENT_ID" \
    "FACEBOOK_APP_ID=$FACEBOOK_APP_ID" \
    "TRUECALLER_CLIENT_ID=$TRUECALLER_CLIENT_ID"; do
  encoded_defines+=("$(printf '%s' "$definition" | base64 -w0)")
done
DART_DEFINES_GRADLE="$(IFS=,; printf '%s' "${encoded_defines[*]}")"

say "Source"
# First, because they take a second and the build takes twenty minutes. The build uses a copy of this
# same source.
if grep -rnE "PAYU_MERCHANT_(KEY|SALT)" lib/; then
  die "PayU credentials referenced in client source"
fi
# Nothing may open a browser: the product requirement is that every flow stays in the app. PayU's
# payment page is the one page shown inside it, and it opens only a validated UPI instruction in a UPI app.
if grep -rnE '(launchUrl|launchUrlString|WebViewController|InAppWebView)' lib/ \
    | grep -v 'features/payments/payu_checkout.dart:'; then
  die "a browser/WebView escape is present in client code"
fi
printf '  no secret reference, no browser escape — pass\n'

say "Preparing a build tree outside OneDrive"
# WHY BUILD ELSEWHERE, and why THIS way rather than the way I tried first.
#
# OneDrive holds handles on files inside apnivaas_app/build while it uploads them, and Gradle
# deletes and recreates those directories constantly. The lock is not transient enough to
# retry through: four consecutive attempts died on the same path.
#
# The first attempt at a fix pointed Gradle's output somewhere OneDrive does not watch. That
# broke Flutter's contract — the tool looks for its artifact at build/app/outputs/ by
# convention, did not find it, and reported whatever stale file was sitting there instead. A
# build that lies about what it built is worse than one that fails.
#
# So instead: copy the SOURCE to a plain directory outside the synced tree and build there.
# Flutter's layout is untouched, build/ is exactly where it expects, and OneDrive has nothing
# to do with any of it. The repository stays the source of truth; only the compile moves.
# STAGE is the copy root; the app builds one level inside it. The nesting is not cosmetic:
# test/legal_consent_test.dart cross-checks kLegalVersion against `../lib/legal-config.ts`,
# which lives in the REPOSITORY ROOT, one level above apnivaas_app. Copying only the app left
# that path resolving outside every repository, where a stale legal-config.ts had been sitting
# since 2026-09-06 — so the gate passed by reading a file nobody maintained, and the web
# version could have been bumped without the app while this build still went green.
STAGE="${APNIVAAS_WORK_DIR:-/c/apnivaas-work}"
# The app is staged as apnivaas_app/, exactly as it sits in the repository, so the relative paths
# its tests read (../lib/legal-config.ts, ../app/legal/) mean the same thing here as in the repo.
# It was staged as app/ until 1.2.0, which made ../app/legal resolve INSIDE the Flutter copy.
WORK="$STAGE/apnivaas_app"
if [[ "$APP_DIR" == *OneDrive* ]]; then
  printf '  repo is inside OneDrive — building in %s\n' "$WORK"
  # Derived directories are deliberately not copied: they are what OneDrive was fighting over,
  # and they regenerate. Done with tar rather than rsync, which Git Bash does not ship.
  rm -rf "$STAGE"
  mkdir -p "$WORK" "$STAGE/lib" "$STAGE/app"
  ( cd "$APP_DIR" && tar -cf - \
      --exclude='./build' --exclude='./.dart_tool' --exclude='./.gradle' \
      --exclude='./android/.gradle' --exclude='./ios/Pods' \
      --exclude='*.apk' --exclude='*.aab' . ) \
    | ( cd "$WORK" && tar -xf - ) \
    || die "could not copy the project to $WORK"
  # The sibling the version gate reads. Copied fresh each run so it cannot go stale.
  cp "$APP_DIR/../lib/legal-config.ts" "$STAGE/lib/legal-config.ts" \
    || die "could not stage lib/legal-config.ts — the legal version gate needs it"
  # The published legal pages, which legal_consent_test.dart reads to check they take the
  # product and operator names from lib/legal-config.ts rather than from a hosting setting.
  cp -r "$APP_DIR/../app/legal" "$STAGE/app/legal" \
    || die "could not stage app/legal (the legal-text gate needs it)"
  cd "$WORK"
else
  printf '  repo is outside OneDrive — building in place\n'
fi

# ── THE GATES RUN HERE, NOT BEFORE THE COPY, AND ONEDRIVE TAUGHT THAT TWICE IN ONE HOUR ─────
#
# `flutter analyze` and `flutter test` used to run above, in the repository itself. They failed
# twice running, on two different paths, both inside the synced tree:
#
#   Flutter failed to write to .dart_tool/hooks_runner/objective_c/.../stdout.txt
#   Flutter failed to delete a directory at build/unit_test_assets
#
# and both times this script printed "FAILED: tests are not passing" — which was a lie. The same
# suite passed immediately in the work tree. A gate that fails for a reason unrelated to the
# thing it guards is worse than no gate at all: it teaches whoever runs it to rerun until green,
# which is exactly the habit that lets a real failure through.
#
# The argument for the copy below applies to the gates as squarely as it does to the compile.
# `flutter test` writes build/unit_test_assets and .dart_tool/hooks_runner just as Gradle writes
# build/app, and OneDrive holds handles on both. So the copy happens first and everything that
# touches a derived directory happens on the far side of it.
#
# Nothing about what is verified changes: the same analyzer over the same source and the same
# suite over the same tests. The work tree is a byte-for-byte tar of the repository taken
# seconds earlier.
say "Gates"
# Captured rather than piped, for the pipefail reason documented under "Verifying" below, and
# because the actual counts are worth printing: "316 passed" tells you something that a silent
# success does not.
analyze_out="$(flutter analyze 2>&1 || true)"
case "$analyze_out" in
  *"No issues found"*) printf '  analyzer clean\n' ;;
  *) printf '%s\n' "$analyze_out" | tail -20; die "analyzer is not clean" ;;
esac

test_out="$(flutter test 2>&1 || true)"
case "$test_out" in
  *"All tests passed"*) printf '  %s\n' "$(printf '%s' "$test_out" | tail -1 | sed 's/^[0-9:]* //')" ;;
  *) printf '%s\n' "$test_out" | tail -25; die "tests are not passing" ;;
esac

say "Building"
# A OneDrive lock is transient: it releases once the upload finishes. Clearing the directories
# that lose the race and retrying is the honest response — unlike relocating the output, which
# merely hides the problem behind a stale artifact.
build_with_retry() {
  # $1 is the flutter target (apk | appbundle); anything after it is passed through, which is
  # how the per-ABI build asks for --split-per-abi without a second copy of this function.
  local what="$1"; shift
  local extra=("$@") attempt out
  for attempt in 1 2 3; do
    rm -rf build/app/intermediates 2>/dev/null || true
    out="$(flutter build "$what" --release "${extra[@]}" 2>&1)" && { printf '%s
' "$out" | tail -2; return 0; }

    # DIAGNOSE BEFORE RETRYING. The first version of this loop assumed every failure was a
    # OneDrive lock and slept its way through four attempts of an error that was never going
    # to change. A retry is only the right response to a TRANSIENT failure; classifying first
    # costs one grep and saves four minutes of confident waiting.
    if printf '%s' "$out" | grep -qE "PKIX path|certificate_unknown|unable to find valid certification"; then
      # Norton (or any TLS-intercepting antivirus) is answering Gradle's dependency downloads
      # with its own certificate, which the JVM does not trust. Everything this project needs
      # is already in ~/.gradle from previous builds, so --offline both proves the diagnosis
      # and completes the build. gradlew is invoked directly because `flutter build` exposes
      # no offline flag; the artifacts land in the same place.
      printf '  TLS interception detected (PKIX failure) — retrying from the local cache with --offline
'
      printf '  Durable fix for this machine: import the interceptor root into the JVM truststore, e.g.
'
      printf '    keytool -importcert -alias norton-root -file <norton-root.pem> -cacerts -storepass changeit
'
      local task; task=$([ "$what" = apk ] && echo assembleRelease || echo bundleRelease)
      # `--split-per-abi` is a Flutter flag, not a Gradle task: it works by setting this
      # property. A direct gradlew call has to set it too, or the offline fallback silently
      # produces a universal APK and the split artifact the caller asked for never appears.
      local props=()
      case " ${extra[*]} " in
        *" --split-per-abi "*)              props=(-Psplit-per-abi=true) ;;
        *" --target-platform android-arm64 "*) props=(-Ptarget-platform=android-arm64) ;;
      esac
      props+=("-Pdart-defines=$DART_DEFINES_GRADLE")
      # TWO lessons encoded here, both paid for:
      #  - JAVA_HOME must be Android Studio's JBR (JDK 21). `flutter build` selects it
      #    automatically, but a direct gradlew call inherits the system JDK — 26 on this
      #    machine — whose jlink breaks AGP's JdkImageTransform. Every "offline cache is
      #    broken" conclusion drawn before setting this was actually a wrong-JDK failure.
      #  - The output is captured in full and printed on failure. Three separate debugging
      #    rounds here were spent re-running builds because a `| tail -3` had already
      #    discarded the one line that named the real problem.
      local jbr="C:\Program Files\Android\Android Studio\jbr"
      local gout
      gout="$(cd android && JAVA_HOME="$jbr" ./gradlew "$task" "${props[@]}" --offline 2>&1)"         && { printf '%s
' "$gout" | tail -3; return 0; }
      printf '%s
' "$gout" | grep -B4 -A12 "What went wrong" | head -20
      die "$what failed offline too (full error above)"
    fi

    if printf '%s' "$out" | grep -qE "AccessDeniedException|Unable to delete director|cannot access the file"; then
      printf '  attempt %s of 3: sync lock — waiting %ss
' "$attempt" "$((attempt * 15))"
      sleep "$((attempt * 15))"
      continue
    fi

    # Neither known transient cause: retrying would just repeat it. Show the error and stop.
    printf '%s
' "$out" | grep -B2 -A8 "What went wrong" | head -14
    die "$what failed with an error retries cannot fix (see above)"
  done
  die "$what failed three times on sync locks. Exclude apnivaas_app/build from OneDrive sync, or pause OneDrive for the build."
}

build_with_retry apk "${SOCIAL_DEFINES[@]}"
# The per-CPU build further down writes to this SAME filename, so the universal artifact is put
# somewhere it cannot be overwritten before that runs.
cp build/app/outputs/flutter-apk/app-release.apk    build/app/outputs/flutter-apk/app-universal-release.apk
build_with_retry appbundle "${SOCIAL_DEFINES[@]}"

# ── AND ONE APK PER CPU, WHICH IS THE ONE A PERSON SHOULD ACTUALLY INSTALL ──────────────────
#
# The universal APK above carries the native libraries for THREE architectures, and native
# libraries are 61 of its 64 MB: arm64-v8a 20.6, armeabi-v7a 18.4, x86_64 22.0. Every phone runs
# exactly one of those, so two thirds of the download is dead weight on any given handset — and
# x86_64 is an EMULATOR target that no phone on sale has ever used.
#
# Building for one architecture produces a ~23 MB APK. Play never sees this file — it takes the
# AAB and does the same split itself, which is why the store download was always going to be
# small. This is for the copy handed round as a file, which until now was the fat one.
#
# ── WHY --target-platform AND NOT --split-per-abi ────────────────────────────────────────────
#
# --split-per-abi makes Flutter add 1000 x (ABI index) to the versionCode, so the arm64 APK came
# out as 2001 while the AAB — the artifact Play actually serves — stays at 1 (pubspec 1.0.0+1).
# Android refuses to install a lower versionCode over a higher one, so anyone who installed the
# 2001 file from the download link could never afterwards take an update from Play: not 1, and
# not the 2 that 1.0.1 would carry. The offset exists for uploading several APKs to Play as a
# set, which is not how this ships. --target-platform builds the same single-architecture APK
# and leaves the versionCode alone, so the file handed round and the store build agree.
#
# The universal APK is still built and still staged: an armeabi-v7a handset, or anyone who cannot
# tell which they have, needs a build that installs anywhere.
build_with_retry apk --target-platform android-arm64 "${SOCIAL_DEFINES[@]}"
mv build/app/outputs/flutter-apk/app-release.apk    build/app/outputs/flutter-apk/app-arm64-release.apk

APK="build/app/outputs/flutter-apk/app-universal-release.apk"
AAB="build/app/outputs/bundle/release/app-release.aab"
APK_ARM64="build/app/outputs/flutter-apk/app-arm64-release.apk"
[ -f "$APK" ] || die "no universal APK at $APK"
[ -f "$AAB" ] || die "no AAB at $AAB"
[ -f "$APK_ARM64" ] || die "no arm64 APK at $APK_ARM64 — the per-CPU build did not produce one"

say "Freshness"
for f in "$APK" "$AAB"; do
  # A file older than this run is a leftover, and shipping one is the exact mistake this
  # script exists to prevent.
  [ "$(stat -c %Y "$f")" -ge "$STARTED" ] || die "$f predates this build — stale artifact"
  printf '  fresh: %s (%s)\n' "$f" "$(du -h "$f" | cut -f1)"
done

say "Verifying the things that have been wrong before"

# A NOTE ON HOW THESE ARE WRITTEN, because the obvious form is broken here.
#
# This script runs under `set -o pipefail`, and the natural spelling
#
#     unzip -l "$APK" | grep -q "something"
#
# FAILS WHEN IT SUCCEEDS. `grep -q` exits the moment it matches, which closes the pipe; the
# producer — still writing a 65MB listing — dies of SIGPIPE; pipefail then reports the whole
# pipeline as failed. The check reports a problem precisely because there wasn't one. That
# cost a release run here before it was understood.
#
# So every check below captures its producer's output FIRST and searches the string after. No
# pipes into short-circuiting readers, and no false alarms.
# EVERY ARTIFACT THAT LEAVES THIS SCRIPT IS CHECKED, not just the first one built. The per-ABI
# APK is now the one handed to people, and an unverified artifact going out under a trusted name
# is the exact failure the rest of this section exists to prevent. Same gates, run over each.

# Python reads the archives, because Git Bash does not always come with unzip, and a missing tool
# must not look like a clean scan.
archive_names() { python3 -c 'import sys, zipfile; print("\n".join(zipfile.ZipFile(sys.argv[1]).namelist()))' "$1"; }

# Search an APK or AAB for anything that must never leave a build machine, in both of the encodings
# a Dart snapshot uses. Exits the script on a hit, or when there was no snapshot to search.
scan_for_secrets() {
  local archive="$1" what="$2"
  python3 - "$archive" <<'PYSCAN' || die "$what: a secret may be embedded — inspect before shipping"
import re, sys, zipfile

# The Supabase key that bypasses every RLS policy: by name, inside a JWT (base64 at any of its three
# alignments), or in the newer format.
PATTERN = re.compile(rb"service_role|c2VydmljZV9yb2xl|NlcnZpY2Vfcm9sZ|zZXJ2aWNlX3JvbGU|sb_secret_[A-Za-z0-9_-]{10,}")
WANTED = re.compile(r"(?:base/)?(?:assets/flutter_assets/.+|lib/[^/]+/libapp\.so)")

hits, snapshots = [], 0
with zipfile.ZipFile(sys.argv[1]) as archive:
    for name in archive.namelist():
        if not WANTED.fullmatch(name):
            continue
        blob = archive.read(name)
        snapshots += name.endswith("libapp.so")
        if PATTERN.search(blob):
            hits.append(name + "  (utf-8)")
        # A Dart string holding any non-ASCII character is a TwoByteString: UTF-16 in the
        # snapshot. Decoding the whole blob that way is crude but it is what makes such a
        # string visible to the same pattern at all.
        if PATTERN.search(blob.decode("utf-16-le", "ignore").encode("utf-8", "ignore")):
            hits.append(name + "  (utf-16)")

for h in hits:
    print("    " + h, file=sys.stderr)
if not snapshots:
    print("    no Dart snapshot was found to search", file=sys.stderr)
sys.exit(1 if hits or not snapshots else 0)
PYSCAN
}

verify_apk() {
  local apk="$1" label="$2" badging certs entries
  badging="$("$BT/aapt2.exe" dump badging "$apk" 2>/dev/null || true)"
  certs="$("$BT/apksigner.bat" verify --print-certs "$apk" 2>/dev/null || true)"
  entries="$(archive_names "$apk")"

  # 1. Signed with the real upload key, not Flutter's debug fallback. A debug-signed artifact is
  #    rejected by Play, and the template silently falls back when signing is misconfigured.
  case "$certs" in
    *"CN=HostelPro"*) ;;
    *) die "$label is not signed with the upload key (debug fallback?)" ;;
  esac

  # 2. Named Apnivaas. It shipped once as "mobile" — the Flutter PROJECT name, straight to the
  #    launcher, because android:label was never changed. Title case, exactly as the logo writes
  #    it (res/values/strings.xml app_name). The signer check above stays CN=HostelPro, because
  #    the upload key cannot change, and the applicationId stays com.nivorasr.app.
  case "$badging" in
    *"application-label:'Apnivaas'"*) ;;
    *) die "$label: launcher label is not Apnivaas" ;;
  esac

  # 3. EVERY ABI DIRECTORY IN THE FILE MUST CARRY libflutter.so.
  #
  #    The old check was `case "$badging" in *"arm64-v8a"*)` — a substring test, which passes on
  #    an APK containing arm64-v8a and says nothing about what else is in there. That gap shipped
  #    a real bug, and unzipping the artifact is what found it:
  #
  #      lib/arm64-v8a/    libapp.so  libdartjni.so  libdatastore_shared_counter.so  libflutter.so
  #      lib/armeabi-v7a/             libdartjni.so  libdatastore_shared_counter.so
  #      lib/x86_64/                  libdartjni.so  libdatastore_shared_counter.so
  #
  #    `--target-platform android-arm64` limits what FLUTTER compiles. It does not limit what
  #    Gradle packages out of plugin AARs, so two plugin libraries shipped for all three ABIs and
  #    created armeabi-v7a and x86_64 directories with no engine in them.
  #
  #    Android picks the primary ABI by looking for a matching lib/ directory. On an
  #    armeabi-v7a-only handset — still ordinary in India's budget segment, which is this
  #    product's market — it finds one, installs happily, and then dies on
  #    System.loadLibrary("flutter") the moment FlutterJNI starts. The user watches the app
  #    install and then refuse to open: the exact failure this repo already fought once.
  #
  #    Play is unaffected, because it splits the AAB and the AAB is complete. This only ever bit
  #    the copy sent by download link, which is the one the script designates as primary.
  #
  #    So the invariant is not "arm64 is present" but "no ABI is present WITHOUT an engine",
  #    which is the thing that actually has to be true for the file to launch.
  # Match ZIP paths rooted at lib/ so nested asset paths cannot look like ABIs.
  abis="$(printf '%s\n' "$entries" | sed -nE 's#^lib/([^/]+)/[^/]+$#\1#p' | sort -u)"
  [ -n "$abis" ] || die "$label: no native libraries at all"
  case "$abis" in
    *arm64-v8a*) ;;
    *) die "$label: arm64-v8a is missing — this installs on nothing anyone owns" ;;
  esac
  for abi in $abis; do
    case "$entries" in
      *"lib/$abi/libflutter.so"*) ;;
      *) die "$label: lib/$abi/ ships without libflutter.so — Android will select $abi on a $abi device, install, and then crash on System.loadLibrary. Add ndk { abiFilters += \"arm64-v8a\" } so the stray directory is not packaged." ;;
    esac
  done

  # 4. The typefaces must ship. Both families are declared under `fonts:` in pubspec.yaml, and a
  #    family whose files are missing from the package renders in the system font — the app
  #    looks like a different product. One face of each family stands for its whole declaration.
  for face in Outfit-SemiBold Manrope-Regular; do
    case "$entries" in
      *"google_fonts/$face.ttf"*) ;;
      *) die "$label: $face.ttf is not bundled — the app would render in the system font" ;;
    esac
  done

  # 5. NO SECRETS ON THE DEVICE. An APK is a zip anyone can unpack. The service-role key bypasses
  #    every RLS policy; the PayU salt authorises money movement. Neither may be in here.
  #
  #    THIS USED TO SCAN A DIRECTORY THAT CANNOT CONTAIN A DART STRING. It extracted only
  #    assets/flutter_assets and grepped that. In a release AOT build every Dart string constant
  #    lives in lib/<abi>/libapp.so, which was never extracted — so a service-role key or a payment
  #    secret typed into Dart source would have walked straight through this gate reporting
  #    "no secrets — pass". The snapshot is now scanned too.
  #
  #    And it is scanned in BOTH encodings. Dart stores a string containing any non-ASCII
  #    character — an em dash is enough — as UTF-16, so a plain byte grep silently misses it.
  scan_for_secrets "$apk" "$label"
  printf '  %s: signature, label, arm64, bundled font, no secrets — pass\n' "$label"
}

verify_apk "$APK"       "universal-apk"
verify_apk "$APK_ARM64" "arm64-apk"

# The AAB is the artifact Play actually receives, and nothing used to look inside it at all. It
# carries base/lib/<abi>/libapp.so for every ABI, so a secret absent from the arm64 APK could still
# reach Play through one of the other two.
# 7. EVERY ARTIFACT MUST CARRY THE SAME versionCode. The file handed round and the build Play
#    serves have to agree, or whoever installs the download link is stranded: Android will not
#    install a lower versionCode over a higher one, so a sideloaded 2001 refuses every future
#    Play update. This is the gate that would have caught that; see the note above the per-CPU
#    build for how it happened.
want_code="$(grep -m1 '^version:' pubspec.yaml | sed 's/.*+//')"
[ -n "$want_code" ] || die "could not read the build number out of pubspec.yaml"
for pair in "universal-apk:$APK" "arm64-apk:$APK_ARM64"; do
  lbl="${pair%%:*}"; file="${pair#*:}"
  got="$("$BT/aapt2.exe" dump badging "$file" 2>/dev/null | head -1 | grep -o " versionCode='[0-9]*'" | head -1 | tr -dc '0-9')"
  [ "$got" = "$want_code" ] || die "$lbl: versionCode is $got but pubspec says $want_code — a phone that installs this could never take a Play update"
done
printf '  versionCode: %s on both APKs, matching pubspec — pass
' "$want_code"

scan_for_secrets "$AAB" "aab"
printf '  aab: no secrets in any ABI — pass
'
say "Staging"
mkdir -p "$DIST"
# THE arm64 BUILD IS THE ONE TO HAND ROUND. It is the architecture of every phone sold in the
# last decade, and it is a third of the size. The universal build is kept beside it under a name
# that says what it is for, so "which file do I send someone" has an obvious answer and the
# fallback still exists for an old 32-bit handset.
#
# docs/play-console-submission.md and docs/play-release-notes.md point at
# dist/APNIVAAS-<version>.aab. Rename the prefix only together with those docs.
cp "$APK_ARM64" "$DIST/APNIVAAS-$VERSION.apk"
cp "$APK"       "$DIST/APNIVAAS-$VERSION-universal.apk"
cp "$AAB"       "$DIST/APNIVAAS-$VERSION.aab"

# Play splits the AAB per device itself, so the store download matches the arm64 figure rather
# than the universal one. Printed because the difference is the whole point of the split.
printf '  installable APK (arm64):  %s\n' "$(du -h "$DIST/APNIVAAS-$VERSION.apk" | cut -f1)"
printf '  universal APK (any CPU):  %s\n' "$(du -h "$DIST/APNIVAAS-$VERSION-universal.apk" | cut -f1)"
printf '  AAB for Play Console:     %s\n' "$(du -h "$DIST/APNIVAAS-$VERSION.aab" | cut -f1)"
ls -la "$DIST"

printf '\n\033[32mRelease artifacts verified and staged in %s\033[0m\n' "$DIST"
printf 'Install the APK on a phone; upload the AAB to Play Console.\n'
