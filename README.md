# Legion Go Driver Manager

Install an AMD graphics driver from the ASUS ROG Ally (2023, RC71L) package on the original Lenovo Legion Go Z1 Extreme. This community project uses Windows PowerShell, WPF and native Windows driver APIs.

> [!WARNING]
> **V13 is an untested development build.** It changes display drivers and machine-wide driver update settings with administrator rights. You could lose display output or need Windows recovery. Lenovo, ASUS, AMD and Microsoft do not endorse this project. For a supported configuration use [Lenovo Support](https://support.lenovo.com/).

Looking for the previous build? See the [V12 pre-release](https://github.com/brettbothait-commits/Lenovo-Driver-Tool/releases/tag/V12) and [V12 instructions and limitations](docs/V12.md). Finish any V12 recovery with V12 before switching. V13 keeps separate backups and policy records.

![Earlier V12 interface](https://github.com/user-attachments/assets/579edabf-3be6-4c7b-986a-7e2e4e4455fe)

## Compatibility

| Configuration | V13 status |
|---|---|
| Original Legion Go 8APU1, Ryzen Z1 Extreme, Radeon 780M, Windows 11 x64 | Intended target. Hardware verification pending |
| Standard Z1, Go S, Go 2 or other PCs | Unsupported |
| Linux or SteamOS | Unsupported |

A trusted signature and matching GPU device ID cannot establish Lenovo compatibility. The SetupAPI fallback can select a model with a different subsystem ID. No driver version, frame rate, display mode or successful recovery is guaranteed.

## What V13 changes

- Checks the selected ASUS executable and its display INF and catalog before cleanup. Records the installer SHA-256 for the next session.
- Exports the active display package, attempts a restore point and checks the exported INF against its catalog. Cleanup targets the active OEM package and refuses a detected shared display driver.
- Skips monitor INFs and screens for selected EDID overrides. Compares reported primary display modes and refresh rates after installation.
- Uses a manual relaunch after cleanup. Radeon Software setup opens Microsoft Store for user confirmation. No silent 7-Zip install.
- Includes a console fallback, session logs and separate controls for restoring driver-update settings.

## Installation for testers

1. Save your work, connect power, disconnect docks and external GPUs, and back up your files. Keep the official Lenovo driver offline and your BitLocker recovery key accessible. Verify a separate recovery path before proceeding.
2. Extract this branch into a dedicated local folder. Review both PowerShell scripts and launchers. Use 64-bit Windows PowerShell 5.1. If Windows policy blocks the scripts, stop and review the policy. Do not disable security controls.
3. Download the AMD graphics EXE from [ASUS RC71L support](https://rog.asus.com/fi/gaming-handhelds/rog-ally/rog-ally-2023/helpdesk_download/). Keep the original file. Some packages require separately installed 7-Zip.
4. Start RUN_LEGION_GO_DRIVER_MANAGER.bat. Confirm the detected hardware. Choose **Clean & Reboot**, select the EXE and read the prompt. After checks and backup, cleanup changes driver settings for **all devices**, removes the active graphics package and schedules a restart in 15 seconds.
5. Sign in, reopen the launcher manually and select the same EXE. Check the version and confirm installation. Finish any Radeon Software setup in Microsoft Store. Restart when required.
6. Reopen the tool and verify the active driver in Device Manager. Check native 2560×1600, refresh rates, brightness, sleep, rotation and Legion Space. See the [test plan](tests/README.md).

## Recovery

- Stop on any failed check. In **Advanced & Logs**, choose the matching backup and **Rollback Selected**. RUN_CONSOLE_FALLBACK.bat also offers rollback. Verify the active driver version after restart. [Windows driver ranking](https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/pnputil-command-syntax) may prevent an older package from taking over.
- If necessary use Device Manager’s **Roll Back Driver** when available or reinstall the official Lenovo package. For boot or display trouble use [Windows recovery](https://support.microsoft.com/en-us/windows/experience/backup-recovery/recovery-options-in-windows) and Safe Mode or System Restore. A restore point may be unavailable.
- Once recovered, exit post-clean mode if still active. Select **Restore Saved Driver-Update Settings** separately. Verify your original settings. The tool records the first V13 baseline for ExcludeWUDriversInQualityUpdate and SearchOrderConfig. They can affect unrelated drivers and cannot guarantee Windows will never replace the GPU driver.
- Keep the Logs, Backups and Staging folders under `%ProgramFiles%\LegionGoDriverManager-V13-Data` until recovery is verified. V12 keeps its separate files under `%ProgramData%\LegionGoDriverManager`.

[Report an issue](https://github.com/brettbothait-commits/Lenovo-Driver-Tool/issues) with your model, Windows build, driver versions, failed step and redacted log excerpts. Remove personal paths, device IDs and account names. Never post recovery keys.
