#!/bin/sh
set -eu

version=10.6p2
sha256=9ae44872090cf2f06b3cf9ff147e7f16f309671340763ed2f99248398ae29d5b
signer=7168B983815A5EEF59A4ADFD2A3F414E736060BA
zlib_version=1.4
zlib_sha256=02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584

kind=${1:?usage: sh build.sh client|server OUTPUT_DIRECTORY}
mkdir -p "${2:?usage: sh build.sh client|server OUTPUT_DIRECTORY}"
out=$(CDPATH= cd -- "$2" && pwd)
case $(uname -s) in
  Darwin) platform=darwin; export MACOSX_DEPLOYMENT_TARGET=13.0 ;;
  Linux) platform=linux ;;
  *) echo 'openssh builds on macOS or Linux' >&2; exit 1 ;;
esac
case $(uname -m) in
  x86_64) arch=x64 ;;
  arm64|aarch64) arch=arm64 ;;
  *) echo 'unsupported architecture' >&2; exit 1 ;;
esac
target=$platform-$arch
[ "$kind" = client ] || [ "$kind" = server ] || { echo "unknown build $kind" >&2; exit 1; }
[ "$kind" = client ] || [ "$platform" = linux ] || { echo 'the server build is linux only' >&2; exit 1; }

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
  ./configure --without-openssl --disable-security-key --with-zlib="$work/zlib" --sysconfdir=/etc/ssh
  make -j4 ssh ssh-keygen
  bins="ssh ssh-keygen"
  for b in $bins; do
    strip "$b"
    if [ "$platform" = darwin ]; then
      otool -L "$b" | awk 'NR > 1 {print $1}' | while read -r lib; do
        case "$lib" in /usr/lib/*|/System/Library/*) ;; *) echo "unexpected dependency: $lib" >&2; exit 1 ;; esac
      done
      codesign --force --sign - "$b"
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
  "$bundle/ssh" -V 2>&1 | grep -q "^OpenSSH_$version" || { echo "ssh does not say OpenSSH_$version" >&2; exit 1; }
  COPYFILE_DISABLE=1 tar -czf "$out/ssh-$target.tar.gz" -C "$bundle" LICENCE $bins
  cp "$bundle/ssh" "$out/ssh-$target"
else
  "$bundle/sbin/sshd" -V 2>&1 | grep -q "^OpenSSH_$version" || { echo "sshd does not say OpenSSH_$version" >&2; exit 1; }
  COPYFILE_DISABLE=1 tar -czf "$out/sshd-$target.tar.gz" -C "$bundle" LICENCE $bins
fi
