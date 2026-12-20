#!/usr/bin/env bash
# ------------------------------------------------------------------
# ml4w-opensuse: replaces upstream's preflight-opensuse.sh.
# Sourced by ml4w-dotfiles-installer on every install and update.
#
# Differences from upstream:
#  - no X11:Wayland, X11:fonts, KDE:Qt6 or duplicate OSS repository;
#  - extra repositories at low priority, signing keys confirmed by hand;
#  - a single zypper transaction, without Recommends;
#  - oh-my-posh is installed only once (in post.sh);
#  - hibernation on laptops (_hibernate.sh, options.sh).
# ------------------------------------------------------------------

source "$repo_path/setup/opensuse/lists.sh"
source "$repo_path/setup/opensuse/options.sh"

ensure_sudo 2> /dev/null || sudo -v

# --- Extra repositories (low priority) ------------------------------
while read -r _alias _prio _url _key; do
    if [ -f "/etc/zypp/repos.d/$_alias.repo" ]; then
        sudo zypper --quiet modifyrepo --priority "$_prio" "$_alias"
    else
        info "Adding repository $_alias (priority $_prio)"
        if [ -n "$_key" ]; then
            info "Importing the signing key of $_alias from $_key"
            sudo rpm --import "$_key"
        fi
        sudo zypper addrepo --refresh --priority "$_prio" "$_url" "$_alias"
        # Interactive refresh: zypper shows the repository key fingerprint.
        # Check it before accepting (no automatic key import).
        sudo zypper refresh "$_alias"
    fi
done < <(suse_repos)

# --- System packages ------------------------------------------------
mapfile -t _suse_pkgs < <(suse_packages)
# cargo (needed for matugen) conflicts with the rustup package: when Rust
# is managed by rustup (RPM, or rustup.rs in ~/.cargo), keep its cargo.
if rpm -q --quiet rustup 2> /dev/null || [ -x "$HOME/.cargo/bin/rustup" ]; then
    for _i in "${!_suse_pkgs[@]}"; do
        [ "${_suse_pkgs[$_i]}" = cargo ] && unset '_suse_pkgs[_i]'
    done
    _suse_pkgs=("${_suse_pkgs[@]}")
    info "Rust is managed by rustup: the cargo package is not installed"
fi
info "Installing ${#_suse_pkgs[@]} packages (zypper --no-recommends)..."
sudo zypper --non-interactive install --no-recommends "${_suse_pkgs[@]}"

# --- Suggested applications: installed once ---------------------------
# Each application is offered once: installed on the initial installation,
# or on the first update that adds it to apps.txt. An application you
# uninstall is never reinstalled (the list of offered ones is kept in
# ~/.local/state/ml4w-opensuse/apps-offered).
_apps_state="${XDG_STATE_HOME:-$HOME/.local/state}/ml4w-opensuse/apps-offered"
# Applications of apps.txt before apps-offered existed (installations
# made before it already got them)
_apps_v1="kitty kitty-shell-integration neovim nautilus gnome-text-editor gnome-calculator loupe papers"
declare -A _apps_seen=()
if [ -f "$_apps_state" ]; then
    while read -r _a; do [ -n "$_a" ] && _apps_seen[$_a]=1; done < "$_apps_state"
elif [ "${is_update:-false}" = true ]; then
    for _a in $_apps_v1; do _apps_seen[$_a]=1; done
fi
_suse_apps=()
while read -r _a; do
    [ -n "${_apps_seen[$_a]:-}" ] || _suse_apps+=("$_a")
done < <(suse_apps)
if [ ${#_suse_apps[@]} -gt 0 ]; then
    if [ "${is_update:-false}" = true ]; then
        info "New suggested applications (installed once, you can uninstall them): ${_suse_apps[*]}"
    else
        info "Installing suggested applications: ${_suse_apps[*]}"
    fi
    if sudo zypper --non-interactive install --no-recommends "${_suse_apps[@]}"; then
        for _a in "${_suse_apps[@]}"; do _apps_seen[$_a]=1; done
    else
        warn "Suggested applications: installation failed, they will be offered again on the next update"
    fi
fi
mkdir -p "$(dirname "$_apps_state")"
printf '%s\n' "${!_apps_seen[@]}" | sort > "$_apps_state"

# --- System services --------------------------------------------------
for _svc in bluetooth power-profiles-daemon; do
    systemctl is-enabled --quiet "$_svc" 2> /dev/null || sudo systemctl enable --now "$_svc"
done
if ! systemctl is-enabled --quiet NetworkManager 2> /dev/null; then
    if systemctl is-active --quiet wicked 2> /dev/null; then
        warn "Networking is managed by wicked. To switch to NetworkManager:"
        warn "  sudo systemctl disable --now wicked && sudo systemctl enable --now NetworkManager"
    else
        sudo systemctl enable --now NetworkManager
    fi
fi

unset _alias _prio _url _key _suse_pkgs _suse_apps _svc _i _a _apps_state _apps_v1 _apps_seen

# --- Hibernation on laptops (options.sh: ML4W_SUSE_HIBERNATE) ---------
source "$repo_path/setup/_hibernate.sh"
