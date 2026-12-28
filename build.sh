#!/bin/sh
set -eu

version=10.7p1
sha256=16f91007ae0b9730bafaa2d5f2ecf085e03e815d2c4283c325b4bfbb20d12460
signer=7168B983815A5EEF59A4ADFD2A3F414E736060BA
zlib_version=1.4
zlib_sha256=02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584

kind=${1:?usage: sh build.sh client|server OUTPUT_DIRECTORY}
mkdir -p "${2:?usage: sh build.sh client|server OUTPUT_DIRECTORY}"
out=$(CDPATH= cd -- "$2" && pwd)
case $(uname -s) in
  Darwin) platform=darwin; export MACOSX_DEPLOYMENT_TARGET=13.0 ;;
  Linux) platform=linux ;;
  CYGWIN*) platform=windows ;;
  *) echo 'openssh builds on macOS, Linux or Cygwin' >&2; exit 1 ;;
esac
case $(uname -m) in
  x86_64) arch=x64 ;;
  arm64|aarch64) arch=arm64 ;;
  *) echo 'unsupported architecture' >&2; exit 1 ;;
esac
target=$platform-$arch
[ "$kind" = client ] || [ "$kind" = server ] || { echo "unknown build $kind" >&2; exit 1; }
[ "$kind" = client ] || [ "$platform" = linux ] || { echo 'the server build is linux only' >&2; exit 1; }
exe=
[ "$platform" != windows ] || exe=.exe

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM
fetch() {
  curl --fail --location --retry 3 -o "$work/$1" "$2"
  [ "$(shasum -a 256 "$work/$1" | awk '{print $1}')" = "$3" ] || { echo "$1 checksum mismatch" >&2; exit 1; }
  tar -xzf "$work/$1" -C "$work"
}
curl --fail --location --retry 3 -o "$work/openssh.tar.gz.asc" "https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/openssh-$version.tar.gz.asc"
fetch openssh.tar.gz "https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/openssh-$version.tar.gz" "$sha256"
mkdir -m 700 "$work/gnupg"
GNUPGHOME=$work/gnupg gpg --batch --quiet --import "$here/openssh-release-key.asc"
GNUPGHOME=$work/gnupg gpg --batch --status-fd 1 --verify "$work/openssh.tar.gz.asc" "$work/openssh.tar.gz" 2>/dev/null | grep -q "^\[GNUPG:\] VALIDSIG .* $signer\$" || { echo "openssh-$version is not signed by $signer" >&2; exit 1; }
src=$work/openssh-$version
bundle=$work/bundle
mkdir -p "$bundle"

if [ "$kind" = client ]; then
  fetch zlib.tar.gz "https://github.com/madler/zlib/releases/download/v$zlib_version/zlib-$zlib_version.tar.gz" "$zlib_sha256"
  if [ "$platform" = linux ]; then
    export CC=musl-gcc LDFLAGS=-static
  fi
  (cd "$work/zlib-$zlib_version" && ./configure --static --prefix="$work/zlib" >/dev/null && make -j4 install >/dev/null)
  cd "$src"
  if [ "$platform" = windows ]; then
    ./configure --without-openssl --disable-security-key --with-zlib="$work/zlib" --sysconfdir=/etc/ssh --with-ldflags=-static-libgcc
  else
    ./configure --without-openssl --disable-security-key --with-zlib="$work/zlib" --sysconfdir=/etc/ssh
  fi
  bins="ssh$exe ssh-keygen$exe"
  make -j4 $bins
  for b in $bins; do
    strip "$b"
    if [ "$platform" = darwin ]; then
      otool -L "$b" | awk 'NR > 1 {print $1}' | while read -r lib; do
        case "$lib" in /usr/lib/*|/System/Library/*) ;; *) echo "unexpected dependency: $lib" >&2; exit 1 ;; esac
      done
      codesign --force --sign - "$b"
    elif [ "$platform" = windows ]; then
      objdump -p "$b" | awk '/DLL Name:/ {print $3}' | while read -r lib; do
        case "$lib" in cygwin1.dll|KERNEL32.dll) ;; *) echo "unexpected dependency: $lib" >&2; exit 1 ;; esac
      done
    else
      file "$b" | grep -q 'statically linked' || { echo "$b is not static" >&2; exit 1; }
    fi
    cp "$b" "$bundle/"
  done
else
  cd "$src"
  ./configure --prefix=/opt/openssh --sysconfdir=/etc/ssh --with-privsep-path=/run/sshd --with-pid-dir=/run --with-pam \
    --with-default-path=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
  grep -q '^#define SYSTEMD_NOTIFY 1' config.h || { echo 'sshd lacks systemd notify, which ssh.service (Type=notify) needs' >&2; exit 1; }
  make -j4 ssh ssh-keygen sshd sshd-session sshd-auth sftp-server
  mkdir -p "$bundle/bin" "$bundle/sbin" "$bundle/libexec"
  for b in ssh ssh-keygen; do strip "$b" && cp "$b" "$bundle/bin/"; done
  strip sshd && cp sshd "$bundle/sbin/"
  for b in sshd-session sshd-auth sftp-server; do strip "$b" && cp "$b" "$bundle/libexec/"; done
  bins="bin/ssh bin/ssh-keygen sbin/sshd libexec/sshd-session libexec/sshd-auth libexec/sftp-server"
  for b in $bins; do
    ldd "$bundle/$b" | awk '/=>/ {print $1}' | while read -r lib; do
      case "${lib##*/}" in libc.so.*|libcrypt.so.*|libcrypto.so.3|libpam.so.*|libz.so.*|libaudit.so.*|libcap-ng.so.*) ;; *) echo "unexpected dependency: $lib" >&2; exit 1 ;; esac
    done
  done
fi

cp LICENCE "$bundle/"
if [ "$kind" = client ]; then
  "$bundle/ssh$exe" -V 2>&1 | grep -q "^OpenSSH_${version%p*}p" || { echo "ssh does not say OpenSSH_${version%p*}" >&2; exit 1; }
  if [ "$platform" = windows ]; then
    cygwin=$(cygcheck -c -d cygwin | awk '$1 == "cygwin" {print $2}')
    cygwin_src=cygwin-$cygwin-src.tar.xz
    mirror=https://mirrors.kernel.org/sourceware/cygwin/src/release/cygwin
    curl --fail --location --retry 3 -o "$work/$cygwin_src" "$mirror/$cygwin_src"
    cygwin_sha512=$(curl --fail --location --retry 3 "$mirror/sha512.sum" | awk -v f="$cygwin_src" '$2 == f {print $1}')
    [ -n "$cygwin_sha512" ] && [ "$(sha512sum "$work/$cygwin_src" | awk '{print $1}')" = "$cygwin_sha512" ] || { echo "$cygwin_src checksum mismatch" >&2; exit 1; }
    cp "$work/$cygwin_src" "$out/"
    cp /usr/bin/cygwin1.dll "$bundle/"
    mkdir "$bundle/cygwin"
    cp /usr/share/doc/Cygwin/CYGWIN_LICENSE /usr/share/doc/common-licenses/LGPL-3.0 /usr/share/doc/common-licenses/GPL-3.0 "$bundle/cygwin/"
    printf '%s\n' \
      "cygwin1.dll is the Cygwin DLL $cygwin, unmodified, as installed by Cygwin's setup on the day of this build." \
      "ssh.exe and ssh-keygen.exe are linked against it and need it next to them." \
      "Its licence is CYGWIN_LICENSE: the LGPL version 3 or later (LGPL-3.0, which adds to GPL-3.0) with a linking exception." \
      "Its source is $cygwin_src (sha512 $cygwin_sha512)," \
      "published with every release at https://github.com/tesser-sh/openssh/releases and by Cygwin at $mirror/" > "$bundle/cygwin/NOTICE"
    bins="$bins cygwin1.dll cygwin"
  fi
  COPYFILE_DISABLE=1 tar -czf "$out/ssh-$target.tar.gz" -C "$bundle" LICENCE $bins
  cp "$bundle/ssh$exe" "$out/ssh-$target$exe"
else
  "$bundle/sbin/sshd" -V 2>&1 | grep -q "^OpenSSH_${version%p*}p" || { echo "sshd does not say OpenSSH_${version%p*}" >&2; exit 1; }
  COPYFILE_DISABLE=1 tar -czf "$out/sshd-$target.tar.gz" -C "$bundle" LICENCE $bins
fi
