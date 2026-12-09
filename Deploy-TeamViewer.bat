@echo off
setlocal EnableExtensions
rem ----------------------------------------------------------------------
rem Deploy-TeamViewer.bat - TeamViewer Host install/upgrade for OCS
rem Exit codes: 0 = success or nothing to do, 1 = failure (details in log)
rem             A same or newer version already installed counts as success.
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

set "TVEXE=%ProgramW6432%\TeamViewer\TeamViewer.exe"

rem Use the 64-bit msiexec even if this script was started from 32-bit cmd
set "MSIEXEC=%SystemRoot%\System32\msiexec.exe"
if exist "%SystemRoot%\Sysnative\msiexec.exe" set "MSIEXEC=%SystemRoot%\Sysnative\msiexec.exe"

if not exist "%MSI%" goto :err_msi

rem Detect existing install, report version and service state
set "EXISTING=0"
set "OLDVER=none"
if exist "%TVEXE%" set "EXISTING=1"
if "%EXISTING%"=="1" call :getver OLDVER
call :log "Existing install: %EXISTING%  Version: %OLDVER%"
sc query TeamViewer | find "RUNNING" >nul && call :log "Service: running" || call :log "Service: not running or not installed"

rem Skip when the same or a newer version is already installed.
rem If the check fails for any reason, DECISION stays empty and the MSI decides.
set "DECISION="
set "INSTVER="
set "PKGVER="
if "%EXISTING%"=="0" goto :doinstall
for /f "usebackq tokens=1-3" %%a in (`powershell -NoProfile -ExecutionPolicy Bypass -Command "$i=New-Object -ComObject WindowsInstaller.Installer; $d=$i.GetType().InvokeMember('OpenDatabase','InvokeMethod',$null,$i,@('%MSI%',0)); $w=$d.GetType().InvokeMember('OpenView','InvokeMethod',$null,$d,@('SELECT Value FROM Property WHERE Property=''ProductVersion''')); $w.GetType().InvokeMember('Execute','InvokeMethod',$null,$w,$null)|Out-Null; $r=$w.GetType().InvokeMember('Fetch','InvokeMethod',$null,$w,$null); $s=$r.GetType().InvokeMember('StringData','GetProperty',$null,$r,@(1)); $v=[version]$s; $m=[version]('{0}.{1}.{2}' -f $v.Major,$v.Minor,$v.Build); $f=(Get-Item '%TVEXE%').VersionInfo; $c=[version]('{0}.{1}.{2}' -f $f.FileMajorPart,$f.FileMinorPart,$f.FileBuildPart); $x=if($c -ge $m){'SKIP'}else{'GO'}; '{0} {1} {2}' -f $x,$c,$m"`) do call :setdec %%a %%b %%c
if /i not "%DECISION%"=="SKIP" goto :doinstall
call :log "Same or newer version already installed (installed %INSTVER%, packaged %PKGVER%). Nothing to do."
if /i not "%~1"=="assign" goto :done
set /a TRIES=0
goto :waitsvc

:doinstall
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
call :getver NEWVER
call :log "Version after install: %NEWVER%"

rem Wait up to 2 minutes for the service to run
set /a TRIES=0
:waitsvc
sc query TeamViewer | find "RUNNING" >nul && goto :svcok
set /a TRIES+=1
if %TRIES% GEQ 24 goto :err_svc
ping -n 6 127.0.0.1 >nul
goto :waitsvc

:svcok
rem Assign only on a new install, or when "assign" is passed
set "DOASSIGN=0"
if "%EXISTING%"=="0" set "DOASSIGN=1"
if /i "%~1"=="assign" set "DOASSIGN=1"
if "%DOASSIGN%"=="0" goto :skipassign

ping -n 6 127.0.0.1 >nul
call :log "Assigning device"
start "" /wait "%TVEXE%" assignment --id %ASSIGNID% --device-alias=%COMPUTERNAME% --retries=5 --timeout=120
set "RC=%errorlevel%"
call :log "Assignment exit code: %RC%"
if not "%RC%"=="0" goto :err_assign
goto :done

:skipassign
call :log "Existing install, skipping assignment"

:done
call :log "Deployment complete"
exit /b 0

:err_32bit
call :log "32-bit Windows detected. This deployment supports 64-bit only. Nothing was installed or changed."
exit /b 0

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

:setdec
set "DECISION=%~1"
set "INSTVER=%~2"
set "PKGVER=%~3"
exit /b 0

:getver
rem Usage: call :getver VARNAME  (reads the file version of TeamViewer.exe)
set "%~1=unknown"
for /f "usebackq delims=" %%v in (`powershell -NoProfile -ExecutionPolicy Bypass -Command "(Get-Item '%TVEXE%').VersionInfo.FileVersion"`) do set "%~1=%%v"
exit /b 0
