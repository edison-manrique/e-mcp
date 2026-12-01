const std = @import("std");

// ═══════════════════════════════════════════════════════════════════════════
//  source/bip39/wordlist_es.zig — BIP-39 Spanish Wordlist (2048 Words, NFKD)
//
//  Fuente: bitcoin/bips bip-0039/spanish.txt (bytes NFKD, sin precompuestos).
//  sha256(fichero oficial) = 46846a5a0139d1e3cb77293e521c2865f7bcdb82c44e8d0a06a2cd0ecba48c0b
//
//  OJO: la lista oficial NO está ordenada por bytes (usa colación española:
//  "a\u{301}baco" va antes de "abdomen"), así que `findWord` busca sobre un
//  índice ordenado por bytes (BY_SORTED) y devuelve el índice OFICIAL, que es
//  el que codifica los 11 bits del mnemónico. `getWord` usa el orden oficial.
// ═══════════════════════════════════════════════════════════════════════════

pub const WORDS_COUNT: usize = 2048;

const WORDLIST_RAW = "a\xcc\x81baco abdomen abeja abierto abogado abono aborto abrazo abrir abuelo abuso acabar academia acceso accio\xcc\x81n aceite acelga acento aceptar a\xcc\x81cido aclarar acne\xcc\x81 acoger acoso activo acto actriz actuar acudir acuerdo acusar adicto admitir adoptar adorno aduana adulto ae\xcc\x81reo afectar aficio\xcc\x81n afinar afirmar a\xcc\x81gil agitar agoni\xcc\x81a agosto agotar agregar agrio agua agudo a\xcc\x81guila aguja ahogo ahorro aire aislar ajedrez ajeno ajuste alacra\xcc\x81n alambre alarma alba a\xcc\x81lbum alcalde aldea alegre alejar alerta aleta alfiler alga algodo\xcc\x81n aliado aliento alivio alma almeja almi\xcc\x81bar altar alteza altivo alto altura alumno alzar amable amante amapola amargo amasar a\xcc\x81mbar a\xcc\x81mbito ameno amigo amistad amor amparo amplio ancho anciano ancla andar ande\xcc\x81n anemia a\xcc\x81ngulo anillo a\xcc\x81nimo ani\xcc\x81s anotar antena antiguo antojo anual anular anuncio an\xcc\x83adir an\xcc\x83ejo an\xcc\x83o apagar aparato apetito apio aplicar apodo aporte apoyo aprender aprobar apuesta apuro arado aran\xcc\x83a arar a\xcc\x81rbitro a\xcc\x81rbol arbusto archivo arco arder ardilla arduo a\xcc\x81rea a\xcc\x81rido aries armoni\xcc\x81a arne\xcc\x81s aroma arpa arpo\xcc\x81n arreglo arroz arruga arte artista asa asado asalto ascenso asegurar aseo asesor asiento asilo asistir asno asombro a\xcc\x81spero astilla astro astuto asumir asunto atajo ataque atar atento ateo a\xcc\x81tico atleta a\xcc\x81tomo atraer atroz atu\xcc\x81n audaz audio auge aula aumento ausente autor aval avance avaro ave avellana avena avestruz avio\xcc\x81n aviso ayer ayuda ayuno azafra\xcc\x81n azar azote azu\xcc\x81car azufre azul baba babor bache bahi\xcc\x81a baile bajar balanza balco\xcc\x81n balde bambu\xcc\x81 banco banda ban\xcc\x83o barba barco barniz barro ba\xcc\x81scula basto\xcc\x81n basura batalla bateri\xcc\x81a batir batuta bau\xcc\x81l bazar bebe\xcc\x81 bebida bello besar beso bestia bicho bien bingo blanco bloque blusa boa bobina bobo boca bocina boda bodega boina bola bolero bolsa bomba bondad bonito bono bonsa\xcc\x81i borde borrar bosque bote boti\xcc\x81n bo\xcc\x81veda bozal bravo brazo brecha breve brillo brinco brisa broca broma bronce brote bruja brusco bruto buceo bucle bueno buey bufanda bufo\xcc\x81n bu\xcc\x81ho buitre bulto burbuja burla burro buscar butaca buzo\xcc\x81n caballo cabeza cabina cabra cacao cada\xcc\x81ver cadena caer cafe\xcc\x81 cai\xcc\x81da caima\xcc\x81n caja cajo\xcc\x81n cal calamar calcio caldo calidad calle calma calor calvo cama cambio camello camino campo ca\xcc\x81ncer candil canela canguro canica canto can\xcc\x83a can\xcc\x83o\xcc\x81n caoba caos capaz capita\xcc\x81n capote captar capucha cara carbo\xcc\x81n ca\xcc\x81rcel careta carga carin\xcc\x83o carne carpeta carro carta casa casco casero caspa castor catorce catre caudal causa cazo cebolla ceder cedro celda ce\xcc\x81lebre celoso ce\xcc\x81lula cemento ceniza centro cerca cerdo cereza cero cerrar certeza ce\xcc\x81sped cetro chacal chaleco champu\xcc\x81 chancla chapa charla chico chiste chivo choque choza chuleta chupar ciclo\xcc\x81n ciego cielo cien cierto cifra cigarro cima cinco cine cinta cipre\xcc\x81s circo ciruela cisne cita ciudad clamor clan claro clase clave cliente clima cli\xcc\x81nica cobre coccio\xcc\x81n cochino cocina coco co\xcc\x81digo codo cofre coger cohete coji\xcc\x81n cojo cola colcha colegio colgar colina collar colmo columna combate comer comida co\xcc\x81modo compra conde conejo conga conocer consejo contar copa copia corazo\xcc\x81n corbata corcho cordo\xcc\x81n corona correr coser cosmos costa cra\xcc\x81neo cra\xcc\x81ter crear crecer crei\xcc\x81do crema cri\xcc\x81a crimen cripta crisis cromo cro\xcc\x81nica croqueta crudo cruz cuadro cuarto cuatro cubo cubrir cuchara cuello cuento cuerda cuesta cueva cuidar culebra culpa culto cumbre cumplir cuna cuneta cuota cupo\xcc\x81n cu\xcc\x81pula curar curioso curso curva cutis dama danza dar dardo da\xcc\x81til deber de\xcc\x81bil de\xcc\x81cada decir dedo defensa definir dejar delfi\xcc\x81n delgado delito demora denso dental deporte derecho derrota desayuno deseo desfile desnudo destino desvi\xcc\x81o detalle detener deuda di\xcc\x81a diablo diadema diamante diana diario dibujo dictar diente dieta diez difi\xcc\x81cil digno dilema diluir dinero directo dirigir disco disen\xcc\x83o disfraz diva divino doble doce dolor domingo don donar dorado dormir dorso dos dosis drago\xcc\x81n droga ducha duda duelo duen\xcc\x83o dulce du\xcc\x81o duque durar dureza duro e\xcc\x81bano ebrio echar eco ecuador edad edicio\xcc\x81n edificio editor educar efecto eficaz eje ejemplo elefante elegir elemento elevar elipse e\xcc\x81lite elixir elogio eludir embudo emitir emocio\xcc\x81n empate empen\xcc\x83o empleo empresa enano encargo enchufe enci\xcc\x81a enemigo enero enfado enfermo engan\xcc\x83o enigma enlace enorme enredo ensayo ensen\xcc\x83ar entero entrar envase envi\xcc\x81o e\xcc\x81poca equipo erizo escala escena escolar escribir escudo esencia esfera esfuerzo espada espejo espi\xcc\x81a esposa espuma esqui\xcc\x81 estar este estilo estufa etapa eterno e\xcc\x81tica etnia evadir evaluar evento evitar exacto examen exceso excusa exento exigir exilio existir e\xcc\x81xito experto explicar exponer extremo fa\xcc\x81brica fa\xcc\x81bula fachada fa\xcc\x81cil factor faena faja falda fallo falso faltar fama familia famoso farao\xcc\x81n farmacia farol farsa fase fatiga fauna favor fax febrero fecha feliz feo feria feroz fe\xcc\x81rtil fervor festi\xcc\x81n fiable fianza fiar fibra ficcio\xcc\x81n ficha fideo fiebre fiel fiera fiesta figura fijar fijo fila filete filial filtro fin finca fingir finito firma flaco flauta flecha flor flota fluir flujo flu\xcc\x81or fobia foca fogata fogo\xcc\x81n folio folleto fondo forma forro fortuna forzar fosa foto fracaso fra\xcc\x81gil franja frase fraude frei\xcc\x81r freno fresa fri\xcc\x81o frito fruta fuego fuente fuerza fuga fumar funcio\xcc\x81n funda furgo\xcc\x81n furia fusil fu\xcc\x81tbol futuro gacela gafas gaita gajo gala galeri\xcc\x81a gallo gamba ganar gancho ganga ganso garaje garza gasolina gastar gato gavila\xcc\x81n gemelo gemir gen ge\xcc\x81nero genio gente geranio gerente germen gesto gigante gimnasio girar giro glaciar globo gloria gol golfo goloso golpe goma gordo gorila gorra gota goteo gozar grada gra\xcc\x81fico grano grasa gratis grave grieta grillo gripe gris grito grosor gru\xcc\x81a grueso grumo grupo guante guapo guardia guerra gui\xcc\x81a guin\xcc\x83o guion guiso guitarra gusano gustar haber ha\xcc\x81bil hablar hacer hacha hada hallar hamaca harina haz hazan\xcc\x83a hebilla hebra hecho helado helio hembra herir hermano he\xcc\x81roe hervir hielo hierro hi\xcc\x81gado higiene hijo himno historia hocico hogar hoguera hoja hombre hongo honor honra hora hormiga horno hostil hoyo hueco huelga huerta hueso huevo huida huir humano hu\xcc\x81medo humilde humo hundir huraca\xcc\x81n hurto icono ideal idioma i\xcc\x81dolo iglesia iglu\xcc\x81 igual ilegal ilusio\xcc\x81n imagen ima\xcc\x81n imitar impar imperio imponer impulso incapaz i\xcc\x81ndice inerte infiel informe ingenio inicio inmenso inmune innato insecto instante intere\xcc\x81s i\xcc\x81ntimo intuir inu\xcc\x81til invierno ira iris ironi\xcc\x81a isla islote jabali\xcc\x81 jabo\xcc\x81n jamo\xcc\x81n jarabe jardi\xcc\x81n jarra jaula jazmi\xcc\x81n jefe jeringa jinete jornada joroba joven joya juerga jueves juez jugador jugo juguete juicio junco jungla junio juntar ju\xcc\x81piter jurar justo juvenil juzgar kilo koala labio lacio lacra lado ladro\xcc\x81n lagarto la\xcc\x81grima laguna laico lamer la\xcc\x81mina la\xcc\x81mpara lana lancha langosta lanza la\xcc\x81piz largo larva la\xcc\x81stima lata la\xcc\x81tex latir laurel lavar lazo leal leccio\xcc\x81n leche lector leer legio\xcc\x81n legumbre lejano lengua lento len\xcc\x83a leo\xcc\x81n leopardo lesio\xcc\x81n letal letra leve leyenda libertad libro licor li\xcc\x81der lidiar lienzo liga ligero lima li\xcc\x81mite limo\xcc\x81n limpio lince lindo li\xcc\x81nea lingote lino linterna li\xcc\x81quido liso lista litera litio litro llaga llama llanto llave llegar llenar llevar llorar llover lluvia lobo locio\xcc\x81n loco locura lo\xcc\x81gica logro lombriz lomo lonja lote lucha lucir lugar lujo luna lunes lupa lustro luto luz maceta macho madera madre maduro maestro mafia magia mago mai\xcc\x81z maldad maleta malla malo mama\xcc\x81 mambo mamut manco mando manejar manga maniqui\xcc\x81 manjar mano manso manta man\xcc\x83ana mapa ma\xcc\x81quina mar marco marea marfil margen marido ma\xcc\x81rmol marro\xcc\x81n martes marzo masa ma\xcc\x81scara masivo matar materia matiz matriz ma\xcc\x81ximo mayor mazorca mecha medalla medio me\xcc\x81dula mejilla mejor melena melo\xcc\x81n memoria menor mensaje mente menu\xcc\x81 mercado merengue me\xcc\x81rito mes meso\xcc\x81n meta meter me\xcc\x81todo metro mezcla miedo miel miembro miga mil milagro militar millo\xcc\x81n mimo mina minero mi\xcc\x81nimo minuto miope mirar misa miseria misil mismo mitad mito mochila mocio\xcc\x81n moda modelo moho mojar molde moler molino momento momia monarca moneda monja monto mon\xcc\x83o morada morder moreno morir morro morsa mortal mosca mostrar motivo mover mo\xcc\x81vil mozo mucho mudar mueble muela muerte muestra mugre mujer mula muleta multa mundo mun\xcc\x83eca mural muro mu\xcc\x81sculo museo musgo mu\xcc\x81sica muslo na\xcc\x81car nacio\xcc\x81n nadar naipe naranja nariz narrar nasal natal nativo natural na\xcc\x81usea naval nave navidad necio ne\xcc\x81ctar negar negocio negro neo\xcc\x81n nervio neto neutro nevar nevera nicho nido niebla nieto nin\xcc\x83ez nin\xcc\x83o ni\xcc\x81tido nivel nobleza noche no\xcc\x81mina noria norma norte nota noticia novato novela novio nube nuca nu\xcc\x81cleo nudillo nudo nuera nueve nuez nulo nu\xcc\x81mero nutria oasis obeso obispo objeto obra obrero observar obtener obvio oca ocaso oce\xcc\x81ano ochenta ocho ocio ocre octavo octubre oculto ocupar ocurrir odiar odio odisea oeste ofensa oferta oficio ofrecer ogro oi\xcc\x81do oi\xcc\x81r ojo ola oleada olfato olivo olla olmo olor olvido ombligo onda onza opaco opcio\xcc\x81n o\xcc\x81pera opinar oponer optar o\xcc\x81ptica opuesto oracio\xcc\x81n orador oral o\xcc\x81rbita orca orden oreja o\xcc\x81rgano orgi\xcc\x81a orgullo oriente origen orilla oro orquesta oruga osadi\xcc\x81a oscuro osezno oso ostra oton\xcc\x83o otro oveja o\xcc\x81vulo o\xcc\x81xido oxi\xcc\x81geno oyente ozono pacto padre paella pa\xcc\x81gina pago pai\xcc\x81s pa\xcc\x81jaro palabra palco paleta pa\xcc\x81lido palma paloma palpar pan panal pa\xcc\x81nico pantera pan\xcc\x83uelo papa\xcc\x81 papel papilla paquete parar parcela pared parir paro pa\xcc\x81rpado parque pa\xcc\x81rrafo parte pasar paseo pasio\xcc\x81n paso pasta pata patio patria pausa pauta pavo payaso peato\xcc\x81n pecado pecera pecho pedal pedir pegar peine pelar peldan\xcc\x83o pelea peligro pellejo pelo peluca pena pensar pen\xcc\x83o\xcc\x81n peo\xcc\x81n peor pepino pequen\xcc\x83o pera percha perder pereza perfil perico perla permiso perro persona pesa pesca pe\xcc\x81simo pestan\xcc\x83a pe\xcc\x81talo petro\xcc\x81leo pez pezun\xcc\x83a picar picho\xcc\x81n pie piedra pierna pieza pijama pilar piloto pimienta pino pintor pinza pin\xcc\x83a piojo pipa pirata pisar piscina piso pista pito\xcc\x81n pizca placa plan plata playa plaza pleito pleno plomo pluma plural pobre poco poder podio poema poesi\xcc\x81a poeta polen polici\xcc\x81a pollo polvo pomada pomelo pomo pompa poner porcio\xcc\x81n portal posada poseer posible poste potencia potro pozo prado precoz pregunta premio prensa preso previo primo pri\xcc\x81ncipe prisio\xcc\x81n privar proa probar proceso producto proeza profesor programa prole promesa pronto propio pro\xcc\x81ximo prueba pu\xcc\x81blico puchero pudor pueblo puerta puesto pulga pulir pulmo\xcc\x81n pulpo pulso puma punto pun\xcc\x83al pun\xcc\x83o pupa pupila pure\xcc\x81 quedar queja quemar querer queso quieto qui\xcc\x81mica quince quitar ra\xcc\x81bano rabia rabo racio\xcc\x81n radical rai\xcc\x81z rama rampa rancho rango rapaz ra\xcc\x81pido rapto rasgo raspa rato rayo raza razo\xcc\x81n reaccio\xcc\x81n realidad reban\xcc\x83o rebote recaer receta rechazo recoger recreo recto recurso red redondo reducir reflejo reforma refra\xcc\x81n refugio regalo regir regla regreso rehe\xcc\x81n reino rei\xcc\x81r reja relato relevo relieve relleno reloj remar remedio remo rencor rendir renta reparto repetir reposo reptil res rescate resina respeto resto resumen retiro retorno retrato reunir reve\xcc\x81s revista rey rezar rico riego rienda riesgo rifa ri\xcc\x81gido rigor rinco\xcc\x81n rin\xcc\x83o\xcc\x81n ri\xcc\x81o riqueza risa ritmo rito rizo roble roce rociar rodar rodeo rodilla roer rojizo rojo romero romper ron ronco ronda ropa ropero rosa rosca rostro rotar rubi\xcc\x81 rubor rudo rueda rugir ruido ruina ruleta rulo rumbo rumor ruptura ruta rutina sa\xcc\x81bado saber sabio sable sacar sagaz sagrado sala saldo salero salir salmo\xcc\x81n salo\xcc\x81n salsa salto salud salvar samba sancio\xcc\x81n sandi\xcc\x81a sanear sangre sanidad sano santo sapo saque sardina sarte\xcc\x81n sastre sata\xcc\x81n sauna saxofo\xcc\x81n seccio\xcc\x81n seco secreto secta sed seguir seis sello selva semana semilla senda sensor sen\xcc\x83al sen\xcc\x83or separar sepia sequi\xcc\x81a ser serie sermo\xcc\x81n servir sesenta sesio\xcc\x81n seta setenta severo sexo sexto sidra siesta siete siglo signo si\xcc\x81laba silbar silencio silla si\xcc\x81mbolo simio sirena sistema sitio situar sobre socio sodio sol solapa soldado soledad so\xcc\x81lido soltar solucio\xcc\x81n sombra sondeo sonido sonoro sonrisa sopa soplar soporte sordo sorpresa sorteo soste\xcc\x81n so\xcc\x81tano suave subir suceso sudor suegra suelo suen\xcc\x83o suerte sufrir sujeto sulta\xcc\x81n sumar superar suplir suponer supremo sur surco suren\xcc\x83o surgir susto sutil tabaco tabique tabla tabu\xcc\x81 taco tacto tajo talar talco talento talla talo\xcc\x81n taman\xcc\x83o tambor tango tanque tapa tapete tapia tapo\xcc\x81n taquilla tarde tarea tarifa tarjeta tarot tarro tarta tatuaje tauro taza tazo\xcc\x81n teatro techo tecla te\xcc\x81cnica tejado tejer tejido tela tele\xcc\x81fono tema temor templo tenaz tender tener tenis tenso teori\xcc\x81a terapia terco te\xcc\x81rmino ternura terror tesis tesoro testigo tetera texto tez tibio tiburo\xcc\x81n tiempo tienda tierra tieso tigre tijera tilde timbre ti\xcc\x81mido timo tinta ti\xcc\x81o ti\xcc\x81pico tipo tira tiro\xcc\x81n tita\xcc\x81n ti\xcc\x81tere ti\xcc\x81tulo tiza toalla tobillo tocar tocino todo toga toldo tomar tono tonto topar tope toque to\xcc\x81rax torero tormenta torneo toro torpedo torre torso tortuga tos tosco toser to\xcc\x81xico trabajo tractor traer tra\xcc\x81fico trago traje tramo trance trato trauma trazar tre\xcc\x81bol tregua treinta tren trepar tres tribu trigo tripa triste triunfo trofeo trompa tronco tropa trote trozo truco trueno trufa tuberi\xcc\x81a tubo tuerto tumba tumor tu\xcc\x81nel tu\xcc\x81nica turbina turismo turno tutor ubicar u\xcc\x81lcera umbral unidad unir universo uno untar un\xcc\x83a urbano urbe urgente urna usar usuario u\xcc\x81til utopi\xcc\x81a uva vaca vaci\xcc\x81o vacuna vagar vago vaina vajilla vale va\xcc\x81lido valle valor va\xcc\x81lvula vampiro vara variar varo\xcc\x81n vaso vecino vector vehi\xcc\x81culo veinte vejez vela velero veloz vena vencer venda veneno vengar venir venta venus ver verano verbo verde vereda verja verso verter vi\xcc\x81a viaje vibrar vicio vi\xcc\x81ctima vida vi\xcc\x81deo vidrio viejo viernes vigor vil villa vinagre vino vin\xcc\x83edo violi\xcc\x81n viral virgo virtud visor vi\xcc\x81spera vista vitamina viudo vivaz vivero vivir vivo volca\xcc\x81n volumen volver voraz votar voto voz vuelo vulgar yacer yate yegua yema yerno yeso yodo yoga yogur zafiro zanja zapato zarza zona zorro zumo zurdo";

pub const WORDS: [WORDS_COUNT][]const u8 = blk: {
    @setEvalBranchQuota(100000);
    var list: [WORDS_COUNT][]const u8 = undefined;
    var it = std.mem.tokenizeScalar(u8, WORDLIST_RAW, ' ');
    var count: usize = 0;
    while (it.next()) |w| {
        list[count] = w;
        count += 1;
    }
    break :blk list;
};

/// Índices (0..2047) ordenados por bytes según WORDS, para la búsqueda binaria.
/// La lista oficial no está ordenada por bytes, por eso hace falta este mapa.
const BY_SORTED: [WORDS_COUNT]u16 = blk: {
    @setEvalBranchQuota(2_000_000);
    var idx: [WORDS_COUNT]u16 = undefined;
    for (0..WORDS_COUNT) |i| idx[i] = @intCast(i);
    const Ctx = struct {
        fn lt(_: void, a: u16, b: u16) bool {
            return compareWord(WORDS[a], WORDS[b]) == .lt;
        }
    };
    std.mem.sort(u16, &idx, {}, Ctx.lt);
    break :blk idx;
};

inline fn compareWord(a: []const u8, b: []const u8) std.math.Order {
    const min_len = @min(a.len, b.len);
    for (0..min_len) |i| {
        if (a[i] < b[i]) return .lt;
        if (a[i] > b[i]) return .gt;
    }
    return std.math.order(a.len, b.len);
}

/// Busca `word` y devuelve su índice oficial 0..2047, o null si no existe.
pub fn findWord(word: []const u8) ?u11 {
    var lo: usize = 0;
    var hi: usize = WORDS_COUNT;

    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const official = BY_SORTED[mid];
        const ord = compareWord(word, WORDS[official]);
        switch (ord) {
            .eq => return @intCast(official),
            .lt => hi = mid,
            .gt => lo = mid + 1,
        }
    }
    return null;
}

/// Palabra oficial por índice 0..2047 (el que usan los 11 bits del mnemónico).
pub inline fn getWord(index: u11) []const u8 {
    return WORDS[index];
}

// ═══════════════════════════════════════════════════════════════════════════
//  Tests
// ═══════════════════════════════════════════════════════════════════════════

test "es: 2048 palabras, no vacias y unicas" {
    try std.testing.expectEqual(@as(usize, 2048), WORDS.len);
    var seen = std.StringHashMap(void).init(std.testing.allocator);
    defer seen.deinit();
    for (WORDS) |w| {
        try std.testing.expect(w.len > 0);
        const gop = try seen.getOrPut(w);
        try std.testing.expect(!gop.found_existing);
    }
}

test "es: findWord(getWord(i)) == i (las 2048)" {
    for (0..WORDS_COUNT) |i| {
        const w = getWord(@intCast(i));
        const got = findWord(w);
        try std.testing.expect(got != null);
        try std.testing.expectEqual(@as(u11, @intCast(i)), got.?);
    }
}

test "es: palabra inexistente -> null" {
    try std.testing.expect(findWord("zzyzz") == null);
    try std.testing.expect(findWord("") == null);
    try std.testing.expect(findWord("abandon") == null); // ingles en lista es
}
