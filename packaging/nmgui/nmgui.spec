#
# spec file for package nmgui
#
# Packaged for home:Ludoclt (OBS), used by ml4w-opensuse.
# Source of truth: github.com/Ludoclt/ml4w-opensuse, packaging/nmgui/
#
# License of this spec file: GPL-3.0-or-later, like the packaged program.
#

# Upstream snapshot: v1.0.0 plus 10 commits (localization and connection fixes)
%global commit 8bf7a76629317151b8027eaec82de66dd5cf700a

Name:           nmgui
Version:        1.0.0+git20251030.8bf7a76
Release:        0
Summary:        Simple GTK4 Wi-Fi manager for NetworkManager
License:        GPL-3.0-or-later
URL:            https://github.com/s-adi-dev/nmgui
Source0:        https://github.com/s-adi-dev/nmgui/archive/8bf7a76629317151b8027eaec82de66dd5cf700a.tar.gz#/nmgui-8bf7a76629317151b8027eaec82de66dd5cf700a.tar.gz
BuildArch:      noarch
Requires:       NetworkManager
Requires:       python3-gobject
Requires:       python3-gobject-Gdk
Requires:       python3-nmcli
Requires:       typelib-1_0-Gtk-4_0

%description
NM GUI is a small GTK4 application to manage Wi-Fi connections through
NetworkManager (nmcli): list and scan networks, connect with a password,
disconnect, forget a network, show connection details and turn Wi-Fi
on or off.

%prep
%autosetup -n nmgui-%{commit}
# openSUSE's python-nmcli (1.8) names this exception ConnectionDeleteFailedException;
# upstream's name does not exist and breaks "Forget network" on errors
sed -i 's/ConnectionDeleteException/ConnectionDeleteFailedException/' app/network_service.py
# main.py is started by the launcher below, not executed directly
sed -i '1{/^#!/d}' app/main.py

%build
# Pure Python, nothing to build

%install
install -d %{buildroot}%{_datadir}/%{name}/ui
install -m 0644 app/*.py %{buildroot}%{_datadir}/%{name}/
install -m 0644 app/ui/*.py %{buildroot}%{_datadir}/%{name}/ui/
install -d %{buildroot}%{_bindir}
cat > %{buildroot}%{_bindir}/%{name} << 'LAUNCHER'
#!/bin/sh
exec /usr/bin/python3 %{_datadir}/%{name}/main.py "$@"
LAUNCHER
chmod 0755 %{buildroot}%{_bindir}/%{name}
install -Dm 0644 nmgui.desktop %{buildroot}%{_datadir}/applications/%{name}.desktop

%files
%license LICENSE
%doc README.md
%{_bindir}/%{name}
%{_datadir}/%{name}/
%{_datadir}/applications/%{name}.desktop

%changelog
