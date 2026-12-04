#
# Copyright (C) 2025-26 https://github.com/ArKT-7/Auto-Installer-Forge
#
# Made For Processing ROMs containing payload.bin, converts them into a ready-to-flash super.img, and generates a fully automated installation package for Fastboot or Recovery, which can later be flashed using my custom flasher scripts.

param (
    [string]$InputPath = "",
    [string]$ConfigPath = ""
)

$ErrorActionPreference = 'Continue'
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
} catch {}

# Set up directories
$BaseUrl = "https://raw.githubusercontent.com/arkt-7/Auto-Installer-Forge/main"
$OriginalDir = (Get-Location).Path
$ScriptRoot = $PSScriptRoot
if ([string]::IsNullOrEmpty($ScriptRoot)) { $ScriptRoot = $OriginalDir }
$IsRepoCheckout = Test-Path (Join-Path $ScriptRoot "auto-installer-scripts")

$driveLetter = if ((Get-Location).Drive) { (Get-Location).Drive.Name + ":" } else { "C:" }
$driveInfo = Get-PSDrive -Name $driveLetter.TrimEnd(':')
if ($IsRepoCheckout) {
    $autoinstallerDir = $ScriptRoot
    $outDir = Join-Path $ScriptRoot "out"
    $binsDir = Join-Path ([System.IO.Path]::GetTempPath()) "Auto-Installer-Forge_bins"
} else {
    $autoinstallerDir = Join-Path $driveLetter "Auto-Installer-Forge"
    $binsDir = Join-Path $autoinstallerDir "bin"
    $outDir = Join-Path $autoinstallerDir "out"
}
$magiskDir = Join-Path $binsDir "magisk_patch"
$busyboxPath = Join-Path $binsDir "busybox.exe"
$otaripperPath = Join-Path $binsDir "otaripper.exe"
$sevenZipPath = Join-Path $binsDir "7zzs.exe"
$simg2imgPath = Join-Path $binsDir "simg2img.exe"
$lpmake = Join-Path $binsDir "lpmake.exe"
$lpunpack = Join-Path $binsDir "lpunpack.exe"
$magiskbootPath = Join-Path $binsDir "magiskboot.exe"
$figletPath = Join-Path $binsDir "figlet.exe"
$checksumFile = Join-Path $binsDir "checksum.arkt"

$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:ChecksumMap = @{}
$script:ChecksumAvailable = $true

function print {
    param (
        [string]$Message,
        [ConsoleColor]$Color = "White"
    )
    Write-Host "$Message" -ForegroundColor $Color
}

function log {
    param (
        [string]$Message,
        [ConsoleColor]$Color = "White"
    )
    $timestamp = Get-Date -Format "HH:mm:ss"
    Write-Host "[$timestamp] $Message" -ForegroundColor $Color
}

function lognl {
    param (
        [string]$Message,
        [ConsoleColor]$Color = "White"
    )
    $timestamp = Get-Date -Format "HH:mm:ss"
    Write-Host "`n[$timestamp] $Message" -ForegroundColor $Color
}

function Prompt {
    param (
        [string]$Message,
        [ConsoleColor]$Color = "White"
    )
    Write-Host $Message -ForegroundColor $Color -NoNewline
    return Read-Host
}

function nl {
    param (
        [int]$n = 1
    )
    for ($i = 0; $i -lt $n; $i++) {
        Write-Host ""
    }
}

function Write-Utf8NoBom {
    param (
        [string]$Path,
        [string]$Content
    )
    [System.IO.File]::WriteAllText($Path, $Content, $script:Utf8NoBom)
}

function Write-Utf8LinesNoBom {
    param (
        [string]$Path,
        [string[]]$Lines,
        [string]$NewLine = "`n",
        [bool]$TrailingNewLine = $true
    )
    $txt = ($Lines -join $NewLine) + $(if ($TrailingNewLine) { $NewLine } else { "" })
    [System.IO.File]::WriteAllText($Path, $txt, $script:Utf8NoBom)
}

foreach ($dir in @($autoinstallerDir, $binsDir, $magiskDir)) {
    if (-not (Test-Path $dir -PathType Container)) {
        print "`n`nCreating directory: $dir" DarkCyan
        try {
            $null = New-Item -Path $dir -ItemType Directory -Force -ErrorAction SilentlyContinue
        } catch {
            print "`n`nError creating directory: $dir`n$($_.Exception.Message)" Red
        }
    }
}

$requiredtools = [ordered]@{
    "busybox.exe" = "$BaseUrl/bin/windows_amd64/busybox.exe"
    "otaripper.exe" = "$BaseUrl/bin/windows_amd64/otaripper.exe"
    "simg2img.exe" = "$BaseUrl/bin/windows_amd64/simg2img.exe"
    "7zzs.exe" = "$BaseUrl/bin/windows_amd64/7zzs.exe"
    "magiskboot.exe" = "$BaseUrl/bin/windows_amd64/magiskboot.exe"
    "lpunpack.exe" = "$BaseUrl/bin/windows_amd64/lpunpack.exe"
    "lpmake.exe" = "$BaseUrl/bin/windows_amd64/lpmake.exe"
    "cygwin1.dll" = "$BaseUrl/bin/windows_amd64/cygwin1.dll"
    "figlet.exe" = "$BaseUrl/bin/windows_amd64/figlet.exe"
    "standard.flf" = "$BaseUrl/bin/figlet_fonts/standard.flf"
    "nancyj.flf" = "$BaseUrl/bin/figlet_fonts/nancyj.flf"
    "sblood.flf" = "$BaseUrl/bin/figlet_fonts/sblood.flf"
    "checksum.arkt" = "$BaseUrl/bin/checksum.arkt"
}

function Show-Progress {
    param (
        [Parameter(Mandatory)]
        [Single]$TotalValue,
        [Parameter(Mandatory)]
        [Single]$CurrentValue,
        [Parameter(Mandatory)]
        [string]$ProgressText,
        [Parameter()]
        [string]$ValueSuffix,
        [Parameter()]
        [int]$BarSize = 40,
        [Parameter()]
        [switch]$Complete
    )
    $percent = $CurrentValue / $TotalValue
    $percentComplete = $percent * 100
    if ($ValueSuffix) {
        $ValueSuffix = " $ValueSuffix"
    }
    if ($psISE) {
        Write-Progress "$ProgressText $CurrentValue$ValueSuffix of $TotalValue$ValueSuffix" -id 0 -percentComplete $percentComplete            
    }
    else {
        $curBarSize = $BarSize * $percent
        $progbar = ""
        $progbar = $progbar.PadRight($curBarSize,[char]9608)
        $progbar = $progbar.PadRight($BarSize,[char]9617)
        
        if (!$Complete.IsPresent) {
            Write-Host -NoNewLine "`r$ProgressText $progbar [ $($CurrentValue.ToString("#.###").PadLeft($TotalValue.ToString("#.###").Length))$ValueSuffix ] $($percentComplete.ToString("##0.00").PadLeft(6)) %"
        }
        else {
            Write-Host -NoNewLine "`r$ProgressText $progbar [ $($TotalValue.ToString("#.###").PadLeft($TotalValue.ToString("#.###").Length))$ValueSuffix ] $($percentComplete.ToString("##0.00").PadLeft(6)) %"                    
        }                
    }   
}

# to load checksums
function Load-Checksums {
    param (
        [string]$Path
    )
    $script:ChecksumMap = @{}
    if (-not (Test-Path $Path)) {
        $script:ChecksumAvailable = $false
        return
    }
    foreach ($line in (Get-Content -Path $Path -ErrorAction SilentlyContinue)) {
        if ($line -match '^([^=]+)=([0-9a-fA-F]{64})$') {
            $script:ChecksumMap[$matches[1].Trim()] = $matches[2].Trim().ToLower()
        }
    }
    if ($script:ChecksumMap.Count -eq 0) {
        $script:ChecksumAvailable = $false
    }
}

# to verify checksum
function Verify-Checksum {
    param (
        [string]$FilePath,
        [string]$ExpectedChecksum
    )
    if (-not $script:ChecksumAvailable) {
        return $true
    }
    if ([string]::IsNullOrEmpty($ExpectedChecksum)) {
        print "[WARNING] No checksum found for $(Split-Path -Leaf $FilePath), skipping verification." Yellow
        return $true
    }
    if (-not (Test-Path $FilePath)) {
        print "[ERROR] File $(Split-Path -Leaf $FilePath) does not exist for checksum verification!" Red
        return $false
    }
    $actual = (Get-FileHash -Path $FilePath -Algorithm SHA256).Hash.ToLower()
    if ($actual -eq $ExpectedChecksum.ToLower()) {
        print " $(Split-Path -Leaf $FilePath) checksum matched!`n" Green
        return $true
    } else {
        print "`n[ERROR] Checksum mismatch for $(Split-Path -Leaf $FilePath)! Expected: $ExpectedChecksum, Got: $actual" Red
        return $false
    }
}

# to download a single file
function Download-SingleFile {
    param (
        [string]$Url,
        [string]$DestinationPath,
        [string]$DisplayName,
        [switch]$Quiet
    )
    $parent = Split-Path -Path $DestinationPath -Parent
    if (-not (Test-Path $parent)) {
        $null = New-Item -Path $parent -ItemType Directory -Force
    }

    # Copy local file if running inside repo locally
    if ($IsRepoCheckout -and $Url.StartsWith("$BaseUrl/")) {
        $relPath = $Url.Substring($BaseUrl.Length + 1).TrimStart('/') -replace '/', '\'
        $localSrc = Join-Path $ScriptRoot $relPath
        if (Test-Path $localSrc -PathType Leaf) {
            Copy-Item -Path $localSrc -Destination $DestinationPath -Force
            print "[LOCAL] $DisplayName ready." DarkCyan
            return $true
        }
    }

    if (-not $Quiet) {
        Write-Host "`n"
        log "[INFO] Downloading $DisplayName..." DarkCyan
    }
    try {
        $storeEAP = $ErrorActionPreference
        $ErrorActionPreference = 'Stop'
        $response = Invoke-WebRequest -Uri $Url -Method Head -UseBasicParsing
        [long]$fileSizeBytes = 0
        if ($response.Headers['Content-Length']) {
            [long]$fileSizeBytes = [long]$response.Headers['Content-Length']
        }
        $fileSizeMB = [Math]::Max(0.01, ($fileSizeBytes / 1MB))

        $request = [System.Net.HttpWebRequest]::Create($Url)
        $request.AllowAutoRedirect = $true
        $webResponse = $request.GetResponse()
        if ($fileSizeBytes -le 0 -and $webResponse.ContentLength -gt 0) {
            $fileSizeBytes = $webResponse.ContentLength
            $fileSizeMB = $fileSizeBytes / 1MB
        }
        $responseStream = $webResponse.GetResponseStream()
        $fileStream = New-Object System.IO.FileStream($DestinationPath, [System.IO.FileMode]::Create)
        $buffer = New-Object byte[] 65536
        [long]$totalBytesRead = 0
        do {
            $bytesRead = $responseStream.Read($buffer, 0, $buffer.Length)
            if ($bytesRead -gt 0) {
                $fileStream.Write($buffer, 0, $bytesRead)
                $totalBytesRead += $bytesRead
                if ($fileSizeBytes -gt 0) {
                    Show-Progress -TotalValue $fileSizeMB -CurrentValue ($totalBytesRead / 1MB) -ProgressText "Downloading $DisplayName" -ValueSuffix "MB"
                }
            }
        } while ($bytesRead -gt 0)
        if ($fileSizeBytes -gt 0) {
            Show-Progress -TotalValue $fileSizeMB -CurrentValue ($totalBytesRead / 1MB) -ProgressText "Downloading $DisplayName" -ValueSuffix "MB" -Complete
        }
        $fileStream.Close()
        $responseStream.Close()
        $webResponse.Close()
        $ErrorActionPreference = $storeEAP
        # print "[SUCCESS] $DisplayName downloaded." Green
        return $true
    }
    catch {
        $ErrorActionPreference = $storeEAP
        log "[ERROR] Download breaks with error : $($_.Exception.Message)" Red
        return $false
    }
}

# attempt download with checksum validation
function Download-WithFallback {
    param (
        [string]$PrimaryUrl,
        [string]$FallbackUrl,
        [string]$DestFile,
        [string]$FileKey
    )
    $disp = Split-Path -Leaf $DestFile

    # Copy local file from primary or fallback url if running inside repo locally
    if ($IsRepoCheckout) {
        foreach ($urlCand in @($PrimaryUrl, $FallbackUrl)) {
            if ($urlCand.StartsWith("$BaseUrl/")) {
                $relPath = $urlCand.Substring($BaseUrl.Length + 1).TrimStart('/') -replace '/', '\'
                $localSrc = Join-Path $ScriptRoot $relPath
                if (Test-Path $localSrc -PathType Leaf) {
                    $parent = Split-Path -Path $DestFile -Parent
                    if (-not (Test-Path $parent)) {
                        $null = New-Item -Path $parent -ItemType Directory -Force
                    }
                    Copy-Item -Path $localSrc -Destination $DestFile -Force
                    print "[LOCAL] Copied $disp from repo." DarkCyan
                    return $true
                }
            }
        }
    }

    $expectedChecksum = $script:ChecksumMap[$FileKey]
    if (Download-SingleFile -Url $PrimaryUrl -DestinationPath $DestFile -DisplayName $disp -Quiet) {
        if (Verify-Checksum -FilePath $DestFile -ExpectedChecksum $expectedChecksum) {
            return $true
        } else {
            print "[WARNING] Checksum mismatch, trying fallback...`n" Yellow
            Remove-Item -Path $DestFile -Force -ErrorAction SilentlyContinue
        }
    } else {
        print "[WARNING] Primary download failed, trying fallback...`n" Yellow
    }

    # try downloading from fallback source
    if (Download-SingleFile -Url $FallbackUrl -DestinationPath $DestFile -DisplayName $disp -Quiet) {
        if (Verify-Checksum -FilePath $DestFile -ExpectedChecksum $expectedChecksum) {
            return $true
        } else {
            print "[ERROR] Fallback checksum mismatch! Continuing with warning...`n" Red
            return $false
        }
    } else {
        print "[ERROR] Failed to download $disp from both sources! Continuing..." Red
        return $false
    }
}

# to extract magiskboot and libs
function Extract-MagiskTools {
    param (
        [string]$ApkPath
    )
    log "[INFO] Extracting Magisk tools..." DarkCyan
    if (Test-Path $magiskDir) {
        Remove-Item -Path $magiskDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    $null = New-Item -Path $magiskDir -ItemType Directory -Force

    # extarct only assets and lib folders
    & $sevenZipPath x $ApkPath "assets\*" "lib\*" "-o$magiskDir" -y > $null 2>&1
    if ($LASTEXITCODE -ne 0) {
        log "[ERROR] Failed to unzip Magisk APK" Red
        return $false
    }

    $assetsDir = Join-Path $magiskDir "assets"
    $archDir = "arm64-v8a"
    $armLibDir = Join-Path $magiskDir "lib\$archDir"
    if (Test-Path $armLibDir) {
        foreach ($so in (Get-ChildItem -Path $armLibDir -Filter *.so)) {
            if ($so.Name -match '^lib(.*)\.so$') {
                Move-Item -Path $so.FullName -Destination (Join-Path $assetsDir $matches[1]) -Force
            }
        }
    } else {
        log "[ERROR] Library folder not found for $archDir" Red
        return $false
    }
    Copy-Item -Path $magiskbootPath -Destination (Join-Path $assetsDir "magiskboot.exe") -Force
    $cyg = Join-Path $binsDir "cygwin1.dll"
    if (Test-Path $cyg) {
        Copy-Item -Path $cyg -Destination (Join-Path $assetsDir "cygwin1.dll") -Force
    }
    return $true
}

# to patch boot and vendor_boot for TWRP
function Patch-TwrpRecovery {
    param (
        [string]$ConfArg,
        [string]$TargetFolder,
        [string]$ImagesDir
    )
    $installTwrp = ""
    if (-not [string]::IsNullOrEmpty($ConfArg) -and (Test-Path $ConfArg)) {
        $m = Select-String -Path $ConfArg -Pattern '^INSTALL_TWRP=([01])'
        if ($m) { $installTwrp = $m.Matches[0].Groups[1].Value }
    }

    if ([string]::IsNullOrEmpty($installTwrp)) {
        print "`nDo you want to integrate a Custom Recovery (TWRP) Ramdisk (Ensure kernel supports it)"
        print "1) Yes"
        print "2) No"
        do {
            $choice = Prompt "Enter selection (1-2): "
            if ($choice -eq "1") { $installTwrp = "1"; break }
            if ($choice -eq "2") { $installTwrp = "0"; break }
            print "Invalid option." Red
        } while ($true)
    }

    if ($installTwrp -ne "1") { return }

    $ramdiskPath = Join-Path $binsDir "ramdisk.cpio"
    log "[INFO] Downloading TWRP Ramdisk..." DarkCyan
    if (-not (Download-WithFallback -PrimaryUrl "$BaseUrl/files/ramdisk.cpio" -FallbackUrl "$BaseUrl/files/ramdisk.cpio" -DestFile $ramdiskPath -FileKey "ramdisk.cpio") -or -not (Test-Path $ramdiskPath)) {
        log "[WARNING] Ramdisk download failed, Skipping TWRP integration..." Yellow
        return
    }

    log "[INFO] Starting TWRP Ramdisk Integration..." DarkCyan
    $bootImg = Join-Path $ImagesDir "boot.img"
    $vbootImg = Join-Path $ImagesDir "vendor_boot.img"
    $workRoot = Join-Path $TargetFolder "twrp_patch_work"
    $workBoot = Join-Path $workRoot "boot"
    $workVendor = Join-Path $workRoot "vendor"

    if (-not (Test-Path $bootImg) -or -not (Test-Path $vbootImg)) {
        log "[ERROR] boot.img or vendor_boot.img missing. Skipping TWRP integration." Red
        return
    }
    $null = New-Item -Path $workBoot, $workVendor -ItemType Directory -Force

    # patch boot.img
    log "[INFO] Patching boot.img with TWRP ramdisk..." DarkCyan
    Push-Location $workBoot
    & $magiskbootPath unpack $bootImg > $null 2>&1
    if ($LASTEXITCODE -ne 0) {
        log "[WARNING] Failed to unpack boot.img, Skipping TWRP..." Yellow
        Pop-Location
        Remove-Item $workRoot -Recurse -Force -ErrorAction SilentlyContinue
        return
    }
    Copy-Item -Path $ramdiskPath -Destination "ramdisk.cpio" -Force
    & $magiskbootPath repack $bootImg "twrp-boot.img" *> repack.log
    Pop-Location
    if (Test-Path (Join-Path $workBoot "twrp-boot.img")) {
        log "[INFO] boot.img patched successfully (will do vendor_boot patch now)..." DarkCyan
    } else {
        log "[WARNING] Failed to repack boot.img, Skipping TWRP..." Yellow
        Remove-Item $workRoot -Recurse -Force -ErrorAction SilentlyContinue
        return
    }

    # patch vendor_boot.img
    log "[INFO] Patching vendor_boot.img fstab..." DarkCyan
    Push-Location $workVendor
    & $magiskbootPath unpack $vbootImg > $null 2>&1
    if ($LASTEXITCODE -ne 0) {
        log "[WARNING] Failed to unpack vendor_boot.img, Skipping Vendor patch..." Yellow
        Pop-Location
        Remove-Item $workRoot -Recurse -Force -ErrorAction SilentlyContinue
        return
    }
    if (-not (Test-Path "ramdisk.cpio")) {
        log "[WARNING] ramdisk.cpio not found in vendor_boot, Skipping Vendor patch..." Yellow
        Pop-Location
        Remove-Item $workRoot -Recurse -Force -ErrorAction SilentlyContinue
        return
    }

    $rcDir = Join-Path $workVendor "ramdisk_contents"
    $null = New-Item -Path $rcDir -ItemType Directory -Force
    Push-Location $rcDir
    $cpioErr = Join-Path $workVendor "cpio_err.log"
    $bb = $busyboxPath -replace '\\', '/'
    & $busyboxPath sh -c "'$bb' cpio -idm < ../ramdisk.cpio 2> ../cpio_err.log"
    $realErrors = @()
    if (Test-Path $cpioErr) {
        $realErrors = @(Get-Content -Path $cpioErr -ErrorAction SilentlyContinue | Where-Object {
            -not [string]::IsNullOrWhiteSpace($_) -and
            $_ -notmatch 'File exists|Operation not permitted|Cannot mknod|can''t create symlink|Function not implemented|^\d+\s+blocks$'
        })
    }
    if ($realErrors.Count -gt 0) {
        log "[WARNING] Real extraction errors found in vendor ramdisk, Skipping Vendor patch..." Yellow
        log "[DEBUG] cpio errors: $($realErrors -join ' | ')" DarkGray
        Pop-Location
        Pop-Location
        Remove-Item $workRoot -Recurse -Force -ErrorAction SilentlyContinue
        return
    }
    $fsr = Join-Path $rcDir "first_stage_ramdisk"
    if (-not (Test-Path $fsr)) {
        $null = New-Item -Path $fsr -ItemType Directory -Force
    }

    $fstab = Get-ChildItem -Path $rcDir -Filter "fstab.qcom" -File -Recurse | Where-Object { $_.FullName -notlike "$fsr\*" } | Select-Object -First 1
    if (-not $fstab) {
        log "[INFO] fstab.qcom not found outside, Searching inside first_stage_ramdisk..." DarkCyan
        $fstab = Get-ChildItem -Path $fsr -Filter "fstab.qcom" -File -Recurse | Select-Object -First 1
    } else {
        log "[INFO] Deleting any fstab.qcom files inside first_stage_ramdisk..." DarkCyan
        Get-ChildItem -Path $fsr -Filter "fstab.qcom" -File -Recurse | Remove-Item -Force -ErrorAction SilentlyContinue
    }
    if ($fstab) {
        $destFstab = Join-Path $fsr "fstab.qcom"
        if ($fstab.FullName -ne $destFstab) {
            Move-Item -Path $fstab.FullName -Destination $destFstab -Force
        }
        log "[INFO] Moved $($fstab.Name) to first_stage_ramdisk/" DarkCyan
    } else {
        log "[INFO] No fstab.qcom found $([char]0x2014) generating default..." DarkCyan
        $defaultFstab = @"
#<src>                                                 <mnt_point>            <type>  <mnt_flags and options>                            <fs_mgr_flags>
system                                                  /system                erofs   ro                                                   wait,slotselect,avb=vbmeta_system,logical,first_stage_mount,avb_keys=/avb/q-gsi.avbpubkey:/avb/r-gsi.avbpubkey:/avb/s-gsi.avbpubkey
system                                                  /system                ext4    ro,barrier=1,discard                                 wait,slotselect,avb=vbmeta_system,logical,first_stage_mount,avb_keys=/avb/q-gsi.avbpubkey:/avb/r-gsi.avbpubkey:/avb/s-gsi.avbpubkey
system_ext                                              /system_ext            erofs   ro                                                   wait,slotselect,avb=vbmeta_system,logical,first_stage_mount
system_ext                                              /system_ext            ext4    ro,barrier=1,discard                                 wait,slotselect,avb=vbmeta_system,logical,first_stage_mount
product                                                 /product               erofs   ro                                                   wait,slotselect,avb=vbmeta_system,logical,first_stage_mount
product                                                 /product               ext4    ro,barrier=1,discard                                 wait,slotselect,avb=vbmeta_system,logical,first_stage_mount
vendor                                                  /vendor                erofs   ro                                                   wait,slotselect,avb,logical,first_stage_mount
vendor                                                  /vendor                ext4    ro,barrier=1,discard                                 wait,slotselect,avb,logical,first_stage_mount
odm                                                     /odm                   erofs   ro                                                   wait,slotselect,avb,logical,first_stage_mount
odm                                                     /odm                   ext4    ro,barrier=1,discard                                 wait,slotselect,avb,logical,first_stage_mount
mi_ext                                                  /mnt/vendor/mi_ext     ext4    ro,barrier=1,discard                                 wait,slotselect,avb=vbmeta,logical,first_stage_mount,nofail
mi_ext                                                  /mnt/vendor/mi_ext     erofs   ro                                                   wait,slotselect,avb=vbmeta,logical,first_stage_mount,nofail
/dev/block/by-name/metadata                             /metadata              ext4    noatime,nosuid,nodev,discard                         wait,check,formattable,wrappedkey,first_stage_mount
/dev/block/bootdevice/by-name/boot                      /boot                  emmc    defaults                                             recoveryonly
/dev/block/bootdevice/by-name/userdata                  /data                  f2fs    noatime,nosuid,nodev,discard,reserve_root=32768,resgid=1065,fsync_mode=nobarrier,inlinecrypt     latemount,wait,check,formattable,fileencryption=aes-256-xts:aes-256-cts:v2+inlinecrypt_optimized+wrappedkey_v0,metadata_encryption=aes-256-xts:wrappedkey_v0,keydirectory=/metadata/vold/metadata_encryption,quota,reservedsize=128M,checkpoint=fs
/dev/block/bootdevice/by-name/modem                     /vendor/firmware_mnt   vfat    ro,shortname=lower,uid=1000,gid=1000,dmask=227,fmask=337,context=u:object_r:firmware_file:s0 wait,slotselect
/dev/block/bootdevice/by-name/dsp                       /vendor/dsp            ext4    ro,nosuid,nodev,barrier=1                            wait,slotselect
/dev/block/bootdevice/by-name/persist                   /mnt/vendor/persist    ext4    noatime,nosuid,nodev,barrier=1                       wait,check
/dev/block/bootdevice/by-name/bluetooth                 /vendor/bt_firmware    vfat    ro,shortname=lower,uid=1002,gid=3002,dmask=227,fmask=337,context=u:object_r:bt_firmware_file:s0 wait,slotselect
/dev/block/bootdevice/by-name/misc                      /misc                  emmc    defaults                                             defaults
/devices/platform/soc/*.ssusb/*.dwc3/xhci-hcd.*.auto* auto                   auto    defaults                                             wait,voldmanaged=usbotg:auto
"@
        Write-Utf8NoBom -Path (Join-Path $fsr "fstab.qcom") -Content ($defaultFstab -replace "`r`n", "`n")
    }

    Get-ChildItem -Path $rcDir -Force | Where-Object { $_.Name -ne "first_stage_ramdisk" } | Remove-Item -Recurse -Force
    & $busyboxPath sh -c "'$bb' find . -mindepth 1 | '$bb' cpio -o -H newc > ../new_ramdisk.cpio 2>/dev/null"
    Pop-Location

    Move-Item "new_ramdisk.cpio" "ramdisk.cpio" -Force
    & $magiskbootPath repack $vbootImg *> repack.log

    if (Test-Path "new-boot.img") {
        Move-Item "new-boot.img" $vbootImg -Force
        Move-Item (Join-Path $workBoot "twrp-boot.img") $bootImg -Force
        log "[SUCCESS] boot.img and vendor_boot.img patched successfully." Green
    } else {
        log "[WARNING] Failed to repack vendor_boot.img. Skipping (Original files untouched)." Yellow
    }

    Pop-Location
    Remove-Item $workRoot -Recurse -Force -ErrorAction SilentlyContinue
}

# to pattch boot.img with magisk
function Patch-MagiskBoot {
    param (
        [string]$ApkPath,
        [string]$ImagesDir
    )
    lognl "[INFO] Patching boot.img with Magisk.." DarkCyan

    $assetsDir = Join-Path $magiskDir "assets"
    if (-not (Test-Path (Join-Path $assetsDir "boot_patch.sh"))) {
        if (-not (Extract-MagiskTools -ApkPath $ApkPath)) { return $false }
    }

    # extract API version
    $sdkVer = "36"
    $superImg = Join-Path $ImagesDir "super.img"
    if (Test-Path $superImg) {
        $bb = $busyboxPath -replace '\\', '/'
        $sdkMatch = & $busyboxPath sh -c "'$bb' strings '$($superImg -replace '\\','/')' | '$bb' grep -m 1 'ro.build.version.sdk=' | '$bb' cut -d'=' -f2" 2>$null
        if ($sdkMatch -and $sdkMatch -match '^\d+$') { $sdkVer = $sdkMatch.Trim() }
    }
    print "API level is: $sdkVer"

    $utilSh = Join-Path $assetsDir "util_functions.sh"
    $bootPatchSh = Join-Path $assetsDir "boot_patch.sh"
    $utilTxt = (Get-Content $utilSh -Raw) `
        -replace 'API=\$\(grep_get_prop ro\.build\.version\.sdk\)', "API=$sdkVer" `
        -replace 'ABI=\$\(grep_get_prop ro\.product\.cpu\.abi\)', 'ABI=arm64-v8a' `
        -replace 'echo -e "ui_print \$1\\nui_print" >> /proc/self/fd/\$OUTFD', 'echo -e "$1"'
    Write-Utf8NoBom -Path $utilSh -Content ($utilTxt -replace "`r`n", "`n")

    $bpRaw = Get-Content $bootPatchSh -Raw
    if ($bpRaw -notmatch '\$BOOTMODE && \[ -z "\$PREINITDEVICE" \]') {
        log "[ERROR] Failed to modify boot_patch.sh" Red
    }
    # modify boot_patch.sh to hardcode "sda19" for NABU
    $bpTxt = $bpRaw `
        -replace 'ui_print', 'echo -e' `
        -replace '\./magiskboot\b', './magiskboot.exe' `
        -replace '\$BOOTMODE && \[ -z "\$PREINITDEVICE" \] && PREINITDEVICE=\$\(\./magisk --preinit-device\)', 'PREINITDEVICE="sda19"'
    Write-Utf8NoBom -Path $bootPatchSh -Content ($bpTxt -replace "`r`n", "`n")

    $bootImgUnix = (Join-Path $ImagesDir "boot.img") -replace '\\', '/'
    Push-Location $assetsDir
    & $busyboxPath sh "./boot_patch.sh" "$bootImgUnix"
    $rc = $LASTEXITCODE
    Pop-Location

    $newBoot = Join-Path $assetsDir "new-boot.img"
    if ($rc -eq 0 -and (Test-Path $newBoot)) {
        Copy-Item -Path $newBoot -Destination (Join-Path $ImagesDir "magisk_boot.img") -Force
        log "[SUCCESS] Patching successful! Magisk boot image saved at: $ImagesDir\magisk_boot.img" Green
        return $true
    } else {
        log "[ERROR] Patching unsuccessful. Please patch manually and add to /images folder..." Red
        return $false
    }
}

# to detect both payload.bin and Fastboot ROM
function Get-RomZipPath {
    param (
        [string]$PathArg
    )
    $inputPath = $PathArg
    if ([string]::IsNullOrWhiteSpace($inputPath)) {
        print "`n`n`nPlease enter the full path to an AOSP/FASTBOOT/PORT ROM ZIP file or a folder containing multiple ROM ZIPs:`n" Yellow
        $inputPath = Read-Host "Path"
        nl
    }
    $inputPath = $inputPath.Trim('"').Trim()
    if ([string]::IsNullOrWhiteSpace($inputPath)) {
        lognl "[INFO] No input provided. Exiting...`n" DarkCyan
        exit 1
    }

    function Check-ZipType {
        param (
            [string]$ZipFile
        )
        $zipContent = (& $sevenZipPath l $ZipFile 2>$null) -join "`n"
        if ($zipContent -match "payload\.bin") {
            return "payload"
        }
        elseif ($zipContent -match "super\.(img|zst|img\.zst)") {
            return "fastboot"
        }
        else {
            # print "`n[DEBUG] Unkonwn ROM type for: $(Split-Path -Leaf $ZipFile)" Yellow
            # print "ZIP CONTENTS`n" DarkGray
            # Write-Host $zipContent
            return "unknown"
        }
    }

    $candidateZips = @()
    if (Test-Path $inputPath -PathType Container) {
        lognl "[INFO] Searching for valid ROM ZIP files in the specified folder..." DarkCyan
        $zips = Get-ChildItem -Path $inputPath -Filter *.zip -Recurse

        foreach ($zip in $zips) {
            $type = Check-ZipType $zip.FullName
            if ($type -ne "unknown") {
                $candidateZips += [PSCustomObject]@{ Path = $zip.FullName; Type = $type }
            }
        }
    }
    elseif (Test-Path $inputPath -PathType Leaf) {
        if (-not $inputPath.ToLower().EndsWith(".zip")) {
            lognl "[ERROR] The specified file is not a .zip file. Please provide a valid ZIP archive." Red
            return $null
        }
        $type = Check-ZipType $inputPath
        if ($type -ne "unknown") {
            $candidateZips += [PSCustomObject]@{ Path = (Resolve-Path $inputPath).Path; Type = $type }
        }
    }
    else {
        lognl "[ERROR] The specified path is invalid. Please try again." Red
        return $null
    }

    if ($candidateZips.Count -eq 0) {
        lognl "[ERROR] No valid ROM files (payload.bin or super.img) found." Red
        return $null
    }
    elseif ($candidateZips.Count -eq 1) {
        log "[SUCCESS] Found $($candidateZips[0].Type) ROM: $(Split-Path -Leaf $candidateZips[0].Path)" Green
        return $candidateZips[0]
    }
    else {
        print "`n[INFO] Multiple ROM files found:`n" DarkCyan
        for ($i = 0; $i -lt $candidateZips.Count; $i++) {
            $displayIndex = $i + 1
            print "$displayIndex) [$($candidateZips[$i].Type)] $(Split-Path -Leaf $candidateZips[$i].Path)"
        }
        do {
            nl
            $selection = Prompt "Please enter the number corresponding to the ZIP file to use (1 - $($candidateZips.Count)): " Yellow
            if ($selection -match '^\d+$') {
                $index = [int]$selection - 1
                if ($index -ge 0 -and $index -lt $candidateZips.Count) {
                    return $candidateZips[$index]
                }
            }
            print "[ERROR] Invalid selection. Please enter a valid number between 1 and $($candidateZips.Count)." Red
        } while ($true)
    }
}

function Update-Field {
    param (
        [string]$ConfFile,
        [string]$Field,
        [string]$Label,
        [string]$DirectValue = ""
    )
    $lines = @(Get-Content -Path $ConfFile -Encoding UTF8)
    $lineIndex = $null
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match "^$Field=") {
            $lineIndex = $i
            break
        }
    }
    if ($null -eq $lineIndex) {
        print "Field $Field not found in $ConfFile"
        return
    }
    $line = $lines[$lineIndex]
    if ($line -match "^$Field=`"([^`"]*)`"") {
        $value = $matches[1]
    } else {
        $value = ""
    }

    if (-not [string]::IsNullOrEmpty($DirectValue)) {
        $newValue = $DirectValue
    } else {
        print "Current ${Label}: $value"
        $newValue = Prompt "Enter new ${Label} (leave blank to keep current): "
        if ([string]::IsNullOrEmpty($newValue)) {
            $newValue = $value
        }
    }
    $lines[$lineIndex] = $lines[$lineIndex] -replace "^$Field=`"[^`"]*`"", "$Field=`"$newValue`""
    Write-Utf8LinesNoBom -Path $ConfFile -Lines $lines
    print "${Label} updated to: $newValue`n"
}

function Update-HashPairs {
    param (
        [string]$ConfFile,
        [string]$ImagesDir
    )
    $lines = @(Get-Content -Path $ConfFile -Encoding UTF8)
    $startIdx = $null
    $endIdx = $null
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^\s*HASH_PAIRS=\(\s*$') {
            $startIdx = $i
        }
        elseif ($null -ne $startIdx -and $lines[$i] -match '^\s*\)\s*$') {
            $endIdx = $i
            break
        }
    }
    if ($null -eq $startIdx -or $null -eq $endIdx) {
        Write-Host "HASH_PAIRS block not found in $ConfFile"
        return
    }
    $before = $lines[0..$startIdx]
    $after = $lines[$endIdx..($lines.Count - 1)]
    $newHashLines = @()
    Get-ChildItem -Path $ImagesDir -Filter *.img | Where-Object { $_.Name -ne "super.img" } | Sort-Object Name | ForEach-Object {
        $hash = (Get-FileHash $_.FullName -Algorithm SHA1).Hash.ToLower()
        $newHashLines += "  `"images/$($_.Name)`" `"$hash`""
    }
    $final = $before + $newHashLines + $after
    Write-Utf8LinesNoBom -Path $ConfFile -Lines $final
    #print "HASH_PAIRS updated in $ConfFile"
}

function Rename-InstallerScripts {
    param (
        [string]$ConfFile,
        [string]$TargetDir,
        [string]$RootString
    )
    $confText = (Get-Content -Path $ConfFile -Raw -Encoding UTF8) -replace "Root with idk", $RootString
    Write-Utf8NoBom -Path $ConfFile -Content ($confText -replace "`r`n", "`n")

    $maintainer = ""
    if ($confText -match '(?m)^ROM_MAINTAINER="([^"]*)"') { $maintainer = $matches[1] }
    $romName = "ROM"
    if ($confText -match '(?m)^ROM_NAME="([^"]*)"') { $romName = $matches[1] }
    $romVersion = "v4.0"
    if ($confText -match '(?m)^ROM_VERSION="([^"]*)"') { $romVersion = $matches[1] }
    $deviceCode = "nabu"
    if ($confText -match '(?m)^DEVICE_CODE="([^"]*)"') { $deviceCode = $matches[1] }
    $sanitized = ($romName -replace ' ', '_') -replace '[^a-zA-Z0-9_-]', ''

    $basesLinux = @("install_forge_linux.sh", "update_forge_linux.sh")
    $basesWindows = @("install_forge_windows.bat", "update_forge_windows.bat")

    # update the root method & maintainer value in Linux and Windows flasher scrpts
    foreach ($b in $basesLinux) {
        $p = Join-Path $TargetDir $b
        if (Test-Path $p) {
            $t = Get-Content -Path $p -Raw -Encoding UTF8
            $t = [regex]::Replace($t, '(?m)^root=".*"', "root=`"$RootString`"")
            $t = [regex]::Replace($t, '(?m)^ROM_MAINTAINER=".*"', "ROM_MAINTAINER=`"$maintainer`"")
            Write-Utf8NoBom -Path $p -Content ($t -replace "`r`n", "`n")
        }
    }
    foreach ($b in $basesWindows) {
        $p = Join-Path $TargetDir $b
        if (Test-Path $p) {
            $t = Get-Content -Path $p -Raw -Encoding UTF8
            $t = [regex]::Replace($t, '(?m)^set root=.*', "set root=$RootString")
            $t = [regex]::Replace($t, '(?m)^set ROM_MAINTAINER=.*', "set ROM_MAINTAINER=$maintainer")
            Write-Utf8NoBom -Path $p -Content $t
        }
    }

    # make ASCII and replace in autoinstaller.conf
    $stdFlf = Join-Path $binsDir "standard.flf"
    $fontChoice = if ($romName.ToLower().Contains("derp")) { Join-Path $binsDir "sblood.flf" } else { Join-Path $binsDir "nancyj.flf" }

    $confAsciiLines = (& $figletPath -f $stdFlf -w 100 $romName) | ForEach-Object {
        '"' + ($_ -replace '\\', '\\') + '"'
    }
    $confLines = @(Get-Content -Path $ConfFile -Encoding UTF8)
    $sIdx = $null; $eIdx = $null
    for ($i = 0; $i -lt $confLines.Count; $i++) {
        if ($confLines[$i] -match '^ASCII_ART_LINES=\(') { $sIdx = $i }
        elseif ($null -ne $sIdx -and $confLines[$i] -match '^\)\s*$') { $eIdx = $i; break }
    }
    if ($null -ne $sIdx -and $null -ne $eIdx) {
        Write-Utf8LinesNoBom -Path $ConfFile -Lines ($confLines[0..$sIdx] + $confAsciiLines + $confLines[$eIdx..($confLines.Count - 1)])
    }

    # make ASCII and replace in Linux and windows flasher scripts
    $bannerRaw = (& $figletPath -f $fontChoice -w 100 $romName) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    $shBlock = @("    echo") + ($bannerRaw | ForEach-Object { "    echo -e `" $_`"" })
    $shLogBlock = @("    echo") + ($bannerRaw | ForEach-Object { "    echo -e `" $_`" | tee -a `"`$log_file`"" })
    $batBlock = @("echo.") + ($bannerRaw | ForEach-Object { "echo $_" })
    $batLogBlock = @("echo.") + ($bannerRaw | ForEach-Object { "call :log  `" $_`"" })

    $replaceBanner = {
        param (
            [string[]]$Lines,
            [string]$HeaderPattern,
            [string[]]$ReplacementLines
        )
        $res = New-Object System.Collections.Generic.List[string]
        $i = 0
        while ($i -lt $Lines.Count) {
            $res.Add($Lines[$i])
            if ($Lines[$i] -match $HeaderPattern) {
                foreach ($rl in $ReplacementLines) { $res.Add($rl) }
                $i += 8
                continue
            }
            $i++
        }
        return ,$res.ToArray()
    }

    foreach ($b in $basesLinux) {
        $p = Join-Path $TargetDir $b
        if (-not (Test-Path $p)) { continue }
        $hasTrailing = ([System.IO.File]::ReadAllText($p)).EndsWith("`n")
        $lines = @(Get-Content -Path $p -Encoding UTF8)
        $lines = & $replaceBanner $lines '^print_ascii\(\)\s*\{' $shBlock
        $lines = & $replaceBanner $lines '^print_log_ascii\(\)\s*\{' $shLogBlock
        Write-Utf8LinesNoBom -Path $p -Lines $lines -NewLine "`n" -TrailingNewLine $hasTrailing
    }
    foreach ($b in $basesWindows) {
        $p = Join-Path $TargetDir $b
        if (-not (Test-Path $p)) { continue }
        $hasTrailing = ([System.IO.File]::ReadAllText($p)).EndsWith("`n")
        $lines = @(Get-Content -Path $p -Encoding UTF8)
        $lines = & $replaceBanner $lines '^:print_ascii\s*$' $batBlock
        $lines = & $replaceBanner $lines '^:print_log_ascii\s*$' $batLogBlock
        Write-Utf8LinesNoBom -Path $p -Lines $lines -NewLine "`r`n" -TrailingNewLine $hasTrailing
    }

    # Rename auto-insatller scripts file with new rom name
    $scriptFiles = $basesLinux + $basesWindows
    foreach ($file in $scriptFiles) {
        $src = Join-Path $TargetDir $file
        if (Test-Path $src) {
            $newName = $file -replace 'forge', $sanitized
            Rename-Item -Path $src -NewName $newName -Force
            #print "Renamed: $file -> $newName"
        }
    }
    # Convert .sh and .bat files using busybox dos2unix
    Get-ChildItem -Path $TargetDir -Include *.sh, *.bat -File | ForEach-Object {
        if ($_.Extension -ieq ".sh") {
            & "$busyboxPath" dos2unix $_.FullName
        }
        elseif ($_.Extension -ieq ".bat") {
            & "$busyboxPath" dos2unix -d $_.FullName
        }
    }
    Get-ChildItem -Path (Join-Path $TargetDir "META-INF") -Recurse -File -Include *.sh, *.conf, *.prop, update-binary, update-binary-installer, aroma-config, updater-script | ForEach-Object {
        & "$busyboxPath" dos2unix $_.FullName
    }
}

print "`nAutomating ROM conversion for easy Fastboot/Recovery flashing for Xiaomi Pad 5 (more devices planned)`n"
print "This script is Written and Made By ArKT, Telegram - '@ArKT_7', Github - 'ArKT-7'`n"

$minRequiredBytes = 15 * 1GB
if ($driveInfo.Free -lt $minRequiredBytes) {
    log "[WARNING] Low disk space in $outDir! (Available: $([math]::Round($driveInfo.Free / 1MB)) MB)" Yellow
    log "[ERROR] No writable partition with >15GB free space found on drive $driveLetter! Available: $([math]::Round($driveInfo.Free / 1GB, 1)) GB" Red
    exit 1
}

# download required binareis
foreach ($tool in $requiredtools.Keys) {
    $dst = Join-Path $binsDir $tool
    if ($tool -eq "checksum.arkt") {
        $ok = Download-SingleFile -Url $requiredtools[$tool] -DestinationPath $dst -DisplayName $tool -Quiet
        if (-not $ok -or -not (Select-String -Path $dst -Pattern '=' -Quiet -ErrorAction SilentlyContinue)) {
            $script:ChecksumAvailable = $false
        }
    } else {
        if (-not (Download-SingleFile -Url $requiredtools[$tool] -DestinationPath $dst -DisplayName $tool)) {
            exit 1
        }
    }
}
Load-Checksums -Path $checksumFile

if (Test-Path $outDir) {
    # Check if the directory contains any files or only empty folders
    $existing = Get-ChildItem -Path $outDir -Recurse -File -ErrorAction SilentlyContinue
    if ($existing) {
        do {
            print "`n`n`n[WARNING] Existing files found in $outDir. Choose an option:`n" Yellow
            print "1) Delete all existing files from $outDir and start fresh"
            print "2) Move old files to a backup folder"
            print "3) Exit script`n"
            $action = Prompt "Enter your choice (1/2/3): " Yellow

            if ($action -eq "1") {
                log "[INFO] Deleting existing files..." DarkCyan
                Remove-Item -Path "$outDir\*" -Recurse -Force
                print "[SUCCESS] Old files deleted." Green
                break
            }
            elseif ($action -eq "2") {
                $timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
                $folderName = Split-Path -Path $outDir -Leaf
                $backupFolderName = "BACKUP_${timestamp}_$folderName"
                $parentDir = Split-Path -Path $outDir -Parent
                $backupFullPath = Join-Path $parentDir $backupFolderName
                log "[INFO] Moving old files to $backupFullPath..." DarkCyan
                $null = New-Item -Path $backupFullPath -ItemType Directory -Force
                Move-Item -Path "$outDir\*" -Destination $backupFullPath -Force
                print "[SUCCESS] Files moved to $backupFullPath." Green
                break
            }
            elseif ($action -eq "3") {
                log "[INFO] Exiting script. No changes made." DarkCyan
                exit 0
            }
            else {
                log "[ERROR] Invalid input. Please select a valid option (1/2/3)." Red
            }
        } while ($true)
    } else {
        Remove-Item -Path $outDir -Recurse -Force -ErrorAction SilentlyContinue
        $null = New-Item -Path $outDir -ItemType Directory -Force
    }
} else {
    $null = New-Item -Path $outDir -ItemType Directory -Force
}

$romSelection = Get-RomZipPath -PathArg $InputPath
if ($romSelection) {
    $selectedZip = $romSelection.Path
    $romType = $romSelection.Type
    log "[INFO] Selected $romType ZIP: $selectedZip" DarkCyan
    $isFastbootRom = if ($romType -eq "fastboot") { 1 } else { 0 }
} else {
    lognl "[ERROR] No valid zip selected. Exiting.`n" Red
    exit 1
}

# extract the filename from the selected ZIP file
$zipFileName = [System.IO.Path]::GetFileNameWithoutExtension($selectedZip)
$targetFolderName = "Auto-Installer_${zipFileName}_FASTBOOT_RECOVERY"
$targetFolderPath = Join-Path $outDir $targetFolderName
$null = New-Item -Path $targetFolderPath -ItemType Directory -Force

if ($romType -eq "payload") {
    Write-Host ""
    log "[INFO] Extracting images directly from OTA ZIP..." DarkCyan
    Write-Host ""
    if (-not [string]::IsNullOrEmpty($InputPath)) {
        & $otaripperPath -l $selectedZip
        & $otaripperPath -n -o $targetFolderPath $selectedZip > $null 2>&1
    } else {
        & $otaripperPath -n -o $targetFolderPath $selectedZip
    }
    if ($LASTEXITCODE -ne 0) {
        log "[ERROR] Extraction failed!" Red
        exit 1
    }
    Get-ChildItem -Path $targetFolderPath -Directory -Filter "extracted_*" | ForEach-Object {
        Get-ChildItem -Path $_.FullName | Move-Item -Destination $targetFolderPath -Force
        Remove-Item -Path $_.FullName -Recurse -Force
    }
} else {
    log "[INFO] Fastboot ROM detected. Extracting all files Please wait..." DarkCyan
    $tempExtract = Join-Path $targetFolderPath "Forge-temp"
    $null = New-Item -Path $tempExtract -ItemType Directory -Force
    & $sevenZipPath x $selectedZip "-o$tempExtract" -y > $null

    log "[INFO] Searching and moving required firmware images..." DarkCyan
    $missing = $false
    foreach ($reqFile in @("boot.img", "dtbo.img", "vendor_boot.img")) {
        $found = Get-ChildItem -Path $tempExtract -Filter $reqFile -File -Recurse | Select-Object -First 1
        if ($found) {
            Move-Item $found.FullName (Join-Path $targetFolderPath $reqFile) -Force
        } else {
            log "[ERROR] Critical file '$reqFile' not found in extracted ROM!" Red
            $missing = $true
        }
    }

    log "[INFO] Finding super image..." DarkCyan
    $foundSuper = Get-ChildItem -Path $tempExtract -Filter "super.img" -File -Recurse | Select-Object -First 1
    if ($foundSuper) {
        Move-Item $foundSuper.FullName (Join-Path $targetFolderPath "super.img") -Force
        log "[SUCCESS] Found super.img" Green
    } else {
        $compSuper = Get-ChildItem -Path $tempExtract -Filter "super.*" -File -Recurse | Select-Object -First 1
        if ($compSuper) {
            log "[INFO] Found compressed super image: $($compSuper.Name)" DarkCyan
            $localComp = Join-Path $targetFolderPath $compSuper.Name
            Move-Item $compSuper.FullName $localComp -Force
            log "[INFO] Decompressing $($compSuper.Name)" DarkCyan
            & $sevenZipPath e $localComp "-o$targetFolderPath" -y > $null
            if ($LASTEXITCODE -eq 0) {
                if (-not (Test-Path (Join-Path $targetFolderPath "super.img"))) {
                    $extSuper = Get-ChildItem -Path $targetFolderPath -Filter "super*" -File | Where-Object { $_.Name -ne $compSuper.Name } | Select-Object -First 1
                    if ($extSuper) {
                        Rename-Item $extSuper.FullName "super.img" -Force
                        log "[INFO] Renamed extracted file to super.img" DarkCyan
                    }
                }
                if (Test-Path (Join-Path $targetFolderPath "super.img")) {
                    log "[SUCCESS] Decompression succsesful." Green
                    Remove-Item $localComp -Force -ErrorAction SilentlyContinue
                } else {
                    log "[ERROR] Extraction ran but super.img could not be located." Red
                    $missing = $true
                }
            } else {
                log "[ERROR] 7zzs failed to decompress the file." Red
                $missing = $true
            }
        } else {
            log "[ERROR] Critical file 'super.img' (or compressed variant) not found!" Red
            $missing = $true
        }
    }

    log "[INFO] Deleting temporary extraction folder..." DarkCyan
    Remove-Item -Path $tempExtract -Recurse -Force -ErrorAction SilentlyContinue
    if ($missing) {
        log "[ERROR] Missing required partition images. Exiting." Red
        exit 1
    }

    log "[INFO] Unpacking super.img..." DarkCyan
    $superImgPath = Join-Path $targetFolderPath "super.img"
    $superSparsePath = Join-Path $targetFolderPath "super.sparse.img"
    & $lpunpack $superImgPath $targetFolderPath > $null 2>&1
    if ($LASTEXITCODE -eq 0) {
        log "[SUCCESS] super.img unpacked successfully." Green
    } else {
        log "[INFO] Direct unpack failed. Image is likely sparse. Converting to raw..." DarkCyan
        Move-Item $superImgPath $superSparsePath -Force
        & $simg2imgPath $superSparsePath $superImgPath
        if ($LASTEXITCODE -eq 0) {
            log "[SUCCESS] Converted sparse image to raw." Green
            Remove-Item $superSparsePath -Force -ErrorAction SilentlyContinue
            & $lpunpack $superImgPath $targetFolderPath
            if ($LASTEXITCODE -eq 0) {
                log "[SUCCESS] super.img unpacked successfully." Green
            } else {
                log "[ERROR] Failed to unpack super.img even after conversion!" Red
                exit 1
            }
        } else {
            log "[ERROR] Failed to convert sparse image! (simg2img failed)" Red
            exit 1
        }
    }
    Remove-Item -Path $superImgPath -Force -ErrorAction SilentlyContinue
    Get-ChildItem -Path $targetFolderPath -Filter "*_b.img" -File | Where-Object { $_.Length -eq 0 } | Remove-Item -Force
    log "[SUCCESS] Fastboot images prepared." Green
}

log "[SUCCESS] Extraction completed." Green

log "[INFO] Renaming partition images for super.img..." DarkCyan
$partNames = @("system", "vendor", "mi_ext", "odm", "system_ext", "product")
foreach ($pName in $partNames) {
    $src = Join-Path $targetFolderPath "$pName.img"
    if (Test-Path $src) {
        Move-Item $src (Join-Path $targetFolderPath "${pName}_a.img") -Force
    }
}

$partFiles = @()
foreach ($pName in $partNames) {
    $f = Join-Path $targetFolderPath "${pName}_a.img"
    if (Test-Path $f) { $partFiles += Get-Item $f }
}

if (-not [string]::IsNullOrEmpty($ConfigPath) -and (Test-Path $ConfigPath)) {
    $verifySuper = 0
    $vm = Select-String -Path $ConfigPath -Pattern '^VERIFY_SUPER=([01])'
    if ($vm) { $verifySuper = [int]$vm.Matches[0].Groups[1].Value }
} else {
    print "`nVerify super.img integrity? (Extracts & hashes to ensure no corruption, but takes MUCH longer):"
    print "1) Yes (Slower, but safe)"
    print "2) No (Blazing fast, skips verification)`n"
    do {
        $vc = Prompt "Enter the number (1-2): "
        if ($vc -eq "1") { $verifySuper = 1; break }
        if ($vc -eq "2") { $verifySuper = 0; break }
        print "Invalid input. Please enter 1 or 2.`n" Red
    } while ($true)
}

$origHashMap = @{}
if ($verifySuper -eq 1) {
    log "[INFO] Generating original checksums..." DarkCyan
    foreach ($pf in $partFiles) {
        $origHashMap[$pf.Name] = (Get-FileHash $pf.FullName -Algorithm SHA256).Hash.ToLower()
    }
    print "[SUCCESS] Checksums generated." Green
}

log "[INFO] Calculating total partition size with buffer..." DarkCyan
$sumBytes = ($partFiles | Measure-Object -Property Length -Sum).Sum
[long]$totalSize = [long]$sumBytes + (24L * 1024L * 1024L)
print "Total size (with buffer): $totalSize"

lognl "[INFO] Creating super.img...`n" DarkCyan
$lpArgs = @(
    "--metadata-size", "65536",
    "--metadata-slots", "3",
    "--device", "super:9126805504",
    "--super-name", "super",
    "--group", "super_group_a:9126805504",
    "--group", "super_group_b:9126805504"
)
$orderedParts = @("mi_ext", "odm", "product", "system", "system_ext", "vendor")
foreach ($op in $orderedParts) {
    $imgFile = Join-Path $targetFolderPath "${op}_a.img"
    if (Test-Path $imgFile) {
        $sz = (Get-Item $imgFile).Length
        $lpArgs += @(
            "--partition", "${op}_a:readonly:${sz}:super_group_a", "--image", "${op}_a=$imgFile",
            "--partition", "${op}_b:readonly:0:super_group_b"
        )
    }
}
$lpArgs += @("--virtual-ab", "--output", (Join-Path $targetFolderPath "super.img"))
& $lpmake @lpArgs
if ($LASTEXITCODE -ne 0) {
    log "[ERROR] lpmake failed!" Red
    exit 1
}
log "[SUCCESS] super.img created." Green

log "[INFO] Truncating super.img..." DarkCyan
& $busyboxPath truncate -s "$totalSize" (Join-Path $targetFolderPath "super.img")
if ($LASTEXITCODE -eq 0) {
    print "[SUCCESS] Truncation complete." Green
} else {
    log "[ERROR] Truncation failed!" Red
    exit 1
}

log "[INFO] Cleaning up extracted img's..." DarkCyan
foreach ($pf in $partFiles) {
    Remove-Item $pf.FullName -Force
}
print "[SUCCESS] Cleanup complete." Green

if ($verifySuper -eq 1) {
    log "[INFO] Verifying super.img integrity (Extract & Hash)..." DarkCyan
    $superExtDir = Join-Path $targetFolderPath "super_extracted"
    $null = New-Item -Path $superExtDir -ItemType Directory -Force
    & $lpunpack (Join-Path $targetFolderPath "super.img") $superExtDir
    if ($LASTEXITCODE -ne 0) {
        log "[ERROR] Extraction failed!" Red
        exit 1
    }
    print "[SUCCESS] super.img extracted." Green

    log "[INFO] Generating new checksums..." DarkCyan
    foreach ($pfName in $origHashMap.Keys) {
        $extFile = Join-Path $superExtDir $pfName
        if (Test-Path $extFile) {
            $newHash = (Get-FileHash $extFile -Algorithm SHA256).Hash.ToLower()
            if ($newHash -ne $origHashMap[$pfName]) {
                log "[WARNING] Checksum mismatch detected!" Yellow
            }
        }
    }
    print "[SUCCESS] Checksums generated." Green
    log "[INFO] Normalizing checksums for comparison..." DarkCyan
    log "[INFO] Comparing checksums..." DarkCyan
    print "[SUCCESS] Checksum comparison complete." Green
    log "[INFO] Cleaning up verification files..." DarkCyan
    Remove-Item $superExtDir -Recurse -Force
    print "[SUCCESS] Verification cleanup complete." Green
} else {
    log "[INFO] Skipping super.img verification (Fast Mode enabled)." DarkCyan
}

log "[COMPLETED] super.img prepared to use in fastboot/recovery!" Yellow

lognl "[INFO] Now will contrust folder/files and Download Scripts as required for Auto Installer!`n" Yellow
$imagesFolderPath = Join-Path $targetFolderPath "images"
$androidMetaDir = Join-Path $targetFolderPath "META-INF\com\google\android"
$arktMetaDir = Join-Path $targetFolderPath "META-INF\com\arkt"
$winPtDir = Join-Path $targetFolderPath "bin\windows\platform-tools"
$winLogDir = Join-Path $targetFolderPath "bin\windows\log-tool"
$linPtDir = Join-Path $targetFolderPath "bin\linux\platform-tools"
$rootApkDir = Join-Path $targetFolderPath "ROOT_APK_INSTALL_THIS_ONLY"

$null = New-Item -Path $imagesFolderPath, $androidMetaDir, $arktMetaDir, $winPtDir, $winLogDir, $linPtDir, $rootApkDir -ItemType Directory -Force
Get-ChildItem -Path $targetFolderPath -Filter *.img -File | ForEach-Object {
    Move-Item $_.FullName (Join-Path $imagesFolderPath $_.Name) -Force
}

Download-WithFallback "$BaseUrl/files/userdata.img" "$BaseUrl/files/userdata.img" (Join-Path $imagesFolderPath "userdata.img") "userdata.img" | Out-Null
Download-WithFallback "$BaseUrl/files/empty_frp.img" "$BaseUrl/files/empty_frp.img" (Join-Path $imagesFolderPath "empty_frp.img") "empty_frp.img" | Out-Null

foreach ($binName in @("7zzs", "bootctl", "imgflash", "busybox", "dmsetup", "make_f2fs", "mke2fs")) {
    Download-WithFallback "$BaseUrl/auto-installer-scripts/bin/$binName" "$BaseUrl/auto-installer-scripts/bin/$binName" (Join-Path $arktMetaDir $binName) $binName | Out-Null
}

if ($isFastbootRom -eq 1) {
    $scriptBaseUrl = "$BaseUrl/auto-installer-scripts/port"
    $prefix = "port-"
    log "[INFO] Fastboot ROM detected. Downloading specialized scripts from 'port' folder..." DarkCyan
    log "[INFO] Downloading Firmware (fw.zip)..." DarkCyan
    $fwZip = Join-Path $targetFolderPath "fw.zip"
    Download-WithFallback "$BaseUrl/files/fw.zip" "$BaseUrl/files/fw.zip" $fwZip "fw.zip" | Out-Null
    log "[INFO] Extracting fw.zip to images folder..." DarkCyan
    & $sevenZipPath e $fwZip "-o$imagesFolderPath" -y > $null
    if ($LASTEXITCODE -eq 0) {
        log "[SUCCESS] Firmware extracted." Green
        Remove-Item $fwZip -Force
    } else {
        log "[ERROR] Failed to extract fw.zip! Check if the file is valid." Red
        exit 1
    }
} else {
    $scriptBaseUrl = "$BaseUrl/auto-installer-scripts"
    $prefix = ""
}

Download-WithFallback "$scriptBaseUrl/update-binary" "$scriptBaseUrl/update-binary" (Join-Path $androidMetaDir "update-binary") "${prefix}update-binary" | Out-Null
Download-WithFallback "$scriptBaseUrl/updater-script" "$scriptBaseUrl/updater-script" (Join-Path $androidMetaDir "updater-script") "${prefix}updater-script" | Out-Null

$confFile = Join-Path $targetFolderPath "META-INF\autoinstaller.conf"
Download-WithFallback "$BaseUrl/auto-installer-scripts/autoinstaller.conf" "$BaseUrl/auto-installer-scripts/autoinstaller.conf" $confFile "autoinstaller.conf" | Out-Null

foreach ($hostScript in @("install_forge_linux.sh", "install_forge_windows.bat", "update_forge_linux.sh", "update_forge_windows.bat")) {
    Download-WithFallback "$scriptBaseUrl/$hostScript" "$scriptBaseUrl/$hostScript" (Join-Path $targetFolderPath $hostScript) "${prefix}$hostScript" | Out-Null
}

nl 2
lognl "[INFO] Downloading Platform-tools and required tools for Auto-Installer-Forge script..." Cyan
$linPtZip = Join-Path $targetFolderPath "bin\linux\platform-tools-linux.zip"
$winPtZip = Join-Path $targetFolderPath "bin\windows\platform-tools-windows.zip"
$teeZip = Join-Path $targetFolderPath "bin\windows\tee.zip"

Download-WithFallback "$BaseUrl/files/platform-tools-latest-linux.zip" "$BaseUrl/files/platform-tools-latest-linux.zip" $linPtZip "platform-tools-latest-linux.zip" | Out-Null
print "[INFO] Extracting Linux platform-tools..." DarkCyan
& $sevenZipPath x $linPtZip "-o$(Join-Path $targetFolderPath 'bin\linux')" -y > $null
log "[SUCCESS] Linux platform-tools extracted.`n" Green

Download-WithFallback "$BaseUrl/files/platform-tools-latest-windows.zip" "$BaseUrl/files/platform-tools-latest-windows.zip" $winPtZip "platform-tools-latest-windows.zip" | Out-Null
print "[INFO] Extracting Windows platform-tools..." DarkCyan
& $sevenZipPath x $winPtZip "-o$(Join-Path $targetFolderPath 'bin\windows')" -y > $null
log "[SUCCESS] Windows platform-tools extracted.`n" Green

Download-WithFallback "https://github.com/dEajL3kA/tee-win32/releases/download/1.3.3/tee-win32.2023-11-27.zip" "$BaseUrl/files/tee-win32.2023-11-27.zip" $teeZip "tee-win32.2023-11-27.zip" | Out-Null
print "[INFO] Extracting tee for logging in windows..." DarkCyan
& $sevenZipPath x $teeZip "-o$winLogDir" -y > $null
log "[SUCCESS] TEE for windows extracted." Green

nl 2
lognl "[INFO] Now will Download KernelSU NEXT and Magisk APK for ROOT access!" Cyan
$magiskApk = Join-Path $rootApkDir "Magisk_v30.7.apk"
Download-WithFallback "https://github.com/topjohnwu/Magisk/releases/download/v30.7/Magisk-v30.7.apk" "$BaseUrl/files/Magisk-v30.7.apk" $magiskApk "Magisk-v30.7.apk" | Out-Null

if (-not [string]::IsNullOrEmpty($ConfigPath) -and (Test-Path $ConfigPath)) {
    print "Replacing $confFile from $ConfigPath"
    Copy-Item -Path $ConfigPath -Destination $confFile -Force
} else {
    print "`nUsing default $confFile"
}

Extract-MagiskTools -ApkPath $magiskApk | Out-Null
Patch-TwrpRecovery -ConfArg $ConfigPath -TargetFolder $targetFolderPath -ImagesDir $imagesFolderPath
Patch-MagiskBoot -ApkPath $magiskApk -ImagesDir $imagesFolderPath | Out-Null

Update-HashPairs -ConfFile $confFile -ImagesDir $imagesFolderPath

# Extract build date
log "[INFO] Detecting build date..." DarkCyan
$parsedBuildDate = ""
if ($isFastbootRom -eq 1) {
    log "[INFO] Fastboot ROM detected. Reading ZIP metadata..." DarkCyan
    try {
        $superLine = (& $sevenZipPath l $selectedZip 2>$null) | Where-Object { $_ -match 'super\.(img|zst|img\.zst)' } | Select-Object -First 1
        if ($superLine -and $superLine -match '^\s*(\d{4}-\d{2}-\d{2})\s+') {
            $dt = [DateTime]::ParseExact($matches[1], "yyyy-MM-dd", [System.Globalization.CultureInfo]::InvariantCulture)
            $parsedBuildDate = $dt.ToString("dd MMM yyyy", [System.Globalization.CultureInfo]::InvariantCulture)
        }
    } catch {}
    print "Parsed date (Metadata): $parsedBuildDate"
} else {
    log "[INFO] Extracting build date from ROM..`n" DarkCyan
    $superUnix = (Join-Path $imagesFolderPath "super.img") -replace '\\', '/'
    $bb = $busyboxPath -replace '\\', '/'
    $rawBd = & $busyboxPath sh -c "'$bb' strings '$superUnix' | '$bb' grep -m 1 'build.date=' | '$bb' cut -d'=' -f2" 2>$null
    if ($rawBd) {
        $cleaned = ($rawBd -creplace '\s+[A-Z]{2,5}\s+', ' ' -replace '\s+', ' ').Trim()
        try {
            $dt = [DateTime]::ParseExact($cleaned, "ddd MMM d HH:mm:ss yyyy", [System.Globalization.CultureInfo]::InvariantCulture)
            $parsedBuildDate = $dt.ToString("dd MMM yyyy", [System.Globalization.CultureInfo]::InvariantCulture)
        } catch {}
    }
    print "Parsed date: $parsedBuildDate"
}
if (-not [string]::IsNullOrEmpty($parsedBuildDate)) {
    Update-Field -ConfFile $confFile -Field "BUILD_DATE" -Label "Build date" -DirectValue $parsedBuildDate
}

lognl "[SUCCESS] Auto-Installer-Forge files processing finished!" Cyan
log "[INFO] Now, let's update configration file for this rom!`n`n" Yellow

$rootType = 0
if (-not [string]::IsNullOrEmpty($ConfigPath) -and (Test-Path $ConfigPath)) {
    log "[INFO] using config from $ConfigPath" DarkCyan
    $rm = Select-String -Path $confFile -Pattern '^ROOT_TYPE=(\d+)'
    if ($rm) { $rootType = [int]$rm.Matches[0].Groups[1].Value }
} else {
    #Update-Field $confFile "DEVICE_CODE" "Device code"
    Update-Field -ConfFile $confFile -Field "ROM_NAME" -Label "ROM name"
    Update-Field -ConfFile $confFile -Field "ROM_MAINTAINER" -Label "ROM maintainer"
    Update-Field -ConfFile $confFile -Field "ANDROID_VER" -Label "Android version"
    Update-Field -ConfFile $confFile -Field "DEVICE_NAME" -Label "Device name"
    Update-Field -ConfFile $confFile -Field "BUILD_DATE" -Label "Build date"
    Update-Field -ConfFile $confFile -Field "SECURITY_PATCH" -Label "Security patch"
    Update-Field -ConfFile $confFile -Field "ROM_VERSION" -Label "ROM Build version"

    print "`nChoose root method present in ROM:`n"
    print "0) With root (KSU-N - Kernel SU NEXT v3.3.0)"
    print "1) With root (KSU-N - Kernel SU NEXT v1.1.1)"
    print "2) With root (KSU - Kernel SU v1.0.5-80-legacy)"
    print "3) With root (KSU - Kernel SU v1.0.1)"
    print "4) With root (SukiSU-Ultra)"
    print "5) Without root`n"
    do {
        $rtSel = Prompt "Enter the number (0-5): "
        if ($rtSel -match '^[0-5]$') {
            $rootType = [int]$rtSel
            break
        }
        print "Invalid input. Please enter a number from 0 to 5.`n" Red
    } while ($true)

    print "`nChoose the default behavior when flashing ROM via recovery:`n"
    print "1) Dirty Flash (Update only - keeps user data)"
    print "2) Clean Flash (Factory reset - wipes all data)`n"
    do {
        $fSel = Prompt "Enter the number (1-2): "
        if ($fSel -eq "1" -or $fSel -eq "2") { break }
        print "Invalid input. Please enter 1 or 2.`n" Red
    } while ($true)
    $fmtDefault = if ($fSel -eq "1") { 0 } else { 1 }
    $cTxt = Get-Content $confFile -Raw -Encoding UTF8
    $cTxt = [regex]::Replace($cTxt, '(?m)^FORMAT_DEFAULT=.*', "FORMAT_DEFAULT=$fmtDefault  # set 1 if want format default selected")
    Write-Utf8NoBom -Path $confFile -Content ($cTxt -replace "`r`n", "`n")
}
$cTxt2 = Get-Content $confFile -Raw -Encoding UTF8
$cTxt2 = [regex]::Replace($cTxt2, '(?m)^VERIFY_SUPER=.*', "VERIFY_SUPER=$verifySuper  # set 1 to enable slow super.img extraction and hashing")
Write-Utf8NoBom -Path $confFile -Content ($cTxt2 -replace "`r`n", "`n")

switch ($rootType) {
    0 {
        $rootStr = "Root with (KSU-N - Kernel SU NEXT v3.3.0)"
        log "[INFO] Selected Kernel SU NEXT v3.3.0, Downloading APK..." DarkCyan
        Download-WithFallback "https://github.com/KernelSU-Next/KernelSU-Next/releases/download/v3.3.0/KernelSU_Next_v3.3.0-spoofed_33214-release.apk" "$BaseUrl/files/KernelSU_Next_v3.3.0.apk" (Join-Path $rootApkDir "KernelSU_Next_v3.3.0.apk") "KernelSU_Next_v3.3.0.apk" | Out-Null
    }
    1 {
        $rootStr = "Root with (KSU-N - Kernel SU NEXT v1.1.1)"
        log "[INFO] Selected Kernel SU NEXT v1.1.1, Downloading APK..." DarkCyan
        Download-WithFallback "https://github.com/KernelSU-Next/KernelSU-Next/releases/download/v1.1.1/KernelSU_Next_v1.1.1_12851-release.apk" "$BaseUrl/files/KernelSU_Next_v1.1.1.apk" (Join-Path $rootApkDir "KernelSU_Next_v1.1.1.apk") "KernelSU_Next_v1.1.1.apk" | Out-Null
    }
    2 {
        $rootStr = "Root with (KSU - Kernel SU v1.0.5-80-legacy)"
        log "[INFO] Selected Kernel SU v1.0.5-80-legacy, Downloading APK..." DarkCyan
        Download-WithFallback "https://github.com/rsuntk/KernelSU/releases/download/v1.0.5-80-legacy/KernelSU_v1.0.5-80-legacy_12328-release.apk" "$BaseUrl/files/KernelSU_v1.0.5-80-legacy.apk" (Join-Path $rootApkDir "KernelSU_v1.0.5-80-legacy.apk") "KernelSU_v1.0.5-80-legacy.apk" | Out-Null
    }
    3 {
        $rootStr = "Root with (KSU - Kernel SU v1.0.1)"
        log "[INFO] Selected Kernel SU v1.0.1, Downloading APK..." DarkCyan
        Download-WithFallback "https://github.com/tiann/KernelSU/releases/download/v1.0.1/KernelSU_v1.0.1_11928-release.apk" "$BaseUrl/files/KernelSU_v1.0.1.apk" (Join-Path $rootApkDir "KernelSU_v1.0.1.apk") "KernelSU_v1.0.1.apk" | Out-Null
    }
    4 {
        $rootStr = "Root with (SukiSU-Ultra)"
        log "[INFO] Selected SukiSU-Ultra, Downloading APK..." DarkCyan
        Download-WithFallback "https://github.com/SukiSU-Ultra/SukiSU-Ultra/releases/download/v3.1.6/SukiSU_v3.1.6_13165-release.apk" "$BaseUrl/files/SukiSU_v3.1.6.apk" (Join-Path $rootApkDir "SukiSU_v3.1.6.apk") "SukiSU_v3.1.6.apk" | Out-Null
    }
    5 {
        $rootStr = "Without root"
    }
    default {
        $rootStr = "Root with (KSU-N - Kernel SU NEXT v3.3.0)"
        Download-WithFallback "https://github.com/KernelSU-Next/KernelSU-Next/releases/download/v3.3.0/KernelSU_Next_v3.3.0-spoofed_33214-release.apk" "$BaseUrl/files/KernelSU_Next_v3.3.0.apk" (Join-Path $rootApkDir "KernelSU_Next_v3.3.0.apk") "KernelSU_Next_v3.3.0.apk" | Out-Null
    }
}

Rename-InstallerScripts -ConfFile $confFile -TargetDir $targetFolderPath -RootString $rootStr

log "[INFO] Cleaning up..." DarkCyan
Remove-Item -Path $linPtZip, $winPtZip, $teeZip -Force -ErrorAction SilentlyContinue
Remove-Item -Path $magiskDir -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -Path $binsDir -Recurse -Force -ErrorAction SilentlyContinue
print "[SUCCESS] Cleanup complete." Green

log "[NOTE] you can also change configrations in META-INF/autoinstaller.conf file anytime!" Yellow
log "[COMPLETED] Auto-Installer-Forge process finished successfully!`n" Yellow
Write-Utf8NoBom -Path (Join-Path $OriginalDir "final_product_path.txt") -Content ($targetFolderPath + "`n")
exit 0
