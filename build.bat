@echo off

cls
del .\build\radial-tray-clock.exe

odin check . && odin build . -subsystem:windows -out:build/radial-tray-clock.exe && ^
odin build installer -subsystem:windows -out:build\RadialTrayClockSetup.exe && ^
.\build\radial-tray-clock.exe
