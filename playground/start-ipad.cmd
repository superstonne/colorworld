@echo off
chcp 65001 >nul
title ColorWorld iPad
cd /d "%~dp0"
node tools/start.mjs --ipad
pause
