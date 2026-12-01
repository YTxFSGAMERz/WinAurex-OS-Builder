# Remaster WinAurex_Extreme.iso with fixed WinAurexDeploy.cmd
$ErrorActionPreference = "Stop"

$repoDir = "C:\Users\Admin\Documents\GitHub\WinAurex-OS-Builder"
$isoPath = Join-Path $repoDir "WinAurex_Extreme.iso"
$newIsoPath = Join-Path $repoDir "WinAurex_Extreme_new.iso"
$stageDir = "C:\WinAurex_Stage_Final"
$mountDir = "C:\scratchdir"
$localOscdimg = Join-Path $repoDir "oscdimg.exe"
$efisys = Join-Path $repoDir "efisys_direct_raw.bin"
$deployCmd = Join-Path $repoDir "WinAurexDeploy.cmd"
$hostFindstr = "C:\Windows\System32\findstr.exe"

Write-Host "[*] Starting ISO Remaster Process..." -ForegroundColor Cyan

# 1. Clean previous staging if any
if (Test-Path $stageDir) {
    Remove-Item -Path $stageDir -Recurse -Force
}
if (Test-Path $mountDir) {
    & dism /unmount-wim /mountdir:$mountDir /discard 2>&1 | Out-Null
    Remove-Item -Path $mountDir -Recurse -Force -ErrorAction SilentlyContinue
}

# 2. Mount Source ISO ReadOnly
Write-Host "[*] Mounting source ISO..." -ForegroundColor Cyan
$mountObj = Mount-DiskImage -ImagePath $isoPath -Access ReadOnly -PassThru
$driveLetter = ($mountObj | Get-Volume).DriveLetter + ":"
Write-Host "[+] Source ISO mounted at $driveLetter" -ForegroundColor Green

# 3. Copy files to StageDir
Write-Host "[*] Copying files to $stageDir..." -ForegroundColor Cyan
New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
robocopy "$driveLetter" "$stageDir" /E /R:1 /W:1 /NFL /NDL /NP /NJH /NJS
Write-Host "[+] File copy complete." -ForegroundColor Green

# 4. Dismount Source ISO
Dismount-DiskImage -ImagePath $isoPath | Out-Null

# 5. Overwrite WinAurexDeploy.cmd in stageDir
Copy-Item $deployCmd "$stageDir\sources\WinAurexDeploy.cmd" -Force
Write-Host "[+] Updated $stageDir\sources\WinAurexDeploy.cmd" -ForegroundColor Green

# 6. Mount boot.wim (Index 2)
New-Item -ItemType Directory -Path $mountDir -Force | Out-Null
$bootWim = "$stageDir\sources\boot.wim"
Set-ItemProperty -Path $bootWim -Name IsReadOnly -Value $false -ErrorAction SilentlyContinue

Write-Host "[*] Mounting boot.wim Index 2 to $mountDir..." -ForegroundColor Cyan
& dism /English /mount-image "/imagefile:$bootWim" /index:2 "/mountdir:$mountDir"
if ($LASTEXITCODE -ne 0) { throw "Failed to mount boot.wim" }

# 7. Inject updated WinAurexDeploy.cmd and findstr.exe into boot.wim
Write-Host "[*] Injecting updated files into boot.wim..." -ForegroundColor Cyan
Copy-Item $deployCmd "$mountDir\sources\WinAurexDeploy.cmd" -Force
Copy-Item $deployCmd "$mountDir\Windows\System32\WinAurexDeploy.cmd" -Force

if (Test-Path $hostFindstr) {
    Copy-Item $hostFindstr "$mountDir\Windows\System32\findstr.exe" -Force
}

# 8. Unmount & Commit boot.wim
Write-Host "[*] Committing and unmounting boot.wim..." -ForegroundColor Cyan
& dism /unmount-image "/mountdir:$mountDir" /commit
if ($LASTEXITCODE -ne 0) { throw "Failed to commit boot.wim" }
Remove-Item -Path $mountDir -Recurse -Force -ErrorAction SilentlyContinue

# 9. Remaster ISO with oscdimg
Write-Host "[*] Remastering ISO with oscdimg..." -ForegroundColor Cyan
$bootdata = if (Test-Path $efisys) {
    "2#p0,e,b$stageDir\boot\etfsboot.com#pEF,e,b$efisys"
} else {
    "2#p0,e,b$stageDir\boot\etfsboot.com#pEF,e,b$stageDir\efi\microsoft\boot\efisys.bin"
}

if (Test-Path $newIsoPath) { Remove-Item $newIsoPath -Force }

$oscdimgArgs = "-m -o -u2 -udfver102 `"-bootdata:$bootdata`" `"$stageDir`" `"$newIsoPath`""
$p = Start-Process -FilePath $localOscdimg -ArgumentList $oscdimgArgs -NoNewWindow -Wait -PassThru
if ($p.ExitCode -ne 0) {
    throw "oscdimg failed with exit code $($p.ExitCode)"
}

Write-Host "[+] ISO compiled successfully: $newIsoPath" -ForegroundColor Green

# 10. Replace original ISO
$swapped = $false
for ($i = 0; $i -lt 30; $i++) {
    try {
        Remove-Item $isoPath -Force -ErrorAction Stop
        Move-Item -Path $newIsoPath -Destination $isoPath -Force -ErrorAction Stop
        $swapped = $true
        Write-Host "[+] Successfully updated $isoPath" -ForegroundColor Green
        break
    } catch {
        Start-Sleep -Seconds 2
    }
}

if (-not $swapped) {
    Write-Host "[!] Notice: The VM is locking $isoPath. WinAurex_Extreme_new.iso is ready." -ForegroundColor Yellow
}

# 11. Clean up staging
Remove-Item -Path $stageDir -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "[*] Cleanup finished." -ForegroundColor Cyan
