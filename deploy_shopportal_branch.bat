@echo off
setlocal enableextensions disabledelayedexpansion

set "SCRIPT_DIR=%~dp0"
if "%SCRIPT_DIR:~-1%"=="\" set "SCRIPT_DIR=%SCRIPT_DIR:~0,-1%"
set "PROJECT_ROOT=%SCRIPT_DIR%"
for %%I in ("%PROJECT_ROOT%\..") do set "PARENT_DIR=%%~fI"
set "ENV_FILE=%PROJECT_ROOT%\.env"

if exist "%ENV_FILE%" call :load_env "%ENV_FILE%"

if defined SHOPPORTAL_SOURCE_DIR (
  set "SOURCE_REPO_DIR=%SHOPPORTAL_SOURCE_DIR%"
) else (
  set "SOURCE_REPO_DIR=%PARENT_DIR%\shopportal-ZSS"
)
if defined SHOPPORTAL_SOURCE_ENV_FILE (
  set "SOURCE_ENV_FILE=%SHOPPORTAL_SOURCE_ENV_FILE%"
) else (
  set "SOURCE_ENV_FILE=%SOURCE_REPO_DIR%\.env"
)
set "TARGET_DIR=%PROJECT_ROOT%\container_src"

if "%~1"=="" goto :usage
if not "%~2"=="" goto :usage
set "BRANCH=%~1"

call :require_cmd git || exit /b 1
call :require_cmd npm || exit /b 1
call :require_cmd npx || exit /b 1
call :require_cmd tar || exit /b 1

if not exist "%PROJECT_ROOT%\wrangler.jsonc" (
  echo Error: script must live inside the cf-shopportal repo root.
  exit /b 1
)
if not exist "%PROJECT_ROOT%\package.json" (
  echo Error: script must live inside the cf-shopportal repo root.
  exit /b 1
)
if not exist "%SOURCE_REPO_DIR%\.git" (
  echo Error: source repo not found at: %SOURCE_REPO_DIR%
  echo Set SHOPPORTAL_SOURCE_DIR if your local path is different.
  exit /b 1
)
if exist "%SOURCE_ENV_FILE%" (
  call :load_env "%SOURCE_ENV_FILE%"
  echo Loaded source env file: %SOURCE_ENV_FILE%
)

echo Using local source repo: %SOURCE_REPO_DIR%
echo Using branch: %BRANCH%

if not defined XDG_CONFIG_HOME set "XDG_CONFIG_HOME=%PROJECT_ROOT%\.config"
if not exist "%XDG_CONFIG_HOME%" mkdir "%XDG_CONFIG_HOME%" >nul 2>&1

git -C "%SOURCE_REPO_DIR%" show-ref --verify --quiet "refs/heads/%BRANCH%"
if not errorlevel 1 (
  set "SOURCE_REF=%BRANCH%"
) else (
  git -C "%SOURCE_REPO_DIR%" show-ref --verify --quiet "refs/remotes/origin/%BRANCH%"
  if not errorlevel 1 (
    set "SOURCE_REF=origin/%BRANCH%"
  ) else (
    echo Error: Branch '%BRANCH%' does not exist in local repo (%SOURCE_REPO_DIR%).
    echo If it only exists remotely, run: git -C "%SOURCE_REPO_DIR%" fetch origin
    exit /b 1
  )
)

echo Syncing branch '%SOURCE_REF%' to %TARGET_DIR%...
if exist "%TARGET_DIR%" rmdir /s /q "%TARGET_DIR%"
mkdir "%TARGET_DIR%" || exit /b 1

set "ARCHIVE_FILE=%TEMP%\shopportal_zss_%RANDOM%_%RANDOM%.tar"
git -C "%SOURCE_REPO_DIR%" archive -o "%ARCHIVE_FILE%" "%SOURCE_REF%" || exit /b 1
tar -xf "%ARCHIVE_FILE%" -C "%TARGET_DIR%" || exit /b 1
del /q "%ARCHIVE_FILE%" >nul 2>&1

if exist "%SOURCE_ENV_FILE%" (
  copy /y "%SOURCE_ENV_FILE%" "%TARGET_DIR%\.env" >nul
  if errorlevel 1 (
    echo Error: failed to copy source env file to %TARGET_DIR%\.env
    exit /b 1
  )
  echo Copied source env file to: %TARGET_DIR%\.env
)

if not exist "%TARGET_DIR%\.env" (
  echo Error: missing %TARGET_DIR%\.env. Deployment would fail with APP_KEY errors.
  echo Set SHOPPORTAL_SOURCE_ENV_FILE or create %SOURCE_ENV_FILE%.
  exit /b 1
)

findstr /r /c:"^APP_KEY=.\+" "%TARGET_DIR%\.env" >nul
if errorlevel 1 (
  echo Error: APP_KEY is missing or empty in %TARGET_DIR%\.env.
  exit /b 1
)

if not exist "%PROJECT_ROOT%\node_modules" (
  echo Installing Worker dependencies...
  pushd "%PROJECT_ROOT%" || exit /b 1
  npm install
  set "NPM_INSTALL_EXIT=%ERRORLEVEL%"
  popd
  if not "%NPM_INSTALL_EXIT%"=="0" exit /b %NPM_INSTALL_EXIT%
)

pushd "%PROJECT_ROOT%" || exit /b 1

if defined CLOUDFLARE_API_TOKEN (
  echo Using CLOUDFLARE_API_TOKEN for Wrangler authentication.
) else (
  npx wrangler whoami >nul 2>&1
  if errorlevel 1 (
    echo Cloudflare auth not found. Starting Wrangler login...
    npx wrangler login
    if errorlevel 1 (
      popd
      exit /b 1
    )
  )
)

echo Deploying to Cloudflare...
npm run deploy
set "DEPLOY_EXIT=%ERRORLEVEL%"
if not "%DEPLOY_EXIT%"=="0" (
  popd
  exit /b %DEPLOY_EXIT%
)

if defined WORKER_ROUTE (
  echo Updating Worker triggers with route: %WORKER_ROUTE%
  npx wrangler triggers deploy --route "%WORKER_ROUTE%"
  set "TRIGGER_EXIT=%ERRORLEVEL%"
  if not "%TRIGGER_EXIT%"=="0" (
    popd
    exit /b %TRIGGER_EXIT%
  )
)

popd
echo Deployment complete.
exit /b 0

:usage
echo Usage: %~nx0 ^<branch-name^>
echo.
echo Deploys Cloudflare Worker + Container using local repo branch content.
echo.
echo Optional env vars ^(can be set in .env^):
echo   SHOPPORTAL_SOURCE_DIR   Override local source repo path.
echo   SHOPPORTAL_SOURCE_ENV_FILE  Override source .env path.
echo   XDG_CONFIG_HOME         Override Wrangler config/log path.
echo   CLOUDFLARE_API_TOKEN    API token for non-interactive deploys.
echo   WORKER_ROUTE            Optional route pattern to attach ^(example.com/*^).
exit /b 1

:require_cmd
where "%~1" >nul 2>&1
if errorlevel 1 (
  echo Error: required command not found: %~1
  exit /b 1
)
exit /b 0

:load_env
for /f "usebackq tokens=1* delims==" %%A in ("%~1") do (
  if not "%%~A"=="" (
    echo %%~A | findstr /r /b /c:"#" >nul
    if errorlevel 1 set "%%~A=%%~B"
  )
)
exit /b 0
