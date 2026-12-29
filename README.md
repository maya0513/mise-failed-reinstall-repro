# mise-failed-reinstall-repro

Reinstalling in mise differs by where the tool is installed. For [system installs](https://mise.en.dev/dev-tools/system-installs.html), mise prepares the replacement before it changes the existing installation. For ordinary installs, mise [removes the existing installation before fetching the new one](https://mise.en.dev/dev-tools/verify-tools.html).

So for ordinary installs, a failed reinstall removes the version that was working. If the artifact served for the version no longer matches the recorded checksum, `mise install --force` fails with a checksum mismatch, and afterwards no install of that version remains: a tool that ran before the reinstall no longer runs.

Is this difference intended? As with system installs, it seems natural for a failed reinstall to leave the working version in place for ordinary installs as well.

![An ordinary install removes first and then fails, leaving nothing, while a system install prepares the replacement first and fails, leaving asset 1 running](diagram.svg)

This repository reproduces a failed reinstall for an ordinary install. I noticed the difference while working on a separate bug report, [mise-rolling-lockfile-repro](https://github.com/maya0513/mise-rolling-lockfile-repro). It uses a small stand-in plugin with one version, `1.0.0`, and two tiny local archives, asset 1 and asset 2, so that the served artifact and the recorded checksum can be switched locally. No rolling version and no lockfile are involved.

## Reproduction

### Setup

The plugin declares one version, `1.0.0`, with asset 1's checksum recorded for it. The project configuration is:

```toml
# mise.toml
[plugins]
repro-tool = "./plugin"

[tools]
repro-tool = "1.0.0"
```

The artifact served for version `1.0.0` is asset 1. `mise install` installs it, and the installed tool runs.

Then suppose the artifact served for version `1.0.0` is replaced with asset 2, while the recorded checksum stays asset 1's. The version name and the recorded checksum are unchanged; the downloaded file is different.

### Steps

Requires `mise`, `bash`, and `python3`.

```sh
./repro.sh
```

The script runs a sequence of checks in a temporary directory with isolated mise state: installing version `1.0.0`, replacing the artifact it serves, reinstalling with `--force`, and checking what remains installed. It prints a pass/fail line for each check. Verified with mise 2026.12.20 linux-x64 (2026-12-27).

### Expected

The expected result is that `mise install --force repro-tool@1.0.0` fails with a checksum mismatch, and the previously installed asset 1 remains in place and keeps running. The failed reinstall changes nothing that was already installed.

### Actual

Despite version `1.0.0` already being installed and running, `mise install --force repro-tool@1.0.0` downloads asset 2, fails with a checksum mismatch against the recorded asset 1 checksum, and removes the previous install, so afterwards the tool no longer runs and no install of `1.0.0` remains.

```text
Checksum mismatch for file .../repro-tool-2.tar.gz:
Expected: d5bb0d01d6a13337c38fe83cee55797c5a95d38ea29fbde87a8dfa55fe159bae
Actual:   15bc8498d23f22e6025b6ec31200cb88ffd2317380bb0b92295a188fddc23ade
```

Serving asset 1 again and running `mise install` recovers: version `1.0.0` installs and the tool runs. Until then, the version that worked before the reinstall is gone.

That an ordinary reinstall removes the old install before fetching the new one is [documented](https://mise.en.dev/dev-tools/verify-tools.html).

### How the reproduction works

- `plugin/` is a minimal vfox plugin with one version, `1.0.0`, returned from `Available`, with the artifact URL and the recorded asset 1 `sha256` from `PreInstall`.
- `plugin/artifact.txt` contains `1` or `2` and selects which asset version `1.0.0` currently serves. The script flips it to simulate the publisher replacing the artifact under the same version, then clears the mise cache, standing in for the cache expiring after an upstream artifact changes.
- `assets/` holds the two tiny tarballs. Each contains a `repro-tool` script that prints its number. `repro.sh` serves them over localhost HTTP, standing in for the publisher's download server.
