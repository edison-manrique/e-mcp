# Harness de casos de uso (Windows / PowerShell 5.1). Prueba el binario real:
# CLI (una llamada = un proceso) y el servidor MCP por stdio.
# Uso:  powershell -ExecutionPolicy Bypass -File tests\usecases.ps1
#
# Nota: frases SIN tildes a proposito (PowerShell 5.1 puede re-codificar los
# literales); el codigo acepta ambas formas.

$ErrorActionPreference = "Stop"
$exe = Join-Path $PSScriptRoot "..\zig-out\bin\mcp-crypto.exe"
if (-not (Test-Path $exe)) { Write-Host "Falta el binario: $exe (compila con zig build)"; exit 1 }

$pass = 0; $fail = 0
function Check($name, $cond) {
    if ($cond) { $script:pass++; Write-Host ("ok   " + $name) }
    else { $script:fail++; Write-Host ("FAIL " + $name) }
}
function RunCli([string[]]$a) {
    $ErrorActionPreference = "Continue"
    $o = & $exe @a 2>$null
    return ($o -join "`n")
}
function RunCliCode([string[]]$a) {
    $ErrorActionPreference = "Continue"
    $null = & $exe @a 2>$null
    return $LASTEXITCODE
}
function RunCliErr([string[]]$a) {
    $ErrorActionPreference = "Continue"
    $o = & $exe @a 2>&1
    return ($o -join "`n")
}
$OutputEncoding = New-Object System.Text.UTF8Encoding($false)
function Mcp([string[]]$lines) {
    return (($lines -join "`n") | & $exe) -join "`n"
}

$C1 = "0000000000000000000000000000000000000000000000000000000000000001"
$PK20 = "03af5a13d03a858342aea7dcc0772d66d65b83f6fa17988568cc219866a99436cc"
$FRASE = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
# Frase española del vector cero (BIP-39 es): 11x "abaco" + "abierto", construida
# por código para no depender de la codificación del fichero .ps1.
$FRASE_ES = (-join ((1..11 | ForEach-Object { "a" + [char]0x0301 + "baco " }))) + "abierto"

$tmp = Join-Path ([IO.Path]::GetTempPath()) ("mcp-crypto-test-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force $tmp | Out-Null

# ---------------- CLI: derivar ----------------
$r = RunCli @("--derivar","--clave",$C1)
Check "derivar p2pkh clave=1" ($r -like '*"p2pkh":"1BgGZ9tcN4rm9KBzDn7KprQz87SZ26SAMH"*')
Check "derivar p2wpkh clave=1" ($r -like '*"p2wpkh":"bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"*')
Check "derivar p2tr clave=1" ($r -like '*"p2tr":"bc1pmfr3p9j00pfxjh0zmgp99y8zftmd3s5pmedqhyptwy6lm87hf5sspknck9"*')
Check "derivar eth clave=1" ($r -like '*"eth":"0x7E5F4552091A69125d5DfCb7b8C2659029395Bdf"*')
Check "derivar wif comp" ($r -like '*"wif_comprimida":"KwDiBf89QgGbjEhKnhXJuH7LrciVrZi3qYjgd9M7rFU73sVHnoWn"*')
Check "derivar wif uncomp" ($r -like '*"wif_sin_comprimir":"5HpHagT65TZzG1PH3CSu63k8DbpvD8s5ip4nEB3kEsreAnchuDf"*')
Check "derivar pubkey comp" ($r -like '*"pubkey_comprimida":"0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"*')
Check "derivar decimal" ($r -like '*"clave_privada_dec":"1"*')

$r = RunCli @("--derivar","--clave","f4240")
Check "derivar hex impar f4240 = 1000000" ($r -like '*"clave_privada_dec":"1000000"*')
$r = RunCli @("--derivar","--clave","KwDiBf89QgGbjEhKnhXJuH7LrciVrZi3qYjgd9M7rFU73sVHnoWn")
Check "derivar desde WIF vuelve a clave=1" ($r -like '*"clave_privada_dec":"1"*')
$r = RunCli @("--derivar","--clave","0x0000000000000000000000000000000000000000000000000000000000000001")
Check "derivar acepta 0x" ($r -like '*"clave_privada_dec":"1"*')

# `derivar` tambien acepta un mnemotico BIP-39 (ruta estandar segun --tipo).
$r = RunCli @("--derivar","--frase",$FRASE,"--tipo","p2pkh")
Check "derivar mnemotico p2pkh BIP-44" ($r -like '*"p2pkh":"1LqBGSKuX5yYUonjxT5qGfpUsXKYYWeabA"*')
Check "derivar mnemotico declara ruta" ($r -like '*"ruta":"m/44''/0''/0''/0/0"*')
Check "derivar mnemotico declara idioma en" ($r -like '*"idioma":"en"*')
Check "derivar mnemotico conserva la frase" ($r -like ('*"mnemonico":"' + $FRASE + '"*'))
Check "derivar mnemotico sin aviso" (-not ($r -like '*"aviso":*'))
$r = RunCli @("--derivar","--frase",$FRASE,"--tipo","eth")
Check "derivar mnemotico eth BIP-44/60" ($r -like '*"eth":"0x9858EfFD232B4033E47d90003D41EC34EcaEda94"*')
Check "derivar mnemotico eth usa m/44'/60'" ($r -like '*"ruta":"m/44''/60''/0''/0/0"*')
$r = RunCli @("--derivar","--frase",$FRASE,"--tipo","p2wpkh","--ruta","m/84'/0'/0'/0/5")
Check "derivar mnemotico ruta explicita p2wpkh" ($r -like '*"p2wpkh":"bc1qnpzzqjzet8gd5gl8l6gzhuc4s9xv0djt0rlu7a"*')
Check "derivar mnemotico ruta explicita p2tr" ($r -like '*"p2tr":"bc1pjq89uyz9map60zz73p9dr0kfqe78k4cnttkh2peezq926zn0dpyq2599m8"*')
Check "derivar mnemotico ruta explicita se refleja" ($r -like '*"ruta":"m/84''/0''/0''/0/5"*')
$r = RunCli @("--derivar","--frase",$FRASE,"--tipo","p2pkh","--cuenta","2","--indice","7")
Check "derivar mnemotico cuenta/indice en la ruta" ($r -like '*"ruta":"m/44''/0''/2''/0/7"*')
$r = RunCli @("--derivar","--frase",$FRASE,"--tipo","p2tr")
Check "derivar mnemotico tipo p2tr BIP-86" ($r -like '*"p2tr":"bc1p5cyxnuxmeuwuvkwfem96lqzszd02n6xdcjrs20cac6yqjjwudpxqkedrcr"*')
$r = RunCli @("--derivar","--frase",$FRASE_ES,"--tipo","eth","--passphrase","TREZOR")
Check "derivar mnemotico autodetecta es" ($r -like '*"idioma":"es"*')
Check "derivar mnemotico es vector eth" ($r -like '*0xEA844B59FFb381BCCD7ae2E9172854986a0db8A6*')
Check "derivar mnemotico idioma erroneo exit 2" ((RunCliCode @("--derivar","--frase",$FRASE_ES,"--idioma","en")) -eq 2)
Check "derivar mnemotico frase invalida exit 2" ((RunCliCode @("--derivar","--frase","hola mundo")) -eq 2)
Check "derivar sin clave ni mnemotico exit 2" ((RunCliCode @("--derivar")) -eq 2)
Check "derivar mnemotico tipo invalido exit 2" ((RunCliCode @("--derivar","--frase",$FRASE,"--tipo","nope")) -eq 2)

# ---------------- CLI: generar ----------------
$r1 = RunCli @("--generar","--tipo","p2pkh","--cantidad","3","--semilla-hex",$C1)
Check "generar 3 claves" (([regex]::Matches($r1,'"clave_privada"')).Count -eq 3)
Check "generar p2pkh empieza con 1" ($r1 -like '*"direccion":"1*')
Check "generar sin aviso" (-not ($r1 -like '*"aviso":*'))
$r2 = RunCli @("--generar","--tipo","p2pkh","--cantidad","3","--semilla-hex",$C1)
Check "generar determinista (misma semilla)" ($r1 -eq $r2)
$r3 = RunCli @("--generar","--tipo","eth","--cantidad","1","--semilla-hex",$C1)
Check "generar eth 0x" ($r3 -like '*"direccion":"0x*')

# ---------------- CLI: mnemonico ----------------
$r = RunCli @("--mnemonico","--palabras","12","--cantidad","1","--semilla","mnemo1")
$j = $r | ConvertFrom-Json
Check "mnemonico 12 palabras" (($j.mnemonicos[0].mnemonico -split ' ').Count -eq 12)
Check "mnemonico entropia 16B" ($j.mnemonicos[0].entropia_hex.Length -eq 32)
Check "mnemonico seed 64B" ($j.mnemonicos[0].seed_hex.Length -eq 128)
Check "mnemonico tipo todos = 5 direcciones" ($j.mnemonicos[0].direcciones.Count -eq 5)
Check "mnemonico sin aviso" (-not ($r -like '*"aviso":*'))
$m1 = RunCli @("--mnemonico","--palabras","15","--cantidad","2","--semilla","mnemo1")
$m2 = RunCli @("--mnemonico","--palabras","15","--cantidad","2","--semilla","mnemo1")
Check "mnemonico determinista" ($m1 -eq $m2)
$j24 = (RunCli @("--mnemonico","--palabras","24","--cantidad","1","--semilla","x")) | ConvertFrom-Json
Check "mnemonico 24 palabras" (($j24.mnemonicos[0].mnemonico -split ' ').Count -eq 24)
$r = RunCli @("--mnemonico","--frase",$FRASE,"--tipo","todos")
Check "mnemonico vector p2pkh BIP-44" ($r -like '*1LqBGSKuX5yYUonjxT5qGfpUsXKYYWeabA*')
Check "mnemonico vector p2sh BIP-49" ($r -like '*37VucYSaXLCAsxYyAPfbSi9eh4iEcbShgf*')
Check "mnemonico vector p2wpkh BIP-84" ($r -like '*bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu*')
Check "mnemonico vector p2tr BIP-86" ($r -like '*bc1p5cyxnuxmeuwuvkwfem96lqzszd02n6xdcjrs20cac6yqjjwudpxqkedrcr*')
Check "mnemonico vector eth" ($r -like '*0x9858EfFD232B4033E47d90003D41EC34EcaEda94*')
Check "mnemonico vector seed BIP-39" ($r -like '*5eb00bbddcf069084889a8ab9155568165f5c453ccb85e70811aaed6f6da5fc1*')
$j = $r | ConvertFrom-Json
Check "mnemonico conserva la frase" ($j.mnemonicos[0].mnemonico -eq $FRASE)
Check "mnemonico entropia cero" ($j.mnemonicos[0].entropia_hex -eq ("0" * 32))
$r = RunCli @("--mnemonico","--frase",$FRASE,"--tipo","eth","--indice","5")
$j = $r | ConvertFrom-Json
Check "mnemonico --tipo eth = 1 direccion" ($j.mnemonicos[0].direcciones.Count -eq 1)
Check "mnemonico --indice usa m/44'/60'/0'/0/5" ($j.mnemonicos[0].direcciones[0].ruta -eq "m/44'/60'/0'/0/5")
$r = RunCli @("--mnemonico","--frase",$FRASE,"--tipo","p2wpkh","--ruta","m/84'/0'/0'/0/5")
$j = $r | ConvertFrom-Json
Check "mnemonico --ruta explicita se refleja" ($j.mnemonicos[0].direcciones[0].ruta -eq "m/84'/0'/0'/0/5")
Check "mnemonico --ruta da direccion" ($j.mnemonicos[0].direcciones[0].direccion -eq "bc1qnpzzqjzet8gd5gl8l6gzhuc4s9xv0djt0rlu7a")
Check "mnemonico palabras invalidas exit 2" ((RunCliCode @("--mnemonico","--palabras","13")) -eq 2)
Check "mnemonico checksum invalido exit 2" ((RunCliCode @("--mnemonico","--frase","abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon")) -eq 2)
Check "mnemonico frase corta exit 2" ((RunCliCode @("--mnemonico","--frase","hola mundo")) -eq 2)
Check "mnemonico tipo invalido exit 2" ((RunCliCode @("--mnemonico","--tipo","nope")) -eq 2)
Check "mnemonico cantidad>20 exit 2" ((RunCliCode @("--mnemonico","--cantidad","21")) -eq 2)
Check "mnemonico ruta invalida exit 2" ((RunCliCode @("--mnemonico","--frase",$FRASE,"--ruta","m/84'/0'/x")) -eq 2)
Check "mnemonico indice negativo exit 2" ((RunCliCode @("--mnemonico","--indice","-1")) -eq 2)

# ---------------- CLI: mnemonico (idioma español) ----------------
$r = RunCli @("--mnemonico","--palabras","12","--idioma","es","--semilla","mnemo1")
Check "mnemonico es marca idioma" ($r -like '*"idioma":"es"*')
Check "mnemonico es 12 palabras" ((((($r | ConvertFrom-Json).mnemonicos[0].mnemonico) -split ' ')).Count -eq 12)
$r_en = RunCli @("--mnemonico","--palabras","12","--idioma","en","--semilla","mnemo1")
Check "mnemonico es != en (misma semilla)" ($r -ne $r_en)
$r = RunCli @("--mnemonico","--frase",$FRASE_ES,"--idioma","es","--tipo","eth","--passphrase","TREZOR")
Check "mnemonico es vector seed" ($r -like '*29a2ee16de47d07025de37e7d9c596869439f9bcd26a702d2bae64db2bf0f68383841c5444b5b3bd39dd720d2ebe59969e110e5955c8e6d32c6c3294fd87439b*')
Check "mnemonico es vector eth" ($r -like '*0xEA844B59FFb381BCCD7ae2E9172854986a0db8A6*')
Check "mnemonico es entropia cero" ($r -like '*"entropia_hex":"00000000000000000000000000000000"*')
Check "mnemonico es autodetecta idioma" ((RunCli @("--mnemonico","--frase",$FRASE_ES,"--tipo","eth","--passphrase","TREZOR")) -like '*"idioma":"es"*')
Check "mnemonico es autodetecta vector eth" ((RunCli @("--mnemonico","--frase",$FRASE_ES,"--tipo","eth","--passphrase","TREZOR")) -like '*0xEA844B59FFb381BCCD7ae2E9172854986a0db8A6*')
Check "mnemonico en autodetecta idioma" ((RunCli @("--mnemonico","--frase",$FRASE,"--tipo","eth")) -like '*"idioma":"en"*')
Check "mnemonico idioma en explicito para frase es exit 2" ((RunCliCode @("--mnemonico","--frase",$FRASE_ES,"--idioma","en")) -eq 2)
Check "mnemonico idioma es explicito para frase en exit 2" ((RunCliCode @("--mnemonico","--frase",$FRASE,"--idioma","es")) -eq 2)
Check "mnemonico idioma invalido exit 2" ((RunCliCode @("--mnemonico","--palabras","12","--idioma","de")) -eq 2)
Check "mnemonico idioma alias espanol" ((RunCliCode @("--mnemonico","--palabras","12","--idioma","espanol")) -eq 0)

# ---------------- CLI: firmar / verificar (Schnorr BIP-340) ----------------
$SK3 = "0000000000000000000000000000000000000000000000000000000000000003"
$M32 = "0000000000000000000000000000000000000000000000000000000000000000"
$PKX0 = "f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9"
$SIG0 = "e907831f80848d1069a5371b402410364bdf1c5f8307b0084c55f1ce2dca821525f66a4a85ea8b71e482a74f382d2ce5ebeee8fdb2172f477df4900d310536c0"
$r = RunCli @("--firmar","--clave",$SK3,"--mensaje-hex",$M32,"--aux",$M32)
Check "firmar vector oficial #0 pubkey" ($r -like ('*"pubkey_xonly":"' + $PKX0 + '"*'))
Check "firmar vector oficial #0 firma" ($r -like ('*"firma":"' + $SIG0 + '"*'))
Check "firmar sin aviso" (-not ($r -like '*"aviso":*'))
$r = RunCli @("--verificar","--pubkey",$PKX0,"--firma",$SIG0,"--mensaje-hex",$M32)
Check "verificar valida -> true" ($r -like '*"valida":true*')
$r = RunCli @("--verificar","--pubkey",$PKX0,"--firma",$SIG0,"--mensaje","hola")
Check "verificar mensaje alterado -> false" ($r -like '*"valida":false*')
$r = RunCli @("--verificar","--pubkey",("02"+$PKX0),"--firma",$SIG0,"--mensaje-hex",$M32)
Check "verificar acepta pubkey comprimida" ($r -like '*"valida":true*')
$r = RunCli @("--firmar","--clave",$C1,"--mensaje","hola mundo")
Check "firmar texto utf8 -> mensaje_hex" ($r -like '*"mensaje_hex":"686f6c61206d756e646f"*')
Check "firmar texto utf8 -> mensaje_len 10" ($r -like '*"mensaje_len":10*')
$f1 = RunCli @("--firmar","--clave",$C1,"--mensaje","hola","--semilla","s1")
$f2 = RunCli @("--firmar","--clave",$C1,"--mensaje","hola","--semilla","s1")
Check "firmar determinista con semilla" ($f1 -eq $f2)
Check "firmar declara origen de la aux" ($f1 -like '*"origen":"texto-hasheada*')
$fr = ($f1 | ConvertFrom-Json).firma
$pk1 = ($f1 | ConvertFrom-Json).pubkey_xonly
$r = RunCli @("--verificar","--pubkey",$pk1,"--firma",$fr,"--mensaje","hola")
Check "firmar/verificar roundtrip" ($r -like '*"valida":true*')
$r = RunCli @("--verificar","--pubkey",$pk1,"--firma",("f"+$fr.Substring(1)),"--mensaje","hola")
Check "verificar firma manipulada -> false" ($r -like '*"valida":false*')
Check "firmar clave invalida exit 2" ((RunCliCode @("--firmar","--clave","zzz","--mensaje","x")) -eq 2)
Check "firmar sin mensaje exit 2" ((RunCliCode @("--firmar","--clave",$C1)) -eq 2)
Check "firmar aux invalida exit 2" ((RunCliCode @("--firmar","--clave",$C1,"--mensaje","x","--aux","00")) -eq 2)
Check "verificar firma invalida exit 2" ((RunCliCode @("--verificar","--pubkey",$PKX0,"--firma","00","--mensaje","x")) -eq 2)
Check "verificar sin firma exit 2" ((RunCliCode @("--verificar","--pubkey",$PKX0,"--mensaje","x")) -eq 2)

# ---------------- CLI: entropia ----------------
$r = RunCli @("--entropia")
Check "entropia ok" ($r -like '*"ok":true*')
Check "entropia kat sha256" ($r -like '*"kat_sha256":true*')
Check "entropia 16 muestras sin duplicados" ($r -like '*"unicos":16*')
Check "entropia declara fuentes" ($r -like '*"fuentes":"os=*')
$e = $r | ConvertFrom-Json
Check "entropia bit_min>=1 y bit_max<=15" ($e.bit_min -ge 1 -and $e.bit_max -le 15)
Check "entropia densidad de unos sana" ($e.unos_total -ge (4096*0.45) -and $e.unos_total -le (4096*0.55))

# ---------------- CLI: cifrado AEAD / Poly1305 ----------------
$aekey = '808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f'
$aenonce = '070000004041424344454647'
$aect = 'd31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d63dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b67ecd3b3692ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc3ff4def08e4b7a9de576d26586cec64b6116'
$aetag = '1ae10b594f09e26a7e902ecbd0600691'
$aetext = '4c616469657320616e642047656e746c656d656e206f662074686520636c617373206f66202739393a204966204920636f756c64206f6666657220796f75206f6e6c79206f6e652074697020666f7220746865206675747572652c2073756e73637265656e20776f756c642062652069742e'
$aec = RunCli @("--cifrar","--algoritmo","chacha20poly1305","--clave",$aekey,"--nonce",$aenonce,"--aad-hex","50515253c0c1c2c3c4c5c6c7","--texto-hex",$aetext)
Check "cifrar chacha20poly1305 RFC 8439 ct" ($aec -like ('*"ciphertext_hex":"' + $aect + '"*'))
Check "cifrar chacha20poly1305 RFC 8439 tag" ($aec -like ('*"tag":"' + $aetag + '"*'))
$aed = RunCli @("--descifrar","--algoritmo","chacha20poly1305","--clave",$aekey,"--nonce",$aenonce,"--aad-hex","50515253c0c1c2c3c4c5c6c7","--combinado-hex",($aect+$aetag))
Check "descifrar chacha20poly1305 RFC 8439" (($aed -like '*"valido":true*') -and ($aed -like '*Ladies and Gentlemen*'))
$aebad = $aect + '1ae10b594f09e26a7e902ecbd0600692'
$aed2 = RunCli @("--descifrar","--algoritmo","chacha20poly1305","--clave",$aekey,"--nonce",$aenonce,"--aad-hex","50515253c0c1c2c3c4c5c6c7","--combinado-hex",$aebad)
Check "descifrar tamper -> valido=false sin texto" (($aed2 -like '*"valido":false*') -and (-not ($aed2 -like '*Ladies*')))
$aep = RunCli @("--poly1305","--clave",'85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b',"--texto","Cryptographic Forum Research Group")
Check "poly1305 RFC 8439" ($aep -like '*"tag":"a8061dc1305136c6c22b8baf0c0127a9"*')
$aex = RunCli @("--cifrar","--algoritmo","xchacha20poly1305","--clave",$aekey,"--nonce",'404142434445464748494a4b4c4d4e4f5051525354555657',"--aad-hex","50515253c0c1c2c3c4c5c6c7","--texto-hex",$aetext)
Check "cifrar xchacha20poly1305 vector" (($aex -like '*bd6d179d3e83d43b9576579493c0e939*') -and ($aex -like '*c0875924c1c7987947deafd8780acf49*'))
Check "cifrar con AAD en flujo exit 2" ((RunCliCode @("--cifrar","--algoritmo","chacha20","--texto","x","--aad","no")) -eq 2)
Check "descifrar sin clave exit 2" ((RunCliCode @("--descifrar","--combinado-hex",("00"*16))) -eq 2)

# ---------------- CLI: cifrado de archivos + multicore ----------------
$fsrc = Join-Path $tmp "informe.txt"
$fenc = Join-Path $tmp "informe.enc"
$fdec = Join-Path $tmp "informe.dec"
[IO.File]::WriteAllText($fsrc, "archivo de prueba MCPC")
$jf = RunCli @("--cifrar","--archivo",$fsrc,"--salida",$fenc,"--algoritmo","xchacha20poly1305","--hilos","0") | ConvertFrom-Json
Check "archivo cifrado modo archivo" ($jf.modo -eq "archivo")
Check "archivo cifrado existe" (Test-Path $fenc)
Check "archivo cifrado devuelve clave" ($jf.clave_hex.Length -eq 64)
Check "archivo cifrado devuelve tag" ($jf.tag.Length -eq 32)
Check "archivo pequeno usa un core" ($jf.hilos -eq 1 -and $jf.paralelo -eq $false)
Check "archivo cifrado bytes correctos" ($jf.bytes -eq (Get-Item $fsrc).Length)
$jf2 = RunCli @("--descifrar","--archivo",$fenc,"--salida",$fdec,"--clave",$jf.clave_hex,"--hilos","0") | ConvertFrom-Json
Check "archivo descifrado valido" ($jf2.valido -eq $true)
Check "archivo descifrado coincide" ((Get-FileHash $fsrc).Hash -eq (Get-FileHash $fdec).Hash)

# Tamper: el tag debe fallar y no debe crear salida.
$fbad = Join-Path $tmp "informe-bad.enc"
$fbadout = Join-Path $tmp "informe-bad.dec"
Copy-Item $fenc $fbad -Force
$fb = [IO.File]::ReadAllBytes($fbad)
$fb[20] = $fb[20] -bxor 1
[IO.File]::WriteAllBytes($fbad, $fb)
$jbad = RunCli @("--descifrar","--archivo",$fbad,"--salida",$fbadout,"--clave",$jf.clave_hex) | ConvertFrom-Json
Check "archivo tamper valido=false" ($jbad.valido -eq $false)
Check "archivo tamper no crea salida" (-not (Test-Path $fbadout))

# Archivo grande: debe elegir varios hilos si la maquina tiene >1 CPU.
$flarge = Join-Path $tmp "grande.bin"
$flargeenc = Join-Path $tmp "grande.enc"
$flargedec = Join-Path $tmp "grande.dec"
$chunk = New-Object byte[] (1024 * 1024)
(New-Object Random 42).NextBytes($chunk)
$fs = [IO.File]::Create($flarge)
for ($i = 0; $i -lt 9; $i++) { $fs.Write($chunk, 0, $chunk.Length) }
$fs.Close()
$jlarge = RunCli @("--cifrar","--archivo",$flarge,"--salida",$flargeenc,"--algoritmo","chacha20poly1305","--hilos","0") | ConvertFrom-Json
Check "archivo grande hilos >= 1" ($jlarge.hilos -ge 1)
Check "archivo grande paralelo coherente" ($jlarge.paralelo -eq ($jlarge.hilos -gt 1))
if ([Environment]::ProcessorCount -gt 1) {
    Check "archivo grande usa multicore" ($jlarge.hilos -gt 1)
} else {
    Check "archivo grande en 1 CPU usa 1 hilo" ($jlarge.hilos -eq 1)
}
$jlarge2 = RunCli @("--descifrar","--archivo",$flargeenc,"--salida",$flargedec,"--clave",$jlarge.clave_hex,"--hilos","0") | ConvertFrom-Json
Check "archivo grande descifrado valido" ($jlarge2.valido -eq $true)
Check "archivo grande descifrado coincide" ((Get-FileHash $flarge).Hash -eq (Get-FileHash $flargedec).Hash)
$jforce = RunCli @("--cifrar","--archivo",$flarge,"--salida",(Join-Path $tmp "grande-1.enc"),"--algoritmo","chacha20poly1305","--hilos","1") | ConvertFrom-Json
Check "hilos=1 fuerza un core" ($jforce.hilos -eq 1 -and $jforce.paralelo -eq $false)

# Otros algoritmos de archivo (flujo y AEAD de 12 B).
foreach ($alg in @("chacha20poly1305","xchacha20","chacha20")) {
    $e = Join-Path $tmp ("mini-" + $alg + ".enc")
    $d = Join-Path $tmp ("mini-" + $alg + ".dec")
    $jr = RunCli @("--cifrar","--archivo",$fsrc,"--salida",$e,"--algoritmo",$alg) | ConvertFrom-Json
    $jd = RunCli @("--descifrar","--archivo",$e,"--salida",$d,"--clave",$jr.clave_hex) | ConvertFrom-Json
    $ok = (Get-FileHash $fsrc).Hash -eq (Get-FileHash $d).Hash
    if ($alg -like "*poly1305") { $ok = $ok -and ($jd.valido -eq $true) }
    Check "archivo round-trip $alg" $ok
}

# AAD incorrecto en archivo AEAD.
$jaad = RunCli @("--cifrar","--archivo",$fsrc,"--salida",(Join-Path $tmp "aad.enc"),"--algoritmo","xchacha20poly1305","--aad","meta") | ConvertFrom-Json
$jbad2 = RunCli @("--descifrar","--archivo",(Join-Path $tmp "aad.enc"),"--salida",(Join-Path $tmp "aad.dec"),"--clave",$jaad.clave_hex,"--aad","otra") | ConvertFrom-Json
Check "archivo AAD distinto valido=false" ($jbad2.valido -eq $false)
Check "archivo inexistente exit 2" ((RunCliCode @("--cifrar","--archivo",(Join-Path $tmp "no-existe.bin"))) -eq 2)

# ---------------- CLI: semillas (texto -> SHA-256) ----------------
$s1 = RunCli @("--generar","--tipo","eth","--cantidad","2","--semilla","mi frase secreta")
$s2 = RunCli @("--generar","--tipo","eth","--cantidad","2","--semilla","mi frase secreta")
Check "semilla de texto determinista" ($s1 -eq $s2)
Check "semilla de texto declara origen y hash" ($s1 -like '*"origen":"texto-hasheada"*"hash":"*')
$s3 = RunCli @("--generar","--tipo","eth","--cantidad","2","--semilla","mi frase secretax")
Check "semilla distinta -> claves distintas" ($s1 -ne $s3)
$a1 = RunCli @("--generar","--tipo","eth","--cantidad","2")
$a2 = RunCli @("--generar","--tipo","eth","--cantidad","2")
Check "sin semilla usa entropia (2 tiradas difieren)" ($a1 -ne $a2)
Check "sin semilla declara origen auto" ($a1 -like '*"origen":"auto"*')
$sd1 = RunCli @("--generar","--tipo","eth","--cantidad","1","--semilla","1")
$sd2 = RunCli @("--generar","--tipo","eth","--cantidad","1","--semilla","2")
Check "semilla numerica '1' ya no cae a cero" ($sd1 -ne $sd2)
$jt = $s1 | ConvertFrom-Json
$sh = RunCli @("--generar","--tipo","eth","--cantidad","2","--semilla-hex",$jt.semilla.hash)
$jh = $sh | ConvertFrom-Json
Check "texto y su hash dan las mismas claves" ((($jt.claves | ConvertTo-Json -Compress)) -eq (($jh.claves | ConvertTo-Json -Compress)))
Check "semilla_hex declara origen hex" ($sh -like '*"origen":"hex"*')
$jg = (RunCli @("--generar","--tipo","eth","--cantidad","1","--semilla","coherencia")) | ConvertFrom-Json
$jd = (RunCli @("--derivar","--clave",$jg.claves[0].clave_privada)) | ConvertFrom-Json
Check "generar -> derivar: misma direccion eth" ($jg.claves[0].direccion -eq $jd.direcciones.eth)
Check "semilla demasiado larga exit 2" ((RunCliCode @("--generar","--semilla",("x" * 201))) -eq 2)
$v1 = RunCli @("--vanity","--patron","77","--cantidad","1","--segundos","20","--hilos","1","--semilla","vanity texto")
$v2 = RunCli @("--vanity","--patron","77","--cantidad","1","--segundos","20","--hilos","1","--semilla","vanity texto")
$jv1 = $v1 | ConvertFrom-Json
$jv2 = $v2 | ConvertFrom-Json
Check "vanity semilla de texto reproducible" ($jv1.resultados[0].direccion -eq $jv2.resultados[0].direccion)
Check "vanity declara origen texto" ($v1 -like '*"origen":"texto-hasheada"*')

# ---------------- CLI: vanity ----------------
$r = RunCli @("--vanity","--patron","abc","--cantidad","1","--segundos","20")
Check "vanity p2pkh encontrado" ($r -like '*"encontrados":1*')
Check "vanity direccion 1abc" ($r -like '*"direccion":"1ab*')
Check "vanity intentos > 0" (-not ($r -like '*"intentos":0,*'))
$r = RunCli @("--vanity","--tipo","eth","--modo","sufijo","--patron","dead","--cantidad","1","--segundos","20")
Check "vanity eth sufijo encontrado" ($r -like '*"encontrados":1*')
Check "vanity eth direccion termina dead" ($r -match '"direccion":"0x[0-9a-f]*dead"')
$r = RunCli @("--vanity","--patrones","a,b","--cantidad","2","--segundos","30")
Check "vanity patrones[] 2 resultados" ($r -like '*"encontrados":2*')

# ---------------- CLI: vanity (atajos de modo, alias de tipo y alfabeto) ----------------
$r = RunCli @("--vanity","--tipo","btc-p2pkh","--empieza","77","--cantidad","1","--segundos","20","--hilos","1")
Check "vanity --tipo btc-p2pkh --empieza" ($r -like '*"direccion":"177*')
$r = RunCli @("--vanity","--tipo","btc-segwit","--contiene","aq","--cantidad","1","--segundos","25","--hilos","1")
Check "vanity --tipo btc-segwit --contiene" ($r -like '*"direccion":"bc1q*aq*')
$r = RunCli @("--vanity","--tipo","btc-p2sh","--termina","xyz","--cantidad","1","--segundos","25","--hilos","1")
Check "vanity --tipo btc-p2sh --termina" ($r -match '"direccion":"3[^"]*[Xx][Yy][Zz]"')
$r = RunCli @("--vanity","--tipo","ethereum","--termina","dead","--insensitivo","--cantidad","1","--segundos","20","--hilos","1")
Check "vanity --tipo ethereum --termina --insensitivo" ($r -match '"direccion":"0x[0-9a-fA-F]*[dD][eE][aA][dD]"')
$r = RunCli @("--vanity","--tipo","btc-p2tr","--termina","q","--cantidad","1","--segundos","25","--hilos","1")
Check "vanity --tipo btc-p2tr --termina" ($r -like '*"direccion":"bc1p*q"*')
$r = RunCli @("--vanity","--tipo","ETH","--patron","dead","--modo","empieza","--cantidad","1","--segundos","25","--hilos","1")
Check "vanity tipo mayusculas + --modo empieza" ($r -like '*"tipo":"eth"*')
Check "vanity rechaza 'x' en eth" ((RunCliCode @("--vanity","--tipo","eth","--empieza","x")) -eq 2)
Check "vanity rechaza '0x11' en eth" ((RunCliCode @("--vanity","--tipo","eth","--patron","0x11")) -eq 2)
Check "vanity rechaza 'b' en bech32" ((RunCliCode @("--vanity","--tipo","p2wpkh","--empieza","b")) -eq 2)
Check "vanity rechaza 'O' en base58" ((RunCliCode @("--vanity","--tipo","p2pkh","--empieza","O")) -eq 2)
Check "vanity tipo invalido exit 2" ((RunCliCode @("--vanity","--tipo","btc-p2xxx","--empieza","a")) -eq 2)
Check "vanity --patrones + --empieza = conflicto" ((RunCliCode @("--vanity","--patrones","a,b","--empieza","a")) -eq 2)
$err = RunCliErr @("--vanity","--tipo","ethereum","--empieza","x")
Check "vanity error nombra tipo y alfabeto" (($err -like '*eth*') -and ($err -like '*hex*'))

# ---------------- CLI: puzzle ----------------
$r = RunCli @("--puzzle","--pubkey",$PK20,"--bits","20","--segundos","30")
Check "puzzle bits=20 encontrada" ($r -like '*"encontrada":true*')
Check "puzzle clave = 1000000" ($r -like '*"clave_privada_dec":"1000000"*')
Check "puzzle trae p2pkh" ($r -like '*"p2pkh":"1ky1ThLyCbEJRDrEWnyip9x5GchMtw2ac"*')

# ---------------- CLI: aritmetica de puntos (secp256k1) ----------------
$G   = "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
$GX  = "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
$G2  = "02c6047f9441ed7d6d3045406e95c07cd85c778e4b8cef3ca7abac09b95c709ee5"
$G3  = "02f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9"
$GN  = "0379be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"
$G5  = "022f8bde4d1a07209355b4a7250a5c5128e88b84bddc619ab7cba8d569b240efe4"
$G18 = "025601570cb47f238d2b0286db4a990fa0f3ba28d1a319f5e7cf55c2a2444da7cc"
$G36 = "02e0392cfa338aaf2f0b56c563e3e5e67a5d5fefe3388f85d90c899da20f0198f9"
$NORD = "fffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141"

$r = RunCli @("--punto-mul","--escalar","2")
Check "punto_mul 2G por defecto (G)" ($r -like ('*"pubkey_comprimida":"' + $G2 + '"*'))
Check "punto_mul on_curve" ($r -like '*"on_curve":true*')
Check "punto_mul escalar_hex 64" ($r -like '*"escalar_hex":"0000000000000000000000000000000000000000000000000000000000000002"*')
Check "punto_mul x_hex sin doble hex" ($r -like ('*"x_hex":"' + $G2.Substring(2) + '"*'))
$r = RunCli @("--punto-mul","--pubkey",$GX,"--escalar","1")
Check "punto_mul x-only par = G" ($r -like ('*"pubkey_comprimida":"' + $G + '"*'))
$r = RunCli @("--punto-mul","--pubkey",$GX,"--escalar","1","--y-impar")
Check "punto_mul x-only impar = -G" ($r -like ('*"pubkey_comprimida":"' + $GN + '"*'))

$r = RunCli @("--punto-add","--pubkey-a",$G,"--pubkey-b",$G)
Check "punto_add G+G = 2G" ($r -like ('*"pubkey_comprimida":"' + $G2 + '"*'))
$r = RunCli @("--punto-add","--pubkey-a",$G2,"--pubkey-b",$G3)
Check "punto_add 2G+3G = 5G" ($r -like ('*"pubkey_comprimida":"' + $G5 + '"*'))
$r = RunCli @("--punto-add","--pubkey-a",$G3,"--pubkey-b",$GN)
Check "punto_add 3G+(-G) = 2G" ($r -like ('*"pubkey_comprimida":"' + $G2 + '"*'))
$r = RunCli @("--punto-add","--pubkey-a",$G,"--pubkey-b",$GN)
Check "punto_add G+(-G) = infinito" ($r -like '*"infinito":true*')

$r = RunCli @("--punto-sub","--pubkey-a",$G3,"--pubkey-b",$G)
Check "punto_sub 3G-G = 2G" ($r -like ('*"pubkey_comprimida":"' + $G2 + '"*'))
$r = RunCli @("--punto-sub","--pubkey-a",$G,"--pubkey-b",$G)
Check "punto_sub G-G = infinito" ($r -like '*"infinito":true*')

$r = RunCli @("--punto-neg","--pubkey",$G)
Check "punto_neg G = -G" ($r -like ('*"pubkey_comprimida":"' + $GN + '"*'))
Check "punto_neg conserva X" ($r -like ('*"x_hex":"' + $GX + '"*'))
$r = RunCli @("--punto-neg","--pubkey",$GN)
Check "punto_neg -G = G" ($r -like ('*"pubkey_comprimida":"' + $G + '"*'))

$r = RunCli @("--punto-div","--pubkey",$G2,"--divisor","2")
Check "punto_div 2G/2 = G" ($r -like ('*"pubkey_comprimida":"' + $G + '"*'))
Check "punto_div verificado" ($r -like '*"verificado":true*')
$r = RunCli @("--punto-div","--pubkey",$G36,"--divisor","2")
Check "punto_div 36G/2 = 18G" ($r -like ('*"pubkey_comprimida":"' + $G18 + '"*'))
$r = RunCli @("--punto-div","--pubkey",$G5,"--divisor","3")
Check "punto_div 5G/3 verificado (3 no divide a 5)" ($r -like '*"verificado":true*')
$j = $r | ConvertFrom-Json
$r2 = RunCli @("--punto-mul","--pubkey",$j.resultado.pubkey_comprimida,"--escalar","3")
Check "punto_div (5G/3)*3 = 5G" ($r2 -like ('*"pubkey_comprimida":"' + $G5 + '"*'))
Check "punto_div divisor=N exit 2" ((RunCliCode @("--punto-div","--pubkey",$G,"--divisor",$NORD)) -eq 2)
Check "punto_div divisor=0 exit 2" ((RunCliCode @("--punto-div","--pubkey",$G,"--divisor","0")) -eq 2)

# Ambiguedad hex/decimal (documentada): "10" = diez; "0x10" = 16.
$j10   = (RunCli @("--punto-mul","--escalar","10"))   | ConvertFrom-Json
$j0x10 = (RunCli @("--punto-mul","--escalar","0x10")) | ConvertFrom-Json
$j16   = (RunCli @("--punto-mul","--escalar","16"))   | ConvertFrom-Json
Check "escalar 10 se lee como decimal" ($j10.escalar -eq "10")
Check "escalar 0x10 se lee como hex (16)" ($j0x10.escalar -eq "16")
Check "0x10 y 16 dan el mismo punto" ($j0x10.resultado.pubkey_comprimida -eq $j16.resultado.pubkey_comprimida)
Check "10 y 16 dan puntos distintos" ($j10.resultado.pubkey_comprimida -ne $j16.resultado.pubkey_comprimida)
$j = (RunCli @("--punto-div","--pubkey",$G,"--divisor","0x0000000000000000000000000000000000000000000000000000000000000015")) | ConvertFrom-Json
Check "divisor 0x...15 se lee como 21" ($j.divisor -eq "21")
Check "divisor 0x...15 verificado" ($j.verificado -eq $true)

# ---------------- Division por CUALQUIER escalar (N es primo) ----------------
# N primo => todo m en 1..N-1 tiene inverso unico: P/m = (m^-1 mod N)*P.
$BI  = [System.Numerics.BigInteger]
$NP  = $BI::Parse(("0" + $NORD), 'AllowHexSpecifier') % $BI::Pow(2, 256)
$NP2 = $NP - 2
function InvModN([System.Numerics.BigInteger]$a) { return $BI::ModPow($a, $NP2, $NP) }
function Hex64x([System.Numerics.BigInteger]$v) {
    $h = $v.ToString("x")
    if ($h.Length -gt 64) { $h = $h.Substring($h.Length - 64) }
    return ("0x" + $h.PadLeft(64, '0'))
}
$rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
function ScalarAleatorio() {
    $b = New-Object byte[] 33
    $rng.GetBytes($b)
    $b[32] = 0
    return (($BI::new($b) % ($NP - 1)) + 1)
}
function DivPunto([string]$pub, [System.Numerics.BigInteger]$m) {
    return (RunCli @("--punto-div","--pubkey",$pub,"--divisor",(Hex64x $m)) | ConvertFrom-Json)
}

# (a) m = 1..64 sobre G: verificado + divisor correcto + resultados distintos.
$divFallos = 0
$divistos = New-Object 'System.Collections.Generic.HashSet[string]'
for ($m = 1; $m -le 64; $m++) {
    $j = RunCli @("--punto-div","--pubkey",$G,"--divisor","$m") | ConvertFrom-Json
    if (-not $j.verificado) { $divFallos++ }
    if ($j.divisor -ne "$m") { $divFallos++ }
    if ($j.resultado.pubkey_comprimida) { [void]$divistos.Add([string]$j.resultado.pubkey_comprimida) }
}
Check "punto_div m=1..64 verificado" ($divFallos -eq 0)
Check "punto_div m=1..64 resultados distintos" ($divistos.Count -eq 64)

# (b) Valor exacto: G/m == (m^-1 mod N)*G para m = 1..32.
$exacFallos = 0
for ($m = 1; $m -le 32; $m++) {
    $R = (DivPunto $G ($BI::new([int64]$m))).resultado.pubkey_comprimida
    $mB = $BI::new([int64]$m)
    $Exp = (RunCli @("--punto-mul","--escalar",(Hex64x (InvModN $mB))) | ConvertFrom-Json).resultado.pubkey_comprimida
    if ($R -ne $Exp) { $exacFallos++ }
}
Check "punto_div m=1..32 = (m^-1 mod N)*G" ($exacFallos -eq 0)

# (c) 10 pares aleatorios de 256 bits (P = kG, m): identidad exacta.
$randFallos = 0
for ($i = 0; $i -lt 10; $i++) {
    $k = ScalarAleatorio
    $m = ScalarAleatorio
    $P = (RunCli @("--punto-mul","--escalar",(Hex64x $k)) | ConvertFrom-Json).resultado.pubkey_comprimida
    $j = DivPunto $P $m
    if (-not $j.verificado) { $randFallos++ }
    $e = ($k * (InvModN $m)) % $NP
    $Exp = (RunCli @("--punto-mul","--escalar",(Hex64x $e)) | ConvertFrom-Json).resultado.pubkey_comprimida
    if ($j.resultado.pubkey_comprimida -ne $Exp) { $randFallos++ }
}
Check "punto_div 10 aleatorios 256 bits (verificado + identidad)" ($randFallos -eq 0)

# (d) Divisores patologicos: 2^255, 2^256-n, n/2, n/3, n-2, n-1.
$patFallos = 0
foreach ($m in @($BI::Pow(2, 255), ($BI::Pow(2, 256) % $NP), ($NP / 2), ($NP / 3), ($NP - 2), ($NP - 1))) {
    $j = DivPunto $G $m
    if (-not $j.verificado) { $patFallos++ }
    $Exp = (RunCli @("--punto-mul","--escalar",(Hex64x (InvModN $m))) | ConvertFrom-Json).resultado.pubkey_comprimida
    if ($j.resultado.pubkey_comprimida -ne $Exp) { $patFallos++ }
}
Check "punto_div patologicos (2^255,2^256-n,n/2,n/3,n-2,n-1)" ($patFallos -eq 0)

# (e) Composicion: (P/m)/j == P/(m*j mod N).
$compFallos = 0
for ($i = 0; $i -lt 6; $i++) {
    $k = ScalarAleatorio; $m = ScalarAleatorio; $q = ScalarAleatorio
    $P = (RunCli @("--punto-mul","--escalar",(Hex64x $k)) | ConvertFrom-Json).resultado.pubkey_comprimida
    $R1 = (DivPunto $P $m).resultado.pubkey_comprimida
    $R2 = (DivPunto $R1 $q).resultado.pubkey_comprimida
    $Rd = (DivPunto $P (($m * $q) % $NP)).resultado.pubkey_comprimida
    if ($R2 -ne $Rd) { $compFallos++ }
}
Check "punto_div composicion (P/m)/j = P/(m*j mod N)" ($compFallos -eq 0)

# (f) G/(N-m) == -(G/m)  (pues (N-m)^-1 = -m^-1 mod N).
$negFallos = 0
for ($i = 0; $i -lt 6; $i++) {
    $m = ScalarAleatorio
    $R1 = (DivPunto $G $m).resultado.pubkey_comprimida
    $R2 = (DivPunto $G ($NP - $m)).resultado.pubkey_comprimida
    $Neg = (RunCli @("--punto-neg","--pubkey",$R1) | ConvertFrom-Json).resultado.pubkey_comprimida
    if ($R2 -ne $Neg) { $negFallos++ }
}
Check "punto_div G/(N-m) = -(G/m)" ($negFallos -eq 0)

# (g) Fuera de rango: 2N y N+1 se rechazan.
Check "punto_div divisor=2N exit 2" ((RunCliCode @("--punto-div","--pubkey",$G,"--divisor",("0x" + ($NP * 2).ToString("x")))) -eq 2)
Check "punto_div divisor=N+1 exit 2" ((RunCliCode @("--punto-div","--pubkey",$G,"--divisor",(Hex64x ($NP + 1)))) -eq 2)

# (h) Aritmetica de referencia: m*inv(m) == 1 mod N (m = 1..256).
$invFallos = 0
for ($m = 1; $m -le 256; $m++) {
    $mB = $BI::new([int64]$m)
    if ((($mB * (InvModN $mB)) % $NP) -ne 1) { $invFallos++ }
}
Check "aritmetica: m*m^-1 mod N = 1 (m=1..256)" ($invFallos -eq 0)
$rng.Dispose()

$r = RunCli @("--hexagono","--escalar","1")
Check "hexagono 6 vertices" (([regex]::Matches($r,'"resultado":')).Count -eq 6)
Check "hexagono 6 escalares" (([regex]::Matches($r,'"escalar_hex":')).Count -eq 6)
Check "hexagono X(lambdaP)=betaX" ($r -like '*"x_lambdaP_igual_betaX":true*')
Check "hexagono X(lambda2P)=beta2X" ($r -like '*"x_lambda2P_igual_beta2X":true*')
Check "hexagono phi=lambda" ($r -like '*"phi_igual_lambda":true*')
Check "hexagono paridades opuestas" ($r -like '*"paridades_opuestas":true*')
Check "hexagono X lambda*P conocido" ($r -like '*"hex":"bcace2e99da01887ab0102b696902325872844067f15e98da7bba04400b88fcb"*')
Check "hexagono X lambda^2*P conocido" ($r -like '*"hex":"c994b69768832bcbff5e9ab39ae8d1d3763bbf1e531bed98fe51de5ee84f50fb"*')
Check "hexagono constante beta" ($r -like '*"beta_hex":"7ae96a2b657c07106e64479eac3434e99cf0497512f58995c1396c28719501ee"*')
$j = $r | ConvertFrom-Json
Check "hexagono escalar -P = n-1" ($j.vertices[1].escalar_hex -eq "fffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364140")
Check "hexagono lambda*k de k=1 = lambda" ($j.vertices[2].escalar_hex -eq "5363ad4cc05c30e0a5261c028812645a122e22ea20816678df02967c1b23bd72")
$r = RunCli @("--hexagono","--pubkey",$G)
Check "hexagono pubkey sin escalares" (-not ($r -like '*"escalar_hex":*'))
Check "hexagono pubkey relaciones ok" ($r -like '*"phi_igual_lambda":true*')
Check "hexagono pubkey y escalar incoherentes exit 2" ((RunCliCode @("--hexagono","--pubkey",$G,"--escalar","2")) -eq 2)
Check "hexagono sin pubkey ni escalar exit 2" ((RunCliCode @("--hexagono")) -eq 2)

Check "punto_mul escalar 0 exit 2" ((RunCliCode @("--punto-mul","--escalar","0")) -eq 2)
Check "punto_mul escalar N exit 2" ((RunCliCode @("--punto-mul","--escalar",$NORD)) -eq 2)
Check "punto_add pubkey invalida exit 2" ((RunCliCode @("--punto-add","--pubkey-a","02de","--pubkey-b",$G)) -eq 2)
Check "punto_add punto fuera de curva exit 2" ((RunCliCode @("--punto-add","--pubkey-a",("04" + ("00" * 64)),"--pubkey-b",$G)) -eq 2)

# ---------------- CLI: ayuda / errores ----------------
$r = RunCli @("--help")
Check "help uso" ($r -like '*--derivar --clave HEX*')
$r = RunCli @("--help-topic","vanity")
Check "help-topic vanity" ($r -like '*# vanity*')
$r = RunCli @("--help-topic","entropia")
Check "help-topic entropia" ($r -like '*# entropia*')
Check "help-topic invalido exit != 0" ((RunCliCode @("--help-topic","bogus")) -ne 0)
Check "patron base58 invalido exit 2" ((RunCliCode @("--vanity","--patron","O0")) -eq 2)
Check "clave invalida exit 2" ((RunCliCode @("--derivar","--clave","zzz")) -eq 2)
Check "clave cero exit 2" ((RunCliCode @("--derivar","--clave","0")) -eq 2)
Check "pubkey invalida exit 2" ((RunCliCode @("--puzzle","--pubkey","02de","--bits","20")) -eq 2)
Check "bits fuera de rango exit 2" ((RunCliCode @("--puzzle","--pubkey",$PK20,"--bits","300")) -eq 2)
Check "argumento desconocido exit 2" ((RunCliCode @("--bogus")) -eq 2)

# ---------------- MCP ----------------
$out = Mcp @('{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}')
Check "mcp initialize name" ($out -like '*"name":"mcp-crypto"*')
$ver = (& $exe --registro | ConvertFrom-Json).version
Check "mcp initialize version $ver" ($out -like ('*"version":"' + $ver + '"*'))
Check "mcp protocol" ($out -like '*"protocolVersion":"2024-11-05"*')
$out = Mcp @('{"jsonrpc":"2.0","id":1,"method":"ping"}')
Check "mcp ping" ($out -like '*"result":{}*')
$out = Mcp @('{"jsonrpc":"2.0","id":2,"method":"tools/list"}')
foreach ($t in @("derivar","generar","mnemonico","firmar","verificar","vanity","puzzle","entropia","cifrar","descifrar","poly1305","punto_mul","punto_add","punto_neg","punto_sub","punto_div","hexagono","crypto_help")) {
    Check "tools/list incluye $t" ($out -like ('*"name":"' + $t + '"*'))
}
$out = Mcp @('{"jsonrpc":"2.0","id":50,"method":"tools/call","params":{"name":"poly1305","arguments":{"clave":"85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b","mensaje":"Cryptographic Forum Research Group"}}}')
Check "mcp poly1305 RFC 8439" ($out -like '*a8061dc1305136c6c22b8baf0c0127a9*')
$out = Mcp @('{"jsonrpc":"2.0","id":51,"method":"tools/call","params":{"name":"cifrar","arguments":{"algoritmo":"chacha20poly1305","clave":"808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f","nonce":"070000004041424344454647","aad_hex":"50515253c0c1c2c3c4c5c6c7","texto_hex":"4c616469657320616e642047656e746c656d656e206f662074686520636c617373206f66202739393a204966204920636f756c64206f6666657220796f75206f6e6c79206f6e652074697020666f7220746865206675747572652c2073756e73637265656e20776f756c642062652069742e"}}}')
Check "mcp cifrar chacha20poly1305 RFC 8439" (($out -like '*d31a8d34648e60db7b86afbc53ef7ec2*') -and ($out -like '*1ae10b594f09e26a7e902ecbd0600691*'))
$out = Mcp @('{"jsonrpc":"2.0","id":52,"method":"tools/call","params":{"name":"descifrar","arguments":{"algoritmo":"chacha20poly1305","clave":"808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f","nonce":"070000004041424344454647","aad_hex":"50515253c0c1c2c3c4c5c6c7","combinado_hex":"d31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d63dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b67ecd3b3692ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc3ff4def08e4b7a9de576d26586cec64b61161ae10b594f09e26a7e902ecbd0600691"}}}')
Check "mcp descifrar chacha20poly1305 RFC 8439" (($out -like '*valido\":true*') -and ($out -like '*Ladies and Gentlemen*'))
$out = Mcp @('{"jsonrpc":"2.0","id":53,"method":"tools/call","params":{"name":"descifrar","arguments":{"algoritmo":"chacha20poly1305","clave":"808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f","nonce":"070000004041424344454647","aad_hex":"50515253c0c1c2c3c4c5c6c7","combinado_hex":"d31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d63dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b67ecd3b3692ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc3ff4def08e4b7a9de576d26586cec64b61161ae10b594f09e26a7e902ecbd0600692"}}}')
Check "mcp descifrar tamper -> valido=false sin texto" (($out -like '*valido\":false*') -and (-not ($out -like '*Ladies*')))
$out = Mcp @('{"jsonrpc":"2.0","id":54,"method":"tools/call","params":{"name":"cifrar","arguments":{"algoritmo":"xchacha20poly1305","clave":"808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f","nonce":"404142434445464748494a4b4c4d4e4f5051525354555657","aad_hex":"50515253c0c1c2c3c4c5c6c7","texto_hex":"4c616469657320616e642047656e746c656d656e206f662074686520636c617373206f66202739393a204966204920636f756c64206f6666657220796f75206f6e6c79206f6e652074697020666f7220746865206675747572652c2073756e73637265656e20776f756c642062652069742e"}}}')
Check "mcp cifrar xchacha20poly1305 vector" (($out -like '*bd6d179d3e83d43b9576579493c0e939*') -and ($out -like '*c0875924c1c7987947deafd8780acf49*'))
$out = Mcp @('{"jsonrpc":"2.0","id":55,"method":"tools/call","params":{"name":"crypto_help","arguments":{"topic":"cifrar"}}}')
Check "mcp help cifrar" ($out -like '*# cifrar*')
$out = Mcp @('{"jsonrpc":"2.0","id":56,"method":"tools/call","params":{"name":"descifrar","arguments":{"algoritmo":"xchacha20poly1305","combinado_hex":"00000000000000000000000000000000"}}}')
Check "mcp descifrar sin clave isError" ($out -like '*isError*true*')

# ---------------- MCP: cifrado de archivos ----------------
$msrc = Join-Path $tmp "mcp-file.txt"
$menc = Join-Path $tmp "mcp-file.enc"
$mdec = Join-Path $tmp "mcp-file.dec"
[IO.File]::WriteAllText($msrc, "MCP archivo de prueba")
$msrcJ = $msrc -replace '\\','\\'
$mencJ = $menc -replace '\\','\\'
$mdecJ = $mdec -replace '\\','\\'
$mreq = '{"jsonrpc":"2.0","id":60,"method":"tools/call","params":{"name":"cifrar","arguments":{"ruta":"' + $msrcJ + '","salida":"' + $mencJ + '","algoritmo":"xchacha20poly1305","hilos":0}}}'
$out = Mcp @($mreq)
$mj = ($out | ConvertFrom-Json).result.content[0].text | ConvertFrom-Json
Check "mcp cifrar archivo modo" ($mj.modo -eq "archivo")
Check "mcp cifrar archivo salida" (Test-Path $menc)
Check "mcp cifrar archivo clave" ($mj.clave_hex.Length -eq 64)
Check "mcp cifrar archivo tag" ($mj.tag.Length -eq 32)
$mreq2 = '{"jsonrpc":"2.0","id":61,"method":"tools/call","params":{"name":"descifrar","arguments":{"ruta":"' + $mencJ + '","salida":"' + $mdecJ + '","clave":"' + $mj.clave_hex + '"}}}'
$out = Mcp @($mreq2)
$mj2 = ($out | ConvertFrom-Json).result.content[0].text | ConvertFrom-Json
Check "mcp descifrar archivo valido" ($mj2.valido -eq $true)
Check "mcp descifrar archivo coincide" ((Get-FileHash $msrc).Hash -eq (Get-FileHash $mdec).Hash)
$mbad = Join-Path $tmp "mcp-file-bad.enc"
$mbadout = Join-Path $tmp "mcp-file-bad.dec"
Copy-Item $menc $mbad -Force
$mb = [IO.File]::ReadAllBytes($mbad)
$mb[20] = $mb[20] -bxor 1
[IO.File]::WriteAllBytes($mbad, $mb)
$mbadJ = $mbad -replace '\\','\\'
$mbadoutJ = $mbadout -replace '\\','\\'
$mreq3 = '{"jsonrpc":"2.0","id":62,"method":"tools/call","params":{"name":"descifrar","arguments":{"ruta":"' + $mbadJ + '","salida":"' + $mbadoutJ + '","clave":"' + $mj.clave_hex + '"}}}'
$out = Mcp @($mreq3)
$mj3 = ($out | ConvertFrom-Json).result.content[0].text | ConvertFrom-Json
Check "mcp descifrar archivo tamper valido=false" ($mj3.valido -eq $false)
Check "mcp descifrar archivo tamper no crea salida" (-not (Test-Path $mbadout))
$out = Mcp @('{"jsonrpc":"2.0","id":63,"method":"tools/list"}')
Check "mcp tools/list cifrar acepta ruta" ($out -like '*"ruta"*')
Check "mcp tools/list cifrar acepta hilos" ($out -like '*"hilos"*')
$out = Mcp @('{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"derivar","arguments":{"clave":"0000000000000000000000000000000000000000000000000000000000000001"}}}')
Check "mcp derivar p2pkh" ($out -like '*1BgGZ9tcN4rm9KBzDn7KprQz87SZ26SAMH*')
$out = Mcp @('{"jsonrpc":"2.0","id":37,"method":"tools/call","params":{"name":"derivar","arguments":{"mnemonico":"abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about","tipo":"p2wpkh"}}}')
Check "mcp derivar mnemotico p2wpkh BIP-84" ($out -like '*bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu*')
Check "mcp derivar mnemotico declara ruta" ($out -like '*ruta\":\"m/84*')
Check "mcp derivar mnemotico declara idioma" ($out -like '*idioma\":\"en*')
$out = Mcp @('{"jsonrpc":"2.0","id":38,"method":"tools/call","params":{"name":"derivar","arguments":{"frase":"' + $FRASE_ES + '","tipo":"eth","passphrase":"TREZOR"}}}')
Check "mcp derivar mnemotico autodetecta es" (($out -like '*idioma\":\"es*') -and ($out -like '*0xEA844B59FFb381BCCD7ae2E9172854986a0db8A6*'))
$out = Mcp @('{"jsonrpc":"2.0","id":39,"method":"tools/call","params":{"name":"derivar","arguments":{"clave":"0000000000000000000000000000000000000000000000000000000000000001","tipo":"p2tr"}}}')
Check "mcp derivar con tipo sigue dando todas" ($out -like '*bc1pmfr3p9j00pfxjh0zmgp99y8zftmd3s5pmedqhyptwy6lm87hf5sspknck9*')
$out = Mcp @('{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"generar","arguments":{"tipo":"eth","cantidad":2,"semilla_hex":"0000000000000000000000000000000000000000000000000000000000000001"}}}')
Check "mcp generar 2 claves" (([regex]::Matches($out,'clave_privada')).Count -eq 2)
$out = Mcp @('{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"vanity","arguments":{"patron":"abc","cantidad":1,"segundos":20}}}')
Check "mcp vanity encontrados" ($out -like '*encontrados*')
$out = Mcp @('{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"puzzle","arguments":{"pubkey":"03af5a13d03a858342aea7dcc0772d66d65b83f6fa17988568cc219866a99436cc","bits":20,"segundos":30}}}')
Check "mcp puzzle encontrada" ($out -like '*encontrada*true*')
$out = Mcp @('{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"crypto_help","arguments":{"topic":"tipos"}}}')
Check "mcp help tipos" ($out -like '*tipos de direccion*')
$out = Mcp @('{"jsonrpc":"2.0","id":11,"method":"tools/call","params":{"name":"entropia","arguments":{}}}')
Check "mcp entropia ok" ($out -like '*ok\":true*')
$out = Mcp @('{"jsonrpc":"2.0","id":12,"method":"tools/call","params":{"name":"generar","arguments":{"cantidad":2,"semilla":"mi frase secreta"}}}')
Check "mcp generar semilla de texto (hash)" ($out -like '*origen\":\"texto-hasheada*')
$out = Mcp @('{"jsonrpc":"2.0","id":13,"method":"tools/call","params":{"name":"crypto_help","arguments":{"topic":"entropia"}}}')
Check "mcp help entropia" ($out -like '*motor de entropia*')
$out = Mcp @('{"jsonrpc":"2.0","id":14,"method":"tools/call","params":{"name":"vanity","arguments":{"tipo":"btc-segwit","patron":"aq","modo":"empieza","cantidad":1,"segundos":25,"hilos":1}}}')
Check "mcp vanity alias btc-segwit + modo empieza" ($out -like '*bc1q*aq*')
$out = Mcp @('{"jsonrpc":"2.0","id":16,"method":"tools/call","params":{"name":"mnemonico","arguments":{"palabras":12,"cantidad":1,"tipo":"eth","semilla":"mcp1"}}}')
Check "mcp mnemonico genera y deriva eth" (($out -like '*mnemonico*') -and ($out -like '*0x*') -and ($out -like '*tipo\":\"eth*'))
$out = Mcp @('{"jsonrpc":"2.0","id":17,"method":"tools/call","params":{"name":"mnemonico","arguments":{"mnemonico":"abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about","tipo":"p2wpkh"}}}')
Check "mcp mnemonico frase -> BIP-84" ($out -like '*bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu*')
$out = Mcp @('{"jsonrpc":"2.0","id":18,"method":"tools/call","params":{"name":"mnemonico","arguments":{"palabras":13}}}')
Check "mcp mnemonico palabras invalidas isError" (($out -like '*isError*true*') -and ($out -like '*12, 15, 18, 21 o 24*'))
$out = Mcp @('{"jsonrpc":"2.0","id":19,"method":"tools/call","params":{"name":"mnemonico","arguments":{"mnemonico":"abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon"}}}')
Check "mcp mnemonico checksum invalido isError" (($out -like '*isError*true*') -and ($out -like '*Checksum*'))
$out = Mcp @('{"jsonrpc":"2.0","id":20,"method":"tools/call","params":{"name":"crypto_help","arguments":{"topic":"mnemonico"}}}')
Check "mcp help mnemonico" ($out -like '*# mnemonico*')
$out = Mcp @('{"jsonrpc":"2.0","id":90,"method":"tools/call","params":{"name":"mnemonico","arguments":{"palabras":12,"idioma":"es","tipo":"eth","semilla":"mcp1"}}}')
Check "mcp mnemonico idioma es (marca)" ($out -like '*idioma\":\"es*')
$out = Mcp @('{"jsonrpc":"2.0","id":91,"method":"tools/call","params":{"name":"mnemonico","arguments":{"mnemonico":"' + $FRASE_ES + '","idioma":"es","tipo":"eth","passphrase":"TREZOR"}}}')
Check "mcp mnemonico es vector eth" ($out -like '*0xEA844B59FFb381BCCD7ae2E9172854986a0db8A6*')
$out = Mcp @('{"jsonrpc":"2.0","id":94,"method":"tools/call","params":{"name":"mnemonico","arguments":{"mnemonico":"' + $FRASE_ES + '","tipo":"eth","passphrase":"TREZOR"}}}')
Check "mcp mnemonico es autodetecta idioma" (($out -like '*idioma\":\"es*') -and ($out -like '*0xEA844B59FFb381BCCD7ae2E9172854986a0db8A6*'))
$out = Mcp @('{"jsonrpc":"2.0","id":92,"method":"tools/call","params":{"name":"mnemonico","arguments":{"palabras":12,"idioma":"de"}}}')
Check "mcp mnemonico idioma invalido isError" (($out -like '*isError*true*') -and ($out -like '*Idioma inv*'))
$out = Mcp @('{"jsonrpc":"2.0","id":93,"method":"tools/call","params":{"name":"crypto_help","arguments":{"topic":"mnemonico"}}}')
Check "mcp help mnemonico documenta idioma" ($out -like '*idioma*es*')
$out = Mcp @('{"jsonrpc":"2.0","id":21,"method":"tools/call","params":{"name":"firmar","arguments":{"clave":"0000000000000000000000000000000000000000000000000000000000000003","mensaje_hex":"0000000000000000000000000000000000000000000000000000000000000000","aux":"0000000000000000000000000000000000000000000000000000000000000000"}}}')
Check "mcp firmar vector #0 firma" ($out -like '*e907831f80848d1069a5371b402410364bdf1c5f8307b0084c55f1ce2dca821525f66a4a85ea8b71e482a74f382d2ce5ebeee8fdb2172f477df4900d310536c0*')
Check "mcp firmar vector #0 pubkey x-only" ($out -like '*f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9*')
$out = Mcp @('{"jsonrpc":"2.0","id":22,"method":"tools/call","params":{"name":"verificar","arguments":{"pubkey":"f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9","firma":"e907831f80848d1069a5371b402410364bdf1c5f8307b0084c55f1ce2dca821525f66a4a85ea8b71e482a74f382d2ce5ebeee8fdb2172f477df4900d310536c0","mensaje_hex":"0000000000000000000000000000000000000000000000000000000000000000"}}}')
Check "mcp verificar valida" ($out -like '*valida\":true*')
$out = Mcp @('{"jsonrpc":"2.0","id":23,"method":"tools/call","params":{"name":"verificar","arguments":{"pubkey":"f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9","firma":"e907831f80848d1069a5371b402410364bdf1c5f8307b0084c55f1ce2dca821525f66a4a85ea8b71e482a74f382d2ce5ebeee8fdb2172f477df4900d310536c0","mensaje":"otro"}}}')
Check "mcp verificar invalida -> false sin error" (($out -like '*valida\":false*') -and (-not ($out -like '*isError*true*')))
$out = Mcp @('{"jsonrpc":"2.0","id":24,"method":"tools/call","params":{"name":"verificar","arguments":{"pubkey":"02f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9","firma":"e907831f80848d1069a5371b402410364bdf1c5f8307b0084c55f1ce2dca821525f66a4a85ea8b71e482a74f382d2ce5ebeee8fdb2172f477df4900d310536c0","mensaje_hex":"0000000000000000000000000000000000000000000000000000000000000000"}}}')
Check "mcp verificar pubkey comprimida" ($out -like '*valida\":true*')
$out = Mcp @('{"jsonrpc":"2.0","id":25,"method":"tools/call","params":{"name":"firmar","arguments":{"clave":"0000000000000000000000000000000000000000000000000000000000000003"}}}')
Check "mcp firmar sin mensaje isError" ($out -like '*isError*true*')
$out = Mcp @('{"jsonrpc":"2.0","id":26,"method":"tools/call","params":{"name":"crypto_help","arguments":{"topic":"firmar"}}}')
Check "mcp help firmar" ($out -like '*# firmar*')
$out = Mcp @('{"jsonrpc":"2.0","id":27,"method":"tools/call","params":{"name":"crypto_help","arguments":{"topic":"verificar"}}}')
Check "mcp help verificar" ($out -like '*# verificar*')
$out = Mcp @('{"jsonrpc":"2.0","id":40,"method":"tools/call","params":{"name":"punto_mul","arguments":{"escalar":"2"}}}')
Check "mcp punto_mul 2G" ($out -like ('*' + $G2 + '*'))
$out = Mcp @('{"jsonrpc":"2.0","id":41,"method":"tools/call","params":{"name":"punto_add","arguments":{"pubkey_a":"' + $G + '","pubkey_b":"' + $G + '"}}}')
Check "mcp punto_add G+G = 2G" ($out -like ('*' + $G2 + '*'))
$out = Mcp @('{"jsonrpc":"2.0","id":42,"method":"tools/call","params":{"name":"punto_sub","arguments":{"pubkey_a":"' + $G + '","pubkey_b":"' + $G + '"}}}')
Check "mcp punto_sub G-G infinito" ($out -like '*infinito\":true*')
$out = Mcp @('{"jsonrpc":"2.0","id":43,"method":"tools/call","params":{"name":"punto_neg","arguments":{"pubkey":"' + $G + '"}}}')
Check "mcp punto_neg G = -G" ($out -like ('*' + $GN + '*'))
$out = Mcp @('{"jsonrpc":"2.0","id":44,"method":"tools/call","params":{"name":"punto_div","arguments":{"pubkey":"' + $G2 + '","divisor":2}}}')
Check "mcp punto_div 2G/2 = G" ($out -like ('*' + $G + '*'))
Check "mcp punto_div verificado" ($out -like '*verificado\":true*')
$out = Mcp @('{"jsonrpc":"2.0","id":45,"method":"tools/call","params":{"name":"hexagono","arguments":{"escalar":"1"}}}')
Check "mcp hexagono relaciones" ($out -like '*phi_igual_lambda\":true*')
Check "mcp hexagono vertices" (([regex]::Matches($out,'resultado\\\":')).Count -eq 6)
$out = Mcp @('{"jsonrpc":"2.0","id":46,"method":"tools/call","params":{"name":"crypto_help","arguments":{"topic":"puntos"}}}')
Check "mcp help puntos" ($out -like '*# puntos*')
$out = Mcp @('{"jsonrpc":"2.0","id":47,"method":"tools/call","params":{"name":"punto_mul","arguments":{"escalar":"0"}}}')
Check "mcp punto_mul escalar 0 isError" ($out -like '*isError*true*')
$out = Mcp @('{"jsonrpc":"2.0","id":15,"method":"tools/call","params":{"name":"vanity","arguments":{"tipo":"ethereum","patron":"z","modo":"empieza"}}}')
Check "mcp vanity eth rechaza 'z' con alfabeto" (($out -like '*isError*') -and ($out -like '*hex*'))
$out = Mcp @('{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"vanity","arguments":{"patron":"O0"}}}')
Check "mcp patron invalido isError" ($out -like '*"isError":true*')
$out = Mcp @('{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"noexiste","arguments":{}}}')
Check "mcp tool desconocida isError" ($out -like '*"isError":true*')
$out = Mcp @('{"jsonrpc":"2.0","id":10,"method":"metodo/raro"}')
Check "mcp method not found" ($out -like '*-32601*')
$out = Mcp @('{no es json}')
Check "mcp parse error" ($out -like '*-32700*')

Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue

Write-Host ""
Write-Host ("RESULTADO: {0} ok, {1} fail (total {2})" -f $script:pass, $script:fail, ($script:pass + $script:fail))
if ($script:fail -gt 0) { exit 1 }
exit 0
