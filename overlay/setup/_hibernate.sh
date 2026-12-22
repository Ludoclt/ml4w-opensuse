#!/usr/bin/env bash
# ------------------------------------------------------------------
# ml4w-opensuse: hibernation on laptops (sourced by preflight-opensuse.sh).
#
# Closing the lid suspends the laptop, then hibernates it after
# ML4W_SUSE_HIBERNATE_DELAY (or sooner if the battery runs low): the
# session is written to disk and the laptop draws almost no power, so
# an empty battery no longer loses the open windows.
#
#  - swap at least as large as the RAM: if it is too small, a swapfile
#    is created (after confirmation) in a dedicated Btrfs subvolume @/swap,
#    outside of snapper snapshots;
#  - the initrd gets dracut's "resume" module; the location of the image
#    is found by systemd through the HibernateLocation EFI variable, so
#    no resume= or resume_offset= is needed on the kernel command line;
#  - logind: lid closed -> suspend-then-hibernate;
#  - nothing is done when the kernel refuses hibernation (Secure Boot
#    lockdown) or when the machine has no battery (ML4W_SUSE_HIBERNATE=auto).
#
# Idempotent: runs on every install and update, changes only what is missing.
# ------------------------------------------------------------------

_hib_mode=${ML4W_SUSE_HIBERNATE:-auto}
_hib_delay=${ML4W_SUSE_HIBERNATE_DELAY:-30min}
_hib_hmode=${ML4W_SUSE_HIBERNATE_MODE-shutdown}

_hib_main() {
    case "$_hib_mode" in
        0) return 0 ;;
        auto) compgen -G "/sys/class/power_supply/BAT*" > /dev/null || return 0 ;;
    esac

    # --- Can this kernel hibernate? -----------------------------------
    if ! grep -qE 'platform|shutdown' /sys/power/disk 2> /dev/null; then
        warn "Hibernation: not supported by this kernel (/sys/power/disk), skipped"
        return 0
    fi
    if grep -qE '\[(integrity|confidentiality)\]' /sys/kernel/security/lockdown 2> /dev/null; then
        warn "Hibernation: refused by the kernel lockdown (Secure Boot is enabled), skipped."
        warn "  Disable Secure Boot in the firmware to use it, then run the update again."
        return 0
    fi

    # --- Swap at least as large as the RAM ----------------------------
    local ram_kib swap_kib size_g
    ram_kib=$(sed -n 's/^MemTotal:[[:space:]]*\([0-9]*\).*/\1/p' /proc/meminfo)
    # Largest active swap (systemd hibernates into a single swap device)
    swap_kib=$(sed '1d' /proc/swaps | tr -s ' \t' ' ' | cut -d' ' -f3 | sort -n | tail -n 1)
    swap_kib=${swap_kib:-0}
    if [ "$swap_kib" -lt "$ram_kib" ] && [ ! -e /swap/swapfile ]; then
        size_g=$(((ram_kib + 1048575) / 1048576))
        _hib_swapfile "$size_g" || return 0
    fi

    if [ -e /swap/swapfile ]; then _hib_selinux_label; fi

    # --- initrd: resume module ----------------------------------------
    local dracut_conf=/etc/dracut.conf.d/50-ml4w-resume.conf
    if [ ! -f "$dracut_conf" ]; then
        info "Hibernation: adding the resume module to the initrd"
        echo 'add_dracutmodules+=" resume "' | sudo tee "$dracut_conf" > /dev/null
        if command -v sdbootutil > /dev/null && sudo bootctl is-installed --quiet 2> /dev/null; then
            sudo sdbootutil mkinitrd
        else
            sudo dracut --force --regenerate-all
        fi
    fi

    # --- logind and systemd-sleep -------------------------------------
    sudo mkdir -p /etc/systemd/logind.conf.d /etc/systemd/sleep.conf.d
    local logind_conf=/etc/systemd/logind.conf.d/50-ml4w-hibernate.conf
    local sleep_conf=/etc/systemd/sleep.conf.d/50-ml4w-hibernate.conf
    local logind_new sleep_new
    logind_new=$(printf '%s\n' "# ml4w-opensuse (setup/_hibernate.sh): lid closed -> suspend, then hibernate" \
        "[Login]" \
        "HandleLidSwitch=suspend-then-hibernate" \
        "HandleLidSwitchExternalPower=suspend-then-hibernate")
    sleep_new=$(printf '%s\n' "# ml4w-opensuse (setup/_hibernate.sh): ML4W_SUSE_HIBERNATE_DELAY/_MODE in options.sh" \
        "[Sleep]" \
        "HibernateDelaySec=$_hib_delay")
    # shutdown: power off like a normal shutdown once the image is written.
    # The default (platform, ACPI S4) can hang there on some firmware (seen
    # on an HP EliteBook 840 G10): the frozen laptop then drains its battery.
    if [ -n "$_hib_hmode" ]; then
        sleep_new+=$'\n'"HibernateMode=$_hib_hmode"
    fi
    if [ "$(cat "$sleep_conf" 2> /dev/null)" != "$sleep_new" ]; then
        echo "$sleep_new" | sudo tee "$sleep_conf" > /dev/null
    fi
    if [ "$(cat "$logind_conf" 2> /dev/null)" != "$logind_new" ]; then
        echo "$logind_new" | sudo tee "$logind_conf" > /dev/null
        # HUP reloads the configuration without closing the session
        sudo systemctl kill --signal=HUP systemd-logind
        info "Hibernation: lid closed -> suspend, then hibernate after $_hib_delay"
    fi
}

# Swapfile in a Btrfs subvolume @/swap (next to @/var, @/home...), so that
# snapper snapshots of / neither contain it nor fail because of it.
_hib_swapfile() {
    local size_g=$1 dev uuid top avail_kib
    if [ "$(findmnt -n -o FSTYPE /)" != btrfs ]; then
        warn "Hibernation: swap smaller than the RAM and / is not Btrfs; add ${size_g} GiB of swap by hand"
        return 1
    fi
    avail_kib=$(df --output=avail -k / | sed '1d' | tr -d ' ')
    if [ "$avail_kib" -lt $(((size_g + 10) * 1048576)) ]; then
        warn "Hibernation: not enough free space for a ${size_g} GiB swapfile, skipped"
        return 1
    fi
    info "Hibernation needs a swap at least as large as the RAM (${size_g} GiB)."
    if ! gum confirm "Create a ${size_g} GiB swapfile in a new Btrfs subvolume @/swap?"; then
        warn "Hibernation: skipped (set ML4W_SUSE_HIBERNATE=0 in options.sh to stop asking)"
        return 1
    fi

    dev=$(findmnt -n -v -o SOURCE /)
    uuid=$(findmnt -n -o UUID /)
    top=$(mktemp -d)
    sudo mount -o subvol=@ "$dev" "$top" || { rmdir "$top"; return 1; }
    [ -d "$top/swap" ] || sudo btrfs subvolume create "$top/swap"
    sudo umount "$top"
    rmdir "$top"

    sudo mkdir -p /swap
    if ! grep -qE '^[^#]*[[:space:]]/swap[[:space:]]' /etc/fstab; then
        echo "UUID=$uuid /swap btrfs subvol=/@/swap,nofail 0 0" | sudo tee -a /etc/fstab > /dev/null
    fi
    sudo systemctl daemon-reload
    mountpoint -q /swap || sudo mount /swap

    # mkswapfile creates a NOCOW file, allocated contiguously, as swap requires
    sudo btrfs filesystem mkswapfile --size "${size_g}g" /swap/swapfile
    _hib_selinux_label
    # Higher priority than the swap partition: systemd hibernates into it
    if ! grep -qE '^[^#]*/swap/swapfile[[:space:]]' /etc/fstab; then
        echo "/swap/swapfile none swap defaults,pri=100,nofail 0 0" | sudo tee -a /etc/fstab > /dev/null
    fi
    sudo systemctl daemon-reload
    sudo swapon --priority 100 /swap/swapfile
    info "Hibernation: ${size_g} GiB swapfile created (/swap/swapfile)"
}

# SELinux: /swap (the subvolume root) and the swapfile must be swapfile_t,
# otherwise logind cannot search /swap and refuses to hibernate
# ("Access denied"). The rule is stored with semanage, so that a relabel
# of the filesystem keeps it.
_hib_selinux_label() {
    command -v selinuxenabled > /dev/null && selinuxenabled || return 0
    [[ "$(stat -c %C /swap 2> /dev/null)" == *:swapfile_t:* ]] &&
        [[ "$(stat -c %C /swap/swapfile 2> /dev/null)" == *:swapfile_t:* ]] && return 0
    if ! command -v semanage > /dev/null; then
        sudo zypper --non-interactive install --no-recommends policycoreutils-python-utils
    fi
    sudo semanage fcontext -a -t swapfile_t '/swap(/.*)?' 2> /dev/null ||
        sudo semanage fcontext -m -t swapfile_t '/swap(/.*)?'
    sudo restorecon -RF /swap
    info "Hibernation: SELinux label swapfile_t set on /swap"
}

_hib_main
unset -f _hib_main _hib_swapfile _hib_selinux_label
unset _hib_mode _hib_delay _hib_hmode
