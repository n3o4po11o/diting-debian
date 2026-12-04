@echo off
setlocal enabledelayedexpansion
rem Flash Debian 13 (diting) images on Xiaomi 12T Pro / Redmi K50 Ultra via fastboot (Windows).
rem
rem   flash.bat [--yes]
rem
rem WARNING: Flashing overwrites userdata and erases all Android apps, data, and
rem photos on the device. You are solely responsible for any data loss.

cd /d "%~dp0"

for %%F in (boot.img vendor_boot.img rootfs.img) do (
    if not exist "%%F" (
        echo Missing %%F ^(unpack/assemble the release first^)
        exit /b 1
    )
)

where fastboot >nul 2>&1
if errorlevel 1 (
    echo fastboot not found in PATH ^(install Android SDK Platform-Tools^)
    exit /b 1
)

set "PRODUCT="
for /f "tokens=2 delims=: " %%A in ('fastboot getvar product 2^>^&1 ^| findstr /b /c:"product:"') do set "PRODUCT=%%A"
if /i not "%PRODUCT%"=="diting" (
    echo Connected device reports product '%PRODUCT%', not 'diting'
    exit /b 1
)

set "UNLOCKED="
for /f "tokens=2 delims=: " %%A in ('fastboot getvar unlocked 2^>^&1 ^| findstr /b /c:"unlocked:"') do set "UNLOCKED=%%A"
if /i not "%UNLOCKED%"=="yes" (
    echo The bootloader is not unlocked
    exit /b 1
)

set "SLOT="
for /f "tokens=2 delims=: " %%A in ('fastboot getvar current-slot 2^>^&1 ^| findstr /b /c:"current-slot:"') do set "SLOT=%%A"
if /i not "%SLOT%"=="a" if /i not "%SLOT%"=="b" (
    echo Cannot read the current slot ^('%SLOT%'^)
    exit /b 1
)

echo.
echo Xiaomi 12T Pro / Redmi K50 Ultra found, active slot: %SLOT%
echo WARNING: This flashes boot_%SLOT%, vendor_boot_%SLOT%, erases dtbo_%SLOT%, and
echo OVERWRITES userdata: all Android apps, data, and photos on the phone will be lost.

if /i not "%~1"=="--yes" if /i not "%~1"=="/y" (
    set /p "ANSWER=Type yes to continue: "
    if /i not "!ANSWER!"=="yes" (
        echo Aborted.
        exit /b 1
    )
)

fastboot flash boot_%SLOT% boot.img || exit /b 1
fastboot flash vendor_boot_%SLOT% vendor_boot.img || exit /b 1
fastboot erase dtbo_%SLOT% || exit /b 1
fastboot flash userdata rootfs.img || exit /b 1
fastboot reboot || exit /b 1

echo.
echo Done. First boot extracts device firmware ^(~2 minutes^) and reboots once.
echo Default LUKS2 FDE passphrase: 147147
echo Default 'debian' user password: 147147
echo IMPORTANT: Change both passwords immediately after first boot!
endlocal
