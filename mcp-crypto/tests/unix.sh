#!/bin/sh
# Harness de casos de uso (POSIX / Linux). Prueba el binario cross-compilado
# (zig build unix) tanto en CLI como en MCP por stdio.
#   Uso:  sh tests/unix.sh [ruta-al-binario]
# Por defecto: zig-out/unix/mcp-crypto
set -u

BIN="${1:-$(dirname "$0")/../zig-out/unix/mcp-crypto}"
if [ ! -x "$BIN" ]; then
  echo "Falta el binario: $BIN (compila con zig build unix)"
  exit 1
fi

TD=$(mktemp -d 2>/dev/null || mktemp -d -t mcp-crypto)
trap 'rm -rf "$TD"' EXIT

pass=0; fail=0
check() {
  if eval "$2"; then pass=$((pass+1)); printf 'ok   %s\n' "$1"
  else fail=$((fail+1)); printf 'FAIL %s\n' "$1"; fi
}
cli() { "$BIN" "$@" 2>/dev/null; }

C1=0000000000000000000000000000000000000000000000000000000000000001
PK20=03af5a13d03a858342aea7dcc0772d66d65b83f6fa17988568cc219866a99436cc
FRASE="abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
# Frase española del vector cero (BIP-39 es). "ábaco" NFKD = 'a' + U+0301 (CC 81) + "baco".
ABACO=$(printf 'a\314\201baco')
FRASE_ES="$ABACO $ABACO $ABACO $ABACO $ABACO $ABACO $ABACO $ABACO $ABACO $ABACO $ABACO abierto"

# ---- CLI: derivar ----
check "derivar p2pkh clave=1"      'cli --derivar --clave $C1 | grep -q "1BgGZ9tcN4rm9KBzDn7KprQz87SZ26SAMH"'
check "derivar p2wpkh clave=1"     'cli --derivar --clave $C1 | grep -q "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"'
check "derivar eth clave=1"        'cli --derivar --clave $C1 | grep -q "0x7E5F4552091A69125d5DfCb7b8C2659029395Bdf"'
check "derivar wif comp"           'cli --derivar --clave $C1 | grep -q "KwDiBf89QgGbjEhKnhXJuH7LrciVrZi3qYjgd9M7rFU73sVHnoWn"'
check "derivar wif uncomp"         'cli --derivar --clave $C1 | grep -q "5HpHagT65TZzG1PH3CSu63k8DbpvD8s5ip4nEB3kEsreAnchuDf"'
check "derivar pubkey comp"        'cli --derivar --clave $C1 | grep -q "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798"'
check "derivar hex impar f4240"    'cli --derivar --clave f4240 | grep -q "\"clave_privada_dec\":\"1000000\""'
check "derivar desde WIF"          'cli --derivar --clave KwDiBf89QgGbjEhKnhXJuH7LrciVrZi3qYjgd9M7rFU73sVHnoWn | grep -q "\"clave_privada_dec\":\"1\""'
check "derivar acepta 0x"          'cli --derivar --clave 0x0000000000000000000000000000000000000000000000000000000000000001 | grep -q "\"clave_privada_dec\":\"1\""'
# `derivar` tambien acepta un mnemotico BIP-39 (ruta estandar segun --tipo).
check "derivar mnemotico p2pkh"     'cli --derivar --frase "$FRASE" --tipo p2pkh | grep -q "1LqBGSKuX5yYUonjxT5qGfpUsXKYYWeabA"'
check "derivar mnemotico ruta m/44" 'cli --derivar --frase "$FRASE" --tipo p2pkh | grep -q "m/44'\''/0'\''/0'\''/0/0"'
check "derivar mnemotico idioma en" 'cli --derivar --frase "$FRASE" --tipo p2pkh | grep -q "\"idioma\":\"en\""'
check "derivar mnemotico sin aviso" '! cli --derivar --frase "$FRASE" --tipo p2pkh | grep -q "\"aviso\":"'
check "derivar mnemotico eth"       'cli --derivar --frase "$FRASE" --tipo eth | grep -q "0x9858EfFD232B4033E47d90003D41EC34EcaEda94"'
check "derivar mnemotico ruta explicita" 'cli --derivar --frase "$FRASE" --tipo p2wpkh --ruta "m/84h/0h/0h/0/5" | grep -q "bc1qnpzzqjzet8gd5gl8l6gzhuc4s9xv0djt0rlu7a"'
check "derivar mnemotico cuenta/indice" 'cli --derivar --frase "$FRASE" --tipo p2pkh --cuenta 2 --indice 7 | grep -q "m/44'\''/0'\''/2'\''/0/7"'
check "derivar mnemotico autodetecta es" "cli --derivar --frase \"$FRASE_ES\" --tipo eth --passphrase TREZOR | grep -q '\"idioma\":\"es\"'"
check "derivar mnemotico es vector eth" "cli --derivar --frase \"$FRASE_ES\" --tipo eth --passphrase TREZOR | grep -q 0xEA844B59FFb381BCCD7ae2E9172854986a0db8A6"
check "derivar mnemotico idioma erroneo" "! cli --derivar --frase \"$FRASE_ES\" --idioma en"
check "derivar mnemotico frase invalida" '! cli --derivar --frase "hola mundo"'
check "derivar sin clave ni mnemotico" '! cli --derivar'

# ---- CLI: generar ----
check "generar 3 p2pkh"            'test $(cli --generar --tipo p2pkh --cantidad 3 --semilla-hex $C1 | grep -o clave_privada | wc -l) -eq 3'
check "generar determinista"       'test "$(cli --generar --cantidad 2 --semilla-hex $C1)" = "$(cli --generar --cantidad 2 --semilla-hex $C1)"'
check "generar eth 0x"             'cli --generar --tipo eth --cantidad 1 --semilla-hex $C1 | grep -q "\"direccion\":\"0x"'
check "generar sin aviso"           '! cli --generar --cantidad 1 --semilla-hex $C1 | grep -q "\"aviso\":"'
check "generar semilla texto hash" 'cli --generar --cantidad 1 --semilla "mi frase secreta" | grep -q "\"origen\":\"texto-hasheada\""'
check "generar semilla texto reprodu" 'test "$(cli --generar --cantidad 2 --semilla hola)" = "$(cli --generar --cantidad 2 --semilla hola)"'
check "generar semillas texto distintas" 'test "$(cli --generar --cantidad 1 --semilla aa)" != "$(cli --generar --cantidad 1 --semilla bb)"'
check "generar auto != texto"      'test "$(cli --generar --cantidad 1)" != "$(cli --generar --cantidad 1 --semilla xx)"'

# ---- CLI: mnemonico ----
check "mnemonico 12 palabras"      'test $(cli --mnemonico --palabras 12 --cantidad 1 --semilla mnemo1 | sed -n "s/.*\"mnemonico\":\"\([^\"]*\)\".*/\1/p" | tr " " "\n" | wc -l) -eq 12'
check "mnemonico entropia 16B"     'cli --mnemonico --palabras 12 --cantidad 1 --semilla mnemo1 | grep -q "\"entropia_hex\":\"[0-9a-f]\{32\}\""'
check "mnemonico seed 64B"         'cli --mnemonico --palabras 12 --cantidad 1 --semilla mnemo1 | grep -q "\"seed_hex\":\"[0-9a-f]\{128\}\""'
check "mnemonico 5 direcciones"    'test $(cli --mnemonico --palabras 12 --cantidad 1 --semilla mnemo1 | grep -o "\"direccion\":\"" | wc -l) -eq 5'
check "mnemonico sin aviso"        '! cli --mnemonico --palabras 12 --cantidad 1 --semilla mnemo1 | grep -q "\"aviso\":"'
check "mnemonico determinista"     'test "$(cli --mnemonico --palabras 15 --cantidad 2 --semilla mnemo1)" = "$(cli --mnemonico --palabras 15 --cantidad 2 --semilla mnemo1)"'
check "mnemonico 24 palabras"      'test $(cli --mnemonico --palabras 24 --cantidad 1 --semilla x | sed -n "s/.*\"mnemonico\":\"\([^\"]*\)\".*/\1/p" | tr " " "\n" | wc -l) -eq 24'
check "mnemonico vector p2pkh"     'cli --mnemonico --frase "$FRASE" --tipo p2pkh | grep -q "1LqBGSKuX5yYUonjxT5qGfpUsXKYYWeabA"'
check "mnemonico vector p2sh"      'cli --mnemonico --frase "$FRASE" --tipo p2sh | grep -q "37VucYSaXLCAsxYyAPfbSi9eh4iEcbShgf"'
check "mnemonico vector p2wpkh"    'cli --mnemonico --frase "$FRASE" --tipo p2wpkh | grep -q "bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu"'
check "mnemonico vector p2tr"      'cli --mnemonico --frase "$FRASE" --tipo p2tr | grep -q "bc1p5cyxnuxmeuwuvkwfem96lqzszd02n6xdcjrs20cac6yqjjwudpxqkedrcr"'
check "mnemonico vector eth"       'cli --mnemonico --frase "$FRASE" --tipo eth | grep -q "0x9858EfFD232B4033E47d90003D41EC34EcaEda94"'
check "mnemonico vector seed"      'cli --mnemonico --frase "$FRASE" --tipo eth | grep -q "5eb00bbddcf069084889a8ab9155568165f5c453ccb85e70811aaed6f6da5fc1"'
check "mnemonico entropia cero"    'cli --mnemonico --frase "$FRASE" --tipo eth | grep -q "\"entropia_hex\":\"00000000000000000000000000000000\""'
check "mnemonico indice 5"         'cli --mnemonico --frase "$FRASE" --tipo eth --indice 5 | grep -q "m/44'\''/60'\''/0'\''/0/5"'
check "mnemonico ruta explicita"   'cli --mnemonico --frase "$FRASE" --tipo p2wpkh --ruta "m/84h/0h/0h/0/5" | grep -q "bc1qnpzzqjzet8gd5gl8l6gzhuc4s9xv0djt0rlu7a"'
check "mnemonico palabras invalidas" '! cli --mnemonico --palabras 13'
check "mnemonico checksum invalido"  '! cli --mnemonico --frase "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon"'
check "mnemonico frase corta"      '! cli --mnemonico --frase "hola mundo"'
check "mnemonico tipo invalido"    '! cli --mnemonico --tipo nope'
check "mnemonico cantidad>20"      '! cli --mnemonico --cantidad 21'
check "mnemonico ruta invalida"    '! cli --mnemonico --frase "$FRASE" --ruta "m/84/0/x"'
check "mnemonico indice negativo"  '! cli --mnemonico --indice -1'

# ---- CLI: mnemonico (idioma español) ----
check "mnemonico es marca idioma"   'cli --mnemonico --palabras 12 --idioma es --semilla mnemo1 | grep -q "\"idioma\":\"es\""'
check "mnemonico es != en"          'test "$(cli --mnemonico --palabras 12 --idioma es --semilla m1)" != "$(cli --mnemonico --palabras 12 --idioma en --semilla m1)"'
check "mnemonico es 12 palabras"    'test $(cli --mnemonico --palabras 12 --idioma es --semilla mnemo1 | sed -n "s/.*\"mnemonico\":\"\([^\"]*\)\".*/\1/p" | tr " " "\n" | wc -l) -eq 12'
check "mnemonico es vector seed"    "cli --mnemonico --frase \"$FRASE_ES\" --idioma es --tipo eth --passphrase TREZOR | grep -q 29a2ee16de47d07025de37e7d9c596869439f9bcd26a702d2bae64db2bf0f68383841c5444b5b3bd39dd720d2ebe59969e110e5955c8e6d32c6c3294fd87439b"
check "mnemonico es vector eth"     "cli --mnemonico --frase \"$FRASE_ES\" --idioma es --tipo eth --passphrase TREZOR | grep -q 0xEA844B59FFb381BCCD7ae2E9172854986a0db8A6"
check "mnemonico es entropia cero"  'cli --mnemonico --frase "$FRASE_ES" --idioma es --tipo eth | grep -q "\"entropia_hex\":\"00000000000000000000000000000000\""'
check "mnemonico es autodetecta"      "cli --mnemonico --frase \"$FRASE_ES\" --tipo eth --passphrase TREZOR | grep -q 0xEA844B59FFb381BCCD7ae2E9172854986a0db8A6"
check "mnemonico es autodetecta idioma" "cli --mnemonico --frase \"$FRASE_ES\" --tipo eth --passphrase TREZOR | grep -q '\"idioma\":\"es\"'"
check "mnemonico en autodetecta idioma" 'cli --mnemonico --frase "$FRASE" --tipo eth | grep -q "\"idioma\":\"en\""'
check "mnemonico idioma es para frase en" "! cli --mnemonico --frase \"$FRASE\" --idioma es"
check "mnemonico idioma en para frase es" "! cli --mnemonico --frase \"$FRASE_ES\" --idioma en"
check "mnemonico idioma invalido"   '! cli --mnemonico --palabras 12 --idioma de'
check "mnemonico idioma alias"      'cli --mnemonico --palabras 12 --idioma espanol | grep -q "\"idioma\":\"es\""'
check "mnemonico es 24 palabras"    'test $(cli --mnemonico --palabras 24 --idioma es --semilla x | sed -n "s/.*\"mnemonico\":\"\([^\"]*\)\".*/\1/p" | tr " " "\n" | wc -l) -eq 24'

# ---- CLI: firmar / verificar (Schnorr BIP-340) ----
SK3=0000000000000000000000000000000000000000000000000000000000000003
M32=0000000000000000000000000000000000000000000000000000000000000000
PKX0=f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9
SIG0=e907831f80848d1069a5371b402410364bdf1c5f8307b0084c55f1ce2dca821525f66a4a85ea8b71e482a74f382d2ce5ebeee8fdb2172f477df4900d310536c0
check "firmar vector #0 pubkey"    'cli --firmar --clave $SK3 --mensaje-hex $M32 --aux $M32 | grep -q "\"pubkey_xonly\":\"$PKX0\""'
check "firmar vector #0 firma"     'cli --firmar --clave $SK3 --mensaje-hex $M32 --aux $M32 | grep -q "\"firma\":\"$SIG0\""'
check "firmar sin aviso"           '! cli --firmar --clave $SK3 --mensaje hola | grep -q "\"aviso\":"'
check "firmar texto utf8"          'cli --firmar --clave $C1 --mensaje "hola mundo" | grep -q "\"mensaje_hex\":\"686f6c61206d756e646f\""'
check "firmar determinista"        'test "$(cli --firmar --clave $C1 --mensaje hola --semilla s1)" = "$(cli --firmar --clave $C1 --mensaje hola --semilla s1)"'
check "verificar valida"           'cli --verificar --pubkey $PKX0 --firma $SIG0 --mensaje-hex $M32 | grep -q "\"valida\":true"'
check "verificar mensaje alterado" 'cli --verificar --pubkey $PKX0 --firma $SIG0 --mensaje hola | grep -q "\"valida\":false"'
check "verificar pubkey comprimida" 'cli --verificar --pubkey 02$PKX0 --firma $SIG0 --mensaje-hex $M32 | grep -q "\"valida\":true"'
check "firmar clave invalida"      '! cli --firmar --clave zzz --mensaje x'
check "firmar sin mensaje"         '! cli --firmar --clave $C1'
check "firmar aux invalida"        '! cli --firmar --clave $C1 --mensaje x --aux 00'
check "verificar firma invalida"   '! cli --verificar --pubkey $PKX0 --firma 00 --mensaje x'

# ---- CLI: entropia ----
check "entropia ok"                'cli --entropia | grep -q "\"ok\":true"'
check "entropia fuentes"           'cli --entropia | grep -q "\"fuentes\":"'
check "entropia kat sha256"        'cli --entropia | grep -q "\"kat_sha256\":true"'
check "entropia unicos 16"         'cli --entropia | grep -q "\"unicos\":16"'

# ---- CLI: cifrado AEAD / Poly1305 ----
AEKEY=808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f
AENONCE=070000004041424344454647
AECT=d31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d63dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b67ecd3b3692ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc3ff4def08e4b7a9de576d26586cec64b6116
AETAG=1ae10b594f09e26a7e902ecbd0600691
AETEXT=4c616469657320616e642047656e746c656d656e206f662074686520636c617373206f66202739393a204966204920636f756c64206f6666657220796f75206f6e6c79206f6e652074697020666f7220746865206675747572652c2073756e73637265656e20776f756c642062652069742e
check "cifrar chacha20poly1305 RFC 8439 ct" 'cli --cifrar --algoritmo chacha20poly1305 --clave $AEKEY --nonce $AENONCE --aad-hex 50515253c0c1c2c3c4c5c6c7 --texto-hex $AETEXT | grep -q "\"ciphertext_hex\":\"$AECT\""'
check "cifrar chacha20poly1305 RFC 8439 tag" 'cli --cifrar --algoritmo chacha20poly1305 --clave $AEKEY --nonce $AENONCE --aad-hex 50515253c0c1c2c3c4c5c6c7 --texto-hex $AETEXT | grep -q "\"tag\":\"$AETAG\""'
check "descifrar chacha20poly1305 RFC 8439" 'cli --descifrar --algoritmo chacha20poly1305 --clave $AEKEY --nonce $AENONCE --aad-hex 50515253c0c1c2c3c4c5c6c7 --combinado-hex $AECT$AETAG | grep -q "Ladies and Gentlemen"'
check "descifrar tamper -> valido=false" 'cli --descifrar --algoritmo chacha20poly1305 --clave $AEKEY --nonce $AENONCE --aad-hex 50515253c0c1c2c3c4c5c6c7 --combinado-hex ${AECT}1ae10b594f09e26a7e902ecbd0600692 | grep -q "\"valido\":false"'
check "poly1305 RFC 8439" 'cli --poly1305 --clave 85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b --texto "Cryptographic Forum Research Group" | grep -q "\"tag\":\"a8061dc1305136c6c22b8baf0c0127a9\""'
check "cifrar xchacha20poly1305 vector" 'cli --cifrar --algoritmo xchacha20poly1305 --clave $AEKEY --nonce 404142434445464748494a4b4c4d4e4f5051525354555657 --aad-hex 50515253c0c1c2c3c4c5c6c7 --texto-hex $AETEXT | grep -q "c0875924c1c7987947deafd8780acf49"'
check "cifrar AAD en flujo falla" '! cli --cifrar --algoritmo chacha20 --texto x --aad no'
check "descifrar sin clave falla" '! cli --descifrar --combinado-hex 00000000000000000000000000000000'

# ---- CLI: cifrado de archivos + multicore ----
FSRC="$TD/informe.txt"
FENC="$TD/informe.enc"
FDEC="$TD/informe.dec"
printf 'archivo de prueba MCPC\n' > "$FSRC"
FJSON=$(cli --cifrar --archivo "$FSRC" --salida "$FENC" --algoritmo xchacha20poly1305 --hilos 0)
printf '%s' "$FJSON" > "$TD/f.json"
FKEY=$(printf '%s' "$FJSON" | sed -n 's/.*"clave_hex":"\([0-9a-f]*\)".*/\1/p')
check "archivo cifrado existe" "test -f '$FENC'"
check "archivo cifrado clave" "test ${#FKEY} -eq 64"
check "archivo cifrado tag" "grep -q '\"tag\":\"' '$TD/f.json'"
check "archivo pequeno un core" "grep -q '\"hilos\":1,\"paralelo\":false' '$TD/f.json'"
check "archivo descifrado valido" "cli --descifrar --archivo '$FENC' --salida '$FDEC' --clave '$FKEY' | grep -q '\"valido\":true'"
check "archivo descifrado coincide" "cmp -s '$FSRC' '$FDEC'"

# Tamper: el tag falla y no debe existir salida.
FBAD="$TD/informe-bad.enc"
FBADOUT="$TD/informe-bad.dec"
cp "$FENC" "$FBAD"
FB=$(od -An -tu1 -j20 -N1 "$FBAD" | tr -d ' ')
FN=$((FB ^ 1))
printf "\\$(printf '%03o' "$FN")" | dd of="$FBAD" bs=1 seek=20 count=1 conv=notrunc 2>/dev/null
check "archivo tamper valido=false" "cli --descifrar --archivo '$FBAD' --salida '$FBADOUT' --clave '$FKEY' | grep -q '\"valido\":false'"
check "archivo tamper sin salida" "test ! -e '$FBADOUT'"

# Archivo grande: debe usar varios hilos si hay >1 CPU.
FLARGE="$TD/grande.bin"
FLENC="$TD/grande.enc"
FLD="$TD/grande.dec"
dd if=/dev/zero of="$FLARGE" bs=1048576 count=9 2>/dev/null
LJSON=$(cli --cifrar --archivo "$FLARGE" --salida "$FLENC" --algoritmo chacha20poly1305 --hilos 0)
printf '%s' "$LJSON" > "$TD/l.json"
LKEY=$(printf '%s' "$LJSON" | sed -n 's/.*"clave_hex":"\([0-9a-f]*\)".*/\1/p')
CPUS=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)
if [ "$CPUS" -gt 1 ]; then
  check "archivo grande multicore" "grep -q '\"paralelo\":true' '$TD/l.json'"
else
  check "archivo grande 1 CPU" "grep -q '\"hilos\":1,\"paralelo\":false' '$TD/l.json'"
fi
check "archivo grande round-trip" "cli --descifrar --archivo '$FLENC' --salida '$FLD' --clave '$LKEY' | grep -q '\"valido\":true' && cmp -s '$FLARGE' '$FLD'"
check "hilos=1 fuerza un core" "cli --cifrar --archivo '$FLARGE' --salida '$TD/grande-1.enc' --algoritmo chacha20poly1305 --hilos 1 | grep -q '\"hilos\":1,\"paralelo\":false'"
check "archivo inexistente falla" "! cli --cifrar --archivo '$TD/no-existe.bin'"

# ---- CLI: vanity ----
check "vanity p2pkh encontrado"    'cli --vanity --patron abc --cantidad 1 --segundos 20 | grep -q "\"encontrados\":1"'
check "vanity direccion 1abc"      'cli --vanity --patron abc --cantidad 1 --segundos 20 | grep -qi "\"direccion\":\"1ab"'
check "vanity intentos>0"          '! cli --vanity --patron abc --cantidad 1 --segundos 20 | grep -q "\"intentos\":0,"'
check "vanity eth sufijo"          'cli --vanity --tipo eth --modo sufijo --patron dead --cantidad 1 --segundos 20 | grep -Eiqi "\"direccion\":\"0x[0-9a-f]*dead\""'
check "vanity patrones[] 2"        'cli --vanity --patrones a,b --cantidad 2 --segundos 30 | grep -q "\"encontrados\":2"'
check "vanity alias btc-p2pkh empieza" 'cli --vanity --tipo btc-p2pkh --empieza 77 --cantidad 1 --segundos 20 --hilos 1 | grep -q "\"direccion\":\"177"'
check "vanity alias btc-segwit contiene" 'cli --vanity --tipo btc-segwit --contiene aq --cantidad 1 --segundos 25 --hilos 1 | grep -q "bc1q.*aq"'
check "vanity alias btc-p2sh termina" 'cli --vanity --tipo btc-p2sh --termina xyz --cantidad 1 --segundos 25 --hilos 1 | grep -Eqi "\"direccion\":\"3[^\"]*xyz\""'
check "vanity alias ethereum insensitivo" 'cli --vanity --tipo ethereum --termina dead --insensitivo --cantidad 1 --segundos 20 --hilos 1 | grep -Eiqi "\"direccion\":\"0x[0-9a-f]*dead\""'
check "vanity tipo mayusculas"     'cli --vanity --tipo ETH --patron dead --modo empieza --cantidad 1 --segundos 25 --hilos 1 | grep -q "\"tipo\":\"eth\""'
check "vanity rechaza x en eth"    '! cli --vanity --tipo eth --empieza x'
check "vanity rechaza 0x en eth"   '! cli --vanity --tipo eth --patron 0x11'
check "vanity rechaza b en bech32" '! cli --vanity --tipo p2wpkh --empieza b'
check "vanity rechaza O en base58" '! cli --vanity --tipo p2pkh --empieza O'
check "vanity tipo invalido"       '! cli --vanity --tipo btc-p2xxx --empieza a'
check "vanity patrones+empieza"    '! cli --vanity --patrones a,b --empieza a'
check "vanity error nombra alfabeto" '"$BIN" --vanity --tipo ethereum --empieza x 2>&1 | grep -q "hex"'

# ---- CLI: puzzle ----
check "puzzle bits=20 encontrada"  'cli --puzzle --pubkey $PK20 --bits 20 --segundos 30 | grep -q "\"encontrada\":true"'
check "puzzle clave 1000000"       'cli --puzzle --pubkey $PK20 --bits 20 --segundos 30 | grep -q "\"clave_privada_dec\":\"1000000\""'

# ---- CLI: ayuda / errores ----
check "help uso"                   'cli --help | grep -q -- "--derivar --clave HEX"'
check "help-topic vanity"          'cli --help-topic vanity | grep -q "# vanity"'
check "help-topic invalido falla"  '! cli --help-topic bogus'
check "patron base58 invalido"     '! cli --vanity --patron O0'
check "clave invalida falla"       '! cli --derivar --clave zzz'
check "clave cero falla"           '! cli --derivar --clave 0'
check "pubkey invalida falla"      '! cli --puzzle --pubkey 02de --bits 20'
check "bits fuera de rango falla"  '! cli --puzzle --pubkey $PK20 --bits 300'
check "argumento desconocido"      '! cli --bogus'

# ---- MCP ----
mcp() { printf '%s\n' "$@" | "$BIN" 2>/dev/null; }
# La version se toma del binario (--registro) para no quedar obsoleta en cada bump.
VER="$(cli --registro | sed -n 's/.*"version":"\([^"]*\)".*/\1/p')"
check "mcp initialize" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\"}" | grep -q "\"name\":\"mcp-crypto\""'
check "mcp initialize version $VER" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\"}" | grep -q "\"version\":\"'"$VER"'\""'
check "mcp ping" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}" | grep -q "\"result\":{}"'
check "mcp tools/list derivar" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}" | grep -q "\"name\":\"derivar\""'
check "mcp tools/list vanity"  'mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}" | grep -q "\"name\":\"vanity\""'
check "mcp tools/list puzzle"  'mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}" | grep -q "\"name\":\"puzzle\""'
check "mcp tools/list entropia" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}" | grep -q "\"name\":\"entropia\""'
check "mcp tools/list mnemonico" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}" | grep -q "\"name\":\"mnemonico\""'
check "mcp tools/list cifrar" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}" | grep -q "\"name\":\"cifrar\""'
check "mcp tools/list descifrar" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}" | grep -q "\"name\":\"descifrar\""'
check "mcp tools/list poly1305" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}" | grep -q "\"name\":\"poly1305\""'
check "mcp poly1305 RFC 8439" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":50,\"method\":\"tools/call\",\"params\":{\"name\":\"poly1305\",\"arguments\":{\"clave\":\"85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b\",\"mensaje\":\"Cryptographic Forum Research Group\"}}}" | grep -q "a8061dc1305136c6c22b8baf0c0127a9"'
check "mcp cifrar chacha20poly1305 RFC 8439" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":51,\"method\":\"tools/call\",\"params\":{\"name\":\"cifrar\",\"arguments\":{\"algoritmo\":\"chacha20poly1305\",\"clave\":\"808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f\",\"nonce\":\"070000004041424344454647\",\"aad_hex\":\"50515253c0c1c2c3c4c5c6c7\",\"texto_hex\":\"4c616469657320616e642047656e746c656d656e206f662074686520636c617373206f66202739393a204966204920636f756c64206f6666657220796f75206f6e6c79206f6e652074697020666f7220746865206675747572652c2073756e73637265656e20776f756c642062652069742e\"}}}" | grep -q "d31a8d34648e60db7b86afbc53ef7ec2"'
check "mcp cifrar xchacha20poly1305 vector" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":52,\"method\":\"tools/call\",\"params\":{\"name\":\"cifrar\",\"arguments\":{\"algoritmo\":\"xchacha20poly1305\",\"clave\":\"808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f\",\"nonce\":\"404142434445464748494a4b4c4d4e4f5051525354555657\",\"aad_hex\":\"50515253c0c1c2c3c4c5c6c7\",\"texto_hex\":\"4c616469657320616e642047656e746c656d656e206f662074686520636c617373206f66202739393a204966204920636f756c64206f6666657220796f75206f6e6c79206f6e652074697020666f7220746865206675747572652c2073756e73637265656e20776f756c642062652069742e\"}}}" | grep -q "c0875924c1c7987947deafd8780acf49"'
check "mcp descifrar sin clave isError" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":53,\"method\":\"tools/call\",\"params\":{\"name\":\"descifrar\",\"arguments\":{\"algoritmo\":\"xchacha20poly1305\",\"combinado_hex\":\"00000000000000000000000000000000\"}}}" | grep -q "\"isError\":true"'

# ---- MCP: cifrado de archivos ----
MSRC="$TD/mcp-file.txt"
MENC="$TD/mcp-file.enc"
MDEC="$TD/mcp-file.dec"
printf 'MCP archivo de prueba\n' > "$MSRC"
MOUT=$(mcp "{\"jsonrpc\":\"2.0\",\"id\":70,\"method\":\"tools/call\",\"params\":{\"name\":\"cifrar\",\"arguments\":{\"ruta\":\"$MSRC\",\"salida\":\"$MENC\",\"algoritmo\":\"xchacha20poly1305\",\"hilos\":0}}}")
printf '%s' "$MOUT" > "$TD/m1.json"
MKEY=$(printf '%s' "$MOUT" | grep -o '[0-9a-f]\{64\}' | head -n 1)
check "mcp cifrar archivo modo" "grep -q 'modo.*archivo' '$TD/m1.json'"
check "mcp cifrar archivo existe" "test -f '$MENC'"
check "mcp cifrar archivo clave" "test ${#MKEY} -eq 64"
MOUT2=$(mcp "{\"jsonrpc\":\"2.0\",\"id\":71,\"method\":\"tools/call\",\"params\":{\"name\":\"descifrar\",\"arguments\":{\"ruta\":\"$MENC\",\"salida\":\"$MDEC\",\"clave\":\"$MKEY\"}}}")
printf '%s' "$MOUT2" > "$TD/m2.json"
check "mcp descifrar archivo valido" "grep -q 'valido.*true' '$TD/m2.json'"
check "mcp descifrar archivo coincide" "cmp -s '$MSRC' '$MDEC'"
check "mcp tools/list cifrar ruta" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":72,\"method\":\"tools/list\"}" | grep -q "\"ruta\""'
check "mcp tools/list cifrar hilos" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":73,\"method\":\"tools/list\"}" | grep -q "\"hilos\""'
check "mcp help cifrar" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":54,\"method\":\"tools/call\",\"params\":{\"name\":\"crypto_help\",\"arguments\":{\"topic\":\"cifrar\"}}}" | grep -q "# cifrar"'
check "mcp call mnemonico" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":12,\"method\":\"tools/call\",\"params\":{\"name\":\"mnemonico\",\"arguments\":{\"palabras\":12,\"cantidad\":1,\"tipo\":\"eth\",\"semilla\":\"mcp1\"}}}" | grep -q "0x"'
check "mcp mnemonico frase vector" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":13,\"method\":\"tools/call\",\"params\":{\"name\":\"mnemonico\",\"arguments\":{\"mnemonico\":\"$FRASE\",\"tipo\":\"p2wpkh\"}}}" | grep -q "bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu"'
check "mcp mnemonico palabras invalidas" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":14,\"method\":\"tools/call\",\"params\":{\"name\":\"mnemonico\",\"arguments\":{\"palabras\":13}}}" | grep -q "\"isError\":true"'
check "mcp mnemonico checksum invalido" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":15,\"method\":\"tools/call\",\"params\":{\"name\":\"mnemonico\",\"arguments\":{\"mnemonico\":\"abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon\"}}}" | grep -q "Checksum"'
check "mcp mnemonico idioma es" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":90,\"method\":\"tools/call\",\"params\":{\"name\":\"mnemonico\",\"arguments\":{\"palabras\":12,\"idioma\":\"es\",\"tipo\":\"eth\",\"semilla\":\"mcp1\"}}}" | grep -q "idioma.*es"'
check "mcp mnemonico es vector eth" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":91,\"method\":\"tools/call\",\"params\":{\"name\":\"mnemonico\",\"arguments\":{\"mnemonico\":\"$FRASE_ES\",\"idioma\":\"es\",\"tipo\":\"eth\",\"passphrase\":\"TREZOR\"}}}" | grep -q 0xEA844B59FFb381BCCD7ae2E9172854986a0db8A6'
check "mcp mnemonico es autodetecta" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":94,\"method\":\"tools/call\",\"params\":{\"name\":\"mnemonico\",\"arguments\":{\"mnemonico\":\"$FRASE_ES\",\"tipo\":\"eth\",\"passphrase\":\"TREZOR\"}}}" | grep -q 0xEA844B59FFb381BCCD7ae2E9172854986a0db8A6'
check "mcp call derivar mnemotico" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":95,\"method\":\"tools/call\",\"params\":{\"name\":\"derivar\",\"arguments\":{\"mnemonico\":\"$FRASE\",\"tipo\":\"p2wpkh\"}}}" | grep -q bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu'
check "mcp derivar mnemotico idioma" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":96,\"method\":\"tools/call\",\"params\":{\"name\":\"derivar\",\"arguments\":{\"frase\":\"$FRASE\",\"tipo\":\"p2pkh\"}}}" | grep -q "idioma.*en"'
check "mcp mnemonico idioma invalido" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":92,\"method\":\"tools/call\",\"params\":{\"name\":\"mnemonico\",\"arguments\":{\"palabras\":12,\"idioma\":\"de\"}}}" | grep -q "\"isError\":true"'
check "mcp help mnemonico idioma" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":93,\"method\":\"tools/call\",\"params\":{\"name\":\"crypto_help\",\"arguments\":{\"topic\":\"mnemonico\"}}}" | grep -q "idioma"'
check "mcp help mnemonico" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":16,\"method\":\"tools/call\",\"params\":{\"name\":\"crypto_help\",\"arguments\":{\"topic\":\"mnemonico\"}}}" | grep -q "# mnemonico"'
check "mcp tools/list firmar" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":22,\"method\":\"tools/list\"}" | grep -q "\"name\":\"firmar\""'
check "mcp tools/list verificar" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":23,\"method\":\"tools/list\"}" | grep -q "\"name\":\"verificar\""'
check "mcp call firmar vector #0" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":24,\"method\":\"tools/call\",\"params\":{\"name\":\"firmar\",\"arguments\":{\"clave\":\"$SK3\",\"mensaje_hex\":\"$M32\",\"aux\":\"$M32\"}}}" | grep -q "$SIG0"'
check "mcp call verificar valida" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":25,\"method\":\"tools/call\",\"params\":{\"name\":\"verificar\",\"arguments\":{\"pubkey\":\"$PKX0\",\"firma\":\"$SIG0\",\"mensaje_hex\":\"$M32\"}}}" | grep -q "valida.*true"'
check "mcp call verificar false" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":26,\"method\":\"tools/call\",\"params\":{\"name\":\"verificar\",\"arguments\":{\"pubkey\":\"$PKX0\",\"firma\":\"$SIG0\",\"mensaje\":\"otro\"}}}" | grep -q "valida.*false"'
check "mcp firmar sin mensaje" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":27,\"method\":\"tools/call\",\"params\":{\"name\":\"firmar\",\"arguments\":{\"clave\":\"$SK3\"}}}" | grep -q "\"isError\":true"'
check "mcp help firmar" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":28,\"method\":\"tools/call\",\"params\":{\"name\":\"crypto_help\",\"arguments\":{\"topic\":\"firmar\"}}}" | grep -q "# firmar"'
check "mcp call derivar" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"tools/call\",\"params\":{\"name\":\"derivar\",\"arguments\":{\"clave\":\"$C1\"}}}" | grep -q "1BgGZ9tcN4rm9KBzDn7KprQz87SZ26SAMH"'
check "mcp call puzzle"  'mcp "{\"jsonrpc\":\"2.0\",\"id\":4,\"method\":\"tools/call\",\"params\":{\"name\":\"puzzle\",\"arguments\":{\"pubkey\":\"$PK20\",\"bits\":20,\"segundos\":30}}}" | grep -q "encontrada"'
check "mcp call entropia" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":8,\"method\":\"tools/call\",\"params\":{\"name\":\"entropia\",\"arguments\":{}}}" | grep -q "kat_sha256"'
check "mcp call generar semilla texto" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":9,\"method\":\"tools/call\",\"params\":{\"name\":\"generar\",\"arguments\":{\"cantidad\":1,\"semilla\":\"hola\"}}}" | grep -q "texto-hasheada"'
check "mcp call vanity alias" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":10,\"method\":\"tools/call\",\"params\":{\"name\":\"vanity\",\"arguments\":{\"tipo\":\"btc-segwit\",\"patron\":\"aq\",\"modo\":\"empieza\",\"cantidad\":1,\"segundos\":25,\"hilos\":1}}}" | grep -q "bc1q"'
check "mcp vanity eth rechaza" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":11,\"method\":\"tools/call\",\"params\":{\"name\":\"vanity\",\"arguments\":{\"tipo\":\"ethereum\",\"patron\":\"z\",\"modo\":\"empieza\"}}}" | grep -q "hex"'
check "mcp call help tipos" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":5,\"method\":\"tools/call\",\"params\":{\"name\":\"crypto_help\",\"arguments\":{\"topic\":\"tipos\"}}}" | grep -q "tipos de direccion"'
check "mcp patron invalido isError" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":6,\"method\":\"tools/call\",\"params\":{\"name\":\"vanity\",\"arguments\":{\"patron\":\"O0\"}}}" | grep -q "\"isError\":true"'
check "mcp method not found" 'mcp "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"raro\"}" | grep -q -- "-32601"'
check "mcp parse error" 'mcp "{no es json}" | grep -q -- "-32700"'

echo ""
echo "RESULTADO: $pass ok, $fail fail (total $((pass+fail)))"
[ "$fail" -gt 0 ] && exit 1
exit 0
