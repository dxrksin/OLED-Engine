<p align="center">
  <img src="assets/gifs/github_cover.gif" alt="OLED Engine — OLED care for Windows" width="100%">
</p>

<h1 align="center">OLED Engine</h1>

<p align="center">
  Multi-monitor OLED burn-in protection for Windows — per-category idle dimming and <code>#000000</code> blackout, custom dimming zones, taskbar/browser dimming, HDR/SDR profile switching, pixel refresh tracking, and game automation.
</p>

<p align="center">
  <a href="../../releases/latest"><strong>Download Latest Release</strong></a> ·
  <a href="#features">Features</a> ·
  <a href="#download--install">Install</a> ·
  <a href="../../issues">Report a Bug</a> ·
  <a href="https://ko-fi.com/dxrksin">Support on Ko-fi</a>
</p>

---

## Features

<p align="center">
  <img src="assets/gifs/idle_dimming.gif" alt="Idle dimming — each monitor on its own timer" width="100%">
</p>

<p align="center">
  <img src="assets/gifs/taskbar_dimming.gif" alt="Taskbar dimming — dim the part that never moves" width="100%">
</p>

<p align="center">
  <img src="assets/gifs/dim_zones.gif" alt="Dim zones — dim only what stays still" width="100%">
</p>

<p align="center">
  <img src="assets/gifs/pixel_refresh.gif" alt="Pixel refresh — a reminder based on real screen time" width="100%">
</p>

---

## Download & Install

1. Get `OLED-Engine.exe` from the **[Releases page](../../releases/latest)**.
2. Put it in a folder you own, such as `Documents\OLED-Engine` or `C:\Tools\OLED-Engine` (avoid `C:\Program Files`).
3. Run `OLED-Engine.exe`.

> **Portable by default:** On first run, OLED Engine creates `config`, `logs`, and `backups` folders next to the `.exe`. Your settings live in `config` , to move the app, just move the whole folder.

## Updating

Open **Settings > Help / About** and click **Check for Updates**. Your settings are kept. You can also tick **Check at startup** there.

## Game Automation (optional)

Automatic G-Sync switching requires:
- [NVIDIA Profile Inspector](https://github.com/Orbmu2k/nvidiaProfileInspector) (separate download)
- Your own G-Sync ON and OFF `.nip` profiles
- OLED Engine running as administrator

Set the paths on the **Automation** tab.

## Notes

- Windows may show a SmartScreen or antivirus warning for new or unsigned builds. Each release lists a SHA256 hash you can verify in PowerShell:
  ```powershell
  Get-FileHash .\OLED-Engine.exe
  
 ## Code signing policy

Free code signing provided by [SignPath.io](https://about.signpath.io/), certificate by [SignPath Foundation](https://signpath.org/).

### Team roles

* **Committers and reviewers:** [@dxrksin](https://github.com/dxrksin)
* **Approvers:** [@dxrksin](https://github.com/dxrksin)
