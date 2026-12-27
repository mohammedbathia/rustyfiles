# RustyFiles MB

**An independent Windows remake of [rustyfiles](https://github.com/gelenmedya/rustyfiles), built from source without the original installer.**

**[Download the Windows x64 installer](https://github.com/mohammedbathia/rustyfiles/releases/latest/download/RustyFiles.MB-win-Setup.exe)** · [Releases and SHA-256 checksums](https://github.com/mohammedbathia/rustyfiles/releases/latest) · [Report an issue](https://github.com/mohammedbathia/rustyfiles/issues)

RustyFiles MB is a tabbed file manager with quick previews, a dock and optional Windows folder and file dialog integration. This fork starts from [the original 1.3.4 source](https://github.com/gelenmedya/rustyfiles/tree/2b7940947639e814be8354182bf47145d4df56d2) by Özer Güzel. It has its own Windows package ID, installer and update channel.

## Why rebuild it?

Microsoft Defender quarantined a downloaded upstream installer on one PC. That alert prompted a fresh build of the application and its installer. No part of that downloaded installer is distributed here. The alert alone cannot establish whether the original file contained malware.

The release process scans the staged app, the installer and the update files with Microsoft Defender, then checks the public downloads against the local SHA-256 values. Each release records the scan result and signature version. A clean scan cannot guarantee that software is free of malware. The installer is unsigned and Windows may show an unknown publisher warning. Keep your security software enabled.

## Installation and updates

1. Finish any file operations and quit other RustyFiles versions, including background processes. The builds share settings and Windows integration. Use one at a time.
2. Run **RustyFiles.MB-win-Setup.exe**. It installs for your Windows user and adds a Start menu shortcut. Existing folder, startup and dialog integrations can follow this installation. Review your choices in Settings.
3. Open **Settings → About** for the version and update controls. With automatic updates enabled, the app checks this repository shortly after opening and then every two hours. A verified update can be applied with the restart control or on a later normal launch. An update you postpone may wait for your explicit restart.

No GitHub account is needed to download updates. Only packages named **RustyFiles.MB** from this repository's Windows feed are eligible. A standalone build or an installation of the original app does not automatically join this channel. The upstream project is independent of this release.

## Maintainer guide

Use an x64 Windows build machine with PowerShell 7.2+, the Rust MSVC toolchain and Windows build tools, a .NET SDK, Git, GitHub CLI and active Microsoft Defender. See the [original build guide](UPSTREAM.md) for project prerequisites. This branch uses its own release commands.

For a new release, increment the workspace version in **Cargo.toml**, refresh the affected local crate versions in **Cargo.lock** and review the lockfile diff. Update [RELEASE.md](RELEASE.md). Commit those changes to **mb-stable** before running these commands from the repository root.

```powershell
pwsh -File .\Release.ps1 -Mode Build
pwsh -File .\Release.ps1 -Mode Publish
```

Build runs installer tests, compiles the locked source, packages the x64 app and scans the output. Inspect the build before publishing. Publish verifies the commit, pushes the branch and **mb-vX.Y.Z** tag together and checks every asset on a draft release. After publishing, it downloads the anonymous public files, verifies the hashes and scans them again. Use `-Mode Verify` to repeat the public checks. A source push by itself never ships a desktop update.

## Credits and scope

This Windows fork retains the original [MIT license](LICENSE), [third-party notices](THIRD-PARTY-NOTICES.md) and [Velopack license](packaging/mb/Velopack-LICENSE.txt). [Upstream documentation](UPSTREAM.md) describes the original project and its own downloads. Use the MB installer link above to stay on this update channel.
