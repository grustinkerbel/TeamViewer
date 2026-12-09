# Deploy-TeamViewer.bat

Batch deployment script for TeamViewer Host, packaged with the MSI and run by the OCS Inventory deployment framework. The MSI does the install and upgrade work. The script starts it, logs the result and reports success or failure to OCS.

## What it does

1. Stops with exit code 0 on 32-bit Windows. This deployment supports 64-bit only.
2. Looks for `C:\Program Files\TeamViewer\TeamViewer.exe`.
3. Logs the installed version and whether the `TeamViewer` service is running.
4. If TeamViewer is installed, compares its version with the version inside the MSI. If the installed version is the same or newer, it logs that nothing needs doing and exits 0.
5. Otherwise runs the MSI silently:
   `msiexec /i TeamViewer_Host.msi /qn /norestart ADDLOCAL=ALL REMOVE=f.DesktopShortcut CUSTOMCONFIGID=...`
   An older version is upgraded in place by the MSI. There is no uninstall step.
6. Checks that `TeamViewer.exe` exists afterward and logs the new version.
7. Waits up to about 2 minutes for the service to run.
8. Assigns the device with `TeamViewer.exe assignment --id ... --device-alias=%COMPUTERNAME% --retries=5 --timeout=120`, but only on a new install (see below).

The script uses the 64-bit `msiexec.exe` even if it is started from a 32-bit command prompt.

## Package contents

Both files go at the root of the package, with no parent folder:

| File | Notes |
|---|---|
| `Deploy-TeamViewer.bat` | This script |
| `TeamViewer_Host.msi` | Must keep this exact name |

## Command line

```
cmd.exe /c Deploy-TeamViewer.bat
```

To force device assignment on a machine that already had TeamViewer:

```
cmd.exe /c Deploy-TeamViewer.bat assign
```

The script must run as SYSTEM or an administrator. The OCS agent runs as a service under SYSTEM by default, so no window appears for the logged-on user.

If you wrap it with Microsoft IExpress, set **Install Program** to `cmd.exe /c Deploy-TeamViewer.bat` and choose hidden window and no prompts. IExpress may return 0 even when the script returns 1, so check with `start /wait package.exe /Q` and `echo %errorlevel%`.

## Exit codes returned to OCS

OCS reports a failure for any code other than 0, so the script returns only two values.

| Code | Meaning |
|---|---|
| `0` | Success, or nothing to do: same or newer version already installed, or 32-bit Windows (skipped). Also returned when the MSI reports a reboot is needed. |
| `1` | Failure. The reason is in the log. |

MSI results map like this:

| MSI result | Script returns | Why |
|---|---|---|
| `0` | 0 | Installed or upgraded |
| `3010` | 0 | Success, restart required. Logged as "reboot pending". |
| `1641` | 0 | Success, restart already started |
| Anything else | 1 | Failure. The code is in the log. |

The script also returns 1 when the MSI is missing, `TeamViewer.exe` is missing after the install, the service doesn't start, or assignment returns a non-zero code.

32-bit Windows returns 0 so it doesn't show as a failure, but nothing is installed there. Change `exit /b 0` under `:err_32bit` to `exit /b 1` if you want those machines flagged.

## Logs

| File | Content |
|---|---|
| `C:\Windows\Temp\TeamViewer_Deploy.log` | Script log: versions, steps, exit codes, errors |
| `C:\Windows\Temp\TeamViewer_MSI.log` | Verbose Windows Installer log |

Each line in the script log starts with the date and time. In the MSI log, search for `Return value 3`. The reason for a failure is usually a few lines above it. The `Note: 1: 1708` line is only the generic "installation failed" message, not the cause.

## Windows Installer exit codes

These appear in `TeamViewer_Deploy.log` as `msiexec exit code: N`. They are standard Windows Installer codes, not TeamViewer-specific.

| Code | Meaning | What to check |
|---|---|---|
| `0` | Success | |
| `1602` | User cancelled | Shouldn't occur with `/qn` |
| `1603` | Fatal error during installation | The MSI log, a few lines above `Return value 3` |
| `1605` | Product not installed | |
| `1618` | Another installation is in progress | Wait for the other install or a pending Windows Update and rerun |
| `1619` | Package could not be opened | MSI missing, damaged or blocked |
| `1620` | Package is invalid | MSI corrupted during packaging or transfer |
| `1625` | Blocked by system policy | A Group Policy or software restriction policy |
| `1638` | Another version is already installed | Should be caught by the version check. If you see it, send the MSI log. |
| `1641` | Success, restart initiated | Treated as success |
| `3010` | Success, restart required | Treated as success |

## Script messages in `TeamViewer_Deploy.log`

| Message | Cause |
|---|---|
| `32-bit Windows detected...` | The machine is 32-bit. Nothing was changed. |
| `ERROR: MSI not found` | `TeamViewer_Host.msi` is missing or renamed |
| `ERROR: MSI install failed with exit code N` | The MSI returned a code not treated as success. See the table above. |
| `ERROR: TeamViewer.exe not found after install` | The MSI reported success but the file is missing |
| `ERROR: TeamViewer service did not start` | The service wasn't running after about 2 minutes |
| `ERROR: Assignment failed with exit code N` | The assignment command returned non-zero. Check network access, the assignment ID and your TeamViewer account. |
| `Same or newer version already installed...` | Nothing to do, exit 0 |

## Known behaviors

- **Assignment only on new installs.** If TeamViewer was already installed, assignment is skipped. A machine whose install worked but whose assignment failed stays unassigned on rerun. Run the script with `assign` to retry.
- **Version check fallback.** The version check uses PowerShell, which Windows includes. If it fails, the script lets the MSI decide. A newer installed version may then return an MSI error, which OCS shows as a failure.
- **Version comparison.** It compares major, minor and build numbers only.
- **Legacy installs.** There is no uninstall step. An older EXE-based TeamViewer or a Full Client install is not removed, and the MSI may fail or install alongside it. Check a few machines first if you have those.
- **No timeouts.** The script waits for `msiexec` and the assignment command to finish. A hung installer would hold the OCS job.
- **Remote sessions.** An upgrade closes TeamViewer, so any active session ends.
- **Sensitive data.** The assignment ID is stored in the script in plain text. Limit who can read the package, and delete extracted copies after the rollout if you don't want them left on machines.

## Testing

1. Run on a clean 64-bit machine. Expect a new install, assignment and exit 0.
2. Run on a machine with an older version. Expect an in-place upgrade, no assignment and exit 0.
3. Run again on the same machine. Expect "Same or newer version already installed" and exit 0.
4. Rename the MSI in a test package and confirm OCS reports a failure.
5. Deploy through OCS to one machine while someone is logged on, to confirm nothing visible appears.
