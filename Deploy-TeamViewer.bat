@echo off
setlocal EnableExtensions
rem ----------------------------------------------------------------------
rem Deploy-TeamViewer.bat - TeamViewer Host install/upgrade for OCS
rem Exit codes: 0 = success or nothing to do, 1 = failure (details in log)
rem Usage:      Deploy-TeamViewer.bat [assign]
rem             "assign" forces device assignment even if TeamViewer was
rem             already installed.
rem ----------------------------------------------------------------------

cd /d "%~dp0"

set "CUSTOMCONFIGID=65ywppg"
set "ASSIGNID=0001CoABChCcSksA9oIR7qWT5KUqIXfAEigIACAAAgAJAItJg9-vDHHH2D_UOAujkBZ-4AqGJh6C4x5AL1FHFV2mGkAmXd6g2xOn8zQVPqV0Ybc42Xmq74RdEERzpTOUdqMtL_wX5AjZfDCbjmVc9lEu3Io9_KK_TvTCpMhQHBqZxueqIAEQ-4SFhAY="
set "MSI=%~dp0TeamViewer_Host.msi"
set "LOG=%SystemRoot%\Temp\TeamViewer_Deploy.log"
set "MSILOG=%SystemRoot%\Temp\TeamViewer_MSI.log"

call :log "----- Start on %COMPUTERNAME% -----"

rem 64-bit Windows only. ProgramW6432 is not defined on 32-bit Windows.
if not defined ProgramW6432 goto :err_32bit

rem Remove the old script that contains the assignment ID, if it is still on disk.
rem A failure to delete is logged as a warning and does not fail the deployment.
set "OLDBAT=C:\bat\teamviewer.bat"
if /i "%~f0"=="%OLDBAT%" goto :skipoldbat
if not exist "%OLDBAT%" goto :skipoldbat
call :log "Found %OLDBAT%, which contains the assignment ID. Removing it."
del /f /q "%OLDBAT%"
if exist "%OLDBAT%" (call :log "WARNING: could not remove %OLDBAT%") else (call :log "Removed %OLDBAT%")
:skipoldbat

set "TVEXE=%ProgramW6432%\TeamViewer\TeamViewer.exe"

rem Use the 64-bit msiexec even if this script was started from 32-bit cmd
set "MSIEXEC=%SystemRoot%\System32\msiexec.exe"
if exist "%SystemRoot%\Sysnative\msiexec.exe" set "MSIEXEC=%SystemRoot%\Sysnative\msiexec.exe"

if not exist "%MSI%" goto :err_msi

rem Detect existing install, report version and service state
set "EXISTING=0"
if exist "%TVEXE%" set "EXISTING=1"
call :getver "TeamViewer Host" HOSTVER
call :getver "TeamViewer" FULLVER
call :log "Existing install: %EXISTING%  Host version: %HOSTVER%  Full Client version: %FULLVER%"
rem Fail without installing if the Full Client is present. The Host MSI is not run over it.
if not "%FULLVER%"=="none" goto :err_full
sc query TeamViewer | find "RUNNING" >nul && call :log "Service: running" || call :log "Service: not running or not installed"

rem Install or upgrade in place
call :log "Installing TeamViewer Host"
start "" /wait "%MSIEXEC%" /i "%MSI%" /qn /norestart ADDLOCAL=ALL REMOVE=f.DesktopShortcut CUSTOMCONFIGID=%CUSTOMCONFIGID% /l*v "%MSILOG%"
set "RC=%errorlevel%"
call :log "msiexec exit code: %RC%"

rem 3010 and 1641 mean success with a reboot pending
if "%RC%"=="0" goto :installed
if "%RC%"=="3010" goto :installed
if "%RC%"=="1641" goto :installed
call :log "ERROR: MSI install failed with exit code %RC%. See %MSILOG%"
exit /b 1

:installed
if not "%RC%"=="0" call :log "Install succeeded, reboot pending"
if not exist "%TVEXE%" goto :err_exe
call :getver "TeamViewer Host" NEWVER
call :log "Host version after install: %NEWVER%"

rem Assign only on a new install, or when "assign" is passed.
rem TeamViewer has no MSI property for assignment, so it is a separate step.
rem An existing install finishes here without waiting for the service.
set "DOASSIGN=0"
if "%EXISTING%"=="0" set "DOASSIGN=1"
if /i "%~1"=="assign" set "DOASSIGN=1"
if "%DOASSIGN%"=="0" goto :skipassign

rem Wait for the service to run. This ends as soon as it is running and gives up after about 2 minutes.
set /a TRIES=0
:waitsvc
sc query TeamViewer | find "RUNNING" >nul && goto :svcok
set /a TRIES+=1
if %TRIES% GEQ 24 goto :err_svc
ping -n 6 127.0.0.1 >nul
goto :waitsvc

:svcok
ping -n 6 127.0.0.1 >nul
call :log "Assigning device"
start "" /wait "%TVEXE%" assignment --id %ASSIGNID% --device-alias=%COMPUTERNAME% --retries=5 --timeout=120
set "RC=%errorlevel%"
call :log "Assignment exit code: %RC%"
if "%RC%"=="0" goto :done
rem 409 = device already assigned with the same assignment ID, so treat it as success
if "%RC%"=="409" goto :alreadyassigned
goto :err_assign

:alreadyassigned
call :log "Device is already assigned with this assignment ID (409). Treating as success."
rem Restart the service on a new install only, so an "assign" run never interrupts a live session
if "%EXISTING%"=="1" goto :done
call :log "Restarting the TeamViewer service"
net stop TeamViewer >nul 2>&1
net start TeamViewer >nul 2>&1
sc query TeamViewer | find "RUNNING" >nul && call :log "TeamViewer service restarted" || call :log "WARNING: TeamViewer service is not running after the restart"
goto :done

:skipassign
call :log "Existing install, skipping service wait and assignment"

:done
call :log "Deployment complete"
exit /b 0

:err_32bit
call :log "32-bit Windows detected. This deployment supports 64-bit only. Nothing was installed or changed."
exit /b 0

:err_full
call :log "ERROR: TeamViewer Full Client %FULLVER% is installed. The Host MSI was not run."
exit /b 1

:err_msi
call :log "ERROR: MSI not found: %MSI%"
exit /b 1

:err_exe
call :log "ERROR: TeamViewer.exe not found after install: %TVEXE%"
exit /b 1

:err_svc
call :log "ERROR: TeamViewer service did not start"
exit /b 1

:err_assign
call :log "ERROR: Assignment failed with exit code %RC%"
exit /b 1

rem ---------------------------- subroutines ----------------------------

:log
echo %date% %time%  %~1
>>"%LOG%" echo %date% %time%  %~1
exit /b 0

:getver
rem Usage: call :getver "Registry DisplayName" VARNAME
rem Reads DisplayVersion from the 64-bit Uninstall registry for the entry whose
rem DisplayName is exactly the given name. Sets VARNAME to "none" if not found.
set "%~2=none"
for /f "delims=" %%k in ('reg query "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall" /s /f "%~1" /d /e /reg:64 2^>nul ^| findstr /b /i "HKEY_"') do call :getver2 "%%k" "%~1" %~2
exit /b 0

:getver2
rem %1 = registry key, %2 = expected DisplayName, %3 = variable to set
set "DN="
for /f "tokens=2,*" %%a in ('reg query "%~1" /v DisplayName /reg:64 2^>nul ^| findstr /i "DisplayName"') do set "DN=%%b"
if /i not "%DN%"=="%~2" exit /b 0
for /f "tokens=2,*" %%a in ('reg query "%~1" /v DisplayVersion /reg:64 2^>nul ^| findstr /i "DisplayVersion"') do set "%~3=%%b"
exit /b 0
