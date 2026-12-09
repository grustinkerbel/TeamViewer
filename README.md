# Deploy-TeamViewer.bat

Batch deployment script for TeamViewer Host, packaged with the MSI and run by the OCS Inventory deployment framework. The MSI does the install and upgrade work. The script starts it, logs the result and reports success or failure to OCS.

## What it does

1. Stops with exit code 0 on 32-bit Windows. This deployment supports 64-bit only.
2. Deletes `C:\bat\teamviewer.bat` if it exists, because that old script contains the assignment ID. A failed delete is logged as a warning and does not fail the deployment.
3. Looks for `C:\Program Files\TeamViewer\TeamViewer.exe`.
4. Logs the installed TeamViewer Host version and any Full Client version, read from the registry, and whether the `TeamViewer` service is running. If a Full Client is found, it logs an error and exits 1 without installing anything.
5. Runs the MSI silently:
   `msiexec /i TeamViewer_Host.msi /qn /norestart ADDLOCAL=ALL REMOVE=f.DesktopShortcut CUSTOMCONFIGID=...`
   The MSI decides what to do: it upgrades an older version in place, does nothing for the same version, and may refuse a newer one. There is no uninstall step and no version check in the script.
6. Checks that `TeamViewer.exe` exists afterward and logs the new version from the registry.
7. On a new install only, waits for the service to run. The wait ends as soon as the service is running and gives up after about 2 minutes. An existing install skips this step.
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

## Exit codes returned to OCS

OCS reports a failure for any code other than 0, so the script returns only two values.

| Code | Meaning |
|---|---|
| `0` | Success, or 32-bit Windows (skipped). Also returned when the MSI reports a reboot is needed. |
| `1` | Failure. The reason is in the log. |

MSI results map like this:

| MSI result | Script returns | Why |
|---|---|---|
| `0` | 0 | Installed or upgraded |
| `3010` | 0 | Success, restart required. Logged as "reboot pending". |
| `1641` | 0 | Success, restart already started |
| Anything else | 1 | Failure. The code is in the log. |

The script also returns 1 when a Full Client is already installed, the MSI is missing, `TeamViewer.exe` is missing after the install, the service doesn't start, or assignment returns a code other than 0 or 409.

32-bit Windows returns 0 so it doesn't show as a failure, but nothing is installed there. Change `exit /b 0` under `:err_32bit` to `exit /b 1` if you want those machines flagged.

## Assignment exit codes

From TeamViewer's [assign a device via command line](https://www.teamviewer.com/en/global/support/knowledge-base/teamviewer-remote/deployment/mass-deployment-user-guide/assign-a-device-via-command-line-8-10/) page. They appear in the log as `Assignment exit code: N`.

| Code | Meaning | Script returns |
|---|---|---|
| `0` | Success | 0 |
| `409` | Device already managed: already assigned to your company with the same assignment ID | 0, after restarting the service on a new install |
| `1` | Invalid command line arguments | 1 |
| `2` | Signature verification error | 1 |
| `3` | Product not installed | 1 |
| `4` | Service configuration could not be verified against the TeamViewer cloud. Try again later. | 1 |
| `400` | Invalid argument. Check the syntax and confirm the assignment ID. | 1 |
| `401` | Service not running | 1 |
| `402` | Service has an incompatible version | 1 |
| `403` | Not online. Check the connection and retry. | 1 |
| `404` | Another assignment is already running | 1 |
| `405` | Timed out | 1 |
| `406` | Failed for unknown reasons. Save the logs and contact TeamViewer support. | 1 |
| `407` | Access denied. Needs local administrator rights. | 1 |
| `408` | Denied by an active policy. Reassigning is also denied. | 1 |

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
| `1638` | Another version is already installed | The MSI refused to install over the existing version. The script returns 1. |
| `1641` | Success, restart initiated | Treated as success |
| `3010` | Success, restart required | Treated as success |

## Script messages in `TeamViewer_Deploy.log`

| Message | Cause |
|---|---|
| `32-bit Windows detected...` | The machine is 32-bit. Nothing was changed. |
| `ERROR: TeamViewer Full Client ... is installed` | A Full Client is present. Nothing was installed. Remove or update it separately. |
| `ERROR: MSI not found` | `TeamViewer_Host.msi` is missing or renamed |
| `ERROR: MSI install failed with exit code N` | The MSI returned a code not treated as success. See the table above. |
| `ERROR: TeamViewer.exe not found after install` | The MSI reported success but the file is missing |
| `ERROR: TeamViewer service did not start` | The service wasn't running after about 2 minutes |
| `Device is already assigned with this assignment ID (409)` | The device was already assigned to your account with this ID. Treated as success. On a new install the script then restarts the TeamViewer service. |
| `WARNING: TeamViewer service is not running after the restart` | The restart after a 409 didn't leave the service running. It does not fail the deployment. Check the service. |
| `ERROR: Assignment failed with exit code N` | The assignment command returned non-zero. Check network access, the assignment ID and your TeamViewer account. |
| `Removed C:\bat\teamviewer.bat` | The old script was found and deleted |
| `WARNING: could not remove C:\bat\teamviewer.bat` | The delete failed, for example because the file is in use. Remove it manually. |

## Known behaviors

- **Assignment only on new installs.** TeamViewer documents no MSI property for assignment, so it is a separate command after the install. If TeamViewer was already installed, the service wait and assignment are both skipped and the script finishes right after the MSI. A machine whose install worked but whose assignment failed stays unassigned on rerun. Run the script with `assign` to retry.
- **Host or Full Client.** The script tells them apart by the registry `DisplayName`: `TeamViewer Host` for the Host and `TeamViewer` for the Full Client. It reads `DisplayVersion` from the 64-bit Uninstall key, so no PowerShell is needed. The log shows `none` for a type that isn't found. If a Full Client is installed, the script fails without running the MSI. It does not remove or update the Full Client.
- **Service restart on 409.** After a 409 on a new install, the script restarts the `TeamViewer` service with `net stop` and `net start`. It does not do this on an existing install, such as an `assign` run, so a live session isn't interrupted. A restart that fails to bring the service back is logged as a warning and does not change the exit code.
- **Same or newer version.** The script does not compare versions, so the MSI decides. The same version should change nothing and return 0. A newer installed version may be refused with an MSI error such as 1638, which the script returns as 1 and OCS shows as a failure. Test this on a machine with a newer version before rollout.
- **Legacy installs.** There is no uninstall step. An older EXE-based TeamViewer is not removed, and the MSI may fail or install alongside it. Check a few machines first if you have those.
- **No script-enforced timeouts.** The script waits for `msiexec` and the assignment command to finish and does not stop either one. The assignment command is passed `--retries=5 --timeout=120`, which are TeamViewer's own limits. Only the wait for the service to start is capped, at about 2 minutes. A hung installer would hold the OCS job.
- **Remote sessions.** Only an upgrade affects TeamViewer, and it can end an active session. Runs that find the same or a newer version change nothing.
- **Sensitive data.** The assignment ID is stored in the script in plain text. Limit who can read the package, and delete extracted copies after the rollout if you don't want them left on machines. The script removes `C:\bat\teamviewer.bat` when it finds it, but it does not remove any other copy of the ID. If that folder is empty afterward, the script leaves it in place.

## Testing

1. Run on a clean 64-bit machine. Expect a new install, assignment and exit 0.
2. Run on a machine with an older version. Expect an in-place upgrade, no assignment and exit 0.
3. Run again on the same machine. Expect the MSI to make no changes and the script to exit 0.
4. Run on a machine with a Full Client and confirm it exits 1 without installing.
5. If you can, run on a machine with a newer version than the package and note the exit code in the log.
6. Rename the MSI in a test package and confirm OCS reports a failure.
7. Deploy through OCS to one machine while someone is logged on, to confirm nothing visible appears.
