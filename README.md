# TeamViewer Host installer

This guide documents `Deploy-TeamViewer.ps1`, a simple silent installer for TeamViewer Host.

## Files and prerequisites

- Script: `Deploy-TeamViewer.ps1`
- MSI: `C:\Windows\Temp\TeamViewer_Host.msi`

The MSI must be staged at that exact path before the script runs. Run the script with an account that can install software and write to `C:\Windows\Temp` (typically the OCS agent service account).

## Run from OCS Inventory Rework Deploy

Use this command in the deployment configuration that launches the PowerShell script:

```text
powershell.exe -ExecutionPolicy Bypass -NoProfile -WindowStyle Hidden -File c:\Windows\Temp\Deploy-TeamViewer.ps1
```

The command assumes the deployed script is named `Deploy-TeamViewer.ps1`. Configure the deployment package using the options available in your OCS Rework console; this guide does not assume the legacy OCS 2.x menu workflow.

## What the script does

1. Creates `C:\Windows\Temp\TeamViewerInstallLogs` if needed.
2. Checks 64-bit and 32-bit uninstall registry locations for the full TeamViewer client. If found, it logs the detection and skips installation.
3. If the full client is not found, installs the Host silently with `REMOVE=f.DesktopShortcut`, custom configuration ID `65ywppg`, and the configured assignment ID.
4. Logs the result and treats MSI exit code `3010` as success with a restart required.

## Logs

- `C:\Windows\Temp\TeamViewerInstallLogs\TeamViewerHost-install.log` — script activity and errors.
- `C:\Windows\Temp\TeamViewerInstallLogs\TeamViewerHost-msi.log` — verbose Windows Installer log.

## Exit codes

- `0` — installation succeeded, or was skipped because the full TeamViewer client is installed.
- `1` — failure. Check the logs for details.
