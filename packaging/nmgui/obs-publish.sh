#!/usr/bin/env bash
# ------------------------------------------------------------------
# Publishes (or updates) the nmgui package in the OBS project home:Ludoclt.
#
#   bash <(curl -fsSL https://raw.githubusercontent.com/Ludoclt/ml4w-opensuse/opensuse/packaging/nmgui/obs-publish.sh)
#
# - downloads nmgui.spec, nmgui.changes and _service from this repository
#   (branch $REF, default "opensuse");
# - creates the package on OBS the first time;
# - fetches the upstream tarball (osc service manualrun), commits, then
#   follows the OBS build until it finishes.
# Options (environment): REF=<branch>  LOCAL_BUILD=1 (build locally first,
# with osc build, before committing)  OBS_WC=<checkout dir, default ~/home:Ludoclt>
# ------------------------------------------------------------------
set -euo pipefail

PRJ=home:Ludoclt
PKG=nmgui
REF=${REF:-opensuse}
RAW="https://raw.githubusercontent.com/Ludoclt/ml4w-opensuse/$REF/packaging/$PKG"
WC=${OBS_WC:-$HOME/$PRJ}

say() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }

# Tools: osc and the download_files service
missing=()
command -v osc > /dev/null || missing+=(osc)
rpm -q obs-service-download_files > /dev/null 2>&1 || missing+=(obs-service-download_files)
if [ ${#missing[@]} -gt 0 ]; then
    say "Installing ${missing[*]}"
    sudo zypper --non-interactive install "${missing[@]}"
fi

# Project checkout
if [ ! -d "$WC/.osc" ]; then
    say "Checking out $PRJ into $WC"
    mkdir -p "$(dirname "$WC")"
    (cd "$(dirname "$WC")" && osc checkout "$PRJ")
fi
cd "$WC"

# Package: created on OBS the first time
if ! grep -qx "$PKG" < <(osc list "$PRJ"); then
    say "Creating package $PRJ/$PKG on OBS"
    osc meta pkg "$PRJ" "$PKG" -F - << XML
<package name="$PKG" project="$PRJ">
  <title>nmgui</title>
  <description>Simple GTK4 Wi-Fi manager for NetworkManager (used by ml4w-opensuse). Packaging: https://github.com/Ludoclt/ml4w-opensuse/tree/opensuse/packaging/nmgui</description>
</package>
XML
fi
osc update
[ -d "$PKG" ] || { echo "Checkout of $PKG failed" >&2; exit 1; }
cd "$PKG"

say "Fetching the packaging files from GitHub ($REF)"
for f in "$PKG.spec" "$PKG.changes" _service; do
    curl -fsSL "$RAW/$f" -o "$f"
done
rm -f "$PKG"-*.tar.gz
say "Downloading the upstream tarball"
osc service manualrun
osc addremove

version=$(sed -n 's/^Version:[[:space:]]*//p' "$PKG.spec")
if [ -n "$(osc status)" ]; then
    if [ "${LOCAL_BUILD:-0}" = 1 ]; then
        say "Local build (openSUSE_Tumbleweed x86_64)"
        osc build --clean openSUSE_Tumbleweed x86_64
    fi
    say "Committing $PKG $version"
    osc commit -m "Update to $version"
else
    say "Nothing changed, $PKG $version is already on OBS"
fi

say "OBS build (Ctrl+C stops watching, not the build)"
osc results --watch || true
osc results
echo
echo "Done. Package page: https://build.opensuse.org/package/show/$PRJ/$PKG"
