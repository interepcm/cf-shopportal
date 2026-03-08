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
if not "%~3"=="" goto :usage
set "BRANCH=%~1"

if "%~2"=="" (
  set "DEPLOY_TARGET=%DEPLOY_TARGET%"
  if not defined DEPLOY_TARGET set "DEPLOY_TARGET=prod"
) else (
  set "DEPLOY_TARGET=%~2"
)

if /i "%DEPLOY_TARGET%"=="prod" (
) else if /i "%DEPLOY_TARGET%"=="dev" (
) else (
  echo Error: invalid deploy target '%DEPLOY_TARGET%'. Use 'prod' or 'dev'.
  goto :usage
)

if defined WORKER_NAME (
  set "TARGET_WORKER_NAME=%WORKER_NAME%"
) else (
  if /i "%DEPLOY_TARGET%"=="dev" (
    if defined DEV_WORKER_NAME (
      set "TARGET_WORKER_NAME=%DEV_WORKER_NAME%"
    ) else (
      set "TARGET_WORKER_NAME=cf-shopportal-dev"
    )
  ) else (
    if defined PROD_WORKER_NAME (
      set "TARGET_WORKER_NAME=%PROD_WORKER_NAME%"
    ) else (
      set "TARGET_WORKER_NAME=cf-shopportal"
    )
  )
)

if /i "%DEPLOY_TARGET%"=="dev" (
  if defined DEV_WORKER_ROUTE (
    set "TARGET_WORKER_ROUTE=%DEV_WORKER_ROUTE%"
  ) else (
    set "TARGET_WORKER_ROUTE="
  )
) else (
  if defined PROD_WORKER_ROUTE (
    set "TARGET_WORKER_ROUTE=%PROD_WORKER_ROUTE%"
  ) else if defined WORKER_ROUTE (
    set "TARGET_WORKER_ROUTE=%WORKER_ROUTE%"
  ) else (
    set "TARGET_WORKER_ROUTE="
  )
)

if defined WRANGLER_ENV (
  set "TARGET_WRANGLER_ENV=%WRANGLER_ENV%"
) else (
  if /i "%DEPLOY_TARGET%"=="dev" (
    if defined DEV_WRANGLER_ENV (
      set "TARGET_WRANGLER_ENV=%DEV_WRANGLER_ENV%"
    ) else (
      set "TARGET_WRANGLER_ENV=dev"
    )
  ) else (
    if defined PROD_WRANGLER_ENV (
      set "TARGET_WRANGLER_ENV=%PROD_WRANGLER_ENV%"
    ) else (
      set "TARGET_WRANGLER_ENV="
    )
  )
)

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
echo Deploy target: %DEPLOY_TARGET%
echo Worker name: %TARGET_WORKER_NAME%
if defined TARGET_WRANGLER_ENV echo Wrangler environment: %TARGET_WRANGLER_ENV%
if /i "%DEPLOY_TARGET%"=="dev" if not defined TARGET_WORKER_ROUTE if defined WORKER_ROUTE echo Note: global WORKER_ROUTE is ignored for dev target. Set DEV_WORKER_ROUTE to attach a dev domain.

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
if defined TARGET_WRANGLER_ENV (
  npx wrangler deploy --name "%TARGET_WORKER_NAME%" --env "%TARGET_WRANGLER_ENV%"
) else (
  npx wrangler deploy --name "%TARGET_WORKER_NAME%"
)
set "DEPLOY_EXIT=%ERRORLEVEL%"
if not "%DEPLOY_EXIT%"=="0" (
  popd
  exit /b %DEPLOY_EXIT%
)

if defined TARGET_WORKER_ROUTE (
  echo Updating Worker triggers with route: %TARGET_WORKER_ROUTE%
  if defined TARGET_WRANGLER_ENV (
    npx wrangler triggers deploy --name "%TARGET_WORKER_NAME%" --route "%TARGET_WORKER_ROUTE%" --env "%TARGET_WRANGLER_ENV%"
  ) else (
    npx wrangler triggers deploy --name "%TARGET_WORKER_NAME%" --route "%TARGET_WORKER_ROUTE%"
  )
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
echo Usage: %~nx0 ^<branch-name^> [prod^|dev]
echo.
echo Deploys Cloudflare Worker + Container using local repo branch content.
echo.
echo Optional env vars ^(can be set in .env^):
echo   DEPLOY_TARGET          Deployment target when 2nd arg is omitted ^(prod^|dev, default: prod^).
echo   SHOPPORTAL_SOURCE_DIR   Override local source repo path.
echo   SHOPPORTAL_SOURCE_ENV_FILE  Override source .env path.
echo   XDG_CONFIG_HOME         Override Wrangler config/log path.
echo   CLOUDFLARE_API_TOKEN    API token for non-interactive deploys.
echo   WORKER_NAME             Explicit Worker name override.
echo   PROD_WORKER_NAME        Prod Worker name ^(default: cf-shopportal^).
echo   DEV_WORKER_NAME         Dev Worker name ^(default: cf-shopportal-dev^).
echo   WORKER_ROUTE            Route override applied for any target ^(example.com/*^).
echo   PROD_WORKER_ROUTE       Prod-only route if WORKER_ROUTE is not set.
echo   DEV_WORKER_ROUTE        Dev-only route if WORKER_ROUTE is not set.
echo   WRANGLER_ENV            Wrangler env override.
echo   PROD_WRANGLER_ENV       Prod Wrangler env if WRANGLER_ENV is not set.
echo   DEV_WRANGLER_ENV        Dev Wrangler env if WRANGLER_ENV is not set ^(default: dev^).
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
