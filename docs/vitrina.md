# Mi vitrina

Desde **Mi biblioteca → Mi vitrina**, toca una pieza para ver cómo conseguirla. En móvil abre el trofeo de Biblioteca. Puedes destacar tres, elegir cuál ocupa el centro y cambiar el paisaje. Un punto dorado en el trofeo avisa cuando hay logros nuevos.

Pulsa la barra de nivel para ver [cómo ganar XP y desbloquear accesorios](perfil-vitrina.md#nivel-y-experiencia). El nivel empieza en 1 y el trofeo de la biblioteca avisa cuando subes de nivel.

Hay **50 logros** y cinco paisajes. Las 20 medallas llevan cintas, los 18 emblemas tienen forma de escudo y los 12 trofeos se apoyan en un pedestal. Cada pieza tiene una ilustración propia. Activa **Por conseguir** para ver primero las que tienen mayor porcentaje de avance. Puedes combinarlo con el filtro de tipo. Al tocar una pieza bloqueada podrás verla a color. En los retos de calendario y duración también verás qué partes faltan.

En **Editar perfil → Elegir portada de logros**, selecciona **Usar portada**. La imagen se aplica al borrador. Para publicarla, pulsa **Guardar perfil**. El perfil muestra una foto fija de la selección. Si consigues otra medalla, puedes volver a montar la portada cuando quieras. Para quitarla, elige otra imagen en el editor y guarda.

## Sincronización y verificación

1. Inicia sesión con la misma cuenta de Eri en cada equipo. En **Mi biblioteca → Mi vitrina**, selecciona **Sincronizar y verificar logros** y acepta el aviso en cada dispositivo. La opción está desactivada inicialmente. El emparejamiento antiguo por código no identifica una cuenta de Eri.
2. **Verificados** muestra el progreso, las fechas, las piezas destacadas y el fondo que confirma el servidor. Se actualiza al abrir la vitrina, al volver a la aplicación, al recibir un premio y cada minuto mientras la vitrina esté visible. Usa el botón de actualizar para consultarlo al momento.
3. **En este equipo** conserva tu vitrina anterior y permite avanzar sin conexión. Un premio local no se convierte en verificado al iniciar sesión. Puedes volver a reproducir un episodio para validarlo. Los segundos sin conexión solo cuentan en la colección local. Para verificar logros de Descargas necesitas conexión mientras los reproduces.
4. Para presumir los logros en Comunidad, activa **Mostrar selección a amigos**. Solo los amigos aceptados verán las piezas destacadas con el sello de Eri. Puedes activar **Mostrar nivel a amigos** por separado para enseñar solo el número. La XP exacta, las fechas y los contadores son privados. Puedes ocultar las piezas desmarcando la opción. La imagen de portada que guardes por separado seguirá siendo visible según los ajustes del perfil.
5. El botón de la nube tachada detiene la verificación en el dispositivo sin eliminar los premios de la cuenta ni cambiar la selección compartida. Si quieres ocultar esa selección, hazlo antes de desactivar la sincronización.

El servidor usa su reloj y el desplazamiento horario de la primera conexión de la cuenta. El calendario verificado mantiene ese desplazamiento aunque viajes o cambies la hora del equipo. La reproducción verificada funciona en un dispositivo a la vez. Si cambias de dispositivo, pausa el anterior y continúa en el nuevo. Si aparece un aviso de interrupción, pausa y reanuda en el dispositivo que quieras usar. Las salas verificadas necesitan una sala de Eri en línea con al menos un invitado presente. Una sala local no ofrece esa comprobación.

## Qué cuenta

- El primer día recibes *Butaca 01* y *Marea lunar*. Los días de uso se acumulan sin exigir rachas. Se cuenta al iniciar o volver a la aplicación y al completar un episodio.
- Cada episodio requiere ver el 80 % de sus segundos distintos con el reproductor integrado de Eri, en línea o desde Descargas. Adelantar, repetir la misma escena y marcar como visto no completan el objetivo. Los vídeos deben durar entre 30 segundos y seis horas. Las reproducciones en navegadores, en reproductores externos y por DLNA quedan fuera.
- Se cuentan los episodios a partir de esta versión. El historial anterior no distingue con suficiente detalle lo visto de los saltos. Un episodio ya conseguido no suma otro logro por volver a verlo en una sala o sin conexión.
- *Butacas vecinas* y *Sin cobertura* requieren que, al alcanzar el 80 %, al menos la mitad de la duración se haya visto en una sala sincronizada o desde Descargas, respectivamente. *Continuará…* premia terminar otro día. La fecha y hora de los premios corresponden al reloj local al alcanzar el objetivo.
- La identidad canónica combina la entrega y el número de episodio. Si falta, se utiliza una huella de la fuente y el episodio. Entre fuentes sin equivalencia conocida o descargas anteriores sin identificar, un mismo episodio podría contar por separado.

## Ejemplos para empezar

| Pieza | Cómo conseguirla |
| --- | --- |
| *Mezcla del día* | Completa episodios de tres series distintas en un día. |
| *Tres clanes* | Completa tres episodios de cada una de tres series. |
| *Carta al futuro* | Vuelve a un episodio que empezaste hace al menos siete días y complétalo. |
| *Puente aéreo* | Completa un episodio combinando al menos un 20 % en línea con un 20 % desde Descargas. Utiliza la misma edición y continúa desde donde lo dejaste. |
| *Siete sabores* | Completa episodios en los siete días de la semana, aunque sean de semanas distintas. |
| *Metamorfosis* | Coloca una medalla, un emblema y un trofeo en la misma portada. No hace falta publicarla. |
| *Dragón de Eri* | Consigue las otras 49 piezas. |

Para las salas y las descargas se aplica el umbral de la mitad de la duración por episodio, salvo en *Puente aéreo*. El contador de series agrupa las temporadas por la obra raíz conocida. Los archivos antiguos sin identificador de serie no suman a esos retos. El calendario usa la hora local, semanas de lunes a domingo y trimestres que empiezan en enero, abril, julio y octubre. Los horarios incluyen la hora de inicio y excluyen la de fin. En retos de un día y de portada se conserva el mejor resultado alcanzado.

## Integración con el perfil

El módulo vive en `lib/services/achievements/` y `lib/views/achievements/`. El perfil local puede incrustar la vista reactiva con la misma proporción 3:1.

```dart
import 'package:jiruhub/services/achievements/medal_book.dart';
import 'package:jiruhub/views/achievements/showcase.dart';

MedalBanner(book: MedalBook.shared, es: es)
```

El editor puede recoger una portada bajo demanda. Se devuelve `null` al cancelar. Guarda los bytes en el borrador del perfil activo después de comprobar que su propietario no haya cambiado.

```dart
final image = await openMedalShowcase(context, es: es, pickCover: true);
if (!mounted || image == null || owner != c.code) return;
setState(() {
  presets.remove('cover');
  photos['cover'] = image;
});
```

Para ver el perfil de otra persona se utiliza su portada habitual. La colección de `MedalBook.shared` pertenece exclusivamente al perfil local activo. No la muestres al visitar otros perfiles. El PNG de 864 × 288 es decorativo. El componente `VerifiedProfilePins` consulta las piezas verificadas de forma independiente. Los clientes anteriores pueden mostrar la portada.

## Persistencia y coste

Los premios locales, días, selección y datos de conteo se guardan en la caja Hive de cada perfil local con la clave `eri.medals.v1`. Las huellas son seudónimas. No se guardan títulos, direcciones de reproducción ni identificadores de amigos en la vitrina. La imagen de portada contiene únicamente el paisaje y las piezas elegidas.

La versión de 22 piezas conserva sus identificadores, fechas, portada y avances. Al abrir Eri se evalúan los nuevos umbrales que pueden comprobarse con los contadores guardados. Las métricas nuevas, como la duración o las series distintas, empiezan a contar al actualizar. Para identificar las series se guardan hasta 4096 huellas con un contador limitado a doce episodios por serie. Esta tabla se borra al completar los tres retos acumulativos por serie. El reto diario conserva hasta tres huellas del último día de reproducción.

El contador reutiliza el flujo de posición. Se conservan los 12 episodios parciales más recientes con un bit por segundo. La vitrina conserva las huellas de los episodios completados para evitar repeticiones incluso después de 4096 episodios. Una versión anterior pudo descartar huellas al superar ese límite. Cada entrega completada guarda como clave la huella de su primer episodio. La copia de una descarga identificada puede guardar el ID de su ficha pública y el número de episodios para calcular el bono sin conexión. Se guarda un avance cada 90 segundos nuevos, al cambiar o cerrar la reproducción y al ganar o editar piezas. En un cierre abrupto se puede perder el avance desde el último guardado.

## Reglas del servidor

La migración `verified_medals` se aplica después de las migraciones de cuentas, Comunidad y salas. La única entrada de la aplicación es `public.eri_medals`. Usa la sesión activa de Supabase y obtiene el propietario de la autenticación. La aplicación no tiene permisos directos sobre las tablas. Cada respuesta de reproducción entrega un identificador de un solo uso vinculado a la sesión. Un bloqueo por cuenta serializa las escrituras. Las modificaciones de portada llevan un número de versión para evitar sobrescribir cambios de otro dispositivo.

Al reproducir se envían huellas de serie y episodio, duración, posición, modo de descarga y, si corresponde, huellas de sala y participante. Los avisos de progreso se agrupan cada 15 segundos de vídeo y al interrumpir un tramo. El servidor limita el avance al tiempo transcurrido con margen hasta 2,25×, rechaza intervalos mayores de 90 segundos y caduca el identificador después de 100 segundos. Une los intervalos ya vistos, conserva hasta 12 reproducciones parciales y mantiene una ficha por episodio completado para evitar duplicados. Al eliminar la cuenta se eliminan los registros asociados.

La verificación acredita que la actividad recibida cumple las reglas. Las extensiones no ofrecen constancia independiente de la identidad, la duración o la reproducción efectiva del archivo. Un cliente modificado podría simular actividad en tiempo real. El servicio no puede comprobar si alguien estuvo mirando la pantalla.

## XP verificada en el servidor

En Eri ya está activa la migración `20261229003649_profile_experience`. La carga inicial del 29 de diciembre de 2026 (UTC) incluyó 19 778 entregas y 245 927 episodios de la edición de Manami del 4 de julio de 2026. Para ampliar el catálogo solo hace falta repetir los pasos 2 y 3. Si administras otra instalación, comprueba primero el historial de migraciones para evitar aplicar dos veces `profile_experience`.

1. Después de [`verified_medals`](../supabase/migrations/20261228100048_verified_medals.sql), aplica [`profile_experience`](../supabase/migrations/20261229003649_profile_experience.sql). El cliente sigue usando `public.eri_medals` con su propia sesión. La XP de episodios y logros funciona desde esta migración. La función `hub` no interviene en el cálculo.
2. Para el bono de anime, genera el catálogo desde una edición de confianza de [Anime Offline Database](https://github.com/manami-project/anime-offline-database) de Manami. Usa el JSONL oficial descomprimido con su cabecera o el directorio de un índice de catálogo de Eri que contenga `source.json` y `records.jsonl`. El [conversor](../tools/community/xp_catalog.dart) solo usa entradas finalizadas con un ID de AniList inequívoco y un total válido. Descarta conflictos y emite únicamente pares de enteros, además de la atribución del catálogo. Conserva la atribución y las condiciones ODbL 1.0 y DbCL 1.0.
3. Ejecuta el SQL generado como propietario de las migraciones en la base de la instalación. Primero pruébalo en un entorno de desarrollo. Repite la importación cuando haya una edición nueva. Las entregas existentes se mantienen y las nuevas se reconocen en la próxima sincronización. El cliente nunca sube ni el catálogo ni recuentos de episodios.

```sh
flutter pub get
dart run tools/community/xp_catalog.dart /ruta/anime-offline-database.jsonl > catalogo-xp.sql
psql -X -v ON_ERROR_STOP=1 -f catalogo-xp.sql
```

El ejemplo usa la conexión seleccionada en el entorno de `psql`. Comprueba la carga desde esa misma conexión.

```sql
with catalogo as (
  select anime, count(*) as episodios, min(required) as minimo,
         max(required) as maximo, bool_or(episode = anime) as primer_episodio
  from eri_account.xp_catalog
  group by anime
)
select count(*) as entregas, coalesce(sum(episodios), 0) as episodios,
       count(*) filter (
         where episodios <> minimo or minimo <> maximo or not primer_episodio
       ) as inconsistencias
from catalogo;
```

El resultado esperado es cero inconsistencias. El catálogo tiene RLS habilitado sin políticas de acceso directo para los clientes. La función del servidor lo consulta dentro de la sesión verificada.

La tabla privada contiene las huellas canónicas de los episodios regulares 1…N, sin títulos ni perfiles. La función compara esas huellas con las reproducciones terminadas del propietario. Solo se reconoce una entrega al alcanzar el conjunto completo, aunque sus capítulos se hayan visto fuera de orden o antes de cargar el catálogo. El servidor calcula la XP a partir del recuento de episodios, las entregas completadas y las fechas únicas de las piezas. El reproductor conserva la misma frecuencia de avisos. Las consultas de amigos usan el nivel ya calculado a partir de esos contadores.

La respuesta privada incluye `book.experience` con `episodes`, `anime`, `achievements` (XP de logros), `total`, `number`, `xp` y `nextXp`. El campo opcional `shareLevel` de la operación `style` usa la misma versión de edición que la portada. Si un cliente antiguo lo omite conserva el permiso anterior. La operación `friends` solo añade `level` cuando hay autorización. Un servidor anterior sigue mostrando las piezas sin otorgar XP verificada.

## Comprobación

```sh
flutter test test/experience_test.dart test/medal_book_test.dart test/medal_showcase_test.dart test/medal_profile_test.dart test/medal_sync_test.dart
node test/verified_medals.test.cjs
```

Las pruebas usan perfiles simulados, el formato Hive real y ninguna cuenta externa. Para la prueba de PostgreSQL instala `@electric-sql/pglite@0.6.4` en un directorio temporal y apunta `NODE_PATH` a su carpeta `node_modules`. La prueba usa una base efímera, contrasta las 50 reglas con Dart y simula sesiones, duplicados y revocaciones.

Para obtener ejemplos de la vitrina en Windows, apunta `ERI_MEDAL_PREVIEWS` a una carpeta de salida existente antes de ejecutar las pruebas. La lámina `Coleccion-50.png` usa el mismo código de dibujo vectorial que las tarjetas y las portadas. La carpeta `Eri-50` contiene 50 PNG transparentes de 512 × 512, una guía y el catálogo bilingüe en JSON. Las ilustraciones están en `lib/views/achievements/insignia.dart`.
