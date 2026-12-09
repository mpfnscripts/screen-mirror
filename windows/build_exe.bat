@echo off
REM Builds PhoneMirror.exe (needs Python 3.10+ from python.org, with "Add to PATH" ticked)
cd /d "%~dp0"
python -m pip install --upgrade pillow pyinstaller || goto :err
python -m PyInstaller --noconfirm --onefile --windowed --name PhoneMirror --icon icon.ico --add-data "icon.ico;." phonemirror.py || goto :err
echo.
echo Done! Your app is in: %~dp0dist\PhoneMirror.exe
pause
exit /b 0
:err
echo Build failed - see the messages above.
pause
exit /b 1
