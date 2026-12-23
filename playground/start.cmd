@echo off
chcp 65001 >nul
title ColorWorld
cd /d "%~dp0"
node tools/start.mjs
pause
