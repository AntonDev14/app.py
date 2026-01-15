# =====================================================
# CONFIGURACION INICIAL
# =====================================================
$ScriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$LCMExe = "C:\Test\INFO\LCM_ERS\LCM1_ERS_x64.exe"
$LogFile = Join-Path $ScriptRoot "HW_Diagnostic.log"
$RespuestaFile = Join-Path $ScriptRoot "respuesta.bat"
$GenealogyFile = Join-Path "C:\Test" "respsvr1.bat"
$UEFIVarTool = "C:\Test\RD\BIOS\SMBIOS\UEFIVariableTool.exe"

# Inicializar log (sobrescribe cada ejecucion)
"" | Out-File -FilePath $LogFile -Encoding UTF8 -Force

function WriteLog {
    param ($Message, [string]$Level="INFO")
    $line = "[{0}] [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level, $Message
    Add-Content -Path $LogFile -Value $line
    Write-Host $line
}

WriteLog "Inicio de verificacion de genealogia y manufactura"

# =====================================================
# FUNCION: Validar modo manufactura
# =====================================================
function TestManufactureMode {
    WriteLog "Validando modo manufactura..."
    & $UEFIVarTool -g "{EBA1A9D2-BF4D-4736-B680-B36AFB4DD65B}" CurrentMfciPolicy | find /i "0000000000000100" | Out-Null
    if ($LASTEXITCODE -eq 0) {
        WriteLog "Modo manufactura ya activado"
        return $true
    } else {
        WriteLog "Modo manufactura no activado"
        return $false
    }
}

# =====================================================
# OBTENCION DE HARDWARE REAL
# =====================================================
$Bios      = Get-CimInstance Win32_BIOS
$System    = Get-CimInstance Win32_ComputerSystem
$BaseBoard = Get-CimInstance Win32_BaseBoard
$Memory    = Get-CimInstance Win32_PhysicalMemory

# Detectar SSD
$SSDSizeGB = $null
try {
    $PhysicalDisk = Get-PhysicalDisk | Where-Object { $_.MediaType -in ('SSD','NVMe') } | Select-Object -First 1
    if ($PhysicalDisk) { $SSDSizeGB = [math]::Round($PhysicalDisk.Size / 1GB) }
} catch {}
if (-not $SSDSizeGB) {
    $Disk = Get-CimInstance Win32_DiskDrive | Select-Object -First 1
    if ($Disk -and $Disk.Size) { $SSDSizeGB = [math]::Round($Disk.Size / 1GB) }
}

$RealData = @{
    SN      = $Bios.SerialNumber.Trim()
    MBSN    = $BaseBoard.SerialNumber.Trim()
    MODEL   = $System.Model.Trim()
    SKU     = $System.SystemSKUNumber
    SSDSize = $SSDSizeGB
    MEMSize = [math]::Round( ($Memory.Capacity | Measure-Object -Sum).Sum / 1GB )
}

WriteLog "Datos reales capturados: $($RealData | Out-String)"

# =====================================================
# FUNCION: Validar SN en estaciones
# =====================================================
$Stations = @(
    "Tablet-Download_1_1",
    "Tablet-Download_1_51",
    "Tablet-Download_1_101",
    "SUT_FunctionalTest-ST01",
    "SUT_FunctionalTest2-ST06",
    "SUT_FunctionalTest3-ST06",
    "Tablet-Download_2_1"
)

function ValidateSN ($SN) {
    $Valid = $false
    $StationFound = $null
    foreach ($station in $Stations) {
        WriteLog "Verificando SN $SN en estacion $station"
        & $LCMExe -st $station -sn $SN -ro online /ATS > $RespuestaFile
        if (Test-Path $RespuestaFile) {
            $lastLine = Get-Content $RespuestaFile | Select-Object -Last 1
            if ($lastLine -match "true") {
                $Valid = $true
                $StationFound = $station
                WriteLog "SN valido encontrado en estacion $station"
                break
            }
        }
    }
    return @{Valid=$Valid; Station=$StationFound}
}

$SNCheck = ValidateSN $RealData.SN
$UserSN = $null
if (-not $SNCheck.Valid) {
    WriteLog "SN no valido, se solicitara ingreso al usuario"
    $UserSN = Read-Host "Ingrese el serial correcto"
    $RealData.SN = $UserSN
}

# =====================================================
# DETERMINAR RUTA DE DESBLOQUEO SEGUN TERMINACION SN
# =====================================================
$SNEnd = $RealData.SN.Substring($RealData.SN.Length - 2,2).ToUpper()
switch ($SNEnd) {
    "3F" { $DevFfUnlockPath = "C:\tools\mfgUnlock\Scripts\DevFfUnlock.cmd" }
    "GX" { $DevFfUnlockPath = "C:\tools\mfgUnlock\Yilan\DevMfgUnlock.cmd" }
    default { $DevFfUnlockPath = $null; WriteLog "Terminacion SN desconocida, no se puede definir ruta desbloqueo" "ERROR" }
}

# =====================================================
# ACTIVAR MODO MANUFACTURA SI NO ESTA
# =====================================================
if (-not (TestManufactureMode)) {
    if ($DevFfUnlockPath -and (Test-Path $DevFfUnlockPath)) {
        WriteLog "Ejecutando desbloqueo de manufactura..."
        & $DevFfUnlockPath
    } else {
        WriteLog "No se encontro script de desbloqueo" "ERROR"
    }
} else {
    WriteLog "Se omite desbloqueo, ya esta activo"
}

# =====================================================
# GRABAR SN EN BIOS SI FUE INGRESADO MANUAL
# =====================================================
if ($UserSN) {
    $ProgramBB = "C:\Test\RD\BIOS\SMBIOS\ProgramBBSerialNumber.cmd"
    if (Test-Path $ProgramBB) {
        WriteLog "Grabando SN en BIOS..."
        & $ProgramBB -s $RealData.SN
    } else {
        WriteLog "No se encontro ProgramBBSerialNumber.cmd" "ERROR"
    }
}

# =====================================================
# CORRECCION DE MBSN SI NO COINCIDE
# =====================================================
$cmdGTW = "& `"$LCMExe`" -st Tablet-Download_1_1 -sn $($RealData.SN) -ro online /GTW > `"$GenealogyFile`""
Invoke-Expression $cmdGTW
$GenealogyTemp = @{}
Get-Content $GenealogyFile | ForEach-Object {
    if ($_ -match '^\s*SET\s+(.+?)=(.*)$') {
        $key   = $matches[1].Trim().ToUpper()
        $value = $matches[2].Trim()
        $GenealogyTemp[$key] = $value
    }
}

if ($RealData.MBSN -ne $GenealogyTemp.MBSN) {
    WriteLog "MBSN no coincide, corrigiendo..."
    & $LCMExe -st Tablet-Download_1_51 -sn $RealData.SN -ro online /GTW > $GenealogyFile
    $ProgramMB = "C:\Test\RD\BIOS\SMBIOS\ProgramMBSerialNumber.cmd"
    if (Test-Path $ProgramMB) {
        WriteLog "Grabando MBSN..."
        $MBSNValue = $GenealogyTemp.MBSN
        Set-Content -Path "\MBSN.cmd" -Value $MBSNValue -NoNewline
        & $ProgramMB "\MBSN.cmd"
        WriteLog "Reinicio requerido despues de correccion"
        #Restart-Computer -Force
    } else {
        WriteLog "No se encontro ProgramMBSerialNumber.cmd" "ERROR"
    }
}

# =====================================================
# GENERAR RESPSVR1.BAT FINAL Y COMPARACION
# =====================================================
& $LCMExe -st Tablet-Download_1_1 -sn $RealData.SN -ro online /GTW >> $GenealogyFile
Add-Content -Path $GenealogyFile -Value "SET SN=$($RealData.SN)"
Add-Content -Path $GenealogyFile -Value "SET MBSN=$($RealData.MBSN)"
WriteLog "Archivo respsvr1.bat final generado"

# Parsear para comparacion
$Genealogy = @{}
Get-Content $GenealogyFile | ForEach-Object {
    if ($_ -match '^\s*SET\s+(.+?)=(.*)$') {
        $key   = $matches[1].Trim().ToUpper()
        $value = $matches[2].Trim()
        $Genealogy[$key] = $value
    }
}

# Normalizar SSD
function NormalizeValue { param ($Value) if ($null -eq $Value) { return $null }; return $Value.ToString().ToUpper().Replace("G","").Trim() }
function ConvertSSDCommercial {
    param ($SizeGB)

    if ($null -eq $SizeGB) { return $null }

    # Forzar conversion a numero
    $numericSize = [int]($SizeGB -replace '[^0-9]', '')

    $versions = @(64,128,256,512,1024,2048)

    $closestVersion = $versions |
        Sort-Object { [math]::Abs($_ - $numericSize) } |
        Select-Object -First 1

    return ($closestVersion.ToString() + "G")
}

$RealData["SSDCommercial"] = ConvertSSDCommercial $RealData.SSDSize
WriteLog "Version comercial SSD detectada: $($RealData.SSDCommercial)"

# Comparacion final
function CompareField {
    param ($FieldName, $RealValue, $GeneValue)
    if ($null -eq $GeneValue -or $GeneValue -eq "" -or $GeneValue -eq "NULL") {
        WriteLog "$FieldName no definido en genealogia" "WARN"
        return
    }
    $R = NormalizeValue $RealValue
    $G = NormalizeValue $GeneValue
    if ($R -eq $G) {
        WriteLog "$FieldName MATCH (Real=$R | Genealogy=$G)"
    } else {
        WriteLog "$FieldName MISMATCH (Real=$R | Genealogy=$G)" "ERROR"
    }
}

WriteLog "Iniciando comparacion HW vs genealogia"
CompareField "SerialNumber"      $RealData.SN      $Genealogy.SN
CompareField "MotherboardSN"     $RealData.MBSN    $Genealogy.MBSN
CompareField "Model"             $RealData.MODEL   $Genealogy.MODEL
CompareField "SKU"               $RealData.SKU     $Genealogy.SKU
CompareField "SSDCommercial"     $RealData.SSDCommercial $Genealogy.SSDSIZE
CompareField "RAMSize(GB)"       $RealData.MEMSize $Genealogy.MEMSIZE

WriteLog "Proceso de verificacion finalizado"
