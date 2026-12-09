@echo off
REM Runs the viewer straight from source (needs Python 3.10+ from python.org)
cd /d "%~dp0"
python -m pip install --quiet pillow
start "" pythonw phonemirror.py
