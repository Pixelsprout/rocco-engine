@echo off
rem Stays cmd: native build glue (scripts/README.md).
rem Builds the bc7 library from scripts\basisu\rocco_bc7.cpp into build\basisu\.
rem It has no debug build: an unoptimised encoder makes a debug host load slowly.
rem /Zl and /GS- keep the Visual Studio CRT out, as in build_miniaudio.cmd.
rem Without /EHsc and with /GR- and /Zc:threadSafeInit- the object needs no C++
rem runtime. /fp:precise keeps the output equal to the other systems.
rem
rem Run from the repository root in a cmd window where vcvars64.bat has run.
setlocal
set out=build\basisu
if not exist %out% mkdir %out%
cl /nologo /c /std:c++17 /O2 /Oi /DNDEBUG /D_HAS_EXCEPTIONS=0 /w /bigobj /Zl /GS- /GR- /Zc:threadSafeInit- /fp:precise scripts\basisu\rocco_bc7.cpp /Fo%out%\bc7.obj || exit /b 1
lib /nologo /OUT:%out%\bc7_windows_x64.lib %out%\bc7.obj || exit /b 1
