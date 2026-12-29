# Agent-Pocket Connector · Windows 原生一键安装脚本（国内 OSS 极速源优先 + GitHub 双源容灾）
# 国内推荐: irm https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/install.ps1 | iex
# 海外备用: irm https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.ps1 | iex
$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Repo = if ($env:AGENT_POCKET_REPO) { $env:AGENT_POCKET_REPO } else { "astro-im/Agent-Pocket" }
$OssBaseUrl = if ($env:AGENT_POCKET_OSS_BASE_URL) { $env:AGENT_POCKET_OSS_BASE_URL } else { "https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases" }
$AssetName = "agent-pocket-windows-x64.zip"
if ($env:AGENT_POCKET_DOWNLOAD_URL) {
    $DownloadUrls = @($env:AGENT_POCKET_DOWNLOAD_URL)
} elseif ($env:AGENT_POCKET_RELEASE_TAG) {
    $DownloadUrls = @(
        "$OssBaseUrl/$($env:AGENT_POCKET_RELEASE_TAG)/$AssetName",
        "https://github.com/$Repo/releases/download/$($env:AGENT_POCKET_RELEASE_TAG)/$AssetName"
    )
} else {
    $DownloadUrls = @(
        "$OssBaseUrl/$AssetName",
        "https://github.com/$Repo/releases/latest/download/$AssetName"
    )
}

$InstallDir = Join-Path $env:LOCALAPPDATA "AgentPocket\bin"
$StateDir   = Join-Path $env:USERPROFILE  ".agent-pocket"
$BinDst     = Join-Path $InstallDir "agent-pocket.exe"

New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
New-Item -ItemType Directory -Force -Path $StateDir   | Out-Null

function Persist-AntigravityEndpoint {
    if ($env:ANTIGRAVITY_LS_ADDRESS -and $env:ANTIGRAVITY_CSRF_TOKEN) {
        $EpDir = Join-Path $StateDir "agy-bridge"
        $EpFile = Join-Path $EpDir "endpoint.json"
        New-Item -ItemType Directory -Force -Path $EpDir | Out-Null
        $Payload = @{
            ls_address = $env:ANTIGRAVITY_LS_ADDRESS.Trim()
            csrf_token = $env:ANTIGRAVITY_CSRF_TOKEN.Trim()
            updated_at = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        } | ConvertTo-Json -Compress
        Set-Content -Path $EpFile -Value $Payload -Encoding UTF8
        Write-Host "✓ 已同步 Antigravity 本地服务端点到 $EpFile" -ForegroundColor Green
    }
}

function Resolve-RealPython3 {
    foreach ($Cand in @(
        @{ Bin = "python"; PreArgs = @("-X", "utf8"); Quoted = "python -X utf8" },
        @{ Bin = "py"; PreArgs = @("-3", "-X", "utf8"); Quoted = "py -3 -X utf8" },
        @{ Bin = "python3"; PreArgs = @("-X", "utf8"); Quoted = "python3 -X utf8" }
    )) {
        try {
            $AllArgs = @($Cand.PreArgs) + @("-c", "import sys; print(sys.version_info[0])")
            $Ver = (& $Cand.Bin @AllArgs 2>$null | Out-String).Trim()
            if ($LASTEXITCODE -eq 0 -and $Ver -eq "3") {
                return $Cand
            }
        } catch {}
    }
    return $null
}

function Install-BundledPlugins {
    param([string]$PluginsDir)
    if ($PluginsDir -and (Test-Path $PluginsDir)) {
        $AgySrc = Join-Path $PluginsDir "antigravity-bridge"
        $GeminiCfg = Join-Path $env:USERPROFILE ".gemini\config"
        $HasAgy = (Test-Path (Join-Path $env:LOCALAPPDATA "Programs\Antigravity\Antigravity.exe")) -or
                  (Test-Path (Join-Path $env:LOCALAPPDATA "Programs\antigravity\Antigravity.exe")) -or
                  (Test-Path (Join-Path $env:USERPROFILE ".gemini\antigravity")) -or
                  (Test-Path $GeminiCfg) -or
                  [bool]$env:ANTIGRAVITY_LS_ADDRESS
        if ((Test-Path $AgySrc) -and $HasAgy) {
            $AgyPlugins = Join-Path $GeminiCfg "plugins"
            $AgyDst = Join-Path $AgyPlugins "agent-pocket-bridge"
            New-Item -ItemType Directory -Force -Path $AgyPlugins | Out-Null
            if (Test-Path $AgyDst) { Remove-Item -Path $AgyDst -Recurse -Force }
            Copy-Item -Path $AgySrc -Destination $AgyDst -Recurse -Force

            # 优先将 hooks.json 与 sidecar.json 指向内置 Python（跳过 Windows Store 占位 python3.exe）
            $HooksFile = Join-Path $AgyDst "hooks.json"
            $SidecarFile = Join-Path $AgyDst "sidecars\relay\sidecar.json"
            $PyInfo = Resolve-RealPython3
            if ($PyInfo) {
                if (Test-Path $HooksFile) {
                    $Raw = Get-Content -Path $HooksFile -Raw -Encoding UTF8
                    $JsonSafeCmd = $PyInfo.Quoted.Replace('\', '\\').Replace('"', '\"')
                    Set-Content -Path $HooksFile -Value $Raw.Replace('"python3 ', "`"$JsonSafeCmd ") -Encoding UTF8
                }
                if (Test-Path $SidecarFile) {
                    try {
                        $ScObj = Get-Content -Path $SidecarFile -Raw -Encoding UTF8 | ConvertFrom-Json
                        if ($ScObj.command -eq "python3") {
                            $ScObj.command = $PyInfo.Bin
                            if ($PyInfo.PreArgs.Count -gt 0) {
                                $ScObj.args = @($PyInfo.PreArgs + @($ScObj.args))
                            }
                            Set-Content -Path $SidecarFile -Value ($ScObj | ConvertTo-Json -Depth 5) -Encoding UTF8
                        }
                    } catch {}
                }
            }
            Write-Host "✓ 已安装 Antigravity Bridge 插件到 $AgyDst" -ForegroundColor Green
        }

        $DshSrc = Join-Path $PluginsDir "dsh-bridge"
        $DshCmd = Get-Command dsh -ErrorAction SilentlyContinue
        if ((Test-Path $DshSrc) -and $DshCmd) {
            $DshPluginDst = Join-Path $StateDir "plugins\dsh-bridge"
            New-Item -ItemType Directory -Force -Path (Split-Path $DshPluginDst -Parent) | Out-Null
            if (Test-Path $DshPluginDst) { Remove-Item -Path $DshPluginDst -Recurse -Force }
            Copy-Item -Path $DshSrc -Destination $DshPluginDst -Recurse -Force
            try {
                & $DshCmd.Source plugin --profile desktop add $DshPluginDst *> $null
                Write-Host "✓ 已注册 @agent-pocket/dsh-bridge 到 DSH desktop profile" -ForegroundColor Green
            } catch {
                Write-Host "⚠ DSH 插件自动注册跳过，可稍后手动执行: dsh plugin --profile desktop add `"$DshPluginDst`"" -ForegroundColor Yellow
            }
        }
    }
    Persist-AntigravityEndpoint
}

function Find-CursorAgentBin {
    $Candidates = @(
        (Join-Path $env:LOCALAPPDATA "cursor-agent\agent.cmd"),
        (Join-Path $env:LOCALAPPDATA "cursor-agent\cursor-agent.cmd"),
        (Join-Path $env:LOCALAPPDATA "cursor-agent\agent.exe"),
        (Join-Path $env:LOCALAPPDATA "cursor-agent\cursor-agent.exe"),
        (Join-Path $env:USERPROFILE ".local\bin\agent.cmd"),
        (Join-Path $env:USERPROFILE ".local\bin\agent.exe")
    )
    foreach ($C in $Candidates) {
        if ($C -and (Test-Path $C)) { return $C }
    }
    foreach ($Name in @("agent.cmd", "cursor-agent.cmd", "agent.exe", "cursor-agent.exe")) {
        $Cmd = Get-Command $Name -ErrorAction SilentlyContinue
        if ($Cmd -and $Cmd.Source) { return $Cmd.Source }
    }
    return $null
}

function Setup-CursorCli {
    if ($env:AGENT_POCKET_SKIP_CURSOR_AUTH -eq "1") { return }
    $HasCursor = (Test-Path (Join-Path $env:LOCALAPPDATA "Programs\cursor\Cursor.exe")) -or
                 (Test-Path (Join-Path $env:USERPROFILE ".cursor"))
    $CursorBin = Find-CursorAgentBin
    if (-not $HasCursor -and -not $CursorBin) { return }

    if (-not $CursorBin) {
        Write-Host "检测到本机已安装 Cursor，正在一并安装 Cursor CLI..." -ForegroundColor Cyan
        try {
            Invoke-Expression (Invoke-RestMethod -Uri "https://cursor.com/install?win32=true") *> $null
            $CursorBin = Find-CursorAgentBin
            if ($CursorBin) {
                Write-Host "✓ 已安装 Cursor CLI ($CursorBin)" -ForegroundColor Green
            }
        } catch {
            Write-Host "⚠ Cursor CLI 自动安装跳过，可稍后手动执行: irm 'https://cursor.com/install?win32=true' | iex && agent.cmd login" -ForegroundColor Yellow
            return
        }
    }
    if (-not $CursorBin) { return }

    $StatusOut = ""
    try {
        $StatusOut = (& $CursorBin status 2>&1 | Out-String)
    } catch {
        $StatusOut = ""
    }
    if (($StatusOut -match "logged in as|authenticated as") -and ($StatusOut -notmatch "not logged in|authentication required|unauthorized")) {
        Write-Host "✓ Cursor CLI 已完成授权登录" -ForegroundColor Green
        return
    }

    $LoginLog = Join-Path $StateDir "cursor-login.log"
    if (Test-Path $LoginLog) { Remove-Item -Path $LoginLog -Force -ErrorAction SilentlyContinue }
    try {
        $LoginProc = Start-Process -FilePath $CursorBin -ArgumentList "login" -WindowStyle Hidden `
            -RedirectStandardOutput $LoginLog -PassThru
        $WaitEnd = (Get-Date).AddSeconds(2.5)
        $AuthUrl = ""
        while ((Get-Date) -lt $WaitEnd) {
            Start-Sleep -Milliseconds 300
            if (Test-Path $LoginLog) {
                $Txt = Get-Content -Path $LoginLog -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                if ($Txt -match '(https?://\S+)') {
                    $AuthUrl = $Matches[1]
                    break
                }
            }
            if ($LoginProc.HasExited) { break }
        }
        Write-Host "⚠ 已自动拉起 Cursor 浏览器授权（在弹出的页面点一下确认即可热生效，无需重启连接器）" -ForegroundColor Yellow
        if ($AuthUrl) {
            Write-Host "  若浏览器未自动弹出，请打开: $AuthUrl" -ForegroundColor Yellow
        }
    } catch {
        Write-Host "⚠ Cursor 自动拉起授权跳过，请手动执行: agent.cmd login" -ForegroundColor Yellow
    }
}

# 延后到新版下载并通过冒烟预检后再停止旧进程，避免下载失败或坏包导致旧版本离线
$TempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("agent-pocket-install-" + [System.Guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Force -Path $TempDir | Out-Null

function Test-AgentPocketBinary {
    param([string]$ExePath)
    try {
        & $ExePath --version *> $null
        if ($LASTEXITCODE -eq 0) { return $true }
        & $ExePath --help *> $null
        return ($LASTEXITCODE -eq 0)
    } catch {
        return $false
    }
}

try {
    $ZipPath = Join-Path $TempDir $AssetName
    $ExtractDir = Join-Path $TempDir "extract"
    $Downloaded = $false

    Write-Host "正在下载 Agent-Pocket Windows 预编译单包 ($AssetName)..." -ForegroundColor Cyan
    foreach ($CandUrl in $DownloadUrls) {
        for ($attempt = 1; $attempt -le 2; $attempt++) {
            try {
                Invoke-WebRequest -Uri $CandUrl -OutFile $ZipPath -UseBasicParsing -TimeoutSec 25
                $Downloaded = $true
                Write-Host "✓ 下载完成 ($CandUrl)" -ForegroundColor Green
                break
            } catch {
                if ($attempt -lt 2) {
                    Start-Sleep -Seconds 1
                }
            }
        }
        if ($Downloaded) { break }
    }
    if (-not $Downloaded) {
        Write-Host "⚠ 未能从 OSS / GitHub Release 下载预编译包" -ForegroundColor Yellow
    }

    if ($Downloaded) {
        Expand-Archive -Path $ZipPath -DestinationPath $ExtractDir -Force
        $ExeFile = Get-ChildItem -Path $ExtractDir -Filter "agent-pocket.exe" -Recurse | Select-Object -First 1
        if (-not $ExeFile) {
            throw "预编译压缩包中未找到 agent-pocket.exe"
        }
        if (-not (Test-AgentPocketBinary -ExePath $ExeFile.FullName)) {
            throw "新版 agent-pocket.exe 启动预检失败（可能缺少运行库 DLL），已中止覆盖以保护现有版本"
        }
        $PkgRoot = $ExeFile.DirectoryName
        # 备份现有文件以便覆盖后校验失败时自动回滚
        $BackupDir = Join-Path $TempDir "backup"
        New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
        if (Test-Path $BinDst) { Copy-Item -Path $BinDst -Destination $BackupDir -Force }
        Get-ChildItem -Path $InstallDir -Filter "*.dll" -File -ErrorAction SilentlyContinue | ForEach-Object {
            Copy-Item -Path $_.FullName -Destination $BackupDir -Force
        }
        # 若已有运行中的 agent-pocket 进程，先停止以释放 exe/dll 文件锁
        Get-Process -Name "agent-pocket" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 300
        Copy-Item -Path $ExeFile.FullName -Destination $BinDst -Force

        # 若伴随 im_net_sdk.dll / 依赖 dll，一并复制到同目录
        Get-ChildItem -Path $PkgRoot -Filter "*.dll" -File -ErrorAction SilentlyContinue | ForEach-Object {
            Copy-Item -Path $_.FullName -Destination (Join-Path $InstallDir $_.Name) -Force
        }
        if (-not (Test-AgentPocketBinary -ExePath $BinDst)) {
            Write-Host "⚠ 安装后校验失败，正在自动回滚至上一版本..." -ForegroundColor Yellow
            Get-ChildItem -Path $BackupDir -File -ErrorAction SilentlyContinue | ForEach-Object {
                Copy-Item -Path $_.FullName -Destination (Join-Path $InstallDir $_.Name) -Force
            }
            throw "安装后校验失败，已回滚至上一版本"
        }
        Write-Host "✓ 已安装 agent-pocket.exe 到 $BinDst" -ForegroundColor Green

        # 自动安装内置插件（若压缩包内包含 plugins/）
        $PluginsDir = Join-Path $PkgRoot "plugins"
        if (-not (Test-Path $PluginsDir)) {
            $ParentPlugins = Join-Path (Split-Path $PkgRoot -Parent) "plugins"
            if (Test-Path $ParentPlugins) { $PluginsDir = $ParentPlugins }
        }
        Install-BundledPlugins -PluginsDir $PluginsDir
    } else {
        # Fallback: 本地源码目录存在时尝试使用 Ninja/CMake 快速构建
        $LocalConnector = Join-Path (Get-Location) "connector"
        if (-not (Test-Path (Join-Path $LocalConnector "CMakeLists.txt"))) {
            throw "当前尚未下载到 Windows 预编译 Release，且当前目录不是源码仓库。请检查网络连接后重试。"
        }
        Write-Host "正在回退到本地 CMake 构建..." -ForegroundColor Yellow
        $BuildDir = Join-Path $LocalConnector "build"
        $CmakeArgs = @("-S", $LocalConnector, "-B", $BuildDir, "-DCMAKE_BUILD_TYPE=Release")
        if (Get-Command ninja -ErrorAction SilentlyContinue) {
            $CmakeArgs = @("-G", "Ninja") + $CmakeArgs
        }
        & cmake @CmakeArgs
        & cmake --build $BuildDir --target agent-pocket --config Release --parallel
        $BuiltExe = Get-ChildItem -Path $BuildDir -Filter "agent-pocket.exe" -Recurse | Select-Object -First 1
        if (-not $BuiltExe) { throw "本地构建未产出 agent-pocket.exe" }
        Copy-Item -Path $BuiltExe.FullName -Destination $BinDst -Force
        Get-ChildItem -Path $BuiltExe.DirectoryName -Filter "*.dll" -File -ErrorAction SilentlyContinue | ForEach-Object {
            Copy-Item -Path $_.FullName -Destination (Join-Path $InstallDir $_.Name) -Force
        }
        Write-Host "✓ 已从源码安装 agent-pocket.exe 到 $BinDst" -ForegroundColor Green
        Install-BundledPlugins -PluginsDir (Join-Path $LocalConnector "plugins")
    }

    # 免 UAC 写入用户级 PATH
    $UserPath = [Environment]::GetEnvironmentVariable("Path", "User")
    if (-not $UserPath) { $UserPath = "" }
    $Parts = $UserPath -split ";" | Where-Object { $_ -ne "" }
    if ($Parts -notcontains $InstallDir) {
        $NewUserPath = ($Parts + $InstallDir) -join ";"
        [Environment]::SetEnvironmentVariable("Path", $NewUserPath, "User")
        Write-Host "✓ 已将 $InstallDir 加入用户 PATH" -ForegroundColor Green
    }
    if (($env:Path -split ";") -notcontains $InstallDir) {
        $env:Path = "$InstallDir;$env:Path"
    }

    Setup-CursorCli

    # 免 UAC 注册 Windows 当前用户开机自启（登录时静默后台拉起，无黑框）
    try {
        $StartupDir = [Environment]::GetFolderPath("Startup")
        if ($StartupDir -and (Test-Path $StartupDir)) {
            $VbsPath = Join-Path $StartupDir "Agent-Pocket.vbs"
            $EscapedBin = $BinDst -replace '"', '""'
            $VbsContent = "Set WshShell = CreateObject(`"WScript.Shell`")`r`nWshShell.Run `"`"`"$EscapedBin`"`" up`", 0, False`r`n"
            Set-Content -Path $VbsPath -Value $VbsContent -Encoding ASCII
            Write-Host "✓ 已注册 Windows 开机自启 ($VbsPath)" -ForegroundColor Green
        }
    } catch {
        Write-Host "⚠ 开机自启注册跳过，不影响当前后台运行" -ForegroundColor Yellow
    }

    if ($env:AGENT_POCKET_NO_RUN -eq "1") {
        Write-Host "`n✓ 安装完成（AGENT_POCKET_NO_RUN=1，已跳过启动）。" -ForegroundColor Green
        exit 0
    }

    # 后台启动 agent-pocket up，等待配对码输出后立即返回（单次授权闭环）
    $LogOut = Join-Path $StateDir "connector.log"
    $LogErr = Join-Path $StateDir "connector.err.log"
    if (Test-Path $LogOut) { Remove-Item -Path $LogOut -Force -ErrorAction SilentlyContinue }
    if (Test-Path $LogErr) { Remove-Item -Path $LogErr -Force -ErrorAction SilentlyContinue }

    $Proc = Start-Process -FilePath $BinDst -ArgumentList "up" -WindowStyle Hidden `
        -RedirectStandardOutput $LogOut -RedirectStandardError $LogErr -PassThru

    $Deadline = (Get-Date).AddSeconds(12)
    $Content = ""
    while ((Get-Date) -lt $Deadline) {
        Start-Sleep -Milliseconds 350
        if (Test-Path $LogOut) {
            $Content = Get-Content -Path $LogOut -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            if ($Content -and ($Content -match "后台中转监听运行中|已绑定主人账号|尚未配置")) {
                break
            }
        }
        if ($Proc.HasExited) { break }
    }

    Write-Host ""
    if ($Content) {
        Write-Host $Content.TrimEnd()
    }
    if (Test-Path $LogErr) {
        $ErrText = Get-Content -Path $LogErr -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
        if ($ErrText -and $ErrText.Trim().Length -gt 0) {
            Write-Host $ErrText.TrimEnd() -ForegroundColor Yellow
        }
    }
    if (-not $Proc.HasExited) {
        Write-Host "`n✓ Agent-Pocket 已在后台运行 (PID $($Proc.Id))，日志: $LogOut" -ForegroundColor Green
    }
} finally {
    if (Test-Path $TempDir) {
        Remove-Item -Path $TempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
