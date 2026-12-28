# Mi vitrina

Desde **Mi biblioteca → Mi vitrina**, toca una pieza para ver cómo conseguirla. En móvil abre el trofeo de Biblioteca. Puedes destacar tres, elegir cuál ocupa el centro y cambiar el paisaje. Un punto dorado en el trofeo avisa cuando hay logros nuevos.

Hay **50 logros** y cinco paisajes. Las 20 medallas llevan cintas, los 18 emblemas tienen forma de escudo y los 12 trofeos se apoyan en un pedestal. Cada pieza tiene una ilustración propia. Activa **Por conseguir** para ver primero las que tienen mayor porcentaje de avance. Puedes combinarlo con el filtro de tipo. Al tocar una pieza bloqueada podrás verla a color. En los retos de calendario y duración también verás qué partes faltan.

En **Editar perfil → Elegir portada de logros**, selecciona **Usar portada**. La imagen se aplica al borrador. Para publicarla, pulsa **Guardar perfil**. El perfil muestra una foto fija de la selección. Si consigues otra medalla, puedes volver a montar la portada cuando quieras. Para quitarla, elige otra imagen en el editor y guarda.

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

Para ver el perfil de otra persona se utiliza su portada habitual. La colección de `MedalBook.shared` pertenece exclusivamente al perfil local activo. No la muestres al visitar otros perfiles. El PNG de 864 × 288 es decorativo. Los clientes anteriores pueden mostrarlo y el servidor no certifica la posesión de las piezas.

## Persistencia y coste

Los premios, días, selección y datos de conteo se guardan en la caja Hive de cada perfil local con la clave `eri.medals.v1`. No se sincronizan entre dispositivos. Las huellas son seudónimas. No se guardan títulos, direcciones de reproducción ni identificadores de amigos en la vitrina. La imagen pública contiene únicamente el paisaje y las piezas elegidas.

La versión de 22 piezas conserva sus identificadores, fechas, portada y avances. Al abrir Eri se evalúan los nuevos umbrales que pueden comprobarse con los contadores guardados. Las métricas nuevas, como la duración o las series distintas, empiezan a contar al actualizar. Para identificar las series se guardan hasta 4096 huellas con un contador limitado a doce episodios por serie. Esta tabla se borra al completar los tres retos acumulativos por serie. El reto diario conserva hasta tres huellas del último día de reproducción.

El contador reutiliza el flujo de posición. Se conservan los 12 episodios parciales más recientes con un bit por segundo y hasta 4096 huellas de episodios completados para evitar repeticiones. Al superar esos límites se descarta el registro más antiguo, conservando los premios. Se guarda un avance cada 90 segundos nuevos, al cambiar o cerrar la reproducción y al ganar o editar piezas. En un cierre abrupto se puede perder el avance desde el último guardado.

## Comprobación

```sh
flutter test test/medal_book_test.dart test/medal_showcase_test.dart test/medal_profile_test.dart
```

Las pruebas usan perfiles simulados, el formato Hive real y ninguna cuenta externa. Para obtener ejemplos de la vitrina en Windows, apunta `ERI_MEDAL_PREVIEWS` a una carpeta de salida existente antes de ejecutar las pruebas. La lámina `Coleccion-50.png` usa el mismo código de dibujo vectorial que las tarjetas y las portadas. La carpeta `Eri-50` contiene 50 PNG transparentes de 512 × 512, una guía y el catálogo bilingüe en JSON. Las ilustraciones están en `lib/views/achievements/insignia.dart`.
