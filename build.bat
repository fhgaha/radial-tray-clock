@echo off

cls
del .\build\radial-tray-clock.exe

odin check . && odin build . -out:build/radial-tray-clock.exe && .\build\radial-tray-clock.exe
