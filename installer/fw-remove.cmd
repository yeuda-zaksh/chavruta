@echo off
rem Removes the Windows Firewall rules for the Chavruta companion and verifies
rem that they are really gone. Run elevated by the uninstaller. ASCII only.
rem Success is reported by creating fw-removed.ok next to this file.
del "%~dp0fw-removed.ok" >nul 2>&1
netsh advfirewall firewall delete rule name="Chavruta Companion (UDP-In)" >nul 2>&1
netsh advfirewall firewall delete rule name="Chavruta Companion (UDP-Out)" >nul 2>&1
netsh advfirewall firewall show rule name="Chavruta Companion (UDP-In)" >nul 2>&1
if not errorlevel 1 exit /b 1
netsh advfirewall firewall show rule name="Chavruta Companion (UDP-Out)" >nul 2>&1
if not errorlevel 1 exit /b 1
echo ok> "%~dp0fw-removed.ok"
