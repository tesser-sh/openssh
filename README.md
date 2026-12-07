# tesser OpenSSH

The OpenSSH that tesser ships: the `ssh` and `ssh-keygen` in the `tesser` CLI, and the `sshd` tesser boxes run. OpenSSH publishes source only, so this repository builds upstream's release unmodified and publishes the binaries with build provenance.

`build.sh` downloads OpenSSH portable from `cdn.openbsd.org`, checks its sha256 and its signature by the OpenSSH release key (`openssh-release-key.asc`, fingerprint `7168B983815A5EEF59A4ADFD2A3F414E736060BA`), and builds:

| Asset | What |
| --- | --- |
| `ssh-<target>.tar.gz` | static `ssh` and `ssh-keygen` (no OpenSSL), for `linux-x64`, `linux-arm64`, `darwin-arm64` |
| `ssh-<target>` | the `ssh` binary alone |
| `ssh-windows-x64.tar.gz` | `ssh.exe` and `ssh-keygen.exe` (no OpenSSL) built in Cygwin, the `cygwin1.dll` they need next to them, and its licence under `cygwin/` |
| `ssh-windows-x64.exe` | `ssh.exe` alone |
| `cygwin-<version>-src.tar.xz` | Cygwin's source for that `cygwin1.dll`, as Cygwin publishes it |
| `sshd-<target>.tar.gz` | `sshd` and its helpers for `/opt/openssh`, glibc with PAM, for `linux-x64`, `linux-arm64` |

## Windows

Microsoft's OpenSSH for Windows is a fork without the post-quantum key types tesser uses, so the Windows build is upstream's portable release compiled in [Cygwin](https://cygwin.com). The binaries depend on nothing but `cygwin1.dll`, which ships unmodified beside them under the LGPL (`cygwin/NOTICE` in the archive names its version and source). A program linked against one `cygwin1.dll` cannot be started by a program using another copy, so the archive is for Windows programs to run, not for use inside a Cygwin installation.

## Releases

A tag `<openssh version>-<n>` (for example `10.6p2-1`) runs `.github/workflows/release.yml` on GitHub-hosted runners: it builds every target, attests each file's provenance, and publishes them with `SHA256SUMS` as that tag's release. tesser pins a tag and its sha256s.

## Verify a file

```sh
gh attestation verify ssh-linux-x64.tar.gz --repo tesser-sh/openssh
```

The attestation says which workflow run, commit and tag built the file. Its log entry is public in Sigstore's transparency log.
