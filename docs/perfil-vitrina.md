# Perfil y vitrina de Eri

## Elegir la portada

1. En **Mi perfil** pulsa **Portada**. También puedes entrar por **Editar perfil → Explorar banners**.
2. Elige uno de los seis fondos de Eri, sube una imagen o pulsa el corazón con el nombre de un anime. El buscador permite elegir la temporada por su título, año y miniatura. Si falta la panorámica, puedes usar el póster.
3. Arrastra la imagen y ajusta el zoom. **Póster completo** conserva la ilustración vertical con los lados rellenos. **Combinar** añade imágenes hasta tener tres. Selecciona una miniatura inferior para encuadrarla, sustituirla o quitarla. Los acabados disponibles son **Natural**, **Cine**, **Ocaso** y **Manga**.
4. Si tienes premios destacados, **Mis logros** añade hasta tres a la composición. Arrástralos a la posición que quieras. El ojo muestra la portada con el avatar y las decoraciones de tu perfil.
5. Pulsa **Usar portada** para volver al borrador y **Guardar perfil** para publicarla. Cerrar el editor de portada conserva el borrador anterior. La portada guardada es una imagen plana de 864 × 288 píxeles, así que al volver a editarla verás una sola imagen.

Para buscar imágenes de AniList activa **Ajustes → Catálogo y privacidad → Servicios en línea → Motor unificado de episodios**. Los fondos incluidos y las fotos del dispositivo funcionan sin ese permiso. El recorte y la composición se hacen en el dispositivo. El servidor recibe el PNG final en el campo `cover` con el prefijo `png:` y un límite de 960 000 bytes para la imagen. La portada horizontal es independiente del estandarte vertical de la vitrina.

## Mostrar favoritos y abrir sus fichas

Pulsa el lápiz de **Animes favoritos** o entra por **Editar perfil**. Si tu perfil aún necesita un alias, el editor completo te permite elegirlo. Hay hasta ocho lugares. Usa **Buscar anime con póster**, elige una sugerencia de tu biblioteca o escribe un título. El icono de enlace vincula una ficha a un título anterior o cambia la temporada. Arrastra el asa de una fila o usa el menú para cambiar el orden. Pulsa **Guardar perfil**.

Al tocar cualquier parte de un póster se abre la ficha en Eri. Cuando tienes la serie en tu biblioteca, Eri puede abrir directamente la fuente instalada. Para una ficha vinculada usa el identificador de la entrega y el mismo recorrido que los enlaces de anime compartidos. Si un título antiguo carece de referencia, puedes elegir la edición correcta en el catálogo. Con los metadatos desactivados se conserva la búsqueda por título. Si falta la ilustración se mantiene el acceso desde la tarjeta con el título.

### Compatibilidad del servicio

El editor envía `favorites` como lista de títulos. La lista opcional `favoriteIds` lleva el ID público de AniList o `null` en cada posición. Por ejemplo, `{"favorites":["Cowboy Bebop","Otro título"],"favoriteIds":[1,null]}`. El perfil público nunca incluye direcciones de extensiones, cabeceras de descarga ni rutas de la biblioteca.

Despliega la versión de [hub.ts](../tools/community/hub.ts) de esta rama como `hub` antes de distribuir el cliente. La función almacena cadenas y pares `{title,id}` en la columna JSONB existente y normaliza las respuestas propias y las de visita. Los clientes antiguos siguen recibiendo títulos y pueden perder los enlaces si vuelven a guardar desde un editor antiguo. Los favoritos no requieren otra migración SQL. El cliente consulta las imágenes por ID en un lote de hasta ocho con permiso de metadatos. Abrir otro perfil no envía su lista de títulos a AniList.

## Mi actividad

La tarjeta del perfil muestra el episodio o la canción que tienes en reproducción. Se actualiza al cambiar de pista, pasar de episodio o volver de una pausa. El título abre la ficha del anime o la canción en Música si se conoce su identificador público. Una pausa, el final de la reproducción, la espera en una sala o la carga del vídeo retiran el estado.

Pulsa **Mi actividad** cuando no estés reproduciendo nada. Durante una reproducción, pulsa el candado o el icono de amigos de la tarjeta. También puedes abrir **Ajustes → Cuentas vinculadas → Amigos y visibilidad → Mi actividad**.

1. **Mostrarme en línea** controla el estado general de tu cuenta. Ocultarlo retira la actividad de la vista de tus amigos.
2. **Anime** y **Música** son permisos separados para este perfil en este dispositivo. Ambos empiezan apagados. Activarlos permite que tus amistades aceptadas vean el anime con su temporada y episodio, o la canción con su artista. Se incluyen las descargas compatibles. Las preferencias de Discord se controlan aparte.
3. La actividad se limita a los reproductores internos de Eri. Se excluyen las fuentes marcadas para adultos, las pistas con spoilers y las descargas sin permiso de presencia. No se envían enlaces privados, cabeceras, rutas de archivos, posiciones de reproducción, participantes ni identificadores de sala.

### Servicio de actividad

Para cada instalación aplica la [migración de actividad](../supabase/migrations/20261228213903_profile_activity.sql) después de dispositivos y Comunidad. Usa el mismo servicio de limpieza periódica que las invitaciones. Despliega [`hub`](../tools/community/hub.ts) antes de publicar el cliente. El usuario puede ver su propia actividad aunque el servicio no esté disponible.

El servidor conserva una reproducción temporal por cuenta y exige una amistad aceptada en cada consulta. Solo el servicio de Comunidad puede ejecutar la función. La app renueva el estado cada 25 segundos y consulta el perfil de una amistad cada 12 segundos mientras esté abierto. Una sesión anterior no puede borrar una más reciente. Si la aplicación se cierra de forma inesperada o pierde conexión, el estado caduca en 60 segundos. La limpieza elimina las filas caducadas sin guardar un historial social.

## Nivel y experiencia

Pulsa la barra de nivel en **Mi perfil** o **Mi biblioteca → Mi vitrina**. Verás la XP acumulada, los puntos que faltan para subir y el desglose por episodios, animes y logros. Al subir de nivel, el trofeo de la biblioteca muestra un aviso. Abre la vitrina para verlo sin interrumpir el vídeo.

| Acción | XP | Cuándo cuenta |
| --- | ---: | --- |
| Completar un episodio | 10 | Al ver el 80 % de sus segundos distintos en el reproductor integrado |
| Terminar un anime | 100 | Al completar todos los episodios regulares de una entrega finalizada e identificada en el catálogo |
| Logro común | 50 | Al conseguir la pieza por primera vez |
| Logro raro | 150 | Al conseguir la pieza por primera vez |
| Logro épico | 350 | Al conseguir la pieza por primera vez |
| Logro legendario | 750 | Al conseguir la pieza por primera vez |

Cada episodio, entrega y logro suma una vez. Repetir escenas, adelantar, marcar como visto o cambiar la decoración no da puntos por sí solo. La forma de una pieza y su rareza son independientes. Consulta la tabla de los [50 logros](../lib/services/achievements/catalog.dart) para conocer sus condiciones y su rareza.

Se empieza en el nivel 1. Llegar al 2 requiere 100 XP y cada salto posterior pide 50 XP más. El nivel `n` empieza en `25 × (n − 1) × (n + 2)` XP acumulada. El excedente se conserva, incluso al subir varios niveles de golpe. En la demo, 30 episodios, 2 entregas y 15 logros suman 2 150 XP. Eso sitúa al usuario en el nivel 8 con 400 de 450 XP hacia el 9.

### Recompensas

En **Mi perfil** pulsa la barra y la próxima recompensa. Elige un accesorio desbloqueado para probarlo, revisa el borrador y pulsa **Guardar cambios**. También aparece en **Personalizar**. Las recompensas de nivel ocupan sus propias categorías y dejan libres los espacios para destacar logros.

| Nivel | Accesorio | ID |
| ---: | --- | --- |
| 2 | Marco Halo de jade | `eri-level-jade` |
| 4 | Título Cronista | `eri-level-narrator` |
| 7 | Decoración Polvo estelar | `eri-level-stardust` |
| 10 | Estandarte Luna violeta | `eri-level-moon` |
| 15 | Marco Corona solar | `eri-level-sun` |
| 20 | Título Leyenda de Eri | `eri-level-legend` |
| 30 | Estandarte Cerezo en flor | `eri-level-rose` |
| 50 | Decoración Constelación áurea | `eri-level-nova` |

Los accesorios se guardan en el dispositivo y se comprueban contra el nivel de la vitrina activa. El prefijo `eri-level-` está reservado. La personalización solo guarda IDs. El nivel puede seguir subiendo después del 50.

### Progreso local y verificado

- **En este equipo** usa los episodios y logros del perfil local, incluidas las descargas. Para el bono se necesita la ficha oficial finalizada con un total conocido y la identidad canónica de cada episodio. Si la ficha se completó después, al volver a reproducir un capítulo identificado se revisan las huellas que ya existen.
- **Verificados** usa exclusivamente el registro de la cuenta. Entra a **Mi vitrina → Sincronizar y verificar logros** en cada dispositivo. Las dos vitrinas progresan por separado. Los datos locales no se importan como prueba de reproducción. El servidor incorpora los episodios y logros que ya había validado.
- **Mostrar nivel a amigos** empieza desactivado y requiere una ficha de Comunidad. Solo las amistades aceptadas reciben el número de nivel al consultar el perfil. La XP exacta, los contadores y el historial permanecen privados. **Mostrar selección a amigos** y los permisos de **Mi actividad** son independientes.

Para instalar el servicio y el catálogo consulta [XP verificada en el servidor](vitrina.md#xp-verificada-en-el-servidor).

## Destacar logros

- **Vitrina → contador de logros** abre el [catálogo de 50 piezas](vitrina.md) con sus ilustraciones, condiciones y progreso. El contador usa la colección verificada cuando la cuenta está sincronizada y lista. En los demás casos muestra los premios locales. **Editar perfil → Elegir portada de logros** sigue disponible para usar uno de los cinco paisajes.
- **Vitrina → Personalizar** permite ordenar hasta cinco piezas desbloqueadas, cambiar el color y equipar los accesorios disponibles. **Cancelar** descarta el borrador y **Guardar cambios** conserva la selección local.
- **Mostrar selección a amigos** comparte hasta tres premios verificados con amistades aceptadas. El sello depende de la respuesta del servidor. La imagen que publiques con premios dibujados es decorativa y sigue visible aunque desactives esa opción. Para habilitar la verificación de cuentas consulta la [migración de logros](../supabase/migrations/20261228100048_verified_medals.sql) y los [requisitos de instalación](vitrina.md#sincronización-y-verificación).

## Probar el diseño y los iconos

Desde la raíz del repositorio, con el SDK de Flutter del proyecto, ejecuta la demo local.

```sh
flutter pub get
flutter run -d linux -t tools/community/preview_profile.dart
```

La [demo](../tools/community/preview_profile.dart) usa el mismo panel que Eri, sin iniciar sesión. Incluye datos ficticios y guarda los cambios en memoria hasta que cierres la demo. Prueba los pósteres ficticios, abre **Portada** o pulsa **Luna** para ver otro perfil. El catálogo de la demo funciona sin conexión.

1. Coloca tu arte en [`assets/community/showcase/`](../assets/community/showcase/). La carpeta ya está declarada en `pubspec.yaml`.
2. Para probar una pieza en la demo, nombra el archivo con su ID y la extensión `.webp` o `.png`. Si están los dos, la demo usa WebP. Detén y vuelve a ejecutar la demo al añadir archivos.
3. En la aplicación, envía el nombre de archivo en `icon`. El nombre puede diferir del ID. Usa el nombre exacto, sin carpetas ni URL. Si falta el archivo o no se puede leer, el perfil dibuja un símbolo de respaldo.

| Pieza y valor de `kind` | Archivo de ejemplo para la demo | Tamaño sugerido | Cómo se coloca |
| --- | --- | --- | --- |
| Medalla `medal` | `marathon.png` | 256 × 256 | Cabe en una casilla, incluidas las cintas |
| Logro `achievement` | `night.png` | 256 × 256 | Comparte los cinco espacios con las medallas |
| Estandarte `banner` | `aurora.webp` | 256 × 416 | Cuelga del borde superior de la portada |
| Marco `frame` | `solar.webp` | 512 × 512 | Se superpone al avatar. Deja transparente el círculo central de unos 410 px |
| Decoración `decoration` | `sky.webp` | 1600 × 400 | Se superpone a la portada y se desvanece hacia abajo |
| Título `title` | `otaku.png` | 128 × 128 | El icono acompaña a `name` junto al nombre del usuario |

Usa fondos transparentes. El perfil conserva la proporción y los colores originales. Los nombres de archivo admiten de 1 a 80 letras ASCII, números, guiones o guiones bajos antes de la extensión. La foto de perfil y la portada siguen usando **Editar perfil**.

## Entregar datos al perfil

Los 50 premios de Eri ya usan el arte de [PrizeArt](../lib/views/achievements/prize_art.dart). La barra del propietario usa su vitrina activa. Los datos de nivel de una ficha antigua sirven como presentación cuando falta una vitrina con XP. Las estadísticas y los demás accesorios son opcionales. Para ampliarlos añade el objeto `showcase` a la ficha propia que recibe [`Community.card`](../lib/services/profiles/community.dart) y a la ficha pública que devuelve `Community.profile(target)` dentro de `profile`. En las respuestas que actualicen la ficha completa, incluye también `showcase`. El [modelo de presentación](../lib/services/profiles/profile_showcase.dart) acepta este ejemplo.

```json
{
  "showcase": {
    "level": { "number": 42, "xp": 7350, "nextXp": 10000 },
    "stats": { "anime": 142, "hours": 520, "rooms": 28, "streak": 7 },
    "items": [
      {
        "id": "marathon", "kind": "medal", "name": "Maratonista",
        "description": "Terminaste una temporada en un fin de semana.",
        "rarity": "legendary", "icon": "marathon.png", "glyph": "fire"
      },
      {
        "id": "night", "kind": "achievement", "name": "Noctámbulo",
        "rarity": "epic", "icon": "night.png", "glyph": "moon"
      },
      { "id": "aurora", "kind": "banner", "name": "Aurora", "icon": "aurora.webp" },
      { "id": "solar", "kind": "frame", "name": "Órbita solar", "icon": "solar.webp" },
      { "id": "sky", "kind": "decoration", "name": "Estrellas", "icon": "sky.webp" },
      { "id": "otaku", "kind": "title", "name": "Otaku", "icon": "otaku.png" }
    ],
    "look": {
      "accent": "peach",
      "pins": ["marathon", "night"],
      "banner": "aurora",
      "frame": "solar",
      "decoration": "sky",
      "title": "otaku"
    }
  }
}
```

- **Nivel y estadísticas** son opcionales. Envía enteros entre 0 y 2 147 483 647. La barra usa `xp / nextXp` si se conocen ambos valores y el objetivo es positivo. Se omiten las métricas ausentes.
- **Colección** usa `items`. Requiere `id` estable y único de 1 a 80 caracteres (`A-Z`, `a-z`, `0-9`, `_`, `-`), `kind` y `name` de hasta 100 caracteres. La descripción opcional admite hasta 500. Si un ID se repite se conserva la primera pieza válida.
- **Rareza** admite `common` (predeterminada), `rare`, `epic`, `legendary` y `special`. El campo opcional `glyph` elige un símbolo de respaldo entre `moon`, `fire`, `music`, `star`, `spark`, `bolt`, `flower`, `heart` y `rocket`.
- **Apariencia** usa `look`. Se conserva el orden de los primeros cinco IDs válidos y distintos de `pins`. Para quitar una pieza equipada, omite su clave. `accent` admite `automatic`, `peach`, `rose`, `violet`, `ocean` y `mint`. Los IDs ausentes de la colección o de otra categoría se descartan.

## Conectar el guardado público

La implementación actual de [`ShowcaseStore.onDevice` en la barra social](../lib/views/community/social_bar.dart) guarda la apariencia por cuenta en Hive, bajo `eri-showcase-v1-<código>`. Solo el propietario lee esas preferencias en ese dispositivo. Las visitas ven el contenido permitido por la respuesta pública de `showcase` y, por separado, la selección verificada autorizada por el servicio de logros. Una ficha antigua sigue funcionando sin inventar niveles ni premios.

Cuando tu servicio esté listo, sustituye el almacén local por `ShowcaseStore(save: guardarApariencia)`, sin `readLocal`. El callback tiene la firma `Future<void> guardarApariencia(String owner, Map<String, Object> look)`. Recibe únicamente el objeto `look` del ejemplo.

1. Identifica al usuario mediante la sesión, comprueba que coincide con `owner` y valida en el servidor la propiedad, el tipo de cada pieza, el límite de cinco y el color. El sistema de logros es el que concede los objetos y calcula el nivel.
2. Guarda la selección completa. Devuelve la ficha actualizada y reemplaza el mapa de `showcase` en `Community.card` antes de notificar a la interfaz. Si falla el guardado, lanza una excepción. El editor conservará el borrador para reintentar.
3. Entrega en cada consulta pública únicamente las piezas y métricas que esa visita pueda ver. Todo lo incluido en `items` se puede consultar con **Ver colección**, aunque no aparezca entre los cinco destacados.

## Referencias de diseño

La previsualización y los accesorios se inspiran en los [perfiles personalizados de Discord](https://support.discord.com/hc/es/articles/4403147417623-Perfiles-personalizados). La separación entre fondos y objetos destacados toma como referencia la [tienda de puntos de Steam](https://store.steampowered.com/points/shop/c/home/). El catálogo distingue la panorámica y el póster mediante [`bannerImage` y `coverImage` de AniList](https://docs.anilist.co/reference/object/media).

## Verificación

```sh
flutter test test/profile_activity_test.dart test/music_controller_test.dart test/discord_playback_test.dart
flutter test test/profile_banner_test.dart test/profile_showcase_test.dart test/community_ui_test.dart
flutter test test/experience_test.dart test/medal_book_test.dart test/medal_profile_test.dart test/medal_showcase_test.dart test/medal_sync_test.dart
node --test tools/community/test_hub.mjs tools/community/test_forum.mjs
ERI_PROFILE_SCREENSHOTS=build/perfil flutter test test/profile_preview_test.dart
```

Con `@electric-sql/pglite` disponible en Node, `node test/verified_medals.test.cjs` prueba los logros, la XP y los controles de privacidad. El comando `node test/profile_activity.test.cjs` verifica localmente los permisos, la caducidad y los cambios de sesión. La última orden del bloque genera capturas de escritorio y móvil con los datos de la demo. En Linux utiliza Noto Sans si está instalada.
