@echo off
rem Gets uv (a small program that runs the rest) into this folder once, checks it, and starts Local AI.
setlocal
chcp 65001 >nul
cd /d "%~dp0"
set "VERSION=0.11.32"
set "FILE=uv-x86_64-pc-windows-msvc"
set "SUM=acfde570451cfdb8689fa159a138ee805ba4e241c466432750302c86254b0984"
if /i "%PROCESSOR_ARCHITECTURE%"=="ARM64" set "FILE=uv-aarch64-pc-windows-msvc"
if /i "%PROCESSOR_ARCHITECTURE%"=="ARM64" set "SUM=a7427ea0440bb826b6716d1837ff3d173b8e7d496cb09ee8f456b4e023a2fdcd"
if exist "runtime\%VERSION%\uv.exe" goto run
echo Downloading a small helper program (once)...
if not exist "runtime\%VERSION%" mkdir "runtime\%VERSION%"
"%SystemRoot%\System32\curl.exe" -fL --retry 3 --progress-bar -o runtime\uv.zip "https://github.com/astral-sh/uv/releases/download/%VERSION%/%FILE%.zip" || goto failed
"%SystemRoot%\System32\certutil.exe" -hashfile runtime\uv.zip SHA256 | "%SystemRoot%\System32\findstr.exe" /i "%SUM%" >nul || goto failed
rem Windows' own tar: the one Git brings can't unpack a zip.
"%SystemRoot%\System32\tar.exe" -xf runtime\uv.zip -C "runtime\%VERSION%" || goto failed
del runtime\uv.zip
:run
set "UV_CACHE_DIR=%CD%\runtime\cache"
set "UV_PYTHON_INSTALL_DIR=%CD%\runtime\python"
set "UV_NO_CONFIG=1"
set "PYTHONUTF8=1"
"runtime\%VERSION%\uv.exe" run --quiet --no-project --managed-python --python 3.13 --script app\local_ai.py %*
goto end
:failed
echo The download did not finish or is damaged. Check the internet connection and start this again.
del runtime\uv.zip 2>nul
:end
echo.
pause
