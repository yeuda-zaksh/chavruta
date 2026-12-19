@echo off
rem Adds the Windows Firewall rules for the Chavruta companion.
rem Run elevated by the installer. ASCII only on purpose: the install path may
rem contain non-ASCII characters, so everything is relative to this file (%~dp0).
rem Success is reported by creating fw.ok next to this file.
del "%~dp0fw.ok" >nul 2>&1
netsh advfirewall firewall delete rule name="Chavruta Companion (UDP-In)" >nul 2>&1
netsh advfirewall firewall delete rule name="Chavruta Companion (UDP-Out)" >nul 2>&1
netsh advfirewall firewall add rule name="Chavruta Companion (UDP-In)" dir=in action=allow protocol=UDP localport=45870 program="%~dp0ChavrutaCompanion.exe" profile=any || exit /b 1
netsh advfirewall firewall add rule name="Chavruta Companion (UDP-Out)" dir=out action=allow protocol=UDP program="%~dp0ChavrutaCompanion.exe" profile=any || exit /b 1
echo ok> "%~dp0fw.ok"
