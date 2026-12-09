# TeamViewer Host OCS Deployment

`Deploy-TeamViewer.ps1` installs or upgrades TeamViewer Host from the MSI packaged beside the script. It is intended to run as an OCS Inventory package script in an elevated or SYSTEM context.

## Package contents

Keep these files together in the OCS package:

- `Deploy-TeamViewer.ps1`
- `TeamViewer_Host.msi`

The script reads the MSI from its own directory. The custom configuration ID and assignment ID are configured near the top of the PowerShell file.

## Running

Default install or upgrade:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Deploy-TeamViewer.ps1
```

Detect installations and service state without changing the device:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Deploy-TeamViewer.ps1 -DetectOnly
```

Force removal and reinstall, even if the same or a newer version is installed:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Deploy-TeamViewer.ps1 -ForceReinstall
```

Run with an account that can install software, stop services, and write under `%SystemRoot%\Temp`. OCS should use the script's process exit code to determine package success.

## Upgrade and installation behavior

- A registered MSI TeamViewer Host at the same or newer version is left in place; the script exits successfully without reinstalling.
- An older registered MSI Host is upgraded by running the packaged MSI over it. This is the default upgrade path and is intended to preserve the existing TeamViewer ID and device records.
- `uninstall.exe` is treated as a legacy EXE-install fallback when no MSI Host registration is detected. Legacy EXE installs and detected Full Client installs are removed before the Host MSI is installed.
- `-ForceReinstall` removes detected installations before reinstalling.
- After installation, the script waits for the TeamViewer service, then assigns the device alias to the computer name. It adds `--reassign` after an in-place MSI Host upgrade.
- `-DetectOnly` logs detected installations and service state, then exits without installing or assigning.

## Exit codes

| Code | Meaning |
| --- | --- |
| `0` | Success, or no action required because an equal or newer MSI Host is installed. |
| `1` | Failure. See the deployment log for details. |

MSI installer codes `3010` and `1641` are treated as successful installation with a restart pending. The script itself still returns `0` if subsequent service startup and assignment succeed.

## Logs

Logs are written to:

- `%SystemRoot%\Temp\TeamViewer_Deploy.log` — detection, deployment steps, and errors. Rotated to `.old` when larger than 1 MB.
- `%SystemRoot%\Temp\TeamViewer_MSI.log` — verbose Windows Installer log for the Host MSI operation.

## Operational notes

- Validate the MSI, custom configuration ID, and assignment ID for your TeamViewer tenant before deploying broadly.
- The script relies on TeamViewer's uninstall registry entries and the standard `TeamViewer` install directory under Program Files. Test detection on representative 32-bit and 64-bit endpoints, especially devices with multiple TeamViewer installations.
- `-ForceReinstall` is destructive to the detected installation before reinstall begins. Use it only when a reinstall is intended.
