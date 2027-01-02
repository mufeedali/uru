Name:           steam-notif-daemon
Version:        %{pkg_version}
Release:        1%{?dist}
Summary:        Steam notification daemon
License:        MIT
URL:            https://github.com/Jovian-Experiments/steam_notif_daemon
Source0:        steam_notif_daemon-%{version}.tar.gz

BuildRequires:  gcc
BuildRequires:  meson
BuildRequires:  pkgconfig(libcurl)
BuildRequires:  pkgconfig(libsystemd)
Provides:       steam_notif_daemon = %{version}-%{release}

%description
Steam notification daemon.

%prep
%autosetup -n steam_notif_daemon-%{version}

%build
%meson -Dsd-bus-provider=libsystemd
%meson_build

%install
%meson_install

%files
%doc README.md
%license LICENSE
%{_bindir}/steam_notif_daemon
