@echo off
setlocal
set "PROFILE_DIR=%USERPROFILE%\.codebuddy_profiles\acc2"
set "USERPROFILE=%PROFILE_DIR%"
set "HOME=%PROFILE_DIR%"
echo === CodeBuddy Profile: acc2 ===
echo Run /login after startup, then /exit when done.
codebuddy
pause
endlocal
