# Deploy-TeamViewer.ps1

PowerShell deployment script for TeamViewer Host, built to be packaged with the MSI and run by the OCS Inventory deployment framework.

## What it does

1. Looks for an existing install in both `Program Files` folders (64-bit and 32-bit), even if the script is launched from 32-bit PowerShell.
2. Logs the installed version, taken from `TeamViewer.exe`.
3. Logs whether the `TeamViewer` service is installed and its status.
4. Reads the version of the packaged MSI and compares it with the installed version.
5. If the installed version is older than the MSI (or `-ForceReinstall` is used), uninstalls it:
   - stops the service and any `TeamViewer*` processes
   - runs `uninstall.exe /S` from the TeamViewer folder if it exists
   - otherwise finds the product in the registry (`TeamViewer` or `TeamViewer Host`, MSI installs only) and runs `msiexec /x {product code} /qn /norestart`
   - waits up to 3 minutes for `TeamViewer.exe` to disappear
6. Installs the MSI silently with your `CUSTOMCONFIGID`.
7. Waits up to 2 minutes for the service to run, then 30 seconds more.
8. Assigns the device with `TeamViewer.exe assignment --id ... --device-alias=%COMPUTERNAME%`.

If the same or a newer version is already installed, the script does nothing, does **not** reassign the device, and returns 0.

## Package contents

Both files go at the root of the package, with no parent folder:

| File | Notes |
|---|---|
| `Deploy-TeamViewer.ps1` | This script |
| `TeamViewer_Host.msi` | Must keep this exact name |

## Command line

```
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File ".\Deploy-TeamViewer.ps1"
```

| Switch | Effect |
|---|---|
| `-DetectOnly` | Logs what is installed and changes nothing. Returns 0. |
| `-ForceReinstall` | Uninstalls and reinstalls even if the same or a newer version is present. Also reassigns the device. |

The script must run as SYSTEM or an administrator. The OCS agent runs as a service under SYSTEM by default.

## Exit codes returned to OCS

OCS reports a failure for any exit code other than 0, so the script returns only two values.

| Code | Meaning |
|---|---|
| `0` | Success, or nothing to do (same or newer version already installed, or `-DetectOnly`). Also returned when the MSI reports that a reboot is needed. |
| `1` | Failure. The reason is in the log. |

The script maps MSI results like this:

| MSI result | Script returns | Why |
|---|---|---|
| `0` | 0 | Installed |
| `3010` | 0 | Installed, restart required. Logged as "reboot pending". |
| `1641` | 0 | Installed, restart already started by the installer |
| `1618` | Retried | Another install is running. The script waits 60 seconds and retries, up to 5 attempts, then returns 1. |
| Anything else | 1 | Failure. The real code and its description are in the log. |

A non-zero assignment exit code, a service that doesn't start, a missing MSI and any timeout also return 1.

## Logs

| File | Content |
|---|---|
| `C:\Windows\Temp\TeamViewer_Deploy.log` | Script log: detection, versions, each step, MSI and assignment exit codes, errors |
| `C:\Windows\Temp\TeamViewer_MSI.log` | Verbose Windows Installer log (`/l*v`) |

In the MSI log, search for `Return value 3`. The reason for a failure is usually a few lines above it.

## Error code reference

### Windows Installer codes (TeamViewer MSI)

These appear in `TeamViewer_Deploy.log` as `msiexec exit code: N (description)`.

| Code | Meaning | What to check |
|---|---|---|
| `0` | Success | |
| `1602` | User cancelled | Shouldn't occur with `/qn`. Something stopped the install. |
| `1603` | Fatal error during installation | Open `TeamViewer_MSI.log` and look above `Return value 3`. Common causes: files in use, a failed custom action, insufficient rights. |
| `1605` | Product not installed | Seen on uninstall if the product code no longer exists. The script treats it as already removed. |
| `1618` | Another installation is in progress | The script retries automatically (5 attempts, 60 seconds apart). If it still fails, wait for the other install or a pending Windows Update and rerun. |
| `1619` | Package could not be opened | MSI missing, damaged or blocked from the extract location. |
| `1620` | Package is invalid | MSI corrupted during packaging or transfer. |
| `1625` | Blocked by system policy | A Group Policy or software restriction policy stops the install. |
| `1638` | Another version is already installed | An older install was not removed. Use `-ForceReinstall`, or check the uninstall step in the log. |
| `1641` | Success, restart initiated | Treated as success. |
| `3010` | Success, restart required | Treated as success. |

### OCS Inventory agent MSI codes

From the OCS Inventory documentation, [Windows installation, using the MSI package](https://documentation.ocsinventory-ng.org/administrator-docs/agent-setup/installation-methods/windows-installation#using-the-msi-package). These apply to the OCS **agent** installer (`OCSInventory-Agent-Setup-Windows-<version>.msi`), not to the TeamViewer MSI. They are useful if you deploy or troubleshoot the agent that runs this package.

| Code | Meaning |
|---|---|
| `0` | Installed |
| `3010` | Installed, restart required |
| `1603` | Failed: missing `OCS_URL`, older version, or invalid property value |
| `1633` | 32-bit Windows (the agent MSI needs 64-bit Windows) |

Notes from that page:

- Property names must be uppercase (for example `OCS_URL`). Lowercase names are ignored.
- Invalid values stop the install, for example `OCS_MODE=9` or `OCS_BYPASS_CERT=yes`.
- An older agent MSI is refused when a newer one is installed.
- The agent keeps `C:\ProgramData\OCSInventory-Agent\config.json` on uninstall.
- The page lists no other known errors and does not describe how the deployment framework treats exit codes. Confirm that behavior in your own OCS setup.

### Script messages in `TeamViewer_Deploy.log`

| Message | Cause | Action |
|---|---|---|
| `MSI not found: ...` | `TeamViewer_Host.msi` is missing or renamed | Check the package contents and name |
| `Timed out after N seconds` | A process hung | Check for blocking installers or security software, then rerun |
| `Uninstall failed, ... is still present` | `uninstall.exe` didn't finish, or no matching MSI product was found | Check the product name in the registry. See below. |
| `MSI install failed with exit code N` | The MSI returned a code not treated as success | See the Windows Installer table above |
| `TeamViewer service did not start` | Install finished but the service isn't running | Check the service and the MSI log |
| `TeamViewer.exe not found after install` | Install reported success but the file is missing | Check the MSI log and the install path |
| `Assignment failed with exit code N` | The assignment command returned non-zero | Check network access, the assignment ID and your TeamViewer account |

## Known behaviors

- **Assignment failure.** The install may already have succeeded when assignment fails. On a rerun, the script finds the current version, skips everything and returns 0 without assigning. Use `-ForceReinstall` to retry those machines.
- **Registry match.** The MSI uninstall fallback only matches the registry names `TeamViewer` and `TeamViewer Host`. A machine registered under another name, with no `uninstall.exe`, fails with the "still present" message. Example of a name that matches: `TeamViewer Host 15.84.7.0` is registered as `TeamViewer Host`.
- **Remote sessions.** Upgrading closes TeamViewer, so any active session ends.
- **Sensitive data.** The assignment ID is stored in the script in plain text. Limit who can read the package, and delete extracted copies after the rollout if you don't want them left on machines.

## Testing

1. Run with `-DetectOnly` on a machine that has TeamViewer and on one that doesn't.
2. Deploy to one machine through OCS while someone is logged on, to confirm nothing visible appears.
3. Check `TeamViewer_Deploy.log` and confirm the OCS result is success.
4. Force a failure (rename the MSI in a test package) and confirm OCS reports a failure.

If you wrap the script with Microsoft IExpress, confirm the exit code reaches OCS (`start /wait package.exe /Q`, then `echo %errorlevel%`). IExpress may return 0 even when the script returns 1.
