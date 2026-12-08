@echo off
rem Double-click to install Azeroth Capital for Windows.
rem Windows' own PowerShell, by its full path: never a program of the same name in this folder.
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0install-windows.ps1"
