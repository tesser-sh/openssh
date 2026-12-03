# tesser OpenSSH

The OpenSSH that tesser ships: the `ssh` and `ssh-keygen` in the `tesser` CLI, and the `sshd` tesser boxes run. OpenSSH publishes source only, so this repository builds upstream's release unmodified and publishes the binaries with build provenance.

`build.sh` downloads OpenSSH portable from `cdn.openbsd.org`, checks its sha256 and its signature by the OpenSSH release key (`openssh-release-key.asc`, fingerprint `7168B983815A5EEF59A4ADFD2A3F414E736060BA`), and builds:

| Asset | What |
| --- | --- |
| `ssh-<target>.tar.gz` | static `ssh` and `ssh-keygen` (no OpenSSL), for `linux-x64`, `linux-arm64`, `darwin-arm64` |
| `ssh-<target>` | the `ssh` binary alone |
| `sshd-<target>.tar.gz` | `sshd` and its helpers for `/opt/openssh`, glibc with PAM, for `linux-x64`, `linux-arm64` |

## Releases

A tag `<openssh version>-<n>` (for example `10.6p2-1`) runs `.github/workflows/release.yml` on GitHub-hosted runners: it builds every target, attests each file's provenance, and publishes them with `SHA256SUMS` as that tag's release. tesser pins a tag and its sha256s.

## Verify a file

```sh
gh attestation verify ssh-linux-x64.tar.gz --repo tesser-sh/openssh
```

The attestation says which workflow run, commit and tag built the file. Its log entry is public in Sigstore's transparency log.
